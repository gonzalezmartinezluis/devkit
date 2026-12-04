#!/usr/bin/env bash
# =============================================================================
# Certificado de Let's Encrypt (opcional), adaptado de certbot.sh de SensIA.
#
# Lo usa ./env.sh en la opción 3; deja certificado.pem (con la cadena) y clave.pem en SALIDA:
#   SALIDA=local/certificados/publico scripts/certbot.sh valia.tuorganismo.es admin@tuorganismo.es [--staging]
#
# Renovar (make cert-renew; la instalación no lo programa, lo deciden los técnicos del organismo). Solo actúa si
# certbot decide que toca, y entonces recarga nginx sin cortar el servicio:
#   scripts/certbot.sh renovar
#
# Si el proxy está en marcha se valida por webroot (el volumen «acme», que nginx sirve en el puerto 80 en
# /.well-known/acme-challenge/); si no (primera instalación), certbot atiende él mismo el puerto 80. Let's Encrypt
# valida siempre por el puerto 80 accesible desde Internet.
#
# Es la única salida a Internet de la instalación (además de las opcionales del modelo y del correo): un contenedor
# efímero de certbot, solo al pedir o renovar el certificado, que no lleva ningún dato de la aplicación.
# =============================================================================
set -Eeuo pipefail

cd "$(dirname "$0")/.."  # raíz del repositorio
ENV_FILE="${ENV_FILE:-.env}"

# Por resumen (sha256): el de la etiqueta v5.8.0 el 30/11/2026
IMAGEN_CERTBOT="certbot/certbot:v5.8.0@sha256:f70ad0adbb7e117f0fe42a63c553f28ea451edabc0148757b6efcd9735acaa20"
VOLUMEN_DATOS="plusvalia-certbot"   # cuenta y certificados de Let's Encrypt
WEBROOT="/var/www/certbot"          # el volumen «acme» del proxy
PROYECTO="${PROYECTO:-plusvalia-plataforma}"
CERTIFICADOS_DIR="${CERTIFICADOS_DIR:-local/certificados}"  # el candado, para no pedir dos a la vez
SEGURIDAD=(--security-opt no-new-privileges)

log()   { echo "$(date '+%F %T') $*"; }
info()  { log "[*] $*"; }
ok()    { log "[OK] $*"; }
error() { log "[!] $*" >&2; }
fallo() { error "$*"; exit 1; }

trap 'error "Error inesperado en la línea $LINENO."' ERR

