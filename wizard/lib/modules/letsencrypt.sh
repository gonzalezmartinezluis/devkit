# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module letsencrypt: the domain's certificate from Let's Encrypt, asked
# for and renewed by certbot in a throwaway container. The module tls
# offers it in its menu when this step is in the list; this step asks what
# Let's Encrypt needs and installs the certificate with tls_install, which
# marks tls-cert when it changes.
#
# Roles (letsencrypt.roles). Not linked, they are asked on every run and
# not stored; their answer keys are then the names of the roles.
#   LETSENCRYPT_EMAIL    email: contact address (expiry notices)
#   LETSENCRYPT_STAGING  boolean: the staging environment, whose
#                        certificates browsers do not accept
#
# Settings:
#   WIZARD_LETSENCRYPT_IMAGE           certbot image, pinned by its digest
#   WIZARD_LETSENCRYPT_VOLUME          certbot-data: Docker volume with the
#                                      account and the certificates
#   WIZARD_LETSENCRYPT_WEBROOT_VOLUME  acme-webroot: the Compose volume the
#                                      proxy serves at /.well-known/acme-challenge/
#   WIZARD_LETSENCRYPT_PROXY_SERVICE   proxy: the Compose service of the proxy
#
# Validation by webroot if the proxy is running; otherwise certbot itself
# listens on the port of PORT_HTTP (Let's Encrypt always connects to port
# 80). A staging certificate is discarded when the real one is asked for.
# The pair is read from the volume by a container without network nor
# capabilities that mounts nothing of the machine, and installed only if
# it changed. It runs only while applying or renewing, under the lock of
# the run (hence flock is needed): two runs never ask at once. It follows
# tls (wizard_follows): "./env.sh tls" runs this step too.
#
# Helpers: none.
#
# Uses functions of tls (_tls_paths, _tls_installed, _tls_mode), pki
# (_pki_layout_ensure, _pki_tmp, _pki_pair_matches) and compose
# (_compose_run) that are not public: they ship together.

wizard_step_title "Let's Encrypt"
wizard_requires tls compose
wizard_after tls
wizard_follows tls
wizard_needs_command docker flock

# The tag v5.8.0 on 2026-11-30.
: "${WIZARD_LETSENCRYPT_IMAGE:=certbot/certbot:v5.8.0@sha256:f70ad0adbb7e117f0fe42a63c553f28ea451edabc0148757b6efcd9735acaa20}"
: "${WIZARD_LETSENCRYPT_VOLUME:=certbot-data}"
: "${WIZARD_LETSENCRYPT_WEBROOT_VOLUME:=acme-webroot}"
: "${WIZARD_LETSENCRYPT_PROXY_SERVICE:=proxy}"

_letsencrypt_settings() {
  local LC_ALL=C
  local name
  if [[ -z "$WIZARD_LETSENCRYPT_IMAGE" || "$WIZARD_LETSENCRYPT_IMAGE" == *[[:space:]]* ]]; then
    wizard_fail "WIZARD_LETSENCRYPT_IMAGE debe ser una imagen de certbot (nombre:etiqueta@sha256:…)."
  fi
  for name in WIZARD_LETSENCRYPT_VOLUME WIZARD_LETSENCRYPT_WEBROOT_VOLUME WIZARD_LETSENCRYPT_PROXY_SERVICE; do
    if [[ ! "${!name}" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]]; then
      wizard_fail "$name debe ser un nombre (letras, cifras y _ . -)."
    fi
  done
}

