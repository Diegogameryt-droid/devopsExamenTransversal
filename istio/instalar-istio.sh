#!/usr/bin/env bash
# =====================================================================
#  Instala Istio (service mesh) en k3s, dentro de la EC2 (EFT)
#  Uso:  bash istio/instalar-istio.sh
#  - Perfil "minimal": solo istiod (plano de control). El Ingress sigue
#    siendo Traefik, que ya trae k3s.
#  - Recursos reducidos para que quepa en una t3.medium junto a la app.
#  - Despues, el pipeline (etapa 6) mete el namespace ms-vehiculos en la
#    malla: cada pod recibe un sidecar Envoy con mTLS y metricas.
# =====================================================================
set -euo pipefail
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

echo "==> 1. Liberar memoria: apagar staging (el pipeline lo vuelve a levantar)"
kubectl -n ms-vehiculos-staging scale deploy --all --replicas=0 2>/dev/null || true

echo "==> 2. Descargar istioctl"
cd ~
if ! ls -d ~/istio-*/ >/dev/null 2>&1; then
  curl -sL https://istio.io/downloadIstio | sh -
fi
ISTIO_DIR=$(ls -d ~/istio-*/ | sort -V | tail -1)
sudo install -m 755 "${ISTIO_DIR}bin/istioctl" /usr/local/bin/istioctl
istioctl version --remote=false

echo "==> 3. Revisar que el cluster sea compatible"
istioctl x precheck

echo "==> 4. Instalar Istio (perfil minimal, recursos reducidos)"
istioctl install -y --set profile=minimal \
  --set values.pilot.resources.requests.cpu=100m \
  --set values.pilot.resources.requests.memory=256Mi \
  --set values.global.proxy.resources.requests.cpu=20m \
  --set values.global.proxy.resources.requests.memory=64Mi \
  --set values.global.proxy.resources.limits.cpu=500m \
  --set values.global.proxy.resources.limits.memory=256Mi

echo "==> 5. Estado"
kubectl -n istio-system get pods
free -m
echo "Listo. Ahora haz push (o Re-run del pipeline) para meter ms-vehiculos en la malla."
