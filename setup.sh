#!/usr/bin/env bash
# llama-hardened: prepara TODO lo necesario y levanta el stack (llama-server + Caddy X-API-Key).
#
# Es idempotente: detecta lo que falta y sólo instala/descarga eso.
#   1. Paquetes del sistema  (docker, docker compose v2, buildx, curl...)
#   2. Binarios de llama.cpp (bin/ y lib/, release oficial de GitHub)
#   3. Modelos GGUF          (models/, desde Hugging Face, con reanudación)
#   4. .env                  (genera una API key si no existe)
#   5. build + up + verificación
#
# Variables opcionales:
#   LLAMA_BUILD=b12977   release de llama.cpp a descargar si faltan los binarios
#   SKIP_MODELS=1        no descargar modelos (falla después si no están)
set -euo pipefail
cd "$(dirname "$0")"

LLAMA_BUILD="${LLAMA_BUILD:-b12977}"   # build verificado en producción con este modelo (el b10655 no lo carga)
HF_REPO="unsloth/Qwen4-35B-A3B-GGUF"
# fichero local | fichero en el repo de HF | tamaño exacto en bytes
MODELS=(
  "Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf|UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf|23664328800"
  "Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf|UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf|11520258240"
  "mmproj-qwen4-F16.gguf|mmproj-F16.gguf|899283200"
)
SERVICE=qwen
CONTAINER=llama-qwen

