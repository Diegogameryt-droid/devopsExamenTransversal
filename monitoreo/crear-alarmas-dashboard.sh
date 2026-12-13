#!/usr/bin/env bash
# =====================================================================
#  Crea en CloudWatch las alarmas y el dashboard de ms-vehiculos (EV3)
#  Uso en la EC2:  bash monitoreo/crear-alarmas-dashboard.sh [correo]
#  Si se entrega un correo, las alarmas avisan por email (SNS).
#  Se puede ejecutar varias veces: actualiza lo que ya existe.
# =====================================================================
set -euo pipefail
export PATH=$PATH:/snap/bin
REGION=us-east-1
NS="DOY0101/ms-vehiculos"
LOGS="/doy0101/ms-vehiculos"
DASH="DOY0101-ms-vehiculos-Hernandez-Abarca"
EMAIL="${1:-}"
AWSC="aws --region $REGION"

TOKEN=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
IID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/instance-id)
CUENTA=$($AWSC sts get-caller-identity --query Account --output text)
echo "==> EC2: $IID  Cuenta: $CUENTA"

# ---------- 1. Notificaciones por correo (opcional) ----------
ACCION=()
if [ -n "$EMAIL" ]; then
  TOPIC=$($AWSC sns create-topic --name alertas-ms-vehiculos --query TopicArn --output text)
  $AWSC sns subscribe --topic-arn "$TOPIC" --protocol email --notification-endpoint "$EMAIL" >/dev/null
  ACCION=(--alarm-actions "$TOPIC" --ok-actions "$TOPIC")
  echo "==> SNS: revisa $EMAIL y confirma la suscripcion"
fi

# ---------- 2. Metrica a partir de los logs: lineas con ERROR ----------
$AWSC logs put-metric-filter --log-group-name "$LOGS" --filter-name errores-ms-vehiculos \
  --filter-pattern '"ERROR"' \
  --metric-transformations metricName=ErroresLog,metricNamespace=$NS,metricValue=1,defaultValue=0
echo "==> Filtro de metrica ErroresLog creado"

# ---------- 3. Alarmas ----------
alarma() { $AWSC cloudwatch put-metric-alarm "$@" ${ACCION[@]+"${ACCION[@]}"}; echo "    alarma: $2"; }
echo "==> Alarmas"
alarma --alarm-name ms-vehiculos-caida \
  --alarm-description "El microservicio no responde /actuator/health (2 minutos seguidos)" \
  --namespace "$NS" --metric-name Disponibilidad --dimensions Name=Servicio,Value=ms-vehiculos \
  --statistic Minimum --period 60 --evaluation-periods 2 --threshold 1 \
  --comparison-operator LessThanThreshold --treat-missing-data breaching
alarma --alarm-name ms-vehiculos-lento \
  --alarm-description "Tiempo de respuesta promedio sobre 1 segundo (3 minutos)" \
  --namespace "$NS" --metric-name TiempoRespuesta --dimensions Name=Servicio,Value=ms-vehiculos \
  --statistic Average --period 60 --evaluation-periods 3 --threshold 1000 \
  --comparison-operator GreaterThanThreshold --treat-missing-data notBreaching
alarma --alarm-name ms-vehiculos-errores \
  --alarm-description "5 o mas lineas ERROR en los logs en 5 minutos" \
  --namespace "$NS" --metric-name ErroresLog \
  --statistic Sum --period 300 --evaluation-periods 1 --threshold 5 \
  --comparison-operator GreaterThanOrEqualToThreshold --treat-missing-data notBreaching
alarma --alarm-name ms-vehiculos-cpu-alta \
  --alarm-description "CPU de la EC2 sobre 80 % por 10 minutos" \
  --namespace AWS/EC2 --metric-name CPUUtilization --dimensions Name=InstanceId,Value=$IID \
  --statistic Average --period 300 --evaluation-periods 2 --threshold 80 \
  --comparison-operator GreaterThanThreshold --treat-missing-data notBreaching
alarma --alarm-name ms-vehiculos-memoria-alta \
  --alarm-description "Memoria de la EC2 sobre 85 % por 10 minutos" \
  --namespace CWAgent --metric-name mem_used_percent --dimensions Name=InstanceId,Value=$IID \
  --statistic Average --period 300 --evaluation-periods 2 --threshold 85 \
  --comparison-operator GreaterThanThreshold --treat-missing-data notBreaching

