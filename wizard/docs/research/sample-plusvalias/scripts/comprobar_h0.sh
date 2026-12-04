#!/usr/bin/env bash
# make check: seguridad y salud de la plataforma en marcha (make up). Una línea OK/FALLO por punto, con el control
# del estándar que comprueba entre corchetes; termina con código 1 si algo falla. Pega la salida completa.
# Estándares (identificadores contrastados con su texto, 24/11/2026):
#   CIS n.n   CIS Docker Benchmark v1.6.0 (los de docker-bench-security, su implementación de referencia)
#   OWASP-Dn  OWASP Docker Security Cheat Sheet, regla n
#   API8      OWASP API Security Top 10 2023, API8:2023 Security Misconfiguration
# Ejecución local: solo «proxy» expuesto a la red del anfitrión (HTTPS del dominio, HTTP que
# redirige a HTTPS y, solo en 127.0.0.1, el de las herramientas); el resto sin ningún acceso a la red del anfitrión. Con el modelo en Google Cloud Run no hay «ollama» y extraccion-worker sale, solo
# por la red «nube»: lo comprueba a fondo «make check-llm».
set -uo pipefail
cd "$(dirname "$0")/.."
C="docker compose"
P=plusvalia-plataforma
INTERNOS="postgres api conversion-worker extraccion-worker ollama"
# Con Cloud Run (COMPOSE_FILE con backend-llm/cloud-run.yml): sin ollama, y extraccion-worker con salida
NUBE=0
$C config --services 2>/dev/null | grep -qx ollama || NUBE=1
if [ "$NUBE" = 1 ]; then INTERNOS="postgres api conversion-worker"; AISLADOS="api conversion-worker"
else AISLADOS="api conversion-worker extraccion-worker"; fi
TODOS="$INTERNOS proxy"
[ "$NUBE" = 1 ] && TODOS="$TODOS extraccion-worker"
fallos=0
ok()    { printf 'OK     %s\n' "$1"; }
fallo() { printf 'FALLO  %s\n' "$1"; fallos=$((fallos + 1)); }
# Comprobación con su control: si [CIS 5.4] "api: sin capacidades" <condición…>
si() { local id=$1 texto=$2; shift 2; if "$@"; then ok "[$id] $texto"; else fallo "[$id] $texto"; fi; }
info()  { printf 'INFO   %s\n' "$1"; }

salud() { $C ps --format '{{.Health}}' "$1" 2>/dev/null; }
api()   { backend-app/scripts/api.sh "$1" prueba-h0 2>/dev/null; }
# ¿Llega el contenedor a IP:PUERTO? Conectar o que lo rechacen significa que llega (sale 0).
llega() {
  $C exec -T "$1" python - "$2" "$3" <<'PY' >/dev/null 2>&1
import socket, sys
try:
    socket.create_connection((sys.argv[1], int(sys.argv[2])), timeout=3)
except ConnectionRefusedError:
    sys.exit(0)
except OSError:
    sys.exit(1)
PY
}

echo "== Esperando a que todo esté sano (máx. 180 s)"
for _ in $(seq 1 90); do
  [ "$(salud api)" = healthy ] && [ "$(salud conversion-worker)" = healthy ] && [ "$(salud proxy)" = healthy ] \
    && [ "$(salud extraccion-worker)" = healthy ] && { [ "$NUBE" = 1 ] || [ "$(salud ollama)" = healthy ]; } && break
  sleep 2
done

echo "== Salud de los contenedores en ejecución (CIS 5.27)"
for s in $TODOS; do
  h=$(salud "$s"); [ "$h" = healthy ] && ok "[CIS 5.27] $s sano" || fallo "[CIS 5.27] $s: salud «$h»"
done
m=$($C ps -a --format '{{.Status}}' migraciones 2>/dev/null)
case "$m" in Exited\ \(0\)*) ok "migraciones terminadas sin error";; *) fallo "migraciones: «$m»";; esac

