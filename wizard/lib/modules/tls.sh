# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module tls: the domain's HTTPS certificate, in the public folder of the
# PKI. Self-signed by an internal CA, the organisation's own files, or
# Let's Encrypt (offered only if the step letsencrypt is in the list; that
# module asks for it and installs it).
#
# Roles (tls.roles):
#   TLS_MODE       enum(selfsigned, custom, letsencrypt)
#   TLS_CERT_FILE  computed: name of the installed certificate (with its chain)
#   TLS_KEY_FILE   computed: name of the installed key
#
# Next to the certificate, <certificate>.origin says where it came from
# (selfsigned, custom or letsencrypt). renew reads it and, if TLS_MODE is
# not linked, so does the question that proposes the current mode; then the
# answer key is TLS_MODE.
#
# Settings:
#   WIZARD_TLS_CERT_NAME  cert.pem
#   WIZARD_TLS_KEY_NAME   key.pem
#   WIZARD_TLS_CA_NAME    internal: the CA that signs the self-signed one
#
# Answer keys of questions that are not roles: TLS_CERT_SOURCE and
# TLS_KEY_SOURCE, the files of an own certificate.
#
# Marks tls-cert (wizard_mark_changed) whenever the certificate changes.
# Its expiry is checked by pki_check, with every certificate of the PKI.
#
# Helpers:
#   tls_install CERT KEY ORIGIN  installs a pair as the domain's certificate
#
# Uses functions of the module pki that are not public (_pki_tmp,
# _pki_pair_matches, _pki_has_host, _pki_expires_within): both ship
# together. The modules letsencrypt and java-keystore use, in turn,
# _tls_paths, _tls_installed and _tls_mode.

wizard_step_title "Certificado HTTPS"
wizard_requires domain pki
wizard_after domain pki

: "${WIZARD_TLS_CERT_NAME:=cert.pem}"
: "${WIZARD_TLS_KEY_NAME:=key.pem}"
: "${WIZARD_TLS_CA_NAME:=internal}"

#######################################
# The files of the certificate.
# Outputs: _TLS_CERT, _TLS_KEY, _TLS_ORIGIN, _TLS_CA_CRT
#######################################
_tls_paths() {
  local LC_ALL=C
  local name public
  for name in WIZARD_TLS_CERT_NAME WIZARD_TLS_KEY_NAME WIZARD_TLS_CA_NAME; do
    if [[ ! "${!name}" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; then
      wizard_fail "$name debe ser un nombre de fichero (letras, cifras y _ . -)."
    fi
  done
  if [[ "$WIZARD_TLS_CERT_NAME" == "$WIZARD_TLS_KEY_NAME" ]]; then
    wizard_fail "WIZARD_TLS_CERT_NAME y WIZARD_TLS_KEY_NAME deben ser ficheros distintos."
  fi
  public="$(pki_path "$WIZARD_PKI_PUBLIC_SUBDIR")"
  _TLS_CERT="$public/$WIZARD_TLS_CERT_NAME"
  _TLS_KEY="$public/$WIZARD_TLS_KEY_NAME"
  _TLS_ORIGIN="$_TLS_CERT.origin"
  _TLS_CA_CRT="$(pki_path "$WIZARD_PKI_CA_SUBDIR")/$WIZARD_TLS_CA_NAME.crt"
}

#######################################
# Where the installed certificate came from: its origin file or, without
# one, whether the internal CA signed it.
# Outputs: REPLY (empty if there is no certificate)
#######################################
_tls_installed() {
  local origin=""
  REPLY=""
  if [[ -f "$_TLS_ORIGIN" ]]; then
    IFS= read -r origin < "$_TLS_ORIGIN" || true
    case "$origin" in
      selfsigned | custom | letsencrypt)
        REPLY="$origin"
        return 0
        ;;
    esac
  fi
  if [[ -f "$_TLS_CERT" ]]; then
    if [[ -f "$_TLS_CA_CRT" ]] && openssl verify -no_check_time -CAfile "$_TLS_CA_CRT" "$_TLS_CERT" > /dev/null 2>&1; then
      REPLY=selfsigned
    else
      REPLY=custom
    fi
  fi
}

# The mode now: TLS_MODE if the project stores it, otherwise what is
# installed, otherwise self-signed. Outputs: REPLY
_tls_mode_now() {
  if wizard_role_bound TLS_MODE && [[ -n "$TLS_MODE" ]]; then
    REPLY="$TLS_MODE"
    return 0
  fi
  _tls_installed
  REPLY="${REPLY:-selfsigned}"
}

# The mode of this run: the one chosen if tls asked in this run, the one
# now otherwise (a partial run without tls). For letsencrypt and
# java-keystore. Outputs: REPLY
_tls_mode() {
  if [[ -n "${_TLS_ACTION+x}" ]]; then
    REPLY="$TLS_MODE"
  else
    _tls_mode_now
  fi
}

# Explains each offered option above the menu, only to a person.
_tls_explain() {
  local mode
  if ! wizard_is_interactive; then
    return 0
  fi
  for mode in "$@"; do
    case "$mode" in
      selfsigned) echo "  selfsigned:  autofirmado con una CA interna (pruebas o intranet: hay que importar la CA en los equipos)" ;;
      custom) echo "  custom:      propio del organismo (ficheros PEM)" ;;
      letsencrypt) echo "  letsencrypt: Let's Encrypt (el dominio en el DNS público y el puerto 80 accesible desde Internet)" ;;
    esac
  done
}