alarma --alarm-name ms-vehiculos-errores-5xx \
  --alarm-description "3 o mas respuestas HTTP 5xx en 5 minutos (errores del servidor)" \
  --namespace "$NS" --metric-name HTTP5xx --dimensions Name=Servicio,Value=ms-vehiculos \
  --statistic Sum --period 300 --evaluation-periods 1 --threshold 3 \
  --comparison-operator GreaterThanOrEqualToThreshold --treat-missing-data notBreaching
alarma --alarm-name ms-vehiculos-errores-4xx \
  --alarm-description "50 o mas respuestas HTTP 4xx en 5 minutos (peticiones invalidas)" \
  --namespace "$NS" --metric-name HTTP4xx --dimensions Name=Servicio,Value=ms-vehiculos \
  --statistic Sum --period 300 --evaluation-periods 1 --threshold 50 \
  --comparison-operator GreaterThanOrEqualToThreshold --treat-missing-data notBreaching
alarma --alarm-name ms-vehiculos-pods-caidos \
  --alarm-description "Hay menos pods listos que los deseados por 3 minutos" \
  --namespace "$NS" --metric-name PodsListos --dimensions Name=Servicio,Value=ms-vehiculos \
  --statistic Minimum --period 60 --evaluation-periods 3 --threshold 2 \
  --comparison-operator LessThanThreshold --treat-missing-data breaching

alarma --alarm-name ms-vehiculos-fuera-de-malla \
  --alarm-description "Menos de 3 pods con sidecar de Istio (2 app + MySQL) por 5 minutos" \
  --namespace "$NS" --metric-name PodsEnMalla --dimensions Name=Servicio,Value=ms-vehiculos \
  --statistic Minimum --period 60 --evaluation-periods 5 --threshold 3 \
  --comparison-operator LessThanThreshold --treat-missing-data notBreaching