echo "== La API a través del proxy, desde el equipo (OWASP API8:2023, configuración de seguridad)"
r=$(api /readyz)
case "$r" in "200 prueba-h0 "*'"lista"'*) ok "readyz: ${r#200 prueba-h0 }";; *) fallo "readyz: «$r»";; esac
case "$(api /healthz)" in "200 prueba-h0 "*) ok "X-Request-ID llega a la api y vuelve";; *) fallo "X-Request-ID no vuelve";; esac
case "$(api /openapi.json)" in "200 "*) ok "/openapi.json expuesto";; *) fallo "/openapi.json no responde";; esac
for ruta in /docs /redoc /no-existe; do
  case "$(api "$ruta")" in "404 prueba-h0 "*) ok "[API8] $ruta no expuesto (404)";; *) fallo "[API8] $ruta expuesto";; esac
done

echo "== Configuración de los contenedores (CIS 4 y 5; OWASP Docker reglas 1 a 4 y 8)"
for s in $TODOS; do
  u=$($C exec -T "$s" id -u 2>/dev/null | tr -d '\r')
  [ -n "$u" ] && [ "$u" != 0 ] && ok "[CIS 4.1, OWASP-D2] $s: usuario sin privilegios (uid $u)" || fallo "[CIS 4.1, OWASP-D2] $s: uid «$u»"
  # Tal como los aplica Docker al contenedor en marcha
  IFS='|' read -r capdrop secopt ro priv red montajes <<< "$(docker inspect -f \
    '{{json .HostConfig.CapDrop}}|{{json .HostConfig.SecurityOpt}}|{{.HostConfig.ReadonlyRootfs}}|{{.HostConfig.Privileged}}|{{.HostConfig.NetworkMode}}|{{range .Mounts}}{{.Source}} {{end}}' \
    "$($C ps -q "$s")")"
  si "CIS 5.4, OWASP-D3" "$s: capacidades del núcleo quitadas (CapDrop $capdrop)" grep -q '"ALL"' <<< "$capdrop"
  si "CIS 5.5" "$s: no es privilegiado" test "$priv" = false
  si "CIS 5.13, OWASP-D8" "$s: sistema de ficheros raíz de solo lectura" test "$ro" = true
  si "CIS 5.26, OWASP-D4" "$s: sin escalada de privilegios (no-new-privileges)" grep -q no-new-privileges <<< "$secopt"
  si "CIS 5.10" "$s: no comparte la red del anfitrión (red $red)" test "$red" != host
  IFS='|' read -r memoria pids <<< "$(docker inspect -f '{{.HostConfig.Memory}}|{{.HostConfig.PidsLimit}}' "$($C ps -q "$s")")"
  si "CIS 5.11" "$s: memoria limitada ($((memoria / 1048576)) MiB)" test "${memoria:-0}" -gt 0
  si "CIS 5.29" "$s: procesos limitados ($pids)" test "${pids:-0}" -gt 0
  case "$montajes" in *docker.sock*) fallo "[CIS 5.32, OWASP-D1] $s: con el socket de Docker montado";;
    *) ok "[CIS 5.32, OWASP-D1] $s: sin el socket de Docker montado";; esac
done
roles=$($C exec -T postgres psql -U postgres -d plusvalia -tAc \
  "select string_agg(rolname || ':' || rolsuper, ' ' order by rolname) from pg_roles where rolname like 'plusvalia_%'" | tr -d '\r')
[ "$roles" = "plusvalia_admin:false plusvalia_api:false plusvalia_correo:false plusvalia_extraccion:false plusvalia_worker:false" ] && ok "[mínimo privilegio] roles de PostgreSQL sin superusuario: $roles" || fallo "[mínimo privilegio] roles: «$roles»"
# El superusuario, solo por el socket (M-16, backend-db/pg_hba.conf): por TCP, ni con su clave
r=$($C exec -T postgres sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h 127.0.0.1 -U postgres -d plusvalia -tAc "select 1"' 2>&1 | tr -d '\r')
case "$r" in *"pg_hba.conf rejects"*) ok "[mínimo privilegio] el superusuario no entra por TCP (pg_hba.conf), solo por el socket";;
  *) fallo "[mínimo privilegio] el superusuario por TCP: «$r» (¿postgres sin recrear? make up)";; esac
# Tiempos de cada rol (M-17, 10-roles.sh): «rol:consulta:transacción parada»
esperados=""
for t in admin:15min:15min api:30s:60s correo:5min:5min extraccion:5min:5min worker:5min:5min; do
  IFS=: read -r rol consulta parada <<< "$t"
  esperados+="plusvalia_$rol:idle_in_transaction_session_timeout=$parada plusvalia_$rol:statement_timeout=$consulta "
