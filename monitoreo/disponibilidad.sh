#!/usr/bin/env bash
# =====================================================================
#  Chequeo de disponibilidad de ms-vehiculos (EV3 - monitoreo)
#  Lo ejecuta cron cada 1 minuto en la EC2.
#  Envia a CloudWatch (namespace DOY0101/ms-vehiculos):
#   - Disponibilidad: 1 si /actuator/health responde UP, 0 si no
#   - TiempoRespuesta: milisegundos que tardo en responder
#  Usa el rol de la EC2 (LabInstanceProfile): no hay claves en el codigo.
# =====================================================================
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin
REGION=us-east-1
NS="DOY0101/ms-vehiculos"

INICIO=$(date +%s%3N)
if curl -fs -m 5 http://localhost/actuator/health | grep -q '"status":"UP"'; then
  DISP=1
else
  DISP=0
fi
MS=$(( $(date +%s%3N) - INICIO ))

aws cloudwatch put-metric-data --region "$REGION" --namespace "$NS" --metric-data "[
  {\"MetricName\":\"Disponibilidad\",\"Value\":$DISP,\"Unit\":\"Count\",\"Dimensions\":[{\"Name\":\"Servicio\",\"Value\":\"ms-vehiculos\"}]},
  {\"MetricName\":\"TiempoRespuesta\",\"Value\":$MS,\"Unit\":\"Milliseconds\",\"Dimensions\":[{\"Name\":\"Servicio\",\"Value\":\"ms-vehiculos\"}]}
]"
echo "$(date -Is) Disponibilidad=$DISP TiempoRespuesta=${MS}ms"
