# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module java-keystore: the PKCS12 stores of a Java service. The keystore
# holds the domain's certificate (with its chain) and its key; the
# truststore, the CAs whose client certificates are accepted. Asks nothing.
#
# Roles (java-keystore.roles), both required; they propose
# @generate=hex(16):
#   KEYSTORE_PASSWORD    sensitive
#   TRUSTSTORE_PASSWORD  sensitive
#
# Settings:
#   WIZARD_JAVA_KEYSTORE_DIR     folder of the PKI for both stores (a
#                                service folder). No default: required
#   WIZARD_JAVA_KEYSTORE_FILE    keystore.p12
#   WIZARD_JAVA_TRUSTSTORE_FILE  truststore.p12
#   WIZARD_JAVA_KEYSTORE_ALIAS   server: alias of the certificate
#   WIZARD_JAVA_TRUSTSTORE_CAS   names of the CAs of the PKI to trust,
#                                separated by blanks. Empty: those of mtls
#                                (its CA for clients and the extra one)
#
# The truststore is made with "openssl pkcs12 -jdktrust" (OpenSSL 3.2 or
# later) or, without it, with keytool. A store is rewritten only if what
# it is made from changes (the certificates, the key, the alias) or it
# does not open with its password: next to each one, <store>.source keeps
# the digest of its sources, never anything derived from the password.
# The passwords reach openssl and keytool through the environment.
#
# Marks java-keystore (wizard_mark_changed) when a store is rewritten.
# renew rebuilds the keystore if tls-cert is marked. It follows tls,
# letsencrypt and mtls (wizard_follows): a partial run that may change the
# certificate or the CA for clients runs this step too.
#
# Helpers: none.
#
# Uses functions of tls (_tls_paths) and pki (_pki_tmp, _pki_show) that are
# not public: they ship together.

wizard_step_title "Almacenes de claves de Java"
wizard_requires pki tls
wizard_after tls letsencrypt mtls
wizard_follows tls letsencrypt mtls

: "${WIZARD_JAVA_KEYSTORE_DIR:=}"
: "${WIZARD_JAVA_KEYSTORE_FILE:=keystore.p12}"
: "${WIZARD_JAVA_TRUSTSTORE_FILE:=truststore.p12}"
: "${WIZARD_JAVA_KEYSTORE_ALIAS:=server}"
: "${WIZARD_JAVA_TRUSTSTORE_CAS:=}"