#######################################
# Writes the origin file, if it changes. Arguments: ORIGIN
#######################################
_tls_write_origin() {
  local current="" tmp
  if [[ -f "$_TLS_ORIGIN" ]]; then
    IFS= read -r current < "$_TLS_ORIGIN" || true
  fi
  if [[ "$current" == "$1" ]]; then
    return 0
  fi
  _pki_tmp "$(dirname -- "$_TLS_ORIGIN")"
  tmp="$REPLY"
  printf '%s\n' "$1" > "$tmp"
  pki_install_files "$tmp" "$_TLS_ORIGIN"
  rm -f -- "$tmp"
}

tls_install() {
  local cert="${1-}" key="${2-}" origin="${3-}"
  case "$origin" in
    selfsigned | custom | letsencrypt) ;;
    *) wizard_fail "tls_install: el origen debe ser selfsigned, custom o letsencrypt." ;;
  esac
  _tls_paths
  pki_install_files "$cert" "$_TLS_CERT" "$key" "$_TLS_KEY"
  if (( REPLY > 0 )); then
    wizard_mark_changed tls-cert
    wizard_ok "Certificado del dominio instalado en $(dirname -- "$_TLS_CERT")."
  fi
  _tls_write_origin "$origin"
}

# --- Questions -------------------------------------------------------------------------

_tls_ask_selfsigned() {
  if [[ -n "$DOMAIN_NAME" ]] \
    && pki_is_current "$WIZARD_TLS_CA_NAME" --cert "$_TLS_CERT" --key "$_TLS_KEY" --cn "$DOMAIN_NAME" --server; then
    _TLS_ACTION=keep
    if wizard_is_interactive; then
      wizard_ok "Se mantiene el certificado autofirmado de ahora: vale para $DOMAIN_NAME."
    fi
  else
    _TLS_ACTION=issue
    if wizard_is_interactive; then
      wizard_info "Se genera al guardar, firmado por la CA interna «$WIZARD_TLS_CA_NAME»."
    fi
  fi
}

#######################################
# --validate of the key, without questions: the pair must be valid. The
# reason goes to the list of errors; the warnings, to stderr.
# Arguments: KEY
#######################################
_tls_pair_valid() {
  if [[ -z "$TLS_CERT_SOURCE" ]]; then
    return 0 # the certificate is already reported
  fi
  if ! { pki_validate_pair "$TLS_CERT_SOURCE" "$1" "$DOMAIN_NAME" 2> /dev/null; } >&2; then
    echo "$REPLY"
    return 1
  fi
}

