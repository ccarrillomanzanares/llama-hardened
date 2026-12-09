# llama-hardened

Stack de inferencia LLM del VPS: **llama-server** (llama.cpp, contenedor `llama-qwen`)
detrás de **Caddy** (`llama-proxy`) con autenticación `X-API-Key`.

- Modelo: Qwen4-35B-A3B, `Qwen4-35B-A3B-UD-Q4_K_M-0000{1,2}-of-00002.gguf` (35 GB en dos ficheros) + `mmproj-qwen4-F16.gguf` (visión)
- Endpoint: `https://webuillama.ccmai.org:8443/v1/chat/completions` (alias legacy `/ollama/*`)
- Auth: header `X-API-Key` (clave en `.env`, `OLLAMA_API_KEY`)
- El puerto 8080 de llama-server no se publica: sólo se sale por el proxy (`8443`)

## Uso

```bash
./setup.sh                           # instala lo que falte + build + up + verificación
sudo docker compose logs -f qwen     # logs del servidor
sudo docker compose down             # parar
```

`setup.sh` es idempotente y prepara un servidor vacío. Detecta e instala sólo lo que falta:

| Qué | De dónde |
|---|---|
| `docker`, `docker compose` v2, `buildx`, `curl` | `apt` |
| `bin/`, `lib/` (llama-server) | release oficial de llama.cpp (`LLAMA_BUILD`, por defecto `b12977`) |
| `models/*.gguf` | Hugging Face `unsloth/Qwen4-35B-A3B-GGUF` (reanuda descargas, comprueba tamaño) |
| `.env` | lo genera con una API key nueva si no existe |

Requisitos de la máquina: x86_64, ~45 GB de RAM libres, ~40 GB de disco y el puerto
`8443/tcp` abierto en el firewall.

## Verificación desde fuera

```bash
KEY=$(grep "^OLLAMA_API_KEY=" .env | cut -d= -f2)
curl -sS -H "X-API-Key: $KEY" \
  -d '{"messages":[{"role":"user","content":"di ok"}],"max_tokens":50}' \
  https://webuillama.ccmai.org:8443/v1/chat/completions
```

Ver `PENDIENTES.md` para rendimiento medido y tareas abiertas.

## MTP (tried 8 Dec 2026, removed)
Unsloth's 7 Dec Qwen4 GGUF (MTP head fixed) with llama.cpp master b13085 and `--spec-type draft-mtp --spec-draft-n-max 2`:
on this CPU it gave no gain (code 8.8 t/s, prose 5.6 t/s against 9-10 without). Rolled back the same day; every file of
the trial deleted (owner's decision). The model files here are still the 5 Dec ones (part 1 sha256 e726deb2…).