done
tiempos=$($C exec -T postgres psql -U postgres -d plusvalia -tAc \
  "select string_agg(r.rolname || ':' || c, ' ' order by r.rolname, c) from pg_roles r, unnest(r.rolconfig) c where r.rolname like 'plusvalia_%'" | tr -d '\r')
[ "$tiempos" = "${esperados% }" ] && ok "[disponibilidad] tiempos de cada rol de PostgreSQL (statement_timeout, idle_in_transaction_session_timeout)" \
  || fallo "[disponibilidad] tiempos de los roles: «$tiempos» (esperados: «${esperados% }»; make up los pone)"

echo "== Puertos publicados en el anfitrión (CIS 5.9 y 5.14; OWASP Docker regla 5a)"
v=$(docker version --format '{{.Server.Version}}' 2>/dev/null)
[ "${v%%.*}" -ge 28 ] 2>/dev/null && ok "[CIS 1.2.2, OWASP-D0] Docker $v (≥ 28: modo «isolated»)" || fallo "[CIS 1.2.2, OWASP-D0] Docker «$v»: hace falta 28 o posterior"
# Publicaciones reales («docker compose port» da «:0» con éxito si la imagen solo hace EXPOSE)
for s in $TODOS; do
  pb=$(docker inspect -f '{{json .HostConfig.PortBindings}}' "$($C ps -q "$s")" 2>/dev/null)
  if [ "$s" = proxy ]; then
    # Solo sus tres puertos: las herramientas (8080) en 127.0.0.1; HTTP (8081) y HTTPS (8443) donde diga el .env
    id=$($C ps -q proxy)
    puertos=$(docker inspect -f '{{range $k, $v := .HostConfig.PortBindings}}{{$k}} {{end}}' "$id" | xargs)
    si "CIS 5.9" "proxy publica solo 8080, 8081 y 8443 ($puertos)" test "$puertos" = "8080/tcp 8081/tcp 8443/tcp"
    local8080=$(docker inspect -f '{{json (index .HostConfig.PortBindings "8080/tcp")}}' "$id")
    case "$local8080" in
      *'"HostIp":""'*|*'0.0.0.0'*|*'"::"'*|null) fallo "[CIS 5.14] proxy: las herramientas (8080) fuera de 127.0.0.1: $local8080";;
      *'"HostIp":"127.0.0.1"'*) ok "[CIS 5.14] proxy: las herramientas (8080, HTTP) solo en 127.0.0.1";;
      *) fallo "[CIS 5.14] proxy: las herramientas (8080) en $local8080";;
    esac
    for p in 8081 8443; do
      info "proxy: $p publicado en $(docker port "$id" "$p/tcp" 2>/dev/null | xargs) (el dominio, como en SensIA)"
    done
  else
    case "$pb" in "{}"|null) ok "[CIS 5.9] $s sin puertos publicados";; *) fallo "[CIS 5.9] $s publicado: $pb";; esac
  fi
done

