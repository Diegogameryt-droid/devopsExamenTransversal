#!/usr/bin/env bash
# =====================================================================
#  Despliegue de ms-vehiculos en Kubernetes (k3s) dentro de la EC2 (EV3)
#  Lo ejecuta el pipeline por SSH. Recibe: IMAGE y DB_PASSWORD
#  Si el nuevo despliegue no queda sano, vuelve a la version anterior.
# =====================================================================
set -euo pipefail
cd ~/ms-vehiculos
NS=ms-vehiculos
INICIO=$(date +%s)
echo "==> Desplegando ${IMAGE} en Kubernetes"

# 1. Namespace y Secret (la clave nunca queda escrita en un archivo del repo)
kubectl apply -f k8s/namespace.yaml
kubectl -n "$NS" create secret generic mysql-secret \
  --from-literal=DB_PASSWORD="${DB_PASSWORD}" \
  --dry-run=client -o yaml | kubectl apply -f -

# 2. Base de datos primero, y esperar a que este lista
kubectl apply -f k8s/mysql.yaml
kubectl -n "$NS" rollout status deploy/mysql --timeout=240s

# 3. Microservicio con la imagen exacta de este commit
sed "s|IMAGE_PLACEHOLDER|${IMAGE}|" k8s/ms-vehiculos.yaml | kubectl apply -f -
kubectl apply -f k8s/ingress.yaml -f k8s/hpa.yaml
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

# 5. Verificacion final por el Ingress (puerto 80 de la EC2)
for i in $(seq 1 12); do
  if curl -fs http://localhost/actuator/health; then echo ""; break; fi
  echo "    esperando el Ingress... (${i}/12)"; sleep 5
  if [ "$i" = 12 ]; then echo "ERROR: /actuator/health no responde"; exit 1; fi
done

FIN=$(date +%s)
echo "==> Despliegue completado en $((FIN - INICIO)) segundos"
kubectl -n "$NS" get pods,svc,ingress,hpa -o wide
