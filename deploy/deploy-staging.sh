#!/usr/bin/env bash
# =====================================================================
#  Ambiente de STAGING en Kubernetes (k3s) + pruebas de aceptacion (EFT)
#  Lo ejecuta la etapa 5 del pipeline por SSH. Recibe: IMAGE y DB_PASSWORD
#  - Namespace propio (ms-vehiculos-staging) con su propia base de datos:
#    las pruebas nunca tocan los datos de produccion.
#  - Despliega la MISMA imagen que despues ira a produccion.
#  - Corre las pruebas de aceptacion contra la API real.
#  - Al terminar apaga staging (replicas=0) para liberar memoria en la EC2.
# =====================================================================
set -euo pipefail
cd ~/ms-vehiculos
NS=ms-vehiculos-staging
echo "==> STAGING: desplegando ${IMAGE}"

# Los mismos manifiestos de produccion, cambiando el namespace y con 1 replica
cambiar_ns() { sed "s/^\([[:space:]]*namespace:\) ms-vehiculos[[:space:]]*$/\1 $NS/"; }

kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "$NS" create secret generic mysql-secret \
  --from-literal=DB_PASSWORD="${DB_PASSWORD}" --dry-run=client -o yaml | kubectl apply -f -

cambiar_ns < k8s/mysql.yaml | kubectl apply -f -
kubectl -n "$NS" rollout status deploy/mysql --timeout=300s

cambiar_ns < k8s/ms-vehiculos.yaml \
  | sed -e "s|IMAGE_PLACEHOLDER|${IMAGE}|" -e "s/replicas: 2/replicas: 1/" \
  | kubectl apply -f -

RESULTADO=0
if ! kubectl -n "$NS" rollout status deploy/ms-vehiculos --timeout=300s; then
  echo "ERROR: la version nueva no arranco en staging"
  kubectl -n "$NS" logs deploy/ms-vehiculos --tail=40 || true
  RESULTADO=1
else
  IP=$(kubectl -n "$NS" get svc ms-vehiculos -o jsonpath='{.spec.clusterIP}')
  bash ~/ms-vehiculos/aceptacion.sh "http://$IP" || RESULTADO=1
fi

echo "==> Apagando staging para liberar recursos"
kubectl -n "$NS" scale deploy/ms-vehiculos deploy/mysql --replicas=0
exit $RESULTADO
