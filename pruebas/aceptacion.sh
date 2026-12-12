#!/usr/bin/env bash
# =====================================================================
#  Pruebas de aceptacion de ms-vehiculos (EFT)
#  Prueban la API REAL desplegada en staging, de punta a punta, igual
#  que la usaria un cliente. Si UNA falla, NO se despliega a produccion.
#  Uso:  bash pruebas/aceptacion.sh http://<host>
# =====================================================================
set -uo pipefail
BASE="${1:?Falta la URL base, ej: http://10.43.0.10}"
API="$BASE/api/v1/vehiculos"
PATENTE="QA$(date +%s | tail -c 7)"      # patente unica en cada ejecucion
OK=0; FALLAS=0
CUERPO=/tmp/aceptacion-respuesta.json

prueba() {   # prueba "descripcion" codigo_esperado metodo url [json]
  local desc="$1" esperado="$2" metodo="$3" url="$4" datos="${5:-}"
  local codigo
  if [ -n "$datos" ]; then
    codigo=$(curl -s -o "$CUERPO" -w '%{http_code}' -m 10 -X "$metodo" \
             -H 'Content-Type: application/json' -d "$datos" "$url")
  else
    codigo=$(curl -s -o "$CUERPO" -w '%{http_code}' -m 10 -X "$metodo" "$url")
  fi
  if [ "$codigo" = "$esperado" ]; then
    echo "  OK     $desc  (HTTP $codigo)"; OK=$((OK + 1))
  else
    echo "  FALLA  $desc  (esperado $esperado, recibido $codigo)"; FALLAS=$((FALLAS + 1))
  fi
}

VEHICULO='{"patente":"'"$PATENTE"'","marca":"Toyota","modelo":"Yaris","anio":2022,"color":"Rojo","tipo":"Auto","disponible":true}'
ACTUALIZADO='{"patente":"'"$PATENTE"'","marca":"Toyota","modelo":"Yaris","anio":2022,"color":"Azul","tipo":"Auto","disponible":false}'

echo ""
echo "  PRUEBAS DE ACEPTACION - $BASE"
echo "  ================================================="
prueba "A1 El servicio esta sano (/actuator/health)"        200 GET  "$BASE/actuator/health"
prueba "A2 Listar vehiculos"                                 200 GET  "$API"
prueba "A3 Crear vehiculo $PATENTE"                          201 POST "$API" "$VEHICULO"
ID=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$CUERPO" 2>/dev/null)
prueba "A4 Buscar el vehiculo creado (id $ID)"               200 GET  "$API/$ID"
prueba "A5 Rechazar patente duplicada"                       409 POST "$API" "$VEHICULO"
prueba "A6 Rechazar datos invalidos (sin campos)"            400 POST "$API" '{}'
prueba "A7 Actualizar el vehiculo"                           200 PUT  "$API/$ID" "$ACTUALIZADO"
prueba "A8 Buscar un vehiculo que no existe"                 404 GET  "$API/999999999"
prueba "A9 Eliminar el vehiculo"                             204 DELETE "$API/$ID"
prueba "A10 Confirmar que se elimino"                        404 GET  "$API/$ID"

echo ""
echo "  Resultado: $OK/$((OK + FALLAS)) pruebas aprobadas"
if [ "$FALLAS" -gt 0 ]; then
  echo "  ❌ Fallaron pruebas de aceptacion: NO se despliega a produccion."
  exit 1
fi
echo "  ✅ Pruebas de aceptacion aprobadas."