# Una variable del .env (con o sin comillas)
leer_env() {
  local linea
  linea=$(grep -E "^$1=" "$ENV_FILE" | tail -n 1) || return 0
  linea="${linea#*=}"
  if [[ "$linea" == \'*\' || "$linea" == \"*\" ]]; then linea="${linea:1:${#linea}-2}"; fi
  printf '%s' "$linea"
}

proxy_en_marcha() {
  [[ "$(docker inspect -f '{{.State.Running}}' "$PROYECTO-proxy-1" 2>/dev/null)" == true ]]
}

# Webroot si el proxy está en marcha; si no, certbot escucha en el puerto 80
elegir_metodo() {
  if proxy_en_marcha; then METODO=webroot; METODO_ARGS=(--webroot -w "$WEBROOT")
  else METODO=standalone; METODO_ARGS=(--standalone); fi
  info "Validación por $METODO."
}

volumen_webroot() {
  local volumenes
  volumenes=$(docker volume ls -q --filter "label=com.docker.compose.project=$PROYECTO" \
    --filter "label=com.docker.compose.volume=acme")
  [[ -n "$volumenes" ]] || fallo "No se encuentra el volumen acme del proxy ($PROYECTO)."
  [[ $(wc -l <<< "$volumenes") -eq 1 ]] || fallo "Hay varios volúmenes acme: $volumenes"
  printf '%s' "$volumenes"
}

# certbot en un contenedor efímero con el método elegido
certbot_docker() {
  local args=(--rm "${SEGURIDAD[@]}" -v "$VOLUMEN_DATOS:/etc/letsencrypt")
  if [[ "$METODO" == webroot ]]; then args+=(-v "$(volumen_webroot):$WEBROOT")
  else args+=(-p 80:80); fi
  docker run "${args[@]}" "$IMAGEN_CERTBOT" "$@"
}

# Un fichero del volumen de certbot, por la salida estándar (sin montar carpetas del equipo ni cambiar dueños)
leer_volumen() {
  docker run --rm "${SEGURIDAD[@]}" --network none --cap-drop ALL --entrypoint cat \
    -v "$VOLUMEN_DATOS:/etc/letsencrypt:ro" "$IMAGEN_CERTBOT" "/etc/letsencrypt/live/$1/$2"
}

# Deja el certificado en SALIDA solo si ha cambiado; 1 si no hay cambios
instalar_si_cambia() {
  local dominio="$1" tmp grupo
  mkdir -p "$SALIDA"
  tmp=$(mktemp -d "$SALIDA/.letsencrypt.XXXXXX")
  leer_volumen "$dominio" fullchain.pem > "$tmp/certificado.pem" || true
  leer_volumen "$dominio" privkey.pem > "$tmp/clave.pem" || true
  [[ -s "$tmp/certificado.pem" && -s "$tmp/clave.pem" ]] \
    || { rm -rf "$tmp"; fallo "No se pudo extraer el certificado de $dominio."; }
  if [[ -f "$SALIDA/certificado.pem" ]] && cmp -s "$tmp/certificado.pem" "$SALIDA/certificado.pem"; then
    rm -rf "$tmp"
    return 1
  fi
  grupo=$(stat -c %g "$SALIDA")
  chgrp "$grupo" "$tmp/certificado.pem" "$tmp/clave.pem" 2>/dev/null || true
  chmod 640 "$tmp/certificado.pem" "$tmp/clave.pem"   # los mismos permisos que pone ./env.sh
  mv -f "$tmp/clave.pem" "$SALIDA/clave.pem" || fallo "No se pudo instalar clave.pem."
  mv -f "$tmp/certificado.pem" "$SALIDA/certificado.pem" || fallo "No se pudo instalar certificado.pem."
  rmdir "$tmp"
}

recargar_proxy() {
  if proxy_en_marcha; then
    info "Recargando nginx (sin cortar conexiones)..."
    docker exec "$PROYECTO-proxy-1" nginx -c /tmp/nginx.conf -s reload
  fi
}

emitir() {
  local dominio="$1" correo="$2" pruebas="${3-}" extra=()
  case "$pruebas" in
    "") ;;
    --staging) extra+=(--staging) ;;
    *) fallo "Tercer parámetro no válido: $pruebas (solo se admite --staging)." ;;
  esac
  [[ "$dominio" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] || fallo "Dominio no válido: $dominio"
  # Si había un certificado de pruebas y ahora se pide el real, se descarta el de pruebas
  if [[ -z "$pruebas" ]]; then
    docker run --rm "${SEGURIDAD[@]}" --network none --entrypoint sh -v "$VOLUMEN_DATOS:/etc/letsencrypt" \
      -e DOMINIO="$dominio" "$IMAGEN_CERTBOT" -c '
        if grep -qs acme-staging "/etc/letsencrypt/renewal/$DOMINIO.conf"; then
          certbot delete --cert-name "$DOMINIO" --non-interactive
        fi'
  fi
  elegir_metodo
  info "Solicitando el certificado de $dominio..."
  certbot_docker certonly "${METODO_ARGS[@]}" --non-interactive --agree-tos --no-eff-email -m "$correo" \
    -d "$dominio" --cert-name "$dominio" --keep-until-expiring "${extra[@]}"
  if instalar_si_cambia "$dominio"; then
    ok "Certificado guardado en $SALIDA (certificado.pem y clave.pem)."
    recargar_proxy
  else
    ok "El certificado vigente sigue siendo válido; no hay cambios."
  fi
}

renovar() {
  [[ -f "$ENV_FILE" ]] || fallo "No existe el .env: lanza antes ./env.sh."
  if [[ "$(leer_env PLUSVALIA_CERTIFICADO)" != letsencrypt ]]; then
    info "Esta instalación no usa Let's Encrypt (PLUSVALIA_CERTIFICADO). Nada que hacer."
    return 0
  fi
  local dominio
  dominio=$(leer_env PLUSVALIA_DOMINIO)
  elegir_metodo
  # certbot decide si toca; el método de validación queda guardado para la próxima vez
  certbot_docker renew --cert-name "$dominio" "${METODO_ARGS[@]}" --non-interactive
  if instalar_si_cambia "$dominio"; then
    ok "Certificado renovado."
    recargar_proxy
  else
    ok "No tocaba renovar."
  fi
}

main() {
  command -v docker >/dev/null 2>&1 || fallo "Falta docker."
  command -v flock >/dev/null 2>&1 || fallo "Falta flock (paquete util-linux)."
  SALIDA="${SALIDA:-$(leer_env PLUSVALIA_DIR_CERTIFICADOS 2>/dev/null)}"
  SALIDA="${SALIDA:-local/certificados/publico}"
  mkdir -p "$CERTIFICADOS_DIR"
  exec 9>"$CERTIFICADOS_DIR/.certbot.lock"
  flock -n 9 || fallo "Ya hay otra ejecución de scripts/certbot.sh en curso."
  if [[ "${1-}" == renovar ]]; then renovar
  elif [[ $# -ge 2 ]]; then emitir "$@"
  else fallo "Uso: $0 <dominio> <correo> [--staging]   |   $0 renovar"; fi
}

main "$@"
