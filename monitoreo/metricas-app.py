#!/usr/bin/env python3
# =====================================================================
#  Metricas del microservicio para el dashboard (W2, W4-W8)  - EV3
#  Lo ejecuta cron cada 1 minuto en la EC2 (usa el rol IAM de la EC2).
#
#  Fuentes:
#   - Kubernetes (kubectl): pods listos vs deseados          -> W2
#   - Access log de Tomcat de cada pod (ultimo minuto):
#       peticiones, codigos HTTP, latencia, peticiones por pod -> W4 W5 W6 W7
#     (se excluyen /actuator/*: son los chequeos de salud, no trafico real)
#   - MySQL: conexiones activas y nuevas                    -> W8
#   - Istio (sidecars Envoy): trafico de la malla y mTLS    -> W9
#  Namespace CloudWatch: DOY0101/ms-vehiculos
# =====================================================================
import json, os, re, subprocess
from collections import Counter

REGION = "us-east-1"
NS_CW = "DOY0101/ms-vehiculos"
NS_K8S = "ms-vehiculos"
ESTADO = "/var/tmp/ms-vehiculos-conexiones"
ENV = dict(os.environ, PATH=os.environ.get("PATH", "") + ":/usr/local/bin:/snap/bin")
SERV = [{"Name": "Servicio", "Value": "ms-vehiculos"}]
# 10.42.0.1 - - [09/Dec/2026:19:00:00 +0000] "GET /api/v1/vehiculos HTTP/1.1" 200 123 5
LINEA = re.compile(r'"([A-Z]+) (\S+) HTTP/[\d.]+" (\d{3}) \S+ (\d+)\s*$')


def sh(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True, env=ENV).stdout


def dato(nombre, valor, unidad="Count", dims=SERV):
    return {"MetricName": nombre, "Value": valor, "Unit": unidad, "Dimensions": dims}


datos = []

# ---- W2: pods listos vs deseados ----
dep = json.loads(sh("kubectl", "-n", NS_K8S, "get", "deploy", "ms-vehiculos", "-o", "json") or "{}")
datos.append(dato("PodsDeseados", dep.get("spec", {}).get("replicas", 0)))
datos.append(dato("PodsListos", dep.get("status", {}).get("readyReplicas", 0) or 0))

# ---- W4 W5 W6 W7: access log del ultimo minuto de cada pod ----
pods = sh("kubectl", "-n", NS_K8S, "get", "pods", "-l", "app=ms-vehiculos",
          "-o", "jsonpath={.items[*].metadata.name}").split()
total, codigos, latencias = 0, Counter(), Counter()
for pod in pods:
    n = 0
    for linea in sh("kubectl", "-n", NS_K8S, "logs", pod, "-c", "ms-vehiculos", "--since=60s").splitlines():
        m = LINEA.search(linea)
        if not m or m.group(2).startswith("/actuator"):
            continue
        n += 1
        codigos[m.group(3)[0] + "xx"] += 1
        latencias[int(m.group(4))] += 1
    total += n
    datos.append(dato("PeticionesPod", n, dims=SERV + [{"Name": "Pod", "Value": pod}]))

datos.append(dato("Peticiones", total))
for c in ("2xx", "4xx", "5xx"):
    datos.append(dato("HTTP" + c, codigos[c]))
if latencias:
    # Se envian todos los valores: CloudWatch calcula promedio y p99 reales
    vals = sorted(latencias.items())[:150]
    datos.append({"MetricName": "LatenciaApp", "Unit": "Milliseconds", "Dimensions": SERV,
                  "Values": [v for v, _ in vals], "Counts": [c for _, c in vals]})

# ---- W8: conexiones de MySQL ----
st = sh("kubectl", "-n", NS_K8S, "exec", "deploy/mysql", "-c", "mysql", "--", "sh", "-c",
        'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysqladmin -uroot -h127.0.0.1 extended-status')
valores = dict(re.findall(r"\|\s*(Threads_connected|Connections)\s*\|\s*(\d+)", st))
if valores:
    activas, acumuladas = int(valores["Threads_connected"]), int(valores["Connections"])
    try:
        anterior = int(open(ESTADO).read())
    except Exception:
        anterior = acumuladas
    nuevas = acumuladas - anterior if acumuladas >= anterior else acumuladas
    open(ESTADO, "w").write(str(acumuladas))
    datos.append(dato("ConexionesActivas", activas))
    datos.append(dato("ConexionesNuevas", nuevas))

# ---- W9: malla de servicios (Istio) ----
# Cada sidecar Envoy expone contadores Prometheus. Se envia la diferencia
# con el minuto anterior: peticiones que entraron a la app por la malla y
# conexiones de la app a MySQL cifradas con mTLS.
ESTADO_ISTIO = "/var/tmp/ms-vehiculos-istio.json"


def stats(pod):
    return sh("kubectl", "-n", NS_K8S, "exec", pod, "-c", "istio-proxy", "--",
              "pilot-agent", "request", "GET", "stats/prometheus")


def sumar(texto, metrica, *filtros):
    total = 0.0
    for linea in texto.splitlines():
        if linea.startswith(metrica + "{") and all(f in linea for f in filtros):
            total += float(linea.rsplit(" ", 1)[1])
    return total


todos = json.loads(sh("kubectl", "-n", NS_K8S, "get", "pods", "-o", "json") or "{}").get("items", [])
# Istio reciente usa "sidecars nativos": el proxy va en initContainers
en_malla = [p["metadata"] for p in todos
            if any(c["name"] == "istio-proxy"
                   for c in p["spec"].get("containers", []) + p["spec"].get("initContainers", []))]
istio = {}
if en_malla:
    datos.append(dato("PodsEnMalla", len(en_malla)))
    actual = {"peticiones": 0.0, "mtls": 0.0, "bytes": 0.0}
    for meta in en_malla:
        app_label = meta.get("labels", {}).get("app")
        txt = stats(meta["name"])
        if app_label == "ms-vehiculos":
            actual["peticiones"] += sumar(txt, "istio_requests_total", 'reporter="destination"')
        elif app_label == "mysql":
            actual["mtls"] += sumar(txt, "istio_tcp_connections_opened_total",
                                    'reporter="destination"', 'connection_security_policy="mutual_tls"')
            actual["bytes"] += sumar(txt, "istio_tcp_received_bytes_total", 'reporter="destination"')
    try:
        anterior = json.load(open(ESTADO_ISTIO))
    except Exception:
        anterior = actual
    json.dump(actual, open(ESTADO_ISTIO, "w"))
    for clave, nombre, unidad in (("peticiones", "MallaPeticiones", "Count"),
                                  ("mtls", "MallaConexionesMTLS", "Count"),
                                  ("bytes", "MallaBytesMySQL", "Bytes")):
        delta = actual[clave] - anterior.get(clave, 0)
        istio[nombre] = delta if delta >= 0 else actual[clave]
        datos.append(dato(nombre, istio[nombre], unidad))

# ---- Enviar (de a 20 por llamada) ----
for i in range(0, len(datos), 20):
    subprocess.run(["aws", "cloudwatch", "put-metric-data", "--region", REGION,
                    "--namespace", NS_CW, "--metric-data", json.dumps(datos[i:i + 20])],
                   check=True, env=ENV)
print(f"pods={len(pods)} peticiones={total} codigos={dict(codigos)} "
      f"latencias={sum(latencias.values())} mysql={valores or 'n/a'} istio={istio or 'sin malla'}")
