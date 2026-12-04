#!/usr/bin/env bash
# make check-obs: la observabilidad con los servicios en marcha (perfil «obs», ./env.sh y make up).
# Una línea OK/FALLO por punto; termina con código 1 si algo falla.
set -uo pipefail
cd "$(dirname "$0")/.."
C="docker compose"
P=plusvalia-plataforma
OBS="grafana loki alloy docker-proxy"
fallos=0
ok()    { printf 'OK     %s\n' "$1"; }
fallo() { printf 'FALLO  %s\n' "$1"; fallos=$((fallos + 1)); }

valor_env() { grep -E "^$1=" .env 2>/dev/null | tail -n 1 | cut -d= -f2- | tr -d "'\""; }
PUERTO=$(valor_env PLUSVALIA_PUERTO_GRAFANA); PUERTO=${PUERTO:-9092}

if [ -z "$($C ps -q grafana 2>/dev/null)" ]; then
  echo "La observabilidad no está en marcha: ./env.sh obs (o make configure-obs) y make up."
  exit 1
fi

echo "== Esperando a que Grafana esté sano (máx. 90 s)"
for _ in $(seq 1 45); do
  [ "$($C ps --format '{{.Health}}' grafana 2>/dev/null)" = healthy ] && break
  sleep 2
done

echo "== Salud y configuración de los contenedores (CIS 4.1, 5.4, 5.13, 5.26, 5.27)"
for s in $OBS; do
  id=$($C ps -q "$s" 2>/dev/null)
  if [ -z "$id" ]; then fallo "$s no está en marcha"; continue; fi
  estado=$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "$id")
  case "$estado" in "running healthy"|"running ") ok "[CIS 5.27] $s: $estado";; *) fallo "[CIS 5.27] $s: «$estado»";; esac
  cfg=$(docker inspect -f '{{.Config.User}} {{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}} {{.HostConfig.ReadonlyRootfs}}' "$id")
  case "$cfg" in 0:*|root*|" "*) fallo "[CIS 4.1, OWASP-D2] $s corre como root: $cfg";;
    *ALL*no-new-privileges*true) ok "[CIS 4.1, 5.4, 5.13, 5.26] $s: $cfg";; *) fallo "[CIS 4.1, 5.4, 5.13, 5.26] $s: $cfg";; esac
done

echo "== Puertos publicados en el anfitrión (CIS 5.9 y 5.14)"
for s in $OBS; do
  pb=$(docker inspect -f '{{json .HostConfig.PortBindings}}' "$($C ps -q "$s")" 2>/dev/null)
  if [ "$s" = grafana ]; then
    case "$pb" in *'"HostIp":"127.0.0.1"'*) ok "[CIS 5.14] grafana publicado solo en 127.0.0.1: $pb";; *) fallo "[CIS 5.14] grafana: $pb";; esac
    case "$pb" in *'"HostIp":""'*|*'0.0.0.0'*|*'"::"'*) fallo "[CIS 5.14] grafana publicado en otras interfaces: $pb";; esac
  else
    case "$pb" in "{}"|null) ok "[CIS 5.9] $s sin puertos publicados";; *) fallo "[CIS 5.9] $s publicado: $pb";; esac
  fi
done

echo "== Segmentación de red: acceso a la red del anfitrión (OWASP Docker regla 5)"
redes=$(for r in obs socket obs-anfitrion; do docker network inspect -f \
  '{{.Name}} internal={{.Internal}} modo={{with index .Options "com.docker.network.bridge.gateway_mode_ipv4"}}{{.}}{{end}} nat={{with index .Options "com.docker.network.bridge.enable_ip_masquerade"}}{{.}}{{end}}' \
  "${P}_$r" 2>/dev/null; done | tr '\n' ';')
esperadas="${P}_obs internal=true modo=isolated nat=;${P}_socket internal=true modo=isolated nat=;${P}_obs-anfitrion internal=false modo= nat=false;"
[ "$redes" = "$esperadas" ] && ok "[OWASP-D5] redes: $redes" || fallo "[OWASP-D5] redes: «$redes» (esperadas: «$esperadas»)"
if $C exec -T grafana wget -q -T 3 -O /dev/null http://1.1.1.1 2>/dev/null; then
  fallo "[OWASP-D5] grafana llega fuera del anfitrión"; else ok "[OWASP-D5] grafana no llega fuera del anfitrión (red sin NAT)"; fi
if $C exec -T grafana nslookup example.org >/dev/null 2>&1; then
  fallo "[OWASP-D5] grafana resuelve nombres externos"; else ok "[OWASP-D5] grafana no resuelve nombres externos"; fi
