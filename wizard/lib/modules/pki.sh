# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module pki: the folder for what does not go in the .env (the keys and
# certificates of the certificate authorities, the domain's certificate,
# the certificates of the services) and the functions that create, keep,
# replace and check what is in it.
#
# Roles (pki.roles), both computed:
#   PKI_DIR    absolute path of the folder
#   CERTS_GID  group of the folder: the containers read certificates with it
#
# Layout (the names come from the settings):
#   PKI_DIR/           750, group CERTS_GID, never the group of root
#     ca/              700, files 600: the CAs. Never mounted in a container
#     public/          750, files 640, group CERTS_GID: the domain's certificate
#     clients/         700, files 600: client certificates to hand out
#     <name>/          folders of services, made with pki_dir_ensure
#     .backup/<date>/  700: what was replaced; the WIZARD_BACKUPS most recent
# A file takes the mode of its folder: 640 and group CERTS_GID where the
# group may read, 600 in a private folder.
#
# Settings:
#   WIZARD_PKI_DIR             ../pki, relative to the project
#   WIZARD_PKI_CA_SUBDIR       ca
#   WIZARD_PKI_PUBLIC_SUBDIR   public
#   WIZARD_PKI_CLIENTS_SUBDIR  clients
#   WIZARD_PKI_ORGANIZATION    O= of every certificate (the project's name)
#   WIZARD_PKI_CA_DAYS         3650
#   WIZARD_PKI_CERT_DAYS       825
#   WIZARD_PKI_CA_BITS         4096
#   WIZARD_PKI_KEY_BITS        2048
#   WIZARD_PKI_RENEW_DAYS      30: a certificate with fewer days left is
#                              renewed, and check warns about it
#
# Helpers. Paths are absolute or relative to PKI_DIR, and always inside it.
# Those that write work only while applying or renewing, create the layout
# if it is missing and keep a copy of what they replace.
#   pki_path [NAME]                     prints PKI_DIR, or NAME inside it
#   pki_dir_ensure NAME [--private]     a folder of a service
#   pki_ca_ensure NAME CN               creates the CA if it is missing
#   pki_issue CA (BASENAME | --cert FILE --key FILE) --cn CN
#     (--server | --client) [--san LIST] [--days N] [--force]
#                                       key and certificate signed by the CA
#                                       (BASENAME.crt and BASENAME.key);
#                                       REPLY: issued or kept
#   pki_is_current CA (BASENAME | --cert FILE --key FILE) --cn CN
#     (--server | --client) [--san LIST]
#                                       would pki_issue keep what there is?
#   pki_install_files SRC DEST [SRC DEST]...
#                                       copies files into the PKI, all at
#                                       once; REPLY: how many were replaced
#   pki_publish_ca CA DEST              copies the CA's public certificate
#   pki_validate_pair CERT KEY [DOMAIN] errors and warnings of a certificate
#                                       and its key; REPLY: the first error
#   pki_fingerprint CERT                SHA-256, lowercase, without colons
#   pki_days_left CERT                  days until it expires (rounded)

wizard_step_title "Certificados (PKI)"
wizard_needs_command openssl

: "${WIZARD_PKI_DIR:=../pki}"
: "${WIZARD_PKI_CA_SUBDIR:=ca}"
: "${WIZARD_PKI_PUBLIC_SUBDIR:=public}"
: "${WIZARD_PKI_CLIENTS_SUBDIR:=clients}"
# The project's name is read from the core: this module ships with it.
: "${WIZARD_PKI_ORGANIZATION:=$_WIZARD_PROJECT_NAME}"
: "${WIZARD_PKI_CA_DAYS:=3650}"
: "${WIZARD_PKI_CERT_DAYS:=825}"
: "${WIZARD_PKI_CA_BITS:=4096}"
: "${WIZARD_PKI_KEY_BITS:=2048}"
: "${WIZARD_PKI_RENEW_DAYS:=30}"

# --- Settings and paths -----------------------------------------------------------