echo "== HTTPS del dominio (OWASP TLS Cheat Sheet; HSTS, OWASP HTTP Headers Cheat Sheet)"
# Por 127.0.0.1 con el nombre del dominio (--resolve): no depende del DNS
id=$($C ps -q proxy)
D=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$id" 2>/dev/null | sed -n 's/^PLUSVALIA_DOMINIO=//p')
PS=$(docker port "$id" 8443/tcp 2>/dev/null | head -n 1); PS=${PS##*:}
PH=$(docker port "$id" 8081/tcp 2>/dev/null | head -n 1); PH=${PH##*:}
if [ -z "$D" ] || [ -z "$PS" ] || [ -z "$PH" ]; then
  fallo "proxy sin dominio o sin HTTP/HTTPS publicados (dominio «$D», HTTPS «$PS», HTTP «$PH»): ./env.sh y make up"
else
  https() { curl -sk --max-time 5 --resolve "$D:$PS:127.0.0.1" "$@"; }
  r=$(https -o /dev/null -w '%{http_code}' "https://$D:$PS/revision/")
  [ "$r" = 200 ] && ok "https://$D:$PS/revision/ responde (200)" || fallo "https://$D:$PS/revision/: «$r»"
  r=$(https -o /dev/null -w '%{http_code}' "https://$D:$PS/readyz")
  [ "$r" = 200 ] && ok "la API por HTTPS (/readyz, 200)" || fallo "la API por HTTPS (/readyz): «$r»"
  https -D - -o /dev/null "https://$D:$PS/revision/" | grep -qi '^strict-transport-security: max-age=' \
    && ok "[OWASP] HSTS por HTTPS" || fallo "[OWASP] sin HSTS por HTTPS"
  if curl -sk --max-time 5 --resolve "otro.invalid:$PS:127.0.0.1" -o /dev/null "https://otro.invalid:$PS/"; then
    fallo "[OWASP TLS] responde por HTTPS a cualquier nombre"
  else ok "[OWASP TLS] HTTPS solo para $D (otro nombre: conexión rechazada)"; fi
  if curl -sk --max-time 5 --resolve "$D:$PS:127.0.0.1" --tlsv1.1 --tls-max 1.1 -o /dev/null "https://$D:$PS/" 2>/dev/null; then
    fallo "[OWASP TLS] admite TLS 1.1 o anterior"; else ok "[OWASP TLS] sin TLS 1.1 ni anteriores"; fi
  cert=$(openssl s_client -connect "127.0.0.1:$PS" -servername "$D" </dev/null 2>/dev/null | openssl x509 2>/dev/null)
  case "$(openssl x509 -noout -checkhost "$D" 2>/dev/null <<< "$cert")" in
    *"does match"*) ok "certificado para $D ($(openssl x509 -noout -enddate <<< "$cert" | cut -d= -f2))";;
    *) fallo "el certificado no es para $D";;
  esac
  openssl x509 -noout -checkend 2592000 >/dev/null 2>&1 <<< "$cert" || fallo "el certificado caduca en menos de 30 días"
  r=$(curl -s --max-time 5 -o /dev/null -w '%{http_code} %{redirect_url}' -H "Host: $D" "http://127.0.0.1:$PH/revision/")
  case "$r" in "301 https://"*"/revision/") ok "HTTP redirige a HTTPS: $r";; *) fallo "HTTP no redirige a HTTPS: «$r»";; esac
  r=$(curl -s --max-time 5 -o /dev/null -w '%{http_code}' -H "Host: $D" "http://127.0.0.1:$PH/v1/expedientes")
  [ "$r" = 403 ] && ok "[API8] la API nunca por HTTP (403, sin redirección)" || fallo "[API8] la API por HTTP: «$r»"
fi

echo "== Segmentación de red: acceso a la red del anfitrión (OWASP Docker regla 5)"
# Las de la plataforma; las de la observabilidad (perfil «obs»), con make check-obs
redes=$(for r in anfitrion datos frontal modelo; do docker network inspect \
  -f '{{.Name}} internal={{.Internal}} modo={{with index .Options "com.docker.network.bridge.gateway_mode_ipv4"}}{{.}}{{end}} nat={{with index .Options "com.docker.network.bridge.enable_ip_masquerade"}}{{.}}{{end}}' \
  "${P}_$r" 2>/dev/null; done | tr '\n' ';')
esperadas="${P}_anfitrion internal=false modo= nat=false;"
for r in datos frontal modelo; do esperadas+="${P}_$r internal=true modo=isolated nat=;"; done
[ "$redes" = "$esperadas" ] && ok "[OWASP-D5] redes: $redes" || fallo "[OWASP-D5] redes: «$redes» (esperadas: «$esperadas»; si cambió la configuración: make stop && make up)"
for s in $INTERNOS; do
  if $C exec -T "$s" cat /proc/net/route 2>/dev/null | awk 'NR > 1 && $2 == "00000000" {f = 1} END {exit !f}'; then
    fallo "[OWASP-D5] $s tiene ruta por defecto"; else ok "[OWASP-D5] $s sin ruta fuera de sus redes internas"; fi
done
GW=$(docker network inspect -f '{{range .IPAM.Config}}{{.Gateway}}{{end}}' ${P}_anfitrion 2>/dev/null)
for s in $AISLADOS; do
  if llega "$s" "$GW" 9; then fallo "[OWASP-D5] $s llega al anfitrión ($GW)"; else ok "[OWASP-D5] $s no llega al anfitrión ($GW)"; fi
  if llega "$s" 1.1.1.1 443; then fallo "[OWASP-D5] $s llega fuera del anfitrión"; else ok "[OWASP-D5] $s no llega fuera del anfitrión"; fi
  if $C exec -T "$s" python -c "import socket; socket.getaddrinfo('example.org', 443)" 2>/dev/null; then
    fallo "[OWASP-D5] $s resuelve nombres externos"; else ok "[OWASP-D5] $s no resuelve nombres externos"; fi