#######################################
# The files of an own certificate, validated. With a person, a pair that
# is not valid goes back to the menu.
# Returns: 1 to go back to the menu
#######################################
_tls_ask_custom() {
  local cert="" key=""
  _tls_installed
  if [[ "$REPLY" == custom ]]; then
    cert="$_TLS_CERT"
    key="$_TLS_KEY"
  fi
  if wizard_is_interactive; then
    echo "  En PEM: el certificado con los intermedios detrás (la cadena) y la clave privada sin contraseña."
  fi
  TLS_CERT_SOURCE=""
  TLS_KEY_SOURCE=""
  wizard_prompt TLS_CERT_SOURCE "Certificado" --type file --required --default "$cert"
  if wizard_is_interactive; then
    wizard_prompt TLS_KEY_SOURCE "Clave privada" --type file --required --default "$key"
    if ! pki_validate_pair "$TLS_CERT_SOURCE" "$TLS_KEY_SOURCE" "$DOMAIN_NAME"; then
      wizard_warn "Ese certificado no vale: elige otra opción o indica otros ficheros."
      return 1
    fi
  else
    wizard_prompt TLS_KEY_SOURCE "Clave privada" --type file --required --default "$key" --validate _tls_pair_valid
  fi
  _TLS_ACTION=copy
  if [[ -f "$_TLS_CERT" && -f "$_TLS_KEY" && -n "$TLS_CERT_SOURCE" && -n "$TLS_KEY_SOURCE" ]] \
    && [[ "$(sha256sum < "$TLS_CERT_SOURCE")" == "$(sha256sum < "$_TLS_CERT")" ]] \
    && [[ "$(sha256sum < "$TLS_KEY_SOURCE")" == "$(sha256sum < "$_TLS_KEY")" ]]; then
    _TLS_ACTION=keep
  fi
}

tls_ask() {
  local options="selfsigned custom" initial
  _tls_paths
  _TLS_ACTION=""
  if wizard_has_step letsencrypt; then
    options+=" letsencrypt"
  fi
  # The current mode is proposed, not to replace a real certificate by mistake.
  _tls_mode_now
  initial="$REPLY"
  wizard_set TLS_CERT_FILE "$WIZARD_TLS_CERT_NAME"
  wizard_set TLS_KEY_FILE "$WIZARD_TLS_KEY_NAME"
  while true; do
    wizard_set TLS_MODE "$initial"
    # SC2086: one argument per mode.
    # shellcheck disable=SC2086
    _tls_explain $options
    wizard_ask TLS_MODE --options "$options"
    case "$TLS_MODE" in
      selfsigned)
        _tls_ask_selfsigned
        return 0
        ;;
      custom)
        if _tls_ask_custom || ! wizard_is_interactive; then
          return 0
        fi
        ;;
      letsencrypt)
        _TLS_ACTION=letsencrypt
        return 0
        ;;
      *) return 0 ;; # without questions: the error is already noted
    esac
  done
}

tls_summary() {
  case "$TLS_MODE" in
    selfsigned)
      if [[ "${_TLS_ACTION-}" == keep ]]; then
        wizard_summary_line "Certificado" "autofirmado por la CA interna; se mantiene el de ahora"
      else
        wizard_summary_line "Certificado" "autofirmado por la CA interna; se genera al guardar"
      fi
      wizard_summary_line "CA interna" "$_TLS_CA_CRT (hay que importarla en los equipos)"
      ;;
    custom)
      if [[ "${_TLS_ACTION-}" == keep ]]; then
        wizard_summary_line "Certificado" "propio; se mantiene el de ahora"
      else
        wizard_summary_line "Certificado" "propio, de $TLS_CERT_SOURCE"
      fi
      ;;
    letsencrypt) wizard_summary_line "Certificado" "Let's Encrypt" ;;
  esac
}

