#!/usr/bin/env bash
# =====================================================================
#  Pruebas de aceptacion de ms-vehiculos (se ejecutan sobre STAGING)
#  Prueban la API real, con su base de datos, como la usaria un cliente.
#  Si una sola falla, el pipeline se DETIENE y no se despliega en produccion.
#  Uso:  bash pruebas-aceptacion.sh [URL]   (por defecto, el Service de staging)
# =====================================================================
set -uo pipefail
NS=ms-vehiculos-staging
URL="${1:-http://$(kubectl -n "$NS" get svc ms-vehiculos -o jsonpath='{.spec.clusterIP}')}"
API="$URL/api/v1/vehiculos"
PATENTE="TEST$(date +%s | tail -c 5)"
OK=0; FALLAS=0

prueba() {  # prueba "<nombre>" <codigo esperado> <codigo obtenido>
  if [ "$3" = "$2" ]; then
    echo "  OK     $1  (HTTP $3)"; OK=$((OK + 1))
  else
    echo "  FALLA  $1  (esperado HTTP $2, obtenido HTTP $3)"; FALLAS=$((FALLAS + 1))
  fi
}
llamar() {  # llamar <metodo> <url> [json] -> deja el cuerpo en /tmp/resp.json y devuelve el codigo
  if [ -n "${3:-}" ]; then
    curl -s -o /tmp/resp.json -w '%{http_code}' -X "$1" -H 'Content-Type: application/json' -d "$3" "$2"
  else
    curl -s -o /tmp/resp.json -w '%{http_code}' -X "$1" "$2"
  fi
}

echo ""
echo "  PRUEBAS DE ACEPTACION - ms-vehiculos (staging: $URL)"
echo "  ======================================================"

VEHICULO='{"patente":"'$PATENTE'","marca":"Toyota","modelo":"Yaris","anio":2022,"color":"Rojo","tipo":"Auto","disponible":true}'

prueba "A1 El servicio esta sano (/actuator/health)"      200 "$(llamar GET "$URL/actuator/health")"
prueba "A2 Listar vehiculos"                              200 "$(llamar GET "$API")"
prueba "A3 Crear un vehiculo"                             201 "$(llamar POST "$API" "$VEHICULO")"
ID=$(python3 -c "import json;print(json.load(open('/tmp/resp.json')).get('id',''))" 2>/dev/null)
prueba "A4 Buscar el vehiculo creado por id"              200 "$(llamar GET "$API/$ID")"
if python3 -c "import json,sys;d=json.load(open('/tmp/resp.json'));sys.exit(0 if d.get('patente')=='$PATENTE' else 1)" 2>/dev/null; then
  echo "  OK     A5 Los datos guardados son los enviados"; OK=$((OK + 1))
else
  echo "  FALLA  A5 Los datos guardados no coinciden"; FALLAS=$((FALLAS + 1))
fi
prueba "A6 Rechazar patente duplicada"                    409 "$(llamar POST "$API" "$VEHICULO")"
prueba "A7 Rechazar datos invalidos"                      400 "$(llamar POST "$API" '{}')"
prueba "A8 Actualizar el vehiculo"                        200 "$(llamar PUT "$API/$ID" "${VEHICULO/Rojo/Azul}")"
prueba "A9 Eliminar el vehiculo"                          204 "$(llamar DELETE "$API/$ID")"
prueba "A10 El vehiculo eliminado ya no existe"           404 "$(llamar GET "$API/$ID")"

echo ""
echo "  Resultado: $OK pruebas OK, $FALLAS fallidas"
if [ "$FALLAS" -gt 0 ]; then
  echo "  ❌ Las pruebas de aceptacion fallaron: NO se despliega en produccion."
  exit 1
fi
echo "  ✅ Pruebas de aceptacion aprobadas: se puede pasar a produccion."