done
if $C exec -T postgres sh -c 'wget -q -T 3 -O /dev/null http://1.1.1.1' 2>/dev/null; then
  fallo "[OWASP-D5] postgres llega fuera del anfitrión"; else ok "[OWASP-D5] postgres no llega fuera del anfitrión"; fi
if $C exec -T proxy sh -c 'wget -q -T 3 -O /dev/null http://1.1.1.1' 2>/dev/null; then
  fallo "[OWASP-D5] proxy llega fuera del anfitrión"; else ok "[OWASP-D5] proxy no llega fuera del anfitrión (red sin NAT)"; fi
if $C exec -T proxy nslookup example.org >/dev/null 2>&1; then
  fallo "[OWASP-D5] proxy resuelve nombres externos"; else ok "[OWASP-D5] proxy no resuelve nombres externos"; fi
info "proxy sí llega al propio anfitrión: Docker lo necesita para publicar el puerto"
# Cada servicio, solo con los de sus redes (M-16): el nombre de los demás ni se resuelve. El proxy no tiene Python.
ve() {
  if [ "$1" = proxy ]; then $C exec -T proxy nslookup "$2" >/dev/null 2>&1
  else $C exec -T "$1" python -c "import socket, sys; socket.getaddrinfo(sys.argv[1], None)" "$2" >/dev/null 2>&1; fi
}
for par in proxy:postgres proxy:conversion-worker proxy:extraccion-worker api:ollama conversion-worker:ollama; do
  s=${par%%:*} otro=${par#*:}
  if ve "$s" "$otro"; then fallo "[OWASP-D5] $s ve a $otro (redes: docker-compose.yml)"; else ok "[OWASP-D5] $s no ve a $otro"; fi
done
if [ "$NUBE" = 1 ]; then
  redes=$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$($C ps -q extraccion-worker)" | xargs)
  [ "$redes" = "${P}_datos ${P}_modelo ${P}_nube" ] && ok "[OWASP-D5] extraccion-worker: modelo en Cloud Run, sale solo por la red «nube» ($redes)" \
    || fallo "[OWASP-D5] extraccion-worker en las redes «$redes»"
  if $C ps -q ollama 2>/dev/null | grep -q .; then fallo "[OWASP-D5] ollama en marcha con el modelo en Cloud Run"; else ok "[OWASP-D5] sin Ollama local (Cloud Run)"; fi
  info "el modelo en Cloud Run: lo comprueba a fondo «make check-llm»"
else
  info "ollama: lo comprueba a fondo «make check-llm»"
fi

echo "== Registros estructurados en JSON (OWASP Logging Cheat Sheet)"
# api y trabajador: todo JSON. proxy: el acceso en JSON; el registro de errores de nginx no admite formato
# («AAAA/MM/DD hh:mm:ss [nivel] …») y se cuenta aparte.
for s in api conversion-worker extraccion-worker proxy; do
  r=$($C logs --no-log-prefix --tail 50 "$s" 2>/dev/null | python3 -c '
import json, re, sys
malas = errores = 0
for l in sys.stdin:
    if not l.strip():
        continue
    if sys.argv[1] == "proxy" and re.match(r"\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2} \[\w+\]", l):
        errores += 1
        continue
    try:
        json.loads(l)
    except ValueError:
        malas += 1
print(malas, errores)' "$s")
  read -r malas errores <<< "$r"
  if [ "${malas:-1}" -eq 0 ]; then ok "registros de $s en JSON"; else fallo "$s: $malas líneas que no son JSON"; fi
  [ "${errores:-0}" -gt 0 ] && echo "INFO   proxy: $errores líneas del registro de errores de nginx en las últimas 50 (docker compose logs proxy)"
done

echo
if [ "$fallos" -eq 0 ]; then echo "Plataforma comprobada (CIS Docker 1.6.0, OWASP): todo OK"; else echo "Plataforma: $fallos fallo(s)"; fi
exit $((fallos > 0))
