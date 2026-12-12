#!/usr/bin/env bash
# =====================================================================
#  Envia a CloudWatch las metricas de cada ejecucion del pipeline CI/CD
#  Lo ejecuta la etapa 6 del pipeline en la EC2 (usa el rol de la EC2).
#  Recibe: EXITO (1/0), DURACION (segundos), LEAD_TIME (segundos, o vacio),
#          COBERTURA (% de lineas cubiertas por las pruebas, o vacio)
# =====================================================================
set -euo pipefail
export PATH=$PATH:/snap/bin
REGION=us-east-1
NS="DOY0101/ms-vehiculos"
FALLO=$((1 - EXITO))
DIM='"Dimensions":[{"Name":"Pipeline","Value":"ci-cd"}]'

DATOS="[
 {\"MetricName\":\"PipelineEjecuciones\",\"Value\":1,\"Unit\":\"Count\",$DIM},
 {\"MetricName\":\"PipelineExitosos\",\"Value\":$EXITO,\"Unit\":\"Count\",$DIM},
 {\"MetricName\":\"PipelineFallidos\",\"Value\":$FALLO,\"Unit\":\"Count\",$DIM},
 {\"MetricName\":\"DuracionPipeline\",\"Value\":$DURACION,\"Unit\":\"Seconds\",$DIM}"
if [ -n "${COBERTURA:-}" ]; then
  DATOS="$DATOS,
 {\"MetricName\":\"Cobertura\",\"Value\":$COBERTURA,\"Unit\":\"Percent\",$DIM}"
fi
if [ -n "${LEAD_TIME:-}" ]; then
  DATOS="$DATOS,
 {\"MetricName\":\"LeadTime\",\"Value\":$LEAD_TIME,\"Unit\":\"Seconds\",$DIM}"
fi
DATOS="$DATOS]"

aws cloudwatch put-metric-data --region "$REGION" --namespace "$NS" --metric-data "$DATOS"
echo "Metricas enviadas: exito=$EXITO duracion=${DURACION}s lead_time=${LEAD_TIME:-n/a}s cobertura=${COBERTURA:-n/a}%"