#######################################
# Runs certbot in a throwaway container with the data volume.
# Arguments: [options of docker run...] -- [arguments of certbot...]
#######################################
_letsencrypt_certbot() {
  local -a options=()
  while (( $# > 0 )) && [[ "$1" != -- ]]; do
    options+=("$1")
    shift
  done
  shift
  docker run --rm --security-opt no-new-privileges -v "$WIZARD_LETSENCRYPT_VOLUME:/etc/letsencrypt" \
    "${options[@]}" "$WIZARD_LETSENCRYPT_IMAGE" "$@"
}

#######################################
# Prints a file of the data volume, read by a container without network
# nor capabilities that mounts nothing of the machine.
# Arguments: PATH inside the volume
#######################################
_letsencrypt_read() {
  docker run --rm --security-opt no-new-privileges --network none --cap-drop ALL --entrypoint cat \
    -v "$WIZARD_LETSENCRYPT_VOLUME:/etc/letsencrypt:ro" "$WIZARD_LETSENCRYPT_IMAGE" "/etc/letsencrypt/$1"
}

#######################################
# The Docker volume behind the Compose volume the proxy serves: the one
# with the labels of this Compose project and of that volume.
# Outputs: REPLY
#######################################
_letsencrypt_webroot_volume() {
  local project="" volumes=""
  project="$(_compose_run config 2> /dev/null | sed -n 's/^name: *//p')" || true
  project="${project%%$'\n'*}"
  if [[ -z "$project" ]]; then
    wizard_fail "No se sabe el nombre del proyecto de Compose («docker compose config» no lo dice): hace falta para encontrar el volumen «$WIZARD_LETSENCRYPT_WEBROOT_VOLUME»."
  fi
  volumes="$(docker volume ls -q --filter "label=com.docker.compose.project=$project" \
    --filter "label=com.docker.compose.volume=$WIZARD_LETSENCRYPT_WEBROOT_VOLUME" 2> /dev/null)" || true
  if [[ -z "$volumes" ]]; then
    wizard_fail "No existe el volumen «$WIZARD_LETSENCRYPT_WEBROOT_VOLUME» del proyecto «$project» (WIZARD_LETSENCRYPT_WEBROOT_VOLUME): el proxy tiene que servirlo en /.well-known/acme-challenge/."
  fi
  if [[ "$volumes" == *$'\n'* ]]; then
    wizard_fail "Hay más de un volumen «$WIZARD_LETSENCRYPT_WEBROOT_VOLUME» del proyecto «$project»: ${volumes//$'\n'/, }."
  fi
  REPLY="$volumes"
}

#######################################
# How Let's Encrypt validates the domain: through the proxy (webroot) if
# it is running; otherwise certbot listens itself on the port of PORT_HTTP.
# Outputs: _LETSENCRYPT_DOCKER (options of docker run) and _LETSENCRYPT_ARGS
#   (options of certbot)
#######################################
_letsencrypt_method() {
  local port="${PORT_HTTP:-80}"
  if compose_service_running "$WIZARD_LETSENCRYPT_PROXY_SERVICE"; then
    _letsencrypt_webroot_volume
    _LETSENCRYPT_DOCKER=(-v "$REPLY:/var/www/certbot")
    _LETSENCRYPT_ARGS=(--webroot -w /var/www/certbot)
    wizard_info "Validación por el proxy (webroot): está en marcha."
  else
    _LETSENCRYPT_DOCKER=(-p "$port:80")
    _LETSENCRYPT_ARGS=(--standalone)
    wizard_info "Validación por el puerto ${port##*:}: el proxy no está en marcha y certbot lo atiende él mismo."
  fi
}

#######################################
# A staging certificate would be kept by --keep-until-expiring: it is
# deleted before asking for the real one.
# Arguments: DOMAIN
#######################################
_letsencrypt_drop_staging() {
  local conf=""
  conf="$(_letsencrypt_read "renewal/$1.conf" 2> /dev/null)" || return 0
  if [[ "$conf" != *acme-staging* ]]; then
    return 0
  fi
  wizard_info "Se descarta el certificado de pruebas de $1 para pedir el real."
  if ! _letsencrypt_certbot --network none -- delete --cert-name "$1" --non-interactive; then
    wizard_fail "No se ha podido descartar el certificado de pruebas de $1 (mira los mensajes de certbot)."
  fi
}

#######################################
# Reads the pair of the domain from the volume and installs it if it
# changed. A pair that cannot be read whole, or whose key is not the
# certificate's, leaves the installed one in place.
# Arguments: DOMAIN
#######################################
_letsencrypt_install() {
  local domain="$1" dir cert key
  _pki_layout_ensure
  dir="$(pki_path "$WIZARD_PKI_PUBLIC_SUBDIR")"
  _pki_tmp "$dir"
  cert="$REPLY"
  _pki_tmp "$dir"
  key="$REPLY"
  if ! _letsencrypt_read "live/$domain/fullchain.pem" > "$cert" 2> /dev/null \
    || ! _letsencrypt_read "live/$domain/privkey.pem" > "$key" 2> /dev/null \
    || [[ ! -s "$cert" || ! -s "$key" ]] || ! _pki_pair_matches "$cert" "$key"; then
    rm -f -- "$cert" "$key"
    wizard_fail "No se ha podido leer del volumen $WIZARD_LETSENCRYPT_VOLUME un certificado de $domain con su clave: se mantiene el que había."
  fi
  tls_install "$cert" "$key" letsencrypt
  rm -f -- "$cert" "$key"
}

letsencrypt_preflight() {
  _letsencrypt_settings
  if [[ "$WIZARD_LETSENCRYPT_IMAGE" != *@sha256:* ]]; then
    wizard_warn "WIZARD_LETSENCRYPT_IMAGE no está fijada por su resumen (…@sha256:…): cada servidor podría descargar una imagen distinta."
  fi
}

letsencrypt_ask() {
  local port="${PORT_HTTP:-80}"
  _tls_paths
  _tls_mode
  _LETSENCRYPT_WANTED=0
  if [[ "$REPLY" != letsencrypt ]]; then
    if wizard_is_interactive; then
      wizard_info "No hace falta: el certificado HTTPS no es de Let's Encrypt."
    fi
    return 0
  fi
  _LETSENCRYPT_WANTED=1
  if wizard_is_interactive; then
    wizard_warn "$DOMAIN_NAME tiene que resolver a este equipo en el DNS público, y el puerto 80 tiene que ser accesible desde Internet."
  fi
  if [[ "${port##*:}" != 80 ]]; then
    wizard_warn "HTTP se publica en el puerto ${port##*:} y Let's Encrypt valida siempre por el 80: hace falta algo delante que lo redirija."
  fi
  wizard_ask LETSENCRYPT_EMAIL --required --default "admin@$DOMAIN_NAME"
  wizard_ask LETSENCRYPT_STAGING
}

letsencrypt_summary() {
  if (( ! ${_LETSENCRYPT_WANTED:-0} )); then
    return 0
  fi
  if [[ "$LETSENCRYPT_STAGING" == true ]]; then
    wizard_summary_line "Let's Encrypt" "$DOMAIN_NAME, del entorno de pruebas (los navegadores no lo aceptan)"
  else
    wizard_summary_line "Let's Encrypt" "$DOMAIN_NAME; avisos a $LETSENCRYPT_EMAIL"
  fi
}

letsencrypt_apply() {
  local domain="$DOMAIN_NAME"
  local -a extra=()
  if (( ! ${_LETSENCRYPT_WANTED:-0} )); then
    return 0
  fi
  _letsencrypt_settings
  if [[ "$LETSENCRYPT_STAGING" == true ]]; then
    extra=(--staging)
  else
    _letsencrypt_drop_staging "$domain"
  fi
  _letsencrypt_method
  wizard_info "Pidiendo a Let's Encrypt el certificado de $domain…"
  if ! _letsencrypt_certbot "${_LETSENCRYPT_DOCKER[@]}" -- certonly "${_LETSENCRYPT_ARGS[@]}" \
    --non-interactive --agree-tos --no-eff-email -m "$LETSENCRYPT_EMAIL" -d "$domain" --cert-name "$domain" \
    --keep-until-expiring "${extra[@]}"; then
    wizard_fail "Let's Encrypt no ha emitido el certificado (mira los mensajes de certbot): se mantiene el que había."
  fi
  _letsencrypt_install "$domain"
  if ! wizard_is_changed tls-cert; then
    wizard_ok "El certificado de Let's Encrypt de ahora sigue valiendo: no hay cambios."
  fi
  if [[ "$LETSENCRYPT_STAGING" == true ]]; then
    wizard_note "Certificado de pruebas de Let's Encrypt: los navegadores no lo aceptan. Cuando funcione, pide el real con ./$(basename -- "$0") letsencrypt."
  else
    wizard_note "El certificado de Let's Encrypt caduca a los 90 días: programa ./$(basename -- "$0") renew (ver el README)."
  fi
}

letsencrypt_check() {
  local issuer=""
  _tls_paths
  _tls_installed
  if [[ "$REPLY" != letsencrypt || ! -f "$_TLS_CERT" ]]; then
    return 0
  fi
  issuer="$(openssl x509 -noout -issuer -in "$_TLS_CERT" 2> /dev/null)" || true
  if [[ "$issuer" == *STAGING* ]]; then
    wizard_warn "El certificado de $DOMAIN_NAME es del entorno de pruebas de Let's Encrypt: los navegadores no lo aceptan."
  fi
}

letsencrypt_renew() {
  local domain="$DOMAIN_NAME"
  _tls_paths
  _tls_installed
  if [[ "$REPLY" != letsencrypt ]]; then
    return 0
  fi
  _letsencrypt_settings
  _letsencrypt_method
  if ! _letsencrypt_certbot "${_LETSENCRYPT_DOCKER[@]}" -- renew --cert-name "$domain" "${_LETSENCRYPT_ARGS[@]}" \
    --non-interactive; then
    wizard_fail "certbot no ha podido renovar el certificado de $domain (mira sus mensajes): sigue el que había."
  fi
  _letsencrypt_install "$domain"
  if wizard_is_changed tls-cert; then
    wizard_ok "Certificado de Let's Encrypt renovado."
  else
    wizard_ok "El certificado de Let's Encrypt no necesitaba renovarse."
  fi
}