say()  { printf '\n==> %s\n' "$*"; }
ok()   { printf '    ok: %s\n' "$*"; }
die()  { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

if [ "$(id -u)" -eq 0 ]; then SUDO=""; else SUDO="sudo"; fi

# ---------------------------------------------------------------- 1. paquetes
say "Dependencias del sistema"
PKGS=()
command -v curl >/dev/null || PKGS+=(curl)
command -v tar  >/dev/null || PKGS+=(tar)
command -v openssl >/dev/null || PKGS+=(openssl)
command -v docker >/dev/null || PKGS+=(docker.io)
# Hace falta compose v2 ("docker compose"): el docker-compose 1.29 de Python
# no funciona con el Docker actual.
$SUDO docker compose version >/dev/null 2>&1 || PKGS+=(docker-compose-v2)
$SUDO docker buildx version  >/dev/null 2>&1 || PKGS+=(docker-buildx)

if [ "${#PKGS[@]}" -gt 0 ]; then
  command -v apt-get >/dev/null || die "faltan ${PKGS[*]} y este sistema no tiene apt-get; instálalos a mano."
  echo "    instalando: ${PKGS[*]}"
  $SUDO apt-get update -qq
  $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${PKGS[@]}"
else
  ok "todo instalado"
fi

if ! $SUDO docker info >/dev/null 2>&1; then
  echo "    arrancando el servicio docker"
  $SUDO systemctl enable --now docker
  $SUDO docker info >/dev/null 2>&1 || die "el demonio docker no responde."
fi
$SUDO docker compose version >/dev/null 2>&1 || die "'docker compose' sigue sin funcionar tras instalar docker-compose-v2."
DC="$SUDO docker compose"

# ---------------------------------------------------------------- 2. binarios
say "Binarios de llama.cpp (bin/, lib/)"
if [ -x bin/llama-server ] && [ -x bin/llama-cli ] && ls lib/*.so* >/dev/null 2>&1; then
  ok "ya presentes"
else
  [ "$(uname -m)" = "x86_64" ] || die "sólo sé descargar binarios x86_64; compila llama.cpp y deja bin/ y lib/ a mano."
  url="https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA_BUILD}/llama-${LLAMA_BUILD}-bin-ubuntu-x64.tar.gz"
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  echo "    descargando $url"
  curl -fL --retry 3 -o "$tmp/llama.tar.gz" "$url" || die "no pude descargar llama.cpp ${LLAMA_BUILD}."
  tar -xzf "$tmp/llama.tar.gz" -C "$tmp"
  src="$(dirname "$(find "$tmp" -type f -name llama-server | head -1)")"
  [ -f "$src/llama-server" ] || die "el paquete de llama.cpp no trae llama-server."
  mkdir -p bin lib
  cp "$src/llama-server" "$src/llama-cli" bin/
  chmod +x bin/llama-server bin/llama-cli
  cp -L "$src"/*.so* lib/          # -L: sin enlaces simbólicos, que COPY del Dockerfile no conserva
  ok "llama.cpp ${LLAMA_BUILD} instalado en bin/ y lib/"
fi

# ---------------------------------------------------------------- 3. modelos
say "Modelos GGUF (models/)"
mkdir -p models
for entry in "${MODELS[@]}"; do
  IFS='|' read -r local_name remote_name size <<<"$entry"
  dest="models/$local_name"
  if [ -f "$dest" ] && [ "$(stat -c %s "$dest")" = "$size" ]; then
    ok "$local_name"
    continue
  fi
  [ "${SKIP_MODELS:-0}" = "1" ] && die "falta $dest y SKIP_MODELS=1."
  [ -f "$dest" ] && die "$dest existe pero su tamaño no es $size bytes; bórralo o revísalo."
  have="$(stat -c %s "$dest.part" 2>/dev/null || echo 0)"
  free="$(df --output=avail -B1 models | tail -1)"
  [ "$free" -gt $(( size - have + 2*1024*1024*1024 )) ] || die "no hay disco para $local_name ($(( (size-have)/1073741824 )) GB)."
  echo "    descargando $local_name ($(( size/1048576 )) MB) de $HF_REPO"
  curl -fL --retry 5 --retry-delay 5 -C - -o "$dest.part" \
    "https://huggingface.co/${HF_REPO}/resolve/main/${remote_name}" \
    || die "descarga interrumpida; vuelve a lanzar el script y continuará donde se quedó."
  [ "$(stat -c %s "$dest.part")" = "$size" ] || die "$local_name descargado con tamaño inesperado."
  mv "$dest.part" "$dest"
  ok "$local_name"
done

# ---------------------------------------------------------------- 4. .env
say "Configuración (.env)"
if [ ! -f .env ]; then
  ( umask 077
    cat > .env <<EOF
OLLAMA_API_KEY=$(openssl rand -hex 32)
DOMAIN=webuillama.ccmai.org
EMAIL_ADMIN=admin@ccmai.org
EOF
  )
  echo "    .env no existía: creado con una API key NUEVA."
  echo "    Si tus clientes usan la clave antigua, ponla en OLLAMA_API_KEY y relanza."
else
  grep -q '^OLLAMA_API_KEY=.\+' .env || die ".env existe pero no define OLLAMA_API_KEY."
  ok ".env presente"
fi
DOMAIN="$(grep '^DOMAIN=' .env | cut -d= -f2- || true)"; DOMAIN="${DOMAIN:-localhost}"
KEY="$(grep '^OLLAMA_API_KEY=' .env | cut -d= -f2-)"

# ---------------------------------------------------------------- 5. stack
say "Construyendo la imagen"
$DC build "$SERVICE"

say "Levantando el stack"
$DC up -d

say "Esperando a que $CONTAINER cargue el modelo (35 GB, puede tardar varios minutos)"
ready=0
for _ in $(seq 1 180); do
  if $SUDO docker exec "$CONTAINER" curl -sf -m 3 http://127.0.0.1:8080/health >/dev/null 2>&1; then
    ready=1; break
  fi
  if [ "$($SUDO docker inspect -f '{{.State.Restarting}}' "$CONTAINER" 2>/dev/null)" = "true" ]; then
    $SUDO docker logs --tail 30 "$CONTAINER" >&2 || true
    die "$CONTAINER se está reiniciando en bucle (logs arriba)."
  fi
  sleep 5
done
[ "$ready" = 1 ] || die "$CONTAINER no respondió en 15 min. Mira: $DC logs $SERVICE"
ok "$CONTAINER listo"

say "Verificación local (https://$DOMAIN:8443 forzado a 127.0.0.1)"
R=(--resolve "$DOMAIN:8443:127.0.0.1")
B="https://$DOMAIN:8443"
curl -sk -m 10 "${R[@]}" -o /dev/null -w "    /health           -> %{http_code} (esperado 200)\n" "$B/health" || true
curl -sk -m 10 "${R[@]}" -o /dev/null -w "    /v1/models sin key -> %{http_code} (esperado 401)\n" "$B/v1/models" || true
curl -sk -m 10 "${R[@]}" -o /dev/null -w "    /v1/models con key -> %{http_code} (esperado 200)\n" -H "X-API-Key: $KEY" "$B/v1/models" || true
