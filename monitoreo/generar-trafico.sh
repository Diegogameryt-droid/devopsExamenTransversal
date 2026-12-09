#!/usr/bin/env bash
# =====================================================================
#  Genera trafico de prueba contra ms-vehiculos para ver el dashboard
#  (W4 peticiones, W5 latencia, W6 codigos HTTP, W7 balanceo entre pods)
#  Uso en la EC2:  bash monitoreo/generar-trafico.sh [minutos]   (por defecto 5)
# =====================================================================
URL="http://localhost"
MINUTOS="${1:-5}"
FIN=$(( $(date +%s) + MINUTOS * 60 ))
echo "Generando trafico por $MINUTOS minutos (Ctrl+C para detener)..."
while [ "$(date +%s)" -lt "$FIN" ]; do
  for i in $(seq 1 8); do
    curl -s -o /dev/null "$URL/api/v1/vehiculos"                 # 2xx: listar
  done
  curl -s -o /dev/null "$URL/api/v1/vehiculos/999999"            # 4xx: no existe
  curl -s -o /dev/null "$URL/ruta-que-no-existe"                 # 4xx: 404
  curl -s -o /dev/null -X POST -H "Content-Type: application/json" \
       -d '{}' "$URL/api/v1/vehiculos"                            # 4xx: datos invalidos
  sleep 1
done
echo "Listo. Espera 1-2 minutos y revisa el dashboard."
