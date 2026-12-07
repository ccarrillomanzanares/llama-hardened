#!/bin/sh
# llama-server hardened entrypoint - serve Qwen4-35B-A3B (MoE, agentico, multimodal)
# Desde el 2026-12-05 (antes Qwen3.6-35B-A3B). llama.cpp b12977: el b10655 anterior no carga este modelo.
# El modelo va partido en dos ficheros: se da el primero y llama-server abre el segundo.
#
# Hilos: LLAMA_THREADS (por defecto 4). Con Qwen3.6, medido el 2026-11-28 en un VPS Contabo de 16 vCPU
# (77.216.132.44, abandonado): 4-5 hilos -> 3-5 t/s; 8 -> 2,3 t/s; 14 -> 0,3 t/s (mas hilos = peor).
# En el VPS actual (31.220.80.78) con 4 hilos: Qwen3.6 9-12 t/s (2026-11-29); Qwen4 8,5-10 t/s (2026-12-05).
# Hilos de lectura (-tb, LLAMA_THREADS_BATCH) medidos el 2026-12-06 con un prompt de 2.600 tokens y el VPS
# ocupado por otra prueba: 4/4 lee 35 t/s; 6/6 46; 4/12 entre 43 y 74 (media 63); 6/12 y 6/16 peor; 8/12 escribe
# peor (5-8). Escritura 8-10 t/s en todos. Puesto 4/12; repetir la medida con el VPS tranquilo.
# Repetida el 2026-12-06/07 de noche con el VPS tranquilo (3 peticiones cada una): 4/4 lee 37-39 t/s y escribe
# 8,9-9,1; 4/12 lee 35-54 y escribe 6,1-8,7; 6/12 lee 29-34; 8/12 lee 14-32; 6/6 lee 33-36 y escribe 6,6-7,4.
# Puesto 4/4: escribe un 25 % mas rapido y estable; con el precalentado del chat se lee poco en cada pregunta.
# Contexto: 65536 desde el 2026-12-06 (antes 32768): 4 conversaciones a la vez sin echarse unas a otras de la
# memoria compartida (kv_unified); unos GB mas de RAM.
#
# Muestreo: el que recomienda la ficha del modelo para responder SIN razonamiento, que es como lo usan los
# clientes de OSYR (mandan enable_thinking=false y ningun parametro de muestreo): temperatura 0,7, top-p 0,8,
# top-k 20, min-p 0, presence-penalty 1,5, sin repeat-penalty. Con razonamiento la ficha da 1,0 / 0,95 / 20 /
# 0 / 0: el cliente que lo quiera lo manda en su peticion.
# Si el modelo volviera a entrar en bucle (paso con Qwen3.6 el 13 Sep 2026: una llamada a herramienta
# degenero en tuberias "grep -v" repetidas, JSON invalido y un HTTP 500), lo que se uso entonces fue
#   --repeat-penalty 1.1 --repeat-last-n 256 --dry-multiplier 0.8 --dry-base 1.75 --dry-allowed-length 2
#   --top-p 0.9 --top-k 40 --min-p 0.05
#
# No activar --tools, --agent, --ui-mcp-proxy ni --connect: darian a quien tenga la clave de la API una shell
# o una salida a la red desde este contenedor. Vienen apagados; que sigan asi.
set -e
export LD_LIBRARY_PATH=/usr/local/lib
exec /usr/local/bin/llama-server \
  -m /models/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf \
  --mmproj /models/mmproj-qwen4-F16.gguf \
  --host 0.0.0.0 \
  --port 8080 \
  --jinja \
  -c 65536 \
  -t "${LLAMA_THREADS:-4}" \
  -tb "${LLAMA_THREADS_BATCH:-${LLAMA_THREADS:-4}}" \
  --temp 0.7 \
  --top-p 0.8 \
  --top-k 20 \
  --min-p 0 \
  --presence-penalty 1.5 \
  --repeat-penalty 1.0
