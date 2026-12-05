# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module mtls: a service that demands a client certificate (mTLS) on a port
# of its own. A CA for clients, the first client certificate with its .p12
# and the password of the .p12 in a file next to it, the list of accepted
# fingerprints and, optionally, an extra CA of the organisation.
#
# Roles (mtls.roles):
#   MTLS_ENABLED              boolean, required: the decision
#   MTLS_PORT                 publish: the port; off, it is bound to 127.0.0.1
#   MTLS_CLIENT_FINGERPRINTS  computed: SHA-256 fingerprints of the accepted
#                             client certificates (lowercase, no colons)
#
# Files, in the PKI (the names come from the settings):
#   ca/<CA>.crt, ca/<CA>.key        the CA for clients (WIZARD_MTLS_CA_NAME)
#   ca/<CA>_extra.crt               the extra CA of the organisation, if any
#   clients/<NAME>.crt, .key        the client certificate (WIZARD_MTLS_CLIENT_NAME)
#   clients/<NAME>.p12, .p12.pass   the same, to hand out, and its password
#
# Settings:
#   WIZARD_MTLS_CLIENT_DAYS            365
#   WIZARD_MTLS_CLIENT_NAME            client
#   WIZARD_MTLS_CA_NAME                clients: never the CA of tls
#   WIZARD_MTLS_FINGERPRINT_SEPARATOR  ; (one character)
#
# The CA for clients is created even with mTLS off, so that a truststore
# (java-keystore) can trust it. The client certificate is reused, after
# asking, while the current CA for clients signed it and it has more than
# WIZARD_PKI_RENEW_DAYS left. When it is replaced, its fingerprint leaves
# the list and the new one enters; the other fingerprints are kept.
#
# Answer keys of questions that are not roles: MTLS_CLIENT_REUSE (s or n;
# s if missing), MTLS_CLIENT_CN (name of a new client certificate) and
# MTLS_EXTRA_CA (file of the extra CA; empty keeps the current one).
#
# Helpers: none. The module java-keystore trusts, by default, the CA for
# clients and the extra CA.
#
# Uses functions of pki that are not public (_pki_tmp, _pki_show,
# _pki_inspect, _pki_openssl, _pki_expires_within): they ship together.

wizard_step_title "Certificados de cliente (mTLS)"
wizard_requires pki
wizard_after pki

: "${WIZARD_MTLS_CLIENT_DAYS:=365}"
: "${WIZARD_MTLS_CLIENT_NAME:=client}"
: "${WIZARD_MTLS_CA_NAME:=clients}"
: "${WIZARD_MTLS_FINGERPRINT_SEPARATOR:=;}"

