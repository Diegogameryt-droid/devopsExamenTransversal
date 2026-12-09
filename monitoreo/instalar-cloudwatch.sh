#!/usr/bin/env bash
# =====================================================================
#  Instala el monitoreo de CloudWatch en la EC2 (EV3)
#  Uso:  sudo bash monitoreo/instalar-cloudwatch.sh
#  1) Agente de CloudWatch: logs de los pods + memoria y disco
#  2) AWS CLI (para enviar metricas propias)
#  3) Chequeo de disponibilidad cada 1 minuto (cron)
#  4) Metricas del microservicio para el dashboard W1-W8 (cron)
# =====================================================================
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"

echo "==> 1. Agente de CloudWatch"
cd /tmp
wget -q -O amazon-cloudwatch-agent.deb \
  https://amazoncloudwatch-agent.s3.amazonaws.com/ubuntu/amd64/latest/amazon-cloudwatch-agent.deb
dpkg -i -E ./amazon-cloudwatch-agent.deb >/dev/null
cp "$DIR/cloudwatch-agent.json" /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json

echo "==> 2. AWS CLI"
if ! command -v aws >/dev/null && [ ! -x /snap/bin/aws ]; then
  snap install aws-cli --classic
fi

echo "==> 3. Chequeo de disponibilidad cada 1 minuto"
install -m 755 "$DIR/disponibilidad.sh" /usr/local/bin/disponibilidad.sh
echo "* * * * * root /usr/local/bin/disponibilidad.sh >> /var/log/disponibilidad.log 2>&1" \
  > /etc/cron.d/ms-vehiculos-disponibilidad
/usr/local/bin/disponibilidad.sh

echo "==> 4. Metricas del microservicio cada 1 minuto (W2, W4-W8)"
install -m 755 "$DIR/metricas-app.py" /usr/local/bin/metricas-app.py
echo "* * * * * root /usr/bin/python3 /usr/local/bin/metricas-app.py >> /var/log/metricas-app.log 2>&1" \
  > /etc/cron.d/ms-vehiculos-metricas-app
/usr/bin/python3 /usr/local/bin/metricas-app.py

echo "==> Listo. Estado del agente:"
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a status