if $C exec -T alloy awk 'NR > 1 && $2 == "00000000" {f = 1} END {exit !f}' /proc/net/route 2>/dev/null; then
  fallo "[OWASP-D5] alloy tiene ruta por defecto"; else ok "[OWASP-D5] alloy sin ruta fuera de sus redes internas"; fi
redes_loki=$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$($C ps -q loki)")
[ "$redes_loki" = "${P}_obs " ] && ok "[OWASP-D5] loki solo en la red interna obs" || fallo "[OWASP-D5] loki en «$redes_loki»"

echo "== El socket de Docker, solo a través de un proxy de lectura (CIS 5.32, OWASP Docker regla 1)"
http_alloy() {  # http_alloy MÉTODO RUTA: la línea de estado que da docker-proxy a Alloy
  $C exec -T alloy bash -c "exec 3<>/dev/tcp/docker-proxy/2375 && printf '$1 $2 HTTP/1.0\r\n\r\n' >&3 && head -n 1 <&3" 2>/dev/null | tr -d '\r'
}
case "$(http_alloy GET /containers/json)" in *" 200 "*) ok "[CIS 5.32, OWASP-D1] alloy lista los contenedores";; *) fallo "[CIS 5.32, OWASP-D1] alloy no lista los contenedores";; esac
for peticion in "POST /containers/plusvalia-plataforma-api-1/stop" "POST /containers/plusvalia-plataforma-api-1/exec" \
                "DELETE /containers/plusvalia-plataforma-api-1" "GET /images/json"; do
  r=$(http_alloy $peticion)
  case "$r" in *" 200 "*|*" 201 "*|*" 204 "*) fallo "[CIS 5.32, OWASP-D1] docker-proxy deja «$peticion»: $r";;
    *) ok "[CIS 5.32, OWASP-D1] docker-proxy rechaza «$peticion» (${r:-sin respuesta})";; esac
done

echo "== Registros centralizados en Loki (OWASP Logging Cheat Sheet)"
listo=""
for _ in $(seq 1 15); do  # al arrancar, Loki espera 15 s tras estar listo antes de decirlo
  listo=$($C exec -T grafana wget -q -T 3 -O - http://loki:3100/ready 2>/dev/null) && break
  sleep 2
done
case "$listo" in ready*) ok "loki listo";; *) fallo "loki no está listo";; esac
servicios=""
for _ in $(seq 1 15); do  # Alloy tarda unos segundos en enviar lo primero
  servicios=$($C exec -T grafana wget -q -T 3 -O - http://loki:3100/loki/api/v1/label/service/values 2>/dev/null)
  case "$servicios" in *'"api"'*'"proxy"'*|*'"proxy"'*'"api"'*) break;; esac
  sleep 2
done
for s in api proxy postgres; do
  case "$servicios" in *"\"$s\""*) ok "llegan registros de $s";; *) fallo "no llegan registros de $s";; esac
done
consulta='sum(count_over_time({service="postgres"} |~ "DETAIL:|STATEMENT:" [30d]))'
r=$($C exec -T grafana wget -q -T 5 -O - "http://loki:3100/loki/api/v1/query?query=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$consulta")" 2>/dev/null)
case "$r" in *'"result":[]'*) ok "sin DETAIL ni STATEMENT de PostgreSQL en Loki";; *) fallo "hay DETAIL o STATEMENT de PostgreSQL en Loki";; esac

echo "== Grafana"
case "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PUERTO/api/health")" in
  200) ok "Grafana responde en http://127.0.0.1:$PUERTO";; *) fallo "Grafana no responde en 127.0.0.1:$PUERTO";; esac
case "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PUERTO/api/search")" in
  401) ok "sin sesión, Grafana no enseña nada (401)";; *) fallo "Grafana responde sin sesión";; esac
# La contraseña del admin, la que tiene el contenedor (del .env): por la entrada de curl, nunca en pantalla
CLAVE=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$($C ps -q grafana)" |
  sed -n 's/^GF_SECURITY_ADMIN_PASSWORD=//p')
if [ -n "$CLAVE" ]; then
  r=$(curl -s -m 5 -K - "http://127.0.0.1:$PUERTO/api/search?query=Plusval%C3%ADa" <<< "user = \"admin:$CLAVE\"")
  case "$r" in *plusvalia-registros*) ok "panel «Plusvalía · registros» con el usuario admin";;
    *) fallo "sin el panel «Plusvalía · registros» (¿contraseña de admin cambiada en Grafana?)";; esac
else
  fallo "grafana sin GF_SECURITY_ADMIN_PASSWORD (PLUSVALIA_CLAVE_GRAFANA_ADMIN en el .env)"
fi
unset CLAVE

echo
if [ "$fallos" -eq 0 ]; then echo "Observabilidad comprobada: todo OK"; else echo "Observabilidad: $fallos fallo(s)"; fi
exit $((fallos > 0))
