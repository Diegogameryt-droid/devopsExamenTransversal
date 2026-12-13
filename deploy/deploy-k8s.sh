#!/usr/bin/env bash
# =====================================================================
#  Despliegue de ms-vehiculos en Kubernetes (k3s) dentro de la EC2
#  Lo ejecuta el pipeline por SSH. Recibe: IMAGE, DB_PASSWORD y ENTORNO
#    ENTORNO=staging     -> namespace ms-vehiculos-staging, 1 replica,
#                           sin Ingress ni HPA (solo para probar)
#    ENTORNO=produccion  -> namespace ms-vehiculos, 2 replicas, Ingress y HPA
#  Si el nuevo despliegue no queda sano, vuelve a la version anterior.
# =====================================================================
set -euo pipefail
cd ~/ms-vehiculos
ENTORNO="${ENTORNO:-produccion}"
INICIO=$(date +%s)

if [ "$ENTORNO" = "staging" ]; then
  NS=ms-vehiculos-staging
  # Mismos manifiestos de produccion, cambiando namespace y replicas
  ajustar() { sed -E -e 's/(namespace: )ms-vehiculos\b/\1ms-vehiculos-staging/' -e 's/replicas: 2/replicas: 1/' "$1"; }
else
  NS=ms-vehiculos
  ajustar() { cat "$1"; }
fi
echo "==> [$ENTORNO] Desplegando ${IMAGE} en el namespace $NS"

# 1. Namespace y Secret (la clave nunca queda escrita en un archivo del repo)
kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -
# Istio (si esta instalado): produccion entra a la malla de servicios.
# Cada pod recibe un proxy Envoy (sidecar) con mTLS y metricas.
ISTIO=no
if [ "$ENTORNO" = "produccion" ] && kubectl get crd peerauthentications.security.istio.io >/dev/null 2>&1; then
  ISTIO=si
  kubectl label namespace "$NS" istio-injection=enabled --overwrite
  kubectl apply -f k8s/istio.yaml
  echo "==> Istio: namespace $NS dentro de la malla (sidecar + mTLS)"
fi
kubectl -n "$NS" create secret generic mysql-secret \
  --from-literal=DB_PASSWORD="${DB_PASSWORD}" \
  --dry-run=client -o yaml | kubectl apply -f -

# 2. Base de datos primero, y esperar a que este lista
ajustar k8s/mysql.yaml | kubectl apply -f -
# Primera vez con Istio: reiniciar MySQL para que reciba su sidecar
if [ "$ISTIO" = "si" ] && ! kubectl -n "$NS" get pods -l app=mysql \
     -o jsonpath='{.items[*].spec.containers[*].name} {.items[*].spec.initContainers[*].name}' | grep -q istio-proxy; then
  kubectl -n "$NS" rollout restart deploy/mysql
fi
kubectl -n "$NS" rollout status deploy/mysql --timeout=300s

# 3. Microservicio con la imagen exacta de este commit
ajustar k8s/ms-vehiculos.yaml | sed "s|IMAGE_PLACEHOLDER|${IMAGE}|" | kubectl apply -f -
if [ "$ENTORNO" = "produccion" ]; then
  kubectl apply -f k8s/ingress.yaml -f k8s/hpa.yaml
fi
kubectl -n "$NS" annotate deploy/ms-vehiculos \
  kubernetes.io/change-cause="pipeline ${IMAGE##*:}" --overwrite

# 4. Esperar el RollingUpdate. Si falla -> rollback automatico
if ! kubectl -n "$NS" rollout status deploy/ms-vehiculos --timeout=300s; then
  echo "ERROR: el despliegue no quedo sano. Volviendo a la version anterior..."
  kubectl -n "$NS" get pods
  kubectl -n "$NS" logs deploy/ms-vehiculos --tail=40 || true
  kubectl -n "$NS" rollout undo deploy/ms-vehiculos || true
  exit 1
fi

# 5. Verificacion final: produccion por el Ingress (puerto 80), staging por su Service
if [ "$ENTORNO" = "produccion" ]; then
  URL="http://localhost"
else
  URL="http://$(kubectl -n "$NS" get svc ms-vehiculos -o jsonpath='{.spec.clusterIP}')"
fi
for i in $(seq 1 12); do
  if curl -fs "$URL/actuator/health"; then echo ""; break; fi
  echo "    esperando que responda... (${i}/12)"; sleep 5
  if [ "$i" = 12 ]; then echo "ERROR: /actuator/health no responde"; exit 1; fi
done

# 6. Staging ya cumplio su funcion (las pruebas pasaron): se apaga para
#    liberar memoria en la EC2. El proximo pipeline lo vuelve a levantar.
if [ "$ENTORNO" = "produccion" ]; then
  kubectl -n ms-vehiculos-staging scale deploy --all --replicas=0 2>/dev/null || true
fi

FIN=$(date +%s)
echo "==> [$ENTORNO] Despliegue completado en $((FIN - INICIO)) segundos (Istio: $ISTIO)"
kubectl -n "$NS" get pods,svc -o wide