# ---------- 4. Dashboard ----------
A="arn:aws:cloudwatch:$REGION:$CUENTA:alarm"
cat > /tmp/dashboard.json <<JSON
{
  "widgets": [
    {"type":"text","x":0,"y":0,"width":24,"height":2,"properties":{"markdown":"# ms-vehiculos · DOY0101 · Hernandez - Abarca\nKubernetes (k3s) en EC2 \`$IID\` · Ingress (Traefik) -> 2 pods ms-vehiculos -> MySQL · Malla Istio (mTLS) · Metricas W1-W9, alarmas y pipeline CI/CD"}},
    {"type":"alarm","x":0,"y":2,"width":24,"height":3,"properties":{"title":"Estado de las alarmas","alarms":["$A:ms-vehiculos-caida","$A:ms-vehiculos-pods-caidos","$A:ms-vehiculos-lento","$A:ms-vehiculos-errores-5xx","$A:ms-vehiculos-errores-4xx","$A:ms-vehiculos-errores","$A:ms-vehiculos-cpu-alta","$A:ms-vehiculos-memoria-alta","$A:ms-vehiculos-fuera-de-malla"]}},
    {"type":"metric","x":0,"y":5,"width":12,"height":6,"properties":{"title":"W1 - CPU y memoria del servidor (EC2 con k3s)","region":"$REGION","view":"timeSeries","period":60,"stat":"Average","yAxis":{"left":{"min":0,"max":100,"label":"%"}},"metrics":[["AWS/EC2","CPUUtilization","InstanceId","$IID",{"label":"CPU %"}],["CWAgent","mem_used_percent","InstanceId","$IID",{"label":"Memoria %"}]],"annotations":{"horizontal":[{"label":"Umbral CPU","value":80},{"label":"Umbral memoria","value":85}]}}},
    {"type":"metric","x":12,"y":5,"width":12,"height":6,"properties":{"title":"W2 - Pods en ejecucion vs deseados","region":"$REGION","view":"timeSeries","period":60,"stat":"Minimum","yAxis":{"left":{"min":0}},"metrics":[["$NS","PodsListos","Servicio","ms-vehiculos",{"label":"Pods listos"}],["$NS","PodsDeseados","Servicio","ms-vehiculos",{"label":"Pods deseados","stat":"Maximum"}]]}},
    {"type":"metric","x":0,"y":11,"width":12,"height":6,"properties":{"title":"W3 - Red (bytes recibidos y enviados)","region":"$REGION","view":"timeSeries","period":300,"stat":"Sum","metrics":[["AWS/EC2","NetworkIn","InstanceId","$IID",{"label":"Recibidos (bytes)"}],["AWS/EC2","NetworkOut","InstanceId","$IID",{"label":"Enviados (bytes)"}]]}},
    {"type":"metric","x":12,"y":11,"width":12,"height":6,"properties":{"title":"W4 - Peticiones recibidas por ms-vehiculos","region":"$REGION","view":"timeSeries","period":60,"stat":"Sum","metrics":[["$NS","Peticiones","Servicio","ms-vehiculos",{"label":"Peticiones por minuto"}]]}},
    {"type":"metric","x":0,"y":17,"width":12,"height":6,"properties":{"title":"W5 - Latencia de respuesta (promedio y p99)","region":"$REGION","view":"timeSeries","period":60,"metrics":[["$NS","LatenciaApp","Servicio","ms-vehiculos",{"label":"Promedio (ms)","stat":"Average"}],["$NS","LatenciaApp","Servicio","ms-vehiculos",{"label":"p99 (ms)","stat":"p99"}],["$NS","TiempoRespuesta","Servicio","ms-vehiculos",{"label":"Chequeo de salud (ms)","stat":"Average"}]],"annotations":{"horizontal":[{"label":"Umbral alarma","value":1000}]}}},
    {"type":"metric","x":12,"y":17,"width":12,"height":6,"properties":{"title":"W6 - Codigos HTTP (2xx, 4xx, 5xx)","region":"$REGION","view":"timeSeries","period":60,"stat":"Sum","metrics":[["$NS","HTTP2xx","Servicio","ms-vehiculos",{"label":"2xx","color":"#2ca02c"}],["$NS","HTTP4xx","Servicio","ms-vehiculos",{"label":"4xx","color":"#ff7f0e"}],["$NS","HTTP5xx","Servicio","ms-vehiculos",{"label":"5xx","color":"#d62728"}]]}},
    {"type":"metric","x":0,"y":23,"width":12,"height":6,"properties":{"title":"W7 - Trafico Ingress -> pods (balanceo de carga)","region":"$REGION","view":"timeSeries","period":60,"stat":"Sum","metrics":[[{"expression":"SEARCH('{\"$NS\",Servicio,Pod} MetricName=\"PeticionesPod\"', 'Sum', 60)","id":"p1","label":""}]]}},
    {"type":"metric","x":12,"y":23,"width":12,"height":6,"properties":{"title":"W8 - Conexiones activas y nuevas (MySQL)","region":"$REGION","view":"timeSeries","period":60,"metrics":[["$NS","ConexionesActivas","Servicio","ms-vehiculos",{"label":"Activas","stat":"Average"}],["$NS","ConexionesNuevas","Servicio","ms-vehiculos",{"label":"Nuevas","stat":"Sum"}]]}},
    {"type":"text","x":0,"y":29,"width":24,"height":1,"properties":{"markdown":"## W9 - Malla de servicios (Istio): sidecars Envoy con mTLS"}},
    {"type":"metric","x":0,"y":30,"width":12,"height":6,"properties":{"title":"W9 - Trafico por la malla y conexiones mTLS a MySQL","region":"$REGION","view":"timeSeries","period":60,"stat":"Sum","metrics":[["$NS","MallaPeticiones","Servicio","ms-vehiculos",{"label":"Peticiones a la app (Envoy)"}],["$NS","MallaConexionesMTLS","Servicio","ms-vehiculos",{"label":"Conexiones app -> MySQL con mTLS"}]]}},
    {"type":"metric","x":12,"y":30,"width":6,"height":6,"properties":{"title":"Pods dentro de la malla","region":"$REGION","view":"singleValue","period":60,"stat":"Minimum","metrics":[["$NS","PodsEnMalla","Servicio","ms-vehiculos",{"label":"Pods con sidecar"}]]}},
    {"type":"metric","x":18,"y":30,"width":6,"height":6,"properties":{"title":"Bytes recibidos por MySQL (mTLS)","region":"$REGION","view":"timeSeries","period":60,"stat":"Sum","metrics":[["$NS","MallaBytesMySQL","Servicio","ms-vehiculos",{"label":"Bytes"}]]}},
    {"type":"text","x":0,"y":36,"width":24,"height":1,"properties":{"markdown":"## Disponibilidad y errores"}},
    {"type":"metric","x":0,"y":37,"width":8,"height":6,"properties":{"title":"Disponibilidad (1 = UP)","region":"$REGION","view":"timeSeries","period":60,"stat":"Minimum","yAxis":{"left":{"min":0,"max":1}},"metrics":[["$NS","Disponibilidad","Servicio","ms-vehiculos"]]}},
    {"type":"metric","x":8,"y":37,"width":8,"height":6,"properties":{"title":"Errores en logs (ERROR)","region":"$REGION","view":"timeSeries","period":300,"stat":"Sum","metrics":[["$NS","ErroresLog"]],"annotations":{"horizontal":[{"label":"Umbral alarma","value":5}]}}},
    {"type":"metric","x":16,"y":37,"width":8,"height":6,"properties":{"title":"Disco EC2 (%)","region":"$REGION","view":"singleValue","period":300,"stat":"Average","metrics":[[{"expression":"SEARCH('{CWAgent,InstanceId,device,fstype,path} MetricName=\"disk_used_percent\" path=\"/\"', 'Average', 300)","id":"d1","label":"Disco /"}]]}},
    {"type":"text","x":0,"y":43,"width":24,"height":1,"properties":{"markdown":"## Pipeline CI/CD (GitHub Actions)"}},
    {"type":"metric","x":0,"y":44,"width":6,"height":6,"properties":{"title":"Ejecuciones del pipeline","region":"$REGION","view":"singleValue","period":604800,"stat":"Sum","setPeriodToTimeRange":true,"metrics":[["$NS","PipelineEjecuciones","Pipeline","ci-cd",{"label":"Ejecuciones"}],["$NS","PipelineExitosos","Pipeline","ci-cd",{"label":"Exitosas","color":"#2ca02c"}],["$NS","PipelineFallidos","Pipeline","ci-cd",{"label":"Fallidas","color":"#d62728"}]]}},
    {"type":"metric","x":6,"y":44,"width":6,"height":6,"properties":{"title":"Duracion del pipeline (s)","region":"$REGION","view":"timeSeries","period":300,"stat":"Maximum","metrics":[["$NS","DuracionPipeline","Pipeline","ci-cd",{"label":"Duracion"}]]}},
    {"type":"metric","x":12,"y":44,"width":6,"height":6,"properties":{"title":"Lead time: commit a produccion (s)","region":"$REGION","view":"timeSeries","period":300,"stat":"Maximum","metrics":[["$NS","LeadTime","Pipeline","ci-cd",{"label":"Lead time"}]]}},
    {"type":"metric","x":18,"y":44,"width":6,"height":6,"properties":{"title":"Cobertura de pruebas (%)","region":"$REGION","view":"timeSeries","period":300,"stat":"Maximum","yAxis":{"left":{"min":0,"max":100}},"metrics":[["$NS","Cobertura","Pipeline","ci-cd",{"label":"Cobertura de lineas (JaCoCo)"}]],"annotations":{"horizontal":[{"label":"Minimo esperado","value":80}]}}},
    {"type":"log","x":0,"y":50,"width":24,"height":6,"properties":{"title":"Ultimos errores del microservicio","region":"$REGION","view":"table","query":"SOURCE '$LOGS' | fields @timestamp, @logStream, @message | filter @message like /ERROR/ | sort @timestamp desc | limit 20"}}
  ]
}
JSON
$AWSC cloudwatch put-dashboard --dashboard-name "$DASH" --dashboard-body file:///tmp/dashboard.json >/dev/null
echo "==> Dashboard listo: CloudWatch -> Paneles -> $DASH"
$AWSC cloudwatch describe-alarms --alarm-name-prefix ms-vehiculos \
  --query 'MetricAlarms[].[AlarmName,StateValue]' --output table