tls_apply() {
  _tls_paths
  case "$TLS_MODE" in
    selfsigned)
      pki_ca_ensure "$WIZARD_TLS_CA_NAME" "${WIZARD_PKI_ORGANIZATION:+$WIZARD_PKI_ORGANIZATION }CA interna"
      pki_issue "$WIZARD_TLS_CA_NAME" --cert "$_TLS_CERT" --key "$_TLS_KEY" --cn "$DOMAIN_NAME" --server
      if [[ "$REPLY" == issued ]]; then
        wizard_mark_changed tls-cert
      fi
      _tls_write_origin selfsigned
      wizard_note "Certificado autofirmado: importa la CA interna ($_TLS_CA_CRT) en los equipos que abren la aplicación."
      ;;
    custom) tls_install "$TLS_CERT_SOURCE" "$TLS_KEY_SOURCE" custom ;;
    letsencrypt) ;; # the module letsencrypt asks for it and installs it
  esac
}

tls_check() {
  local failed=0
  _tls_paths
  if { wizard_role_bound TLS_CERT_FILE && [[ "$TLS_CERT_FILE" != "$WIZARD_TLS_CERT_NAME" ]]; } \
    || { wizard_role_bound TLS_KEY_FILE && [[ "$TLS_KEY_FILE" != "$WIZARD_TLS_KEY_NAME" ]]; }; then
    wizard_error "$(wizard_var_name TLS_CERT_FILE) o $(wizard_var_name TLS_KEY_FILE) no son los ficheros del certificado ($WIZARD_TLS_CERT_NAME, $WIZARD_TLS_KEY_NAME): vuelve a ejecutar ./$(basename -- "$0") tls."
    failed=1
  fi
  if [[ ! -f "$_TLS_CERT" || ! -f "$_TLS_KEY" ]]; then
    wizard_error "Falta el certificado del dominio o su clave ($_TLS_CERT, $_TLS_KEY): los instala ./$(basename -- "$0") tls."
    return 1
  fi
  if ! _pki_pair_matches "$_TLS_CERT" "$_TLS_KEY"; then
    wizard_error "$_TLS_KEY no es la clave del certificado $_TLS_CERT."
    failed=1
  fi
  _tls_installed
  if wizard_role_bound TLS_MODE && [[ -n "$TLS_MODE" && "$REPLY" != "$TLS_MODE" ]]; then
    if [[ "$TLS_MODE" == letsencrypt ]]; then
      wizard_error "$(wizard_var_name TLS_MODE) dice «letsencrypt», pero el certificado instalado es «$REPLY»: lo pide ./$(basename -- "$0") tls letsencrypt."
    else
      wizard_error "$(wizard_var_name TLS_MODE) dice «$TLS_MODE», pero el certificado instalado es «$REPLY»: vuelve a ejecutar ./$(basename -- "$0") tls."
    fi
    failed=1
  fi
  if [[ -n "$DOMAIN_NAME" ]] && ! _pki_has_host "$_TLS_CERT" "$DOMAIN_NAME"; then
    wizard_error "El certificado $_TLS_CERT no vale para $DOMAIN_NAME: vuelve a ejecutar ./$(basename -- "$0") tls."
    failed=1
  fi
  return "$failed"
}

tls_renew() {
  _tls_paths
  _tls_mode_now
  case "$REPLY" in
    selfsigned)
      if [[ ! -f "$_TLS_CA_CRT" ]]; then
        wizard_fail "Falta la CA interna ($_TLS_CA_CRT): ./$(basename -- "$0") tls la vuelve a crear, con un certificado nuevo."
      fi
      pki_issue "$WIZARD_TLS_CA_NAME" --cert "$_TLS_CERT" --key "$_TLS_KEY" --cn "$DOMAIN_NAME" --server
      if [[ "$REPLY" == issued ]]; then
        wizard_mark_changed tls-cert
      fi
      _tls_write_origin selfsigned
      ;;
    custom)
      if [[ -f "$_TLS_CERT" ]] && _pki_expires_within "$_TLS_CERT" "$WIZARD_PKI_RENEW_DAYS"; then
        wizard_warn "El certificado propio caduca en $(pki_days_left "$_TLS_CERT") días: pide uno nuevo e instálalo con ./$(basename -- "$0") tls."
      fi
      ;;
    letsencrypt) ;; # the module letsencrypt renews it
  esac
}