#######################################
# Checks the settings and sets the paths.
# Outputs: _MTLS_BASE (client certificate without extension), _MTLS_CA_CRT,
#   _MTLS_EXTRA_CA
#######################################
_mtls_paths() {
  local LC_ALL=C
  local name sep="$WIZARD_MTLS_FINGERPRINT_SEPARATOR"
  for name in WIZARD_MTLS_CLIENT_NAME WIZARD_MTLS_CA_NAME; do
    if [[ ! "${!name}" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; then
      wizard_fail "$name debe ser un nombre de fichero (letras, cifras y _ . -)."
    fi
  done
  if [[ ! "$WIZARD_MTLS_CLIENT_DAYS" =~ ^[1-9][0-9]{0,4}$ ]]; then
    wizard_fail "WIZARD_MTLS_CLIENT_DAYS debe ser un número de días."
  fi
  if (( ${#sep} != 1 )) || [[ "$sep" == [[:alnum:][:space:]\'\"] ]]; then
    wizard_fail "WIZARD_MTLS_FINGERPRINT_SEPARATOR debe ser un signo, como ; o ,"
  fi
  if wizard_has_step tls && [[ "$WIZARD_MTLS_CA_NAME" == "${WIZARD_TLS_CA_NAME-}" ]]; then
    wizard_fail "WIZARD_MTLS_CA_NAME no puede ser la CA del certificado del dominio («$WIZARD_TLS_CA_NAME»): los certificados que firma esa CA servirían para entrar como cliente."
  fi
  _MTLS_BASE="$(pki_path "$WIZARD_PKI_CLIENTS_SUBDIR")/$WIZARD_MTLS_CLIENT_NAME"
  _MTLS_CA_CRT="$(pki_path "$WIZARD_PKI_CA_SUBDIR")/$WIZARD_MTLS_CA_NAME.crt"
  _MTLS_EXTRA_CA="$(pki_path "$WIZARD_PKI_CA_SUBDIR")/${WIZARD_MTLS_CA_NAME}_extra.crt"
}

# --validate of the extra CA. Arguments: FILE
_mtls_extra_valid() {
  if ! openssl x509 -noout -in "$1" > /dev/null 2>&1; then
    echo "no es un certificado en formato PEM"
    return 1
  fi
  if _pki_expires_within "$1" 0; then
    echo "ha caducado"
    return 1
  fi
}

#######################################
# Reuse the client certificate, or the name of a new one.
# Outputs: _MTLS_ACTION (keep or issue), _MTLS_CN
#######################################
_mtls_ask_client() {
  local cn="" left
  _MTLS_ACTION=issue
  _MTLS_CN=""
  if [[ -f "$_MTLS_BASE.crt" ]] && _pki_inspect "$_MTLS_BASE.crt"; then
    cn="$_PKI_CN"
    if pki_is_current "$WIZARD_MTLS_CA_NAME" "$_MTLS_BASE" --cn "$cn" --client; then
      left="$(pki_days_left "$_MTLS_BASE.crt")"
      if wizard_confirm "Ya hay un certificado de cliente válido («$cn», $left días). ¿Reutilizarlo?" s MTLS_CLIENT_REUSE; then
        _MTLS_ACTION=keep
        _MTLS_CN="$cn"
        return 0
      fi
    else
      wizard_warn "El certificado de cliente de ahora («$cn») no se reutiliza: no lo firmó la CA de clientes de ahora, o le quedan menos de $WIZARD_PKI_RENEW_DAYS días. Se emite otro."
    fi
  fi
  MTLS_CLIENT_CN=""
  wizard_prompt MTLS_CLIENT_CN "Nombre (CN) del cliente" --required --default "$cn"
  _MTLS_CN="$MTLS_CLIENT_CN"
}

mtls_preflight() {
  _mtls_paths
}

mtls_ask() {
  _mtls_paths
  _MTLS_ACTION=""
  _MTLS_CN=""
  _MTLS_EXTRA_SOURCE=""
  wizard_ask MTLS_ENABLED
  if [[ "$MTLS_ENABLED" != true ]]; then
    # Off, the port is not published outside the machine.
    if wizard_role_bound MTLS_PORT && [[ -n "$MTLS_PORT" ]]; then
      wizard_set MTLS_PORT "127.0.0.1:${MTLS_PORT##*:}"
    fi
    return 0
  fi
  if wizard_role_bound MTLS_PORT; then
    wizard_set MTLS_PORT "${MTLS_PORT#127.0.0.1:}"
    wizard_ask MTLS_PORT --required
  fi
  _mtls_ask_client
  if [[ -f "$_MTLS_EXTRA_CA" ]] && wizard_is_interactive; then
    echo "  Hay una CA adicional ($_MTLS_EXTRA_CA): Enter la mantiene."
  fi
  MTLS_EXTRA_CA=""
  wizard_prompt MTLS_EXTRA_CA "CA adicional que emite certificados de cliente, p. ej. la del organismo (fichero PEM; vacío: ninguna nueva)" \
    --type file --validate _mtls_extra_valid
  _MTLS_EXTRA_SOURCE="$MTLS_EXTRA_CA"
}

mtls_summary() {
  if [[ "$MTLS_ENABLED" != true ]]; then
    wizard_summary_line "mTLS" "no"
    return 0
  fi
  if wizard_role_bound MTLS_PORT; then
    wizard_summary_line "mTLS" "sí, en el puerto $MTLS_PORT"
  else
    wizard_summary_line "mTLS" "sí"
  fi
  case "${_MTLS_ACTION-}" in
    keep) wizard_summary_line "Cliente mTLS" "se mantiene el certificado de «$_MTLS_CN»" ;;
    issue) wizard_summary_line "Cliente mTLS" "certificado nuevo para «$_MTLS_CN» ($WIZARD_MTLS_CLIENT_DAYS días), con su .p12" ;;
  esac
  if [[ -n "${_MTLS_EXTRA_SOURCE-}" ]]; then
    wizard_summary_line "CA adicional" "$_MTLS_EXTRA_SOURCE"
  elif [[ -f "$_MTLS_EXTRA_CA" ]]; then
    wizard_summary_line "CA adicional" "se mantiene la de ahora"
  fi
}

#######################################
# The .p12 of the client certificate, with a new password in a file next
# to it. The password reaches openssl through the environment.
#######################################
_mtls_write_p12() {
  local dir p12 pass_file pass
  dir="$(dirname -- "$_MTLS_BASE")"
  _pki_tmp "$dir"
  p12="$REPLY"
  _pki_tmp "$dir"
  pass_file="$REPLY"
  pass="$(wizard_generate password 24)"
  printf '%s\n' "$pass" > "$pass_file"
  _MTLS_P12_PASS="$pass" _pki_openssl pkcs12 -export -in "$_MTLS_BASE.crt" -inkey "$_MTLS_BASE.key" \
    -certfile "$_MTLS_CA_CRT" -name "$_MTLS_CN" -out "$p12" -passout env:_MTLS_P12_PASS
  pass=""
  pki_install_files "$p12" "$_MTLS_BASE.p12" "$pass_file" "$_MTLS_BASE.p12.pass"
  rm -f -- "$p12" "$pass_file"
  wizard_ok "Generado $(_pki_show "$_MTLS_BASE.p12"), con su contraseña en $(_pki_show "$_MTLS_BASE.p12.pass")."
  wizard_note "Certificado de cliente para entregar: $_MTLS_BASE.p12; su contraseña está en $_MTLS_BASE.p12.pass. Entrégalos por canales distintos."
}

#######################################
# The list of fingerprints: without the one of the replaced certificate,
# with the current one (at the end, if it was not there), and the rest as
# they were.
# Arguments: OLD (empty: none) NEW
#######################################
_mtls_update_fingerprints() {
  local old="$1" new="$2" item joined present=0
  local -a items=() kept=()
  local -A seen=()
  IFS="$WIZARD_MTLS_FINGERPRINT_SEPARATOR" read -r -a items <<< "$MTLS_CLIENT_FINGERPRINTS"
  for item in "${items[@]}"; do
    item="${item//[[:space:]]/}"
    if [[ -z "$item" || -n "${seen[$item]-}" || ( -n "$old" && "$item" == "$old" && "$old" != "$new" ) ]]; then
      continue
    fi
    seen[$item]=1
    if [[ "$item" == "$new" ]]; then
      present=1
    fi
    kept+=("$item")
  done
  if (( ! present )); then
    kept+=("$new")
  fi
  joined="$(IFS="$WIZARD_MTLS_FINGERPRINT_SEPARATOR"; printf '%s' "${kept[*]}")"
  wizard_set MTLS_CLIENT_FINGERPRINTS "$joined"
}

mtls_apply() {
  local old="" fp
  _mtls_paths
  # The CA for clients exists also with mTLS off, as in
  # sample-sensia/env.sh:338-347: a truststore can trust it already.
  pki_ca_ensure "$WIZARD_MTLS_CA_NAME" "${WIZARD_PKI_ORGANIZATION:+$WIZARD_PKI_ORGANIZATION }CA de clientes"
  if [[ "$MTLS_ENABLED" != true ]]; then
    return 0
  fi
  if [[ "$_MTLS_ACTION" == issue ]]; then
    if [[ -f "$_MTLS_BASE.crt" ]]; then
      old="$(pki_fingerprint "$_MTLS_BASE.crt" 2> /dev/null)" || old=""
    fi
    pki_issue "$WIZARD_MTLS_CA_NAME" "$_MTLS_BASE" --cn "$_MTLS_CN" --client --days "$WIZARD_MTLS_CLIENT_DAYS" --force
  fi
  if [[ "$_MTLS_ACTION" == issue || ! -f "$_MTLS_BASE.p12" || ! -f "$_MTLS_BASE.p12.pass" ]]; then
    _mtls_write_p12
  fi
  fp="$(pki_fingerprint "$_MTLS_BASE.crt")"
  _mtls_update_fingerprints "$old" "$fp"
  if [[ -n "$_MTLS_EXTRA_SOURCE" ]]; then
    pki_install_files "$_MTLS_EXTRA_SOURCE" "$_MTLS_EXTRA_CA"
    if (( REPLY > 0 )); then
      wizard_ok "CA adicional de clientes instalada en $(_pki_show "$_MTLS_EXTRA_CA")."
    fi
  fi
}

mtls_check() {
  local fp sep="$WIZARD_MTLS_FINGERPRINT_SEPARATOR" failed=0
  _mtls_paths
  if [[ "$MTLS_ENABLED" != true ]]; then
    if wizard_role_bound MTLS_PORT && [[ -n "$MTLS_PORT" && "$MTLS_PORT" != 127.0.0.1:* ]]; then
      wizard_warn "mTLS está desactivado y $(wizard_var_name MTLS_PORT) publica el puerto fuera del equipo ($MTLS_PORT)."
    fi
    return 0
  fi
  if [[ ! -f "$_MTLS_CA_CRT" ]]; then
    wizard_error "mTLS está activado y falta la CA de clientes ($_MTLS_CA_CRT): la crea ./$(basename -- "$0") mtls."
    return 1
  fi
  if [[ ! -f "$_MTLS_BASE.crt" ]] || ! openssl verify -no_check_time -CAfile "$_MTLS_CA_CRT" "$_MTLS_BASE.crt" > /dev/null 2>&1; then
    wizard_error "El certificado de cliente $_MTLS_BASE.crt no existe o no lo firmó la CA de clientes: ./$(basename -- "$0") mtls emite otro."
    return 1
  fi
  if wizard_role_bound MTLS_CLIENT_FINGERPRINTS; then
    fp="$(pki_fingerprint "$_MTLS_BASE.crt")"
    if [[ "$sep${MTLS_CLIENT_FINGERPRINTS//[[:space:]]/}$sep" != *"$sep$fp$sep"* ]]; then
      wizard_error "$(wizard_var_name MTLS_CLIENT_FINGERPRINTS) no tiene la huella del certificado de cliente $_MTLS_BASE.crt: vuelve a ejecutar ./$(basename -- "$0") mtls."
      failed=1
    fi
  fi
  if [[ ! -f "$_MTLS_BASE.p12" || ! -f "$_MTLS_BASE.p12.pass" ]]; then
    wizard_warn "Falta $_MTLS_BASE.p12 o su contraseña: ./$(basename -- "$0") mtls los vuelve a generar."
  fi
  return "$failed"
}