_java_keystore_settings() {
  local LC_ALL=C
  local name item
  local -a items=()
  if [[ -z "$WIZARD_JAVA_KEYSTORE_DIR" ]]; then
    wizard_fail "Falta WIZARD_JAVA_KEYSTORE_DIR en env.sh: la carpeta de la PKI donde van los almacenes de Java (p. ej. WIZARD_JAVA_KEYSTORE_DIR=\"ws\")."
  fi
  for name in WIZARD_JAVA_KEYSTORE_DIR WIZARD_JAVA_KEYSTORE_FILE WIZARD_JAVA_TRUSTSTORE_FILE WIZARD_JAVA_KEYSTORE_ALIAS; do
    if [[ ! "${!name}" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; then
      wizard_fail "$name debe ser un nombre (letras, cifras y _ . -), sin rutas."
    fi
  done
  if [[ "$WIZARD_JAVA_KEYSTORE_DIR" == "$WIZARD_PKI_CA_SUBDIR" || "$WIZARD_JAVA_KEYSTORE_DIR" == "$WIZARD_PKI_CLIENTS_SUBDIR" ]]; then
    wizard_fail "WIZARD_JAVA_KEYSTORE_DIR es una carpeta privada de la PKI; los almacenes van en la carpeta del servicio."
  fi
  if [[ "$WIZARD_JAVA_KEYSTORE_FILE" == "$WIZARD_JAVA_TRUSTSTORE_FILE" ]]; then
    wizard_fail "WIZARD_JAVA_KEYSTORE_FILE y WIZARD_JAVA_TRUSTSTORE_FILE deben ser ficheros distintos."
  fi
  read -r -a items <<< "$WIZARD_JAVA_TRUSTSTORE_CAS"
  for item in "${items[@]}"; do
    if [[ ! "$item" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; then
      wizard_fail "WIZARD_JAVA_TRUSTSTORE_CAS: «$item» no es el nombre de una CA de la PKI."
    fi
  done
  if (( ${#items[@]} == 0 )) && ! wizard_has_step mtls; then
    wizard_fail "WIZARD_JAVA_TRUSTSTORE_CAS está vacío y no está el paso mtls: di qué CA de la PKI van en el almacén de confianza."
  fi
}

# Does this openssl make Java truststores (pkcs12 -jdktrust, 3.2 or later)?
_java_keystore_jdktrust() {
  local help=""
  help="$(openssl pkcs12 -help 2>&1)" || true
  [[ "$help" == *-jdktrust* ]]
}

# Both passwords need a value: from @generate in the schema, or by hand.
# Returns: 1 if one is empty (the problem is printed)
_java_keystore_passwords() {
  local name failed=0
  for name in KEYSTORE_PASSWORD TRUSTSTORE_PASSWORD; do
    if [[ -z "${!name}" ]]; then
      wizard_error "$(wizard_var_name "$name") está vacía: ponle @generate=hex(16) en $WIZARD_SCHEMA o escríbela en $WIZARD_ENV_FILE."
      failed=1
    fi
  done
  return "$failed"
}

# The CAs of the truststore, as files of the PKI. Outputs: _JAVA_KEYSTORE_CA_FILES
_java_keystore_cas() {
  local dir name
  local -a names=()
  _JAVA_KEYSTORE_CA_FILES=()
  dir="$(pki_path "$WIZARD_PKI_CA_SUBDIR")"
  if [[ -n "$WIZARD_JAVA_TRUSTSTORE_CAS" ]]; then
    read -r -a names <<< "$WIZARD_JAVA_TRUSTSTORE_CAS"
  else
    names=("$WIZARD_MTLS_CA_NAME")
    if [[ -f "$dir/${WIZARD_MTLS_CA_NAME}_extra.crt" ]]; then
      names+=("${WIZARD_MTLS_CA_NAME}_extra")
    fi
  fi
  for name in "${names[@]}"; do
    _JAVA_KEYSTORE_CA_FILES+=("$dir/$name.crt")
  done
}

#######################################
# The digest of what a store is made from: its kind, and the name and
# content of each source file.
# Arguments: LABEL FILE...
# Outputs: REPLY
#######################################
_java_keystore_digest() {
  local file sum
  sum="$({
    printf 'wizard java-keystore 1\n%s\n' "$1"
    for file in "${@:2}"; do
      printf '%s\n' "${file##*/}"
      cat -- "$file"
    done
  } | sha256sum)"
  REPLY="${sum%% *}"
}

#######################################
# Does the store open with the password of the variable? openssl first;
# then keytool, for what this openssl cannot read (the PKCS12 of an old
# Java).
# Arguments: STORE VAR
#######################################
_java_keystore_opens() {
  local pass="${!2}"
  if _JAVA_KEYSTORE_PASS="$pass" openssl pkcs12 -in "$1" -noout -passin env:_JAVA_KEYSTORE_PASS > /dev/null 2>&1; then
    return 0
  fi
  command -v keytool > /dev/null 2>&1 \
    && _JAVA_KEYSTORE_PASS="$pass" keytool -list -storetype PKCS12 -keystore "$1" \
      -storepass:env _JAVA_KEYSTORE_PASS > /dev/null 2>&1
}

# Is the store made from DIGEST, and does it open? Arguments: STORE DIGEST VAR
_java_keystore_current() {
  local saved=""
  [[ -f "$1" && -f "$1.source" ]] || return 1
  IFS= read -r saved < "$1.source" || true
  [[ "$saved" == "$2" ]] && _java_keystore_opens "$1" "$3"
}

#######################################
# Runs a tool and shows what it says only if it fails.
# Arguments: COMMAND...
#######################################
_java_keystore_run() {
  local output line
  if ! output="$("$@" 2>&1)"; then
    wizard_error "$1 $2 ha fallado:"
    while IFS= read -r line; do
      printf '    %s\n' "$line" >&2
    done <<< "$output"
    wizard_fail "No se ha podido generar el almacén de Java."
  fi
}

# Puts a new store and its digest in place. Arguments: TMP STORE DIGEST
_java_keystore_install() {
  local source
  _pki_tmp "$(dirname -- "$2")"
  source="$REPLY"
  printf '%s\n' "$3" > "$source"
  pki_install_files "$1" "$2" "$source" "$2.source"
  rm -f -- "$1" "$source"
  wizard_mark_changed java-keystore
}

_java_keystore_build_keystore() {
  local dir store tmp digest
  _tls_paths
  if [[ ! -f "$_TLS_CERT" || ! -f "$_TLS_KEY" ]]; then
    wizard_fail "No está el certificado del dominio ($_TLS_CERT), con el que se hace el keystore: lo instala ./$(basename -- "$0") tls."
  fi
  pki_dir_ensure "$WIZARD_JAVA_KEYSTORE_DIR"
  dir="$(pki_path "$WIZARD_JAVA_KEYSTORE_DIR")"
  store="$dir/$WIZARD_JAVA_KEYSTORE_FILE"
  _java_keystore_digest "keystore $WIZARD_JAVA_KEYSTORE_ALIAS" "$_TLS_CERT" "$_TLS_KEY"
  digest="$REPLY"
  if _java_keystore_current "$store" "$digest" KEYSTORE_PASSWORD; then
    wizard_ok "Se mantiene $(_pki_show "$store"): está al día con el certificado del dominio."
    return 0
  fi
  _pki_tmp "$dir"
  tmp="$REPLY"
  _JAVA_KEYSTORE_PASS="$KEYSTORE_PASSWORD" _java_keystore_run openssl pkcs12 -export \
    -in "$_TLS_CERT" -inkey "$_TLS_KEY" -name "$WIZARD_JAVA_KEYSTORE_ALIAS" -out "$tmp" \
    -passout env:_JAVA_KEYSTORE_PASS
  _java_keystore_install "$tmp" "$store" "$digest"
  wizard_ok "Generado $(_pki_show "$store"), con el certificado del dominio."
}

_java_keystore_build_truststore() {
  local dir store tmp pem digest file name
  _java_keystore_cas
  for file in "${_JAVA_KEYSTORE_CA_FILES[@]}"; do
    if [[ ! -f "$file" ]]; then
      wizard_fail "No existe la CA $file, que va en el almacén de confianza (WIZARD_JAVA_TRUSTSTORE_CAS)."
    fi
  done
  pki_dir_ensure "$WIZARD_JAVA_KEYSTORE_DIR"
  dir="$(pki_path "$WIZARD_JAVA_KEYSTORE_DIR")"
  store="$dir/$WIZARD_JAVA_TRUSTSTORE_FILE"
  _java_keystore_digest truststore "${_JAVA_KEYSTORE_CA_FILES[@]}"
  digest="$REPLY"
  if _java_keystore_current "$store" "$digest" TRUSTSTORE_PASSWORD; then
    wizard_ok "Se mantiene $(_pki_show "$store"): está al día con sus CA."
    return 0
  fi
  _pki_tmp "$dir"
  tmp="$REPLY"
  if _java_keystore_jdktrust; then
    _pki_tmp "$dir"
    pem="$REPLY"
    for file in "${_JAVA_KEYSTORE_CA_FILES[@]}"; do
      cat -- "$file"
      printf '\n'
    done > "$pem"
    _JAVA_KEYSTORE_PASS="$TRUSTSTORE_PASSWORD" _java_keystore_run openssl pkcs12 -export -nokeys \
      -jdktrust anyExtendedKeyUsage -in "$pem" -out "$tmp" -passout env:_JAVA_KEYSTORE_PASS
    rm -f -- "$pem"
  else
    # keytool makes the store itself: the file must not exist.
    rm -f -- "$tmp"
    for file in "${_JAVA_KEYSTORE_CA_FILES[@]}"; do
      name="${file##*/}"
      _JAVA_KEYSTORE_PASS="$TRUSTSTORE_PASSWORD" _java_keystore_run keytool -importcert -noprompt \
        -alias "${name%.crt}" -file "$file" -keystore "$tmp" -storetype PKCS12 -storepass:env _JAVA_KEYSTORE_PASS
    done
  fi
  _java_keystore_install "$tmp" "$store" "$digest"
  wizard_ok "Generado $(_pki_show "$store"), con ${#_JAVA_KEYSTORE_CA_FILES[@]} CA."
}

java_keystore_preflight() {
  _java_keystore_settings
  if ! _java_keystore_jdktrust && ! command -v keytool > /dev/null 2>&1; then
    wizard_fail "Para el almacén de confianza de Java hace falta OpenSSL 3.2 o posterior (pkcs12 -jdktrust) o keytool, que viene con Java, y no hay ninguno de los dos."
  fi
}

java_keystore_summary() {
  # After the secrets are generated and before anything is saved.
  if ! _java_keystore_passwords; then
    wizard_fail "Faltan las contraseñas de los almacenes de Java. No se ha cambiado nada."
  fi
  wizard_summary_line "Almacenes Java" "$(pki_path "$WIZARD_JAVA_KEYSTORE_DIR")/{$WIZARD_JAVA_KEYSTORE_FILE,$WIZARD_JAVA_TRUSTSTORE_FILE}; se rehacen si cambia lo que llevan"
}

java_keystore_apply() {
  _java_keystore_settings
  if ! _java_keystore_passwords; then
    wizard_fail "Faltan las contraseñas de los almacenes de Java."
  fi
  _java_keystore_build_keystore
  _java_keystore_build_truststore
}

java_keystore_renew() {
  if ! wizard_is_changed tls-cert; then
    return 0
  fi
  _java_keystore_settings
  if ! _java_keystore_passwords; then
    wizard_fail "Faltan las contraseñas de los almacenes de Java."
  fi
  _java_keystore_build_keystore
}

#######################################
# For check: a store exists, opens with its password and is made from what
# it should be.
# Arguments: STORE DIGEST VAR WHAT
#######################################
_java_keystore_check_store() {
  local saved=""
  if [[ ! -f "$1" ]]; then
    wizard_error "Falta $1: lo genera ./$(basename -- "$0") java-keystore."
    return 1
  fi
  if ! _java_keystore_opens "$1" "$3"; then
    wizard_error "$1 no se abre con $(wizard_var_name "$3"): ./$(basename -- "$0") java-keystore lo rehace."
    return 1
  fi
  if [[ -f "$1.source" ]]; then
    IFS= read -r saved < "$1.source" || true
  fi
  if [[ "$saved" != "$2" ]]; then
    wizard_error "$1 no está al día con $4: ./$(basename -- "$0") java-keystore lo rehace."
    return 1
  fi
}

java_keystore_check() {
  local dir file failed=0
  _java_keystore_settings
  _java_keystore_passwords || return 1
  _tls_paths
  dir="$(pki_path "$WIZARD_JAVA_KEYSTORE_DIR")"
  # Without the domain's certificate, tls_check says so.
  if [[ -f "$_TLS_CERT" && -f "$_TLS_KEY" ]]; then
    _java_keystore_digest "keystore $WIZARD_JAVA_KEYSTORE_ALIAS" "$_TLS_CERT" "$_TLS_KEY"
    _java_keystore_check_store "$dir/$WIZARD_JAVA_KEYSTORE_FILE" "$REPLY" KEYSTORE_PASSWORD \
      "el certificado del dominio" || failed=1
  fi
  _java_keystore_cas
  for file in "${_JAVA_KEYSTORE_CA_FILES[@]}"; do
    if [[ ! -f "$file" ]]; then
      wizard_error "No existe la CA $file, que va en el almacén de confianza."
      return 1
    fi
  done
  _java_keystore_digest truststore "${_JAVA_KEYSTORE_CA_FILES[@]}"
  _java_keystore_check_store "$dir/$WIZARD_JAVA_TRUSTSTORE_FILE" "$REPLY" TRUSTSTORE_PASSWORD "sus CA" || failed=1
  return "$failed"
}
