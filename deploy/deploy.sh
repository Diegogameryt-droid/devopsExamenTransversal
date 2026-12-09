#!/usr/bin/env bash
# =====================================================================
#  Despliegue de ms-vehiculos con Docker Compose en la EC2 (EV2 - IE4)
#  Lo ejecuta el pipeline por SSH. Recibe: IMAGE y DB_PASSWORD
# =====================================================================
set -euo pipefail
cd ~/ms-vehiculos

INICIO=$(date +%s)
echo "==> Desplegando ${IMAGE}"

# 1. Variables para Compose (el .env vive solo en la EC2, nunca en GitHub)
printf 'IMAGE=%s\nDB_PASSWORD=%s\n' "${IMAGE}" "${DB_PASSWORD}" > .env
chmod 600 .env

# 2. Descargar la imagen exacta de este commit y levantar los servicios
docker compose pull ms-vehiculos
docker compose up -d --no-build --remove-orphans

# 3. Esperar a que Docker marque el microservicio como "healthy"
ESTADO="starting"
for i in $(seq 1 60); do
  ESTADO=$(docker inspect -f '{{.State.Health.Status}}' ms_vehiculos 2>/dev/null || echo "starting")
  if [ "${ESTADO}" = "healthy" ]; then break; fi
  echo "    esperando healthcheck... (${i}/60, estado: ${ESTADO})"
  sleep 5
done
if [ "${ESTADO}" != "healthy" ]; then
  echo "ERROR: ms_vehiculos no quedo healthy"
  docker logs --tail 40 ms_vehiculos || true
  exit 1
fi

# 4. Verificacion final desde la misma EC2
curl -fs http://localhost/actuator/health && echo ""

FIN=$(date +%s)
echo "==> Despliegue completado en $((FIN - INICIO)) segundos"
docker compose ps
docker image prune -f >/dev/null