_pki_settings() {
  local LC_ALL=C
  local name value
  if [[ -n "${_PKI_SETTINGS_OK-}" ]]; then
    return 0
  fi
  if [[ -z "$WIZARD_PKI_DIR" || "$WIZARD_PKI_DIR" == *$'\n'* ]]; then
    wizard_fail "WIZARD_PKI_DIR debe ser la ruta de la carpeta de la PKI."
  fi
  for name in WIZARD_PKI_CA_SUBDIR WIZARD_PKI_PUBLIC_SUBDIR WIZARD_PKI_CLIENTS_SUBDIR; do
    if [[ ! "${!name}" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; then
      wizard_fail "$name debe ser el nombre de una carpeta (letras, cifras y _ . -), sin rutas."
    fi
  done
  if [[ "$WIZARD_PKI_CA_SUBDIR" == "$WIZARD_PKI_PUBLIC_SUBDIR" || "$WIZARD_PKI_CA_SUBDIR" == "$WIZARD_PKI_CLIENTS_SUBDIR" \
    || "$WIZARD_PKI_PUBLIC_SUBDIR" == "$WIZARD_PKI_CLIENTS_SUBDIR" ]]; then
    wizard_fail "WIZARD_PKI_CA_SUBDIR, WIZARD_PKI_PUBLIC_SUBDIR y WIZARD_PKI_CLIENTS_SUBDIR deben ser carpetas distintas."
  fi
  for name in WIZARD_PKI_CA_DAYS WIZARD_PKI_CERT_DAYS; do
    if [[ ! "${!name}" =~ ^[1-9][0-9]{0,4}$ ]]; then
      wizard_fail "$name debe ser un número de días."
    fi
  done
  if [[ ! "$WIZARD_PKI_RENEW_DAYS" =~ ^[0-9]{1,4}$ ]]; then
    wizard_fail "WIZARD_PKI_RENEW_DAYS debe ser un número de días."
  fi
  for name in WIZARD_PKI_CA_BITS WIZARD_PKI_KEY_BITS; do
    value="${!name}"
    if [[ ! "$value" =~ ^[0-9]{4,5}$ ]] || (( 10#$value < 2048 )); then
      wizard_fail "$name debe ser un tamaño de clave RSA de 2048 bits o más."
    fi
  done
  if [[ "$WIZARD_PKI_ORGANIZATION" == *[[:cntrl:]]* ]]; then
    wizard_fail "WIZARD_PKI_ORGANIZATION ocupa una sola línea."
  fi
  _PKI_SETTINGS_OK=1
}

# The folder, from WIZARD_PKI_DIR. Outputs: REPLY
_pki_root() {
  if [[ -z "${_PKI_ROOT-}" ]]; then
    _pki_settings
    _PKI_ROOT="$(realpath -m -- "$WIZARD_PKI_DIR")"
  fi
  REPLY="$_PKI_ROOT"
}

pki_path() {
  _pki_root
  if [[ -n "${1-}" ]]; then
    printf '%s/%s\n' "$REPLY" "$1"
  else
    printf '%s\n' "$REPLY"
  fi
}

# A path for a helper: absolute, or relative to the folder; never outside it
# nor among the copies. Arguments: FUNCTION PATH. Outputs: REPLY
_pki_resolve() {
  local fn="$1" path="${2-}"
  if [[ -z "$path" || "$path" == *$'\n'* ]]; then
    wizard_fail "$fn: falta la ruta de un fichero."
  fi
  _pki_root
  if [[ "$path" != /* ]]; then
    path="$REPLY/$path"
  fi
  path="$(realpath -m -- "$path")"
  if [[ "$path" != "$REPLY"/* || "$path" == "$REPLY/.backup" || "$path" == "$REPLY"/.backup/* ]]; then
    wizard_fail "$fn: ${2-} queda fuera de la carpeta de la PKI ($REPLY)."
  fi
  REPLY="$path"
}

# For messages: the path inside the folder.
_pki_show() { printf '%s\n' "${1#"$_PKI_ROOT"/}"; }

_pki_check_name() {
  local LC_ALL=C
  if [[ ! "${2-}" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; then
    wizard_fail "$1: «${2-}» no es un nombre válido (letras, cifras y _ . -)."
  fi
}

# The phase is read from the core, as wizard_install_file does.
_pki_writing() {
  if [[ "$_WIZARD_PHASE" != apply && "$_WIZARD_PHASE" != renew ]]; then
    wizard_fail "$1 solo se puede usar al aplicar o al renovar (paso «$_WIZARD_CURRENT_STEP»)."
  fi
}

# Permission bits, without setuid, setgid or sticky. Outputs: REPLY
_pki_mode_of() {
  local mode
  mode="$(stat -c %a -- "$1")"
  REPLY=$(( 8#$mode & 8#777 ))
}

# --- The folder and its permissions ---------------------------------------------------

#######################################
# The group of the folder goes to the containers: never root's, and one the
# installer belongs to, or the certificates could not be given that group.
# Arguments: FOLDER GID
#######################################
_pki_check_group() {
  local root="$1" gid="$2" id
  if [[ "$gid" == 0 ]]; then
    wizard_fail "$root es del grupo root, y ese grupo se daría a los contenedores para leer los certificados. Dale un grupo propio (sudo chgrp <grupo> '$root'; ver el README) y vuelve a ejecutar."
  fi
  if [[ "$(id -u)" == 0 ]]; then
    return 0
  fi
  for id in $(id -G); do
    if [[ "$id" == "$gid" ]]; then
      return 0
    fi
  done
  wizard_fail "$root es del grupo $gid y no perteneces a él: sin él no se les puede dar ese grupo a los certificados. sudo usermod -aG <grupo> $(id -un), cierra la sesión, vuelve a entrar y repite."
}

#######################################
# Inside the project, git must ignore the folder, or the keys would end up
# in the repository. Without git it cannot be checked: a warning.
# Arguments: FOLDER
#######################################
_pki_check_repo() {
  local root="$1" rel dir
  if ! wizard_path_in_repo "$root"; then
    return 0
  fi
  if command -v git > /dev/null 2>&1; then
    if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
      return 0
    fi
    rel="$(realpath -m --relative-to=. -- "$root")"
    if git check-ignore -q --no-index -- "$rel/.wizard-probe"; then
      return 0
    fi
    wizard_fail "La carpeta de la PKI ($root) está dentro del proyecto y git no la ignora: las claves acabarían en el repositorio. Añade «/$rel/» a .gitignore o ponla fuera del proyecto (WIZARD_PKI_DIR)."
  fi
  dir="$PWD"
  while [[ "$dir" != / ]]; do
    if [[ -e "$dir/.git" ]]; then
      wizard_warn "La carpeta de la PKI ($root) está dentro del proyecto y no hay git para comprobar que lo ignora: asegúrate de que está en .gitignore."
      return 0
    fi
    dir="$(dirname -- "$dir")"
  done
}

# Creates a folder of the layout, or fixes its mode and group.
# Arguments: NAME [private]
_pki_mkdir() {
  local dir="$_PKI_ROOT/$1"
  if [[ ! -d "$dir" ]]; then
    mkdir -- "$dir" || wizard_fail "No se puede crear $dir."
  fi
  if [[ "${2-}" == private ]]; then
    chmod 700 -- "$dir"
  else
    chmod 750 -- "$dir"
    chgrp -- "$_PKI_GID" "$dir"
  fi
}

#######################################
# The folder and its fixed subfolders, with their permissions, and the two
# roles. Every helper that writes starts here; it is done once per run.
#######################################
_pki_layout_ensure() {
  local root gid
  if [[ -n "${_PKI_LAYOUT_DONE-}" ]]; then
    return 0
  fi
  _pki_root
  root="$REPLY"
  if [[ ! -d "$root" ]]; then
    mkdir -p -- "$root" || wizard_fail "No se puede crear $root."
    wizard_ok "Creada la carpeta de la PKI: $root"
  fi
  gid="$(stat -c %g -- "$root")"
  _pki_check_group "$root" "$gid"
  chmod 750 -- "$root"
  _PKI_GID="$gid"
  wizard_set PKI_DIR "$root"
  wizard_set CERTS_GID "$gid"
  _PKI_LAYOUT_DONE=1
  _pki_mkdir "$WIZARD_PKI_CA_SUBDIR" private
  _pki_mkdir "$WIZARD_PKI_PUBLIC_SUBDIR"
  _pki_mkdir "$WIZARD_PKI_CLIENTS_SUBDIR" private
}

# A file takes the mode of its folder. Arguments: FILE
_pki_set_mode() {
  _pki_mode_of "$(dirname -- "$1")"
  if (( REPLY & 8#040 )); then
    chmod 640 -- "$1"
    chgrp -- "$_PKI_GID" "$1"
  else
    chmod 600 -- "$1"
  fi
}

#######################################
# A temporary file in DIR, removed when the run ends if it is still there.
# The list of temporary files is the core's: this module ships with it.
# Arguments: DIR
# Outputs: REPLY
#######################################
_pki_tmp() {
  REPLY="$(mktemp "$1/.wizard.XXXXXX")" || wizard_fail "No se puede escribir en $1."
  _WIZARD_TMP_FILES+=("$REPLY")
}

#######################################
# The folder for the copies of this run, .backup/<date>; only the
# WIZARD_BACKUPS most recent are kept: they hold keys.
# Outputs: REPLY
#######################################
_pki_backup_dir() {
  local LC_ALL=C
  local base stamp dir n=1 old
  local -a copies=()
  if [[ -n "${_PKI_BACKUP_DIR-}" ]]; then
    REPLY="$_PKI_BACKUP_DIR"
    return 0
  fi
  base="$_PKI_ROOT/.backup"
  mkdir -p -- "$base"
  chmod 700 -- "$base"
  stamp="$(date +%Y%m%d-%H%M%S)"
  dir="$base/$stamp"
  while [[ -e "$dir" ]]; do
    n=$(( n + 1 ))
    dir="$base/$stamp-$n"
  done
  mkdir -- "$dir"
  chmod 700 -- "$dir"
  _PKI_BACKUP_DIR="$dir"
  # The date in the name gives the order.
  copies=("$base"/*/)
  if (( ${#copies[@]} > WIZARD_BACKUPS )); then
    for old in "${copies[@]:0:${#copies[@]}-WIZARD_BACKUPS}"; do
      rm -rf -- "${old%/}"
    done
  fi
  REPLY="$dir"
}

# Keeps a copy of a file about to be replaced. Arguments: FILE
_pki_backup() {
  local rel
  if (( WIZARD_BACKUPS == 0 )) || [[ ! -f "$1" ]]; then
    return 0
  fi
  _pki_backup_dir
  rel="${1#"$_PKI_ROOT"/}"
  mkdir -p -- "$REPLY/$(dirname -- "$rel")"
  cp -p -- "$1" "$REPLY/$rel"
}

#######################################
# Puts temporary files in their place: first a copy of what they replace,
# then one rename each, in the same folder. Ready files go in together, so
# a key and its certificate are replaced at once or not at all.
# Arguments: TMP DEST [TMP DEST]...
#######################################
_pki_commit() {
  local -a pairs=("$@")
  local i
  for (( i = 1; i < ${#pairs[@]}; i += 2 )); do
    _pki_backup "${pairs[i]}"
  done
  for (( i = 0; i < ${#pairs[@]}; i += 2 )); do
    mv -f -- "${pairs[i]}" "${pairs[i + 1]}"
  done
}

pki_dir_ensure() {
  local name="${1-}" private=""
  _pki_writing pki_dir_ensure
  if (( $# > 2 )); then
    wizard_fail "pki_dir_ensure: demasiados argumentos."
  fi
  case "${2-}" in
    --private) private=private ;;
    "") ;;
    *) wizard_fail "pki_dir_ensure: opción desconocida: $2" ;;
  esac
  _pki_check_name pki_dir_ensure "$name"
  _pki_layout_ensure
  if [[ -z "$private" ]] && [[ "$name" == "$WIZARD_PKI_CA_SUBDIR" || "$name" == "$WIZARD_PKI_CLIENTS_SUBDIR" ]]; then
    wizard_fail "pki_dir_ensure: $name es una carpeta privada de la PKI."
  fi
  _pki_mkdir "$name" "$private"
}

pki_install_files() {
  local src dest dir tmp
  local -a commit=()
  _pki_writing pki_install_files
  if (( $# < 2 || $# % 2 != 0 )); then
    wizard_fail "pki_install_files necesita parejas de origen y destino."
  fi
  _pki_layout_ensure
  while (( $# > 0 )); do
    src="$1"
    _pki_resolve pki_install_files "$2"
    dest="$REPLY"
    shift 2
    if [[ ! -f "$src" || ! -r "$src" ]]; then
      wizard_fail "pki_install_files: no existe o no se puede leer $src."
    fi
    dir="$(dirname -- "$dest")"
    if [[ ! -d "$dir" ]]; then
      wizard_fail "pki_install_files: no existe la carpeta $dir (se crea con pki_dir_ensure)."
    fi
    if [[ -f "$dest" && "$(sha256sum < "$src")" == "$(sha256sum < "$dest")" ]]; then
      _pki_set_mode "$dest"
      continue
    fi
    _pki_tmp "$dir"
    tmp="$REPLY"
    cp -- "$src" "$tmp"
    _pki_set_mode "$tmp"
    commit+=("$tmp" "$dest")
  done
  if (( ${#commit[@]} > 0 )); then
    _pki_commit "${commit[@]}"
  fi
  REPLY=$(( ${#commit[@]} / 2 ))
}

# --- Certificates ---------------------------------------------------------------------

#######################################
# Runs openssl and shows what it says only if it fails.
# Arguments: arguments of openssl
#######################################
_pki_openssl() {
  local output line
  if ! output="$(openssl "$@" 2>&1)"; then
    wizard_error "openssl $1 ha fallado:"
    while IFS= read -r line; do
      printf '    %s\n' "$line" >&2
    done <<< "$output"
    wizard_fail "No se ha podido generar el certificado."
  fi
}

# Without the system's openssl.cnf: the request and the extensions of a CA.
_pki_write_config() {
  printf '%s\n' '[req]' 'distinguished_name = dn' '[dn]' '[ca]' \
    'basicConstraints = critical, CA:TRUE, pathlen:0' \
    'keyUsage = critical, keyCertSign, cRLSign' \
    'subjectKeyIdentifier = hash' > "$1"
}

# The subject of a certificate for -subj. Arguments: CN. Outputs: REPLY
_pki_subject() {
  local org="$WIZARD_PKI_ORGANIZATION" cn="$1"
  org="${org//\\/\\\\}"
  org="${org//\//\\/}"
  cn="${cn//\\/\\\\}"
  cn="${cn//\//\\/}"
  if [[ -n "$org" ]]; then
    REPLY="/O=$org/CN=$cn"
  else
    REPLY="/CN=$cn"
  fi
}

_pki_is_ipv4() {
  local LC_ALL=C
  local part
  if [[ ! "${1-}" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
    return 1
  fi
  for part in "${BASH_REMATCH[@]:1}"; do
    if (( 10#$part > 255 )); then
      return 1
    fi
  done
}

# Sorts and joins with commas, each item once. Outputs: REPLY
_pki_sort_join() {
  local LC_ALL=C
  local item i
  local -a sorted=()
  for item in "$@"; do
    for (( i = 0; i < ${#sorted[@]}; i++ )); do
      if [[ "${sorted[i]}" == "$item" ]]; then
        continue 2
      fi
      if [[ "$item" < "${sorted[i]}" ]]; then
        break
      fi
    done
    sorted=("${sorted[@]:0:i}" "$item" "${sorted[@]:i}")
  done
  local IFS=,
  REPLY="${sorted[*]}"
}

#######################################
# The alternative names a certificate is asked for: DNS:name, IP:address or
# a bare item, which is an IP if it looks like one. A server certificate
# without --san gets its CN, if it is a name or an address.
# Arguments: FUNCTION LIST (separated by commas or blanks)
# Outputs: REPLY, sorted, as in the subjectAltName extension
#######################################
_pki_parse_sans() {
  local LC_ALL=C
  local fn="$1" item value
  local -a items=() names=()
  local re_dns='^(\*\.)?[a-z0-9]([a-z0-9.-]*[a-z0-9])?$'
  read -r -a items <<< "${2//,/ }"
  if (( ${#items[@]} == 0 )) && [[ "$_PKI_ARG_USAGE" == server ]]; then
    if _pki_is_ipv4 "$_PKI_ARG_CN" || [[ "${_PKI_ARG_CN,,}" =~ $re_dns ]]; then
      items=("$_PKI_ARG_CN")
    fi
  fi
  for item in "${items[@]}"; do
    case "$item" in
      IP:* | ip:*) value="${item#*:}" ;;
      DNS:* | dns:*) value="${item#*:}" ;;
      *) value="$item" ;;
    esac
    if [[ "$item" != [Dd][Nn][Ss]:* ]] && _pki_is_ipv4 "$value"; then
      names+=("IP:$value")
    elif [[ "$item" != [Ii][Pp]:* && "${value,,}" =~ $re_dns ]]; then
      names+=("DNS:${value,,}")
    else
      wizard_fail "$fn: --san: «$item» no es un nombre ni una dirección IPv4."
    fi
  done
  _pki_sort_join "${names[@]}"
}

#######################################
# Reads the arguments of pki_issue and pki_is_current.
# Arguments: FUNCTION CA [BASENAME] OPTIONS...
# Outputs: _PKI_ARG_CA, _PKI_ARG_CERT, _PKI_ARG_KEY, _PKI_ARG_CN,
#   _PKI_ARG_USAGE (server or client), _PKI_ARG_SANS, _PKI_ARG_DAYS,
#   _PKI_ARG_FORCE
#######################################
_pki_cert_args() {
  local LC_ALL=C
  local fn="$1" base="" cert="" key="" san="" days="$WIZARD_PKI_CERT_DAYS"
  shift
  _PKI_ARG_CA="${1-}"
  shift || true
  _PKI_ARG_CN=""
  _PKI_ARG_USAGE=""
  _PKI_ARG_FORCE=0
  if (( $# > 0 )) && [[ "$1" != --* ]]; then
    base="$1"
    shift
  fi
  while (( $# > 0 )); do
    case "$1" in
      --cert | --key | --cn | --san | --days)
        if (( $# < 2 )); then
          wizard_fail "$fn: $1 necesita un valor."
        fi
        case "$1" in
          --cert) cert="$2" ;;
          --key) key="$2" ;;
          --cn) _PKI_ARG_CN="$2" ;;
          --san) san="$2" ;;
          --days)
            if [[ "$fn" != pki_issue ]]; then
              wizard_fail "$fn: opción desconocida: $1"
            fi
            days="$2"
            ;;
        esac
        shift 2
        ;;
      --server | --client)
        if [[ -n "$_PKI_ARG_USAGE" ]]; then
          wizard_fail "$fn: --server y --client son incompatibles."
        fi
        _PKI_ARG_USAGE="${1#--}"
        shift
        ;;
      --force)
        if [[ "$fn" != pki_issue ]]; then
          wizard_fail "$fn: opción desconocida: $1"
        fi
        _PKI_ARG_FORCE=1
        shift
        ;;
      *) wizard_fail "$fn: opción desconocida: $1" ;;
    esac
  done
  _pki_check_name "$fn" "$_PKI_ARG_CA"
  if [[ -n "$base" ]]; then
    if [[ -n "$cert$key" ]]; then
      wizard_fail "$fn: o BASENAME, o --cert y --key; no las dos cosas."
    fi
    _pki_resolve "$fn" "$base"
    cert="$REPLY.crt"
    key="$REPLY.key"
  elif [[ -n "$cert" && -n "$key" ]]; then
    _pki_resolve "$fn" "$cert"
    cert="$REPLY"
    _pki_resolve "$fn" "$key"
    key="$REPLY"
    if [[ "$cert" == "$key" ]]; then
      wizard_fail "$fn: el certificado y la clave no pueden ir en el mismo fichero."
    fi
  else
    wizard_fail "$fn: falta dónde dejar el certificado: BASENAME, o --cert y --key."
  fi
  _PKI_ARG_CERT="$cert"
  _PKI_ARG_KEY="$key"
  if [[ -z "$_PKI_ARG_CN" || "$_PKI_ARG_CN" == *[[:cntrl:]]* ]]; then
    wizard_fail "$fn: falta --cn, el nombre del certificado, en una línea."
  fi
  if [[ -z "$_PKI_ARG_USAGE" ]]; then
    wizard_fail "$fn: falta --server o --client."
  fi
  if [[ ! "$days" =~ ^[1-9][0-9]{0,4}$ ]]; then
    wizard_fail "$fn: --days debe ser un número de días."
  fi
  _PKI_ARG_DAYS="$days"
  _pki_parse_sans "$fn" "$san"
  _PKI_ARG_SANS="$REPLY"
}

# Does the key belong to the certificate? A key with a password does not
# count. Arguments: CERT KEY
_pki_pair_matches() {
  local from_cert from_key
  from_cert="$(openssl x509 -noout -pubkey -in "$1" 2> /dev/null)" || return 1
  from_key="$(openssl pkey -pubout -passin pass: -in "$2" 2> /dev/null)" || return 1
  [[ -n "$from_cert" && "$from_cert" == "$from_key" ]]
}

# Is the certificate valid for that name or address? Arguments: CERT HOST
_pki_has_host() {
  local output
  if _pki_is_ipv4 "$2"; then
    output="$(openssl x509 -noout -checkip "$2" -in "$1" 2> /dev/null)" || return 1
  else
    output="$(openssl x509 -noout -checkhost "$2" -in "$1" 2> /dev/null)" || return 1
  fi
  [[ "$output" == *"does match"* ]]
}

# Does it expire within that many days? Arguments: CERT DAYS
_pki_expires_within() {
  ! openssl x509 -noout -checkend "$(( $2 * 86400 ))" -in "$1" > /dev/null 2>&1
}

#######################################
# What a certificate says about itself.
# Arguments: CERT
# Outputs: _PKI_CN, _PKI_SANS (as _pki_parse_sans writes them) and
#   _PKI_USAGE (server, client, server,client or empty)
# Returns: 1 if it is not a certificate
#######################################
_pki_inspect() {
  local LC_ALL=C
  local text line item next="" server=0 client=0
  local -a items=() names=()
  local re_cn='^[[:space:]]+commonName[[:space:]]+= (.*)$'
  _PKI_CN=""
  _PKI_SANS=""
  _PKI_USAGE=""
  text="$(openssl x509 -noout -subject -nameopt multiline,utf8,-esc_msb -in "$1" 2> /dev/null)" || return 1
  while IFS= read -r line; do
    if [[ "$line" =~ $re_cn ]]; then
      _PKI_CN="${BASH_REMATCH[1]}"
    fi
  done <<< "$text"
  text="$(openssl x509 -noout -text -in "$1" 2> /dev/null)" || return 1
  while IFS= read -r line; do
    case "$next" in
      san)
        IFS=',' read -r -a items <<< "$line"
        for item in "${items[@]}"; do
          item="${item#"${item%%[![:space:]]*}"}"
          item="${item%"${item##*[![:space:]]}"}"
          case "$item" in
            DNS:*)
              item="${item#DNS:}"
              names+=("DNS:${item,,}")
              ;;
            "IP Address:"*) names+=("IP:${item#IP Address:}") ;;
            *) names+=("$item") ;;
          esac
        done
        ;;
      eku)
        if [[ "$line" == *"TLS Web Server Authentication"* ]]; then server=1; fi
        if [[ "$line" == *"TLS Web Client Authentication"* ]]; then client=1; fi
        ;;
    esac
    next=""
    case "$line" in
      *"X509v3 Subject Alternative Name:"*) next=san ;;
      *"X509v3 Extended Key Usage:"*) next=eku ;;
    esac
  done <<< "$text"
  if (( server && client )); then
    _PKI_USAGE="server,client"
  elif (( server )); then
    _PKI_USAGE=server
  elif (( client )); then
    _PKI_USAGE=client
  fi
  _pki_sort_join "${names[@]}"
  _PKI_SANS="$REPLY"
}

#######################################
# Would the certificate in _PKI_ARG_* be kept? It must be signed by that
# CA, match its key, CN, alternative names and use, and have more than
# WIZARD_PKI_RENEW_DAYS left.
#######################################
_pki_current() {
  local ca_crt="$_PKI_ROOT/$WIZARD_PKI_CA_SUBDIR/$_PKI_ARG_CA.crt"
  [[ -f "$_PKI_ARG_CERT" && -f "$_PKI_ARG_KEY" && -f "$ca_crt" ]] || return 1
  ! _pki_expires_within "$_PKI_ARG_CERT" "$WIZARD_PKI_RENEW_DAYS" || return 1
  openssl verify -CAfile "$ca_crt" "$_PKI_ARG_CERT" > /dev/null 2>&1 || return 1
  _pki_inspect "$_PKI_ARG_CERT" || return 1
  [[ "$_PKI_CN" == "$_PKI_ARG_CN" && "$_PKI_USAGE" == "$_PKI_ARG_USAGE" && "$_PKI_SANS" == "$_PKI_ARG_SANS" ]] \
    || return 1
  _pki_pair_matches "$_PKI_ARG_CERT" "$_PKI_ARG_KEY"
}

pki_ca_ensure() {
  local name="${1-}" cn="${2-}" dir key crt tmp_key tmp_crt config missing
  _pki_writing pki_ca_ensure
  _pki_check_name pki_ca_ensure "$name"
  if [[ -z "$cn" || "$cn" == *[[:cntrl:]]* ]]; then
    wizard_fail "pki_ca_ensure: falta el nombre (CN) de la CA, en una línea."
  fi
  _pki_layout_ensure
  dir="$_PKI_ROOT/$WIZARD_PKI_CA_SUBDIR"
  key="$dir/$name.key"
  crt="$dir/$name.crt"
  if [[ -f "$key" && -f "$crt" ]]; then
    if ! _pki_pair_matches "$crt" "$key"; then
      wizard_fail "La CA «$name» está dañada: $key no es la clave de $crt. Apártalas y vuelve a ejecutar; los certificados que firmó dejarán de valer."
    fi
    wizard_ok "Se reutiliza la CA «$name»."
    REPLY=kept
    return 0
  fi
  if [[ -e "$key" || -e "$crt" ]]; then
    missing="$key"
    if [[ -e "$key" ]]; then
      missing="$crt"
    fi
    wizard_fail "La CA «$name» está incompleta: falta $missing. Aparta lo que queda y vuelve a ejecutar; los certificados que firmó dejarán de valer."
  fi
  wizard_info "Generando la CA «$name»…"
  _pki_tmp "$dir"
  tmp_key="$REPLY"
  _pki_tmp "$dir"
  tmp_crt="$REPLY"
  _pki_tmp "$dir"
  config="$REPLY"
  _pki_write_config "$config"
  _pki_subject "$cn"
  _pki_openssl genrsa -out "$tmp_key" "$WIZARD_PKI_CA_BITS"
  _pki_openssl req -x509 -new -utf8 -sha256 -key "$tmp_key" -days "$WIZARD_PKI_CA_DAYS" -subj "$REPLY" \
    -config "$config" -extensions ca -out "$tmp_crt"
  rm -f -- "$config"
  chmod 600 -- "$tmp_key" "$tmp_crt"
  _pki_commit "$tmp_key" "$key" "$tmp_crt" "$crt"
  wizard_ok "CA «$name» creada ($WIZARD_PKI_CA_DAYS días), en $dir."
  REPLY=created
}

pki_is_current() {
  _pki_cert_args pki_is_current "$@"
  _pki_current
}

pki_issue() {
  local ca_dir ca_crt ca_key dir name tmp_key tmp_csr tmp_crt config ext
  _pki_writing pki_issue
  _pki_cert_args pki_issue "$@"
  _pki_layout_ensure
  ca_dir="$_PKI_ROOT/$WIZARD_PKI_CA_SUBDIR"
  ca_crt="$ca_dir/$_PKI_ARG_CA.crt"
  ca_key="$ca_dir/$_PKI_ARG_CA.key"
  if [[ ! -f "$ca_crt" || ! -f "$ca_key" ]]; then
    wizard_fail "pki_issue: no existe la CA «$_PKI_ARG_CA» (se crea con pki_ca_ensure)."
  fi
  for dir in "$(dirname -- "$_PKI_ARG_CERT")" "$(dirname -- "$_PKI_ARG_KEY")"; do
    if [[ ! -d "$dir" ]]; then
      wizard_fail "pki_issue: no existe la carpeta $dir (se crea con pki_dir_ensure)."
    fi
  done
  name="$(_pki_show "$_PKI_ARG_CERT")"
  if (( ! _PKI_ARG_FORCE )) && _pki_current; then
    _pki_set_mode "$_PKI_ARG_KEY"
    _pki_set_mode "$_PKI_ARG_CERT"
    wizard_ok "Se mantiene $name: sigue valiendo ($(pki_days_left "$_PKI_ARG_CERT") días)."
    REPLY=kept
    return 0
  fi

  dir="$(dirname -- "$_PKI_ARG_KEY")"
  _pki_tmp "$dir"
  tmp_key="$REPLY"
  _pki_tmp "$dir"
  tmp_csr="$REPLY"
  _pki_tmp "$dir"
  config="$REPLY"
  _pki_tmp "$dir"
  ext="$REPLY"
  _pki_tmp "$(dirname -- "$_PKI_ARG_CERT")"
  tmp_crt="$REPLY"
  _pki_write_config "$config"
  {
    echo 'basicConstraints = CA:FALSE'
    echo 'subjectKeyIdentifier = hash'
    echo 'authorityKeyIdentifier = keyid, issuer'
    if [[ "$_PKI_ARG_USAGE" == server ]]; then
      echo 'keyUsage = critical, digitalSignature, keyEncipherment'
      echo 'extendedKeyUsage = serverAuth'
    else
      echo 'keyUsage = critical, digitalSignature'
      echo 'extendedKeyUsage = clientAuth'
    fi
    if [[ -n "$_PKI_ARG_SANS" ]]; then
      echo "subjectAltName = $_PKI_ARG_SANS"
    fi
  } > "$ext"
  _pki_openssl genrsa -out "$tmp_key" "$WIZARD_PKI_KEY_BITS"
  _pki_subject "$_PKI_ARG_CN"
  _pki_openssl req -new -utf8 -key "$tmp_key" -subj "$REPLY" -config "$config" -out "$tmp_csr"
  _pki_openssl x509 -req -sha256 -in "$tmp_csr" -CA "$ca_crt" -CAkey "$ca_key" \
    -set_serial "0x$(wizard_generate hex 16)" -days "$_PKI_ARG_DAYS" -extfile "$ext" -out "$tmp_crt"
  rm -f -- "$tmp_csr" "$config" "$ext"
  _pki_set_mode "$tmp_key"
  _pki_set_mode "$tmp_crt"
  _pki_commit "$tmp_key" "$_PKI_ARG_KEY" "$tmp_crt" "$_PKI_ARG_CERT"
  wizard_ok "Emitido $name, firmado por la CA «$_PKI_ARG_CA» ($_PKI_ARG_DAYS días)."
  REPLY=issued
}

pki_publish_ca() {
  local ca="${1-}" crt
  _pki_writing pki_publish_ca
  if (( $# != 2 )); then
    wizard_fail "pki_publish_ca necesita la CA y el destino."
  fi
  _pki_check_name pki_publish_ca "$ca"
  _pki_root
  crt="$REPLY/$WIZARD_PKI_CA_SUBDIR/$ca.crt"
  if [[ ! -f "$crt" ]]; then
    wizard_fail "pki_publish_ca: no existe la CA «$ca» (se crea con pki_ca_ensure)."
  fi
  pki_install_files "$crt" "$2"
}

pki_validate_pair() {
  local cert="${1-}" key="${2-}" domain="${3-}" message count
  local -a errors=() warnings=()
  if ! openssl x509 -noout -in "$cert" > /dev/null 2>&1; then
    errors+=("$cert no es un certificado en formato PEM")
  else
    if grep -q -- 'ENCRYPTED' "$key" 2> /dev/null; then
      errors+=("la clave $key está protegida con contraseña, y hace falta sin ella")
    elif ! _pki_pair_matches "$cert" "$key"; then
      if openssl pkey -noout -passin pass: -in "$key" > /dev/null 2>&1; then
        errors+=("la clave $key no es la del certificado")
      else
        errors+=("$key no es una clave privada en formato PEM sin contraseña")
      fi
    fi
    if _pki_expires_within "$cert" 0; then
      errors+=("el certificado ha caducado")
    elif _pki_expires_within "$cert" "$WIZARD_PKI_RENEW_DAYS"; then
      warnings+=("el certificado caduca en $(pki_days_left "$cert") días")
    fi
    if [[ -n "$domain" ]] && ! _pki_has_host "$cert" "$domain"; then
      warnings+=("el certificado no incluye $domain entre sus nombres: el navegador avisará")
    fi
    count="$(grep -c -- 'BEGIN CERTIFICATE' "$cert" || true)"
    if (( count < 2 )); then
      warnings+=("el fichero solo trae un certificado: si lo emite una CA intermedia, añade los intermedios detrás (la cadena)")
    fi
  fi
  for message in "${errors[@]}"; do
    wizard_error "${message^}."
  done
  for message in "${warnings[@]}"; do
    wizard_warn "${message^}."
  done
  REPLY="${errors[0]-}"
  (( ${#errors[@]} == 0 ))
}

pki_fingerprint() {
  local line
  line="$(openssl x509 -noout -fingerprint -sha256 -in "${1-}" 2> /dev/null)" \
    || wizard_fail "pki_fingerprint: ${1-} no es un certificado en formato PEM."
  line="${line#*=}"
  line="${line//:/}"
  printf '%s\n' "${line,,}"
}

pki_days_left() {
  local line end now left
  line="$(openssl x509 -noout -enddate -in "${1-}" 2> /dev/null)" \
    || wizard_fail "pki_days_left: ${1-} no es un certificado en formato PEM."
  end="$(date -u -d "${line#*=}" +%s)"
  now="$(date -u +%s)"
  left=$(( end - now ))
  # Rounded to the nearest day: a certificate issued for 10 days has 10 left.
  if (( left < 0 )); then
    printf '%d\n' $(( -((43200 - left) / 86400) ))
  else
    printf '%d\n' $(( (left + 43200) / 86400 ))
  fi
}

# --- Phases ----------------------------------------------------------------------------

pki_preflight() {
  local root ancestor
  _pki_root
  root="$REPLY"
  _pki_check_repo "$root"
  if [[ -d "$root" ]]; then
    _pki_check_group "$root" "$(stat -c %g -- "$root")"
    return 0
  fi
  if [[ -e "$root" ]]; then
    wizard_fail "$root no es una carpeta: la PKI va en una carpeta (WIZARD_PKI_DIR)."
  fi
  ancestor="$(dirname -- "$root")"
  while [[ ! -e "$ancestor" ]]; do
    ancestor="$(dirname -- "$ancestor")"
  done
  if [[ ! -d "$ancestor" || ! -w "$ancestor" ]]; then
    wizard_fail "No existe $root y no se puede crear: no se puede escribir en $ancestor. Créala con el grupo de los certificados (ver el README) y vuelve a ejecutar."
  fi
}

pki_summary() {
  _pki_root
  if [[ -d "$REPLY" ]]; then
    wizard_summary_line "PKI" "$REPLY (grupo $(stat -c %g -- "$REPLY"))"
  else
    wizard_summary_line "PKI" "$REPLY (se crea al guardar)"
  fi
}

pki_apply() {
  _pki_layout_ensure
}

# For check: the expiry of a certificate. Arguments: FILE
_pki_check_expiry() {
  if ! grep -q -- 'BEGIN CERTIFICATE' "$1" 2> /dev/null; then
    return 0
  fi
  if _pki_expires_within "$1" 0; then
    wizard_error "$1 ha caducado."
    return 1
  fi
  if _pki_expires_within "$1" "$WIZARD_PKI_RENEW_DAYS"; then
    wizard_warn "$1 caduca en $(pki_days_left "$1") días: hay que renovarlo (./$(basename -- "$0") renew renueva lo que emite el asistente)."
  fi
}

#######################################
# For check: nobody else may read anything in the folder, the CAs are only
# for the installer, and every certificate is in date. The copies apart.
# Arguments: FOLDER
# Returns: 1 if something fails
#######################################
_pki_check_tree() {
  local entry failed=0
  for entry in "$1"/* "$1"/.[!.]*; do
    if [[ ! -e "$entry" || "$entry" == "$_PKI_ROOT/.backup" ]]; then
      continue
    fi
    _pki_mode_of "$entry"
    if (( REPLY & 8#007 )); then
      wizard_error "$entry: otros usuarios tienen permisos; se quitan con chmod o-rwx."
      failed=1
    fi
    if [[ -d "$entry" && ! -L "$entry" ]]; then
      _pki_check_tree "$entry" || failed=1
    elif [[ -f "$entry" ]]; then
      _pki_check_expiry "$entry" || failed=1
    fi
  done
  return "$failed"
}

pki_check() {
  local root gid dir entry failed=0
  _pki_root
  root="$REPLY"
  if [[ ! -d "$root" ]]; then
    wizard_error "No existe la carpeta de la PKI ($root): la crea ./$(basename -- "$0") pki."
    return 1
  fi
  gid="$(stat -c %g -- "$root")"
  if wizard_role_bound PKI_DIR && [[ "$PKI_DIR" != "$root" ]]; then
    wizard_error "$(wizard_var_name PKI_DIR) dice $PKI_DIR, pero la PKI está en $root (WIZARD_PKI_DIR): vuelve a ejecutar ./$(basename -- "$0") pki."
    failed=1
  fi
  if wizard_role_bound CERTS_GID && [[ "$CERTS_GID" != "$gid" ]]; then
    wizard_error "$(wizard_var_name CERTS_GID) vale $CERTS_GID, pero $root es del grupo $gid: vuelve a ejecutar ./$(basename -- "$0") pki."
    failed=1
  fi
  if [[ "$gid" == 0 ]]; then
    wizard_error "$root es del grupo root, y ese grupo se daría a los contenedores: dale un grupo propio (ver el README)."
    failed=1
  fi
  _pki_mode_of "$root"
  if (( REPLY & 8#007 )); then
    wizard_error "$root: otros usuarios tienen permisos; se quitan con chmod o-rwx."
    failed=1
  fi
  for dir in "$WIZARD_PKI_CA_SUBDIR" "$WIZARD_PKI_CLIENTS_SUBDIR"; do
    if [[ ! -d "$root/$dir" ]]; then
      continue
    fi
    _pki_mode_of "$root/$dir"
    if (( REPLY & 8#077 )); then
      wizard_error "$root/$dir solo puede abrirla quien instala: chmod 700 '$root/$dir'."
      failed=1
    fi
    for entry in "$root/$dir"/*; do
      if [[ -f "$entry" ]]; then
        _pki_mode_of "$entry"
        if (( REPLY & 8#077 )); then
          wizard_error "$entry solo puede leerlo quien instala: chmod 600 '$entry'."
          failed=1
        fi
      fi
    done
  done
  dir="$root/$WIZARD_PKI_PUBLIC_SUBDIR"
  if [[ -d "$dir" && "$(stat -c %g -- "$dir")" != "$gid" ]]; then
    wizard_error "$dir debe ser del grupo $gid, el de la PKI: vuelve a ejecutar ./$(basename -- "$0") pki."
    failed=1
  fi
  _pki_check_tree "$root" || failed=1
  return "$failed"
}
