# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/types: the closed list of value types of the schema (A5).
#
# A type is stored as a name plus normalized arguments:
#   number   ""  |  "min=5"  |  "max=480"  |  "min=5,max=480"
#   enum     "a,b,c"
#   others   ""
#
# Functions report through REPLY to avoid subshells: the parsed type, the
# reason of a failure (in Spanish, never including the value) or a result.

declare -ga _WIZARD_TYPE_NAMES=(string number boolean port publish domain url email timezone enum)
declare -g _WIZARD_TYPE_NAME="" _WIZARD_TYPE_ARGS=""

# Where time zones are looked up; tests point it to a fixture.
declare -g _WIZARD_ZONEINFO_DIR="${_WIZARD_ZONEINFO_DIR:-/usr/share/zoneinfo}"

#######################################
# Removes leading and trailing blanks.
# Arguments: TEXT
# Outputs: REPLY
#######################################
_wizard_trim() {
  REPLY="$1"
  REPLY="${REPLY#"${REPLY%%[![:space:]]*}"}"
  REPLY="${REPLY%"${REPLY##*[![:space:]]}"}"
}

#######################################
# Parses a type as written after @type=.
# Arguments: SPEC, e.g. "number(min=5, max=480)"
# Outputs: _WIZARD_TYPE_NAME and _WIZARD_TYPE_ARGS; on error, REPLY
# Returns: 1 if the type is not valid
#######################################
_wizard_type_parse() {
  local LC_ALL=C
  local spec="$1" name args="" has_args=0 known item
  local re_plain='^([a-z]+)$' re_call='^([a-z]+)\((.*)\)$'
  if [[ "$spec" =~ $re_plain ]]; then
    name="${BASH_REMATCH[1]}"
  elif [[ "$spec" =~ $re_call ]]; then
    name="${BASH_REMATCH[1]}"
    args="${BASH_REMATCH[2]}"
    has_args=1
  else
    REPLY="tipo mal escrito: «$spec»"
    return 1
  fi

  known=0
  for item in "${_WIZARD_TYPE_NAMES[@]}"; do
    if [[ "$item" == "$name" ]]; then known=1; fi
  done
  if (( ! known )); then
    REPLY="tipo desconocido: «$name» (tipos: ${_WIZARD_TYPE_NAMES[*]})"
    return 1
  fi

  case "$name" in
    number)
      _wizard_type_parse_number_args "$args" || return 1
      args="$REPLY"
      ;;
    enum)
      if (( ! has_args )); then
        REPLY="enum necesita sus valores: enum(a, b, c)"
        return 1
      fi
      _wizard_type_parse_enum_args "$args" || return 1
      args="$REPLY"
      ;;
    *)
      if (( has_args )); then
        REPLY="el tipo «$name» no admite argumentos"
        return 1
      fi
      ;;
  esac
  _WIZARD_TYPE_NAME="$name"
  _WIZARD_TYPE_ARGS="$args"
}

_wizard_type_parse_number_args() {
  local LC_ALL=C
  local args="$1" part min="" max=""
  local -a parts=()
  local re_limit='^(min|max)=(-?[0-9]{1,15})$'
  _wizard_trim "$args"
  if [[ -z "$REPLY" ]]; then
    REPLY=""
    return 0
  fi
  IFS=',' read -r -a parts <<< "$args"
  for part in "${parts[@]}"; do
    _wizard_trim "$part"
    if [[ ! "$REPLY" =~ $re_limit ]]; then
      REPLY="number solo admite min=N y max=M: «$REPLY»"
      return 1
    fi
    if [[ "${BASH_REMATCH[1]}" == min ]]; then
      if [[ -n "$min" ]]; then REPLY="min está repetido en number"; return 1; fi
      min="${BASH_REMATCH[2]}"
    else
      if [[ -n "$max" ]]; then REPLY="max está repetido en number"; return 1; fi
      max="${BASH_REMATCH[2]}"
    fi
  done
  if [[ -n "$min" && -n "$max" ]]; then
    _wizard_type_int "$min"; local min_n="$REPLY"
    _wizard_type_int "$max"; local max_n="$REPLY"
    if (( min_n > max_n )); then
      REPLY="en number, min ($min) es mayor que max ($max)"
      return 1
    fi
  fi
  REPLY=""
  if [[ -n "$min" ]]; then REPLY="min=$min"; fi
  if [[ -n "$max" ]]; then REPLY+="${REPLY:+,}max=$max"; fi
}

_wizard_type_parse_enum_args() {
  local LC_ALL=C
  local args="$1" part seen out=""
  local -a parts=() values=()
  local re_value='^[A-Za-z0-9_.:/@+-]+$'
  # A trailing comma would be dropped by read: reject it here.
  if [[ "$args" =~ ,[[:space:]]*$ ]]; then
    REPLY="enum tiene un valor vacío"
    return 1
  fi
  IFS=',' read -r -a parts <<< "$args"
  if (( ${#parts[@]} == 0 )); then
    REPLY="enum necesita al menos un valor"
    return 1
  fi
  for part in "${parts[@]}"; do
    _wizard_trim "$part"
    if [[ -z "$REPLY" ]]; then
      REPLY="enum tiene un valor vacío"
      return 1
    fi
    if [[ ! "$REPLY" =~ $re_value ]]; then
      REPLY="valor de enum no admitido: «$REPLY» (letras, cifras y _ . : / @ + -)"
      return 1
    fi
    for seen in "${values[@]}"; do
      if [[ "$seen" == "$REPLY" ]]; then
        REPLY="valor de enum repetido: «$REPLY»"
        return 1
      fi
    done
    values+=("$REPLY")
    out+="${out:+,}$REPLY"
  done
  REPLY="$out"
}

#######################################
# Converts a validated integer literal (optional sign, up to 15 digits) to
# a number bash can compute with: leading zeros are not octal.
# Arguments: LITERAL
# Outputs: REPLY
#######################################
_wizard_type_int() {
  local literal="$1" sign=""
  if [[ "$literal" == -* ]]; then
    sign="-"
    literal="${literal#-}"
  fi
  REPLY="$sign$(( 10#$literal ))"
}

#######################################
# Lists the values a closed type admits.
# Arguments: NAME ARGS
# Outputs: REPLY (comma separated); empty if the type is open
#######################################
_wizard_type_values() {
  case "$1" in
    boolean) REPLY="true,false" ;;
    enum) REPLY="$2" ;;
    *) REPLY="" ;;
  esac
}

#######################################
# Gives a value the canonical spelling of its type.
# Arguments: NAME VALUE
# Outputs: REPLY
#######################################
_wizard_type_normalize() {
  local LC_ALL=C
  case "$1" in
    domain) REPLY="${2,,}" ;;
    *) REPLY="$2" ;;
  esac
}

#######################################
# Validates a non-empty value. Empty values are the caller's business
# (@required).
# Arguments: NAME ARGS VALUE
# Outputs: on failure, REPLY with the reason (never the value)
# Returns: 1 if the value does not match the type
#######################################
_wizard_type_check() {
  local LC_ALL=C
  local name="$1" args="$2" value="$3"
  if [[ "$value" == *$'\n'* || "$value" == *$'\r'* ]]; then
    REPLY="ocupa más de una línea"
    return 1
  fi
  case "$name" in
    string) return 0 ;;
    number) _wizard_type_check_number "$args" "$value" ;;
    boolean)
      if [[ "$value" != true && "$value" != false ]]; then
        REPLY="debe ser true o false"
        return 1
      fi
      ;;
    port) _wizard_type_check_port "$value" ;;
    publish) _wizard_type_check_publish "$value" ;;
    domain) _wizard_type_check_domain "$value" ;;
    url) _wizard_type_check_url "$value" ;;
    email) _wizard_type_check_email "$value" ;;
    timezone) _wizard_type_check_timezone "$value" ;;
    enum) _wizard_type_check_enum "$args" "$value" ;;
    *)
      REPLY="tipo desconocido: «$name»"
      return 1
      ;;
  esac
}

_wizard_type_check_number() {
  local args="$1" value="$2" part number limit
  local -a parts=()
  local re_int='^-?[0-9]{1,15}$'
  if [[ ! "$value" =~ $re_int ]]; then
    REPLY="debe ser un número entero"
    return 1
  fi
  _wizard_type_int "$value"
  number="$REPLY"
  IFS=',' read -r -a parts <<< "$args"
  for part in "${parts[@]}"; do
    _wizard_type_int "${part#*=}"
    limit="$REPLY"
    if [[ "$part" == min=* ]] && (( number < limit )); then
      REPLY="debe ser mayor o igual que $limit"
      return 1
    fi
    if [[ "$part" == max=* ]] && (( number > limit )); then
      REPLY="debe ser menor o igual que $limit"
      return 1
    fi
  done
}

_wizard_type_is_port() {
  local re_port='^[0-9]{1,5}$'
  [[ "$1" =~ $re_port ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

_wizard_type_check_port() {
  if ! _wizard_type_is_port "$1"; then
    REPLY="debe ser un puerto entre 1 y 65535"
    return 1
  fi
}

_wizard_type_check_publish() {
  local value="$1" port ip="" octet
  local -a octets=()
  local re_ip='^[0-9]{1,3}(\.[0-9]{1,3}){3}$'
  REPLY="debe ser un puerto o IP:puerto (p. ej. 443 o 192.168.1.10:443)"
  port="${value##*:}"
  if [[ "$value" == *:* ]]; then
    ip="${value%:*}"
    if [[ ! "$ip" =~ $re_ip ]]; then return 1; fi
    IFS='.' read -r -a octets <<< "$ip"
    for octet in "${octets[@]}"; do
      if (( 10#$octet > 255 )); then return 1; fi
    done
  fi
  _wizard_type_is_port "$port" || return 1
}

_wizard_type_check_domain() {
  local value="$1"
  local re_label='[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?'
  local re_domain="^${re_label}(\\.${re_label})*\$"
  if (( ${#value} > 253 )) || [[ ! "$value" =~ $re_domain ]]; then
    REPLY="debe ser un nombre de dominio (p. ej. portal.tuorganismo.es)"
    return 1
  fi
}

_wizard_type_check_url() {
  local value="$1"
  local re_url='^https?://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?([/?#][^[:space:]]*)?$'
  if [[ ! "$value" =~ $re_url ]]; then
    REPLY="debe ser una URL que empiece por http:// o https://"
    return 1
  fi
}

# The part before "@" is whatever the mail system accepts: only blanks, a
# second "@" and non-ASCII characters are ruled out. The part after it is
# a domain with at least two labels.
_wizard_type_check_email() {
  local value="$1"
  local re_label='[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?'
  local re_email="^[^[:space:]@]+@${re_label}(\\.${re_label})+\$"
  if [[ "$value" == *[![:ascii:]]* || ! "$value" =~ $re_email ]]; then
    REPLY="debe ser una dirección de correo (solo ASCII)"
    return 1
  fi
}

_wizard_type_check_timezone() {
  local value="$1"
  local re_zone='^[A-Za-z_]+(/[A-Za-z0-9_+-]+){1,2}$'
  # UTC needs no zone data: it is valid on any machine, with or without a
  # zone database.
  if [[ "$value" == UTC ]]; then
    return 0
  fi
  if [[ ! "$value" =~ $re_zone ]]; then
    REPLY="debe ser UTC o una zona horaria Región/Ciudad (p. ej. Europe/Madrid)"
    return 1
  fi
  if [[ -d "$_WIZARD_ZONEINFO_DIR" && ! -f "$_WIZARD_ZONEINFO_DIR/$value" ]]; then
    REPLY="no es una zona horaria que conozca este equipo ($_WIZARD_ZONEINFO_DIR)"
    return 1
  fi
}

_wizard_type_check_enum() {
  local args="$1" value="$2" item
  local -a items=()
  IFS=',' read -r -a items <<< "$args"
  for item in "${items[@]}"; do
    if [[ "$item" == "$value" ]]; then return 0; fi
  done
  REPLY="debe ser uno de: ${args//,/, }"
  return 1
}

#######################################
# Writes a type as it reads in a schema.
# Arguments: NAME ARGS
# Outputs: REPLY, e.g. "number(min=5, max=480)"
#######################################
_wizard_type_format() {
  if [[ -n "$2" ]]; then
    REPLY="$1(${2//,/, })"
  else
    REPLY="$1"
  fi
}

#######################################
# Describes a type for people, as a line of .env.example. Closed types
# (boolean, enum) are described by the caller with their stored values.
# Arguments: NAME ARGS
# Outputs: REPLY; empty if there is nothing to say
#######################################
_wizard_type_describe() {
  local name="$1" args="$2" min="" max="" part
  local -a parts=()
  REPLY=""
  case "$name" in
    number)
      IFS=',' read -r -a parts <<< "$args"
      for part in "${parts[@]}"; do
        if [[ "$part" == min=* ]]; then min="${part#min=}"; fi
        if [[ "$part" == max=* ]]; then max="${part#max=}"; fi
      done
      if [[ -n "$min" && -n "$max" ]]; then
        REPLY="Número entre $min y $max"
      elif [[ -n "$min" ]]; then
        REPLY="Número mayor o igual que $min"
      elif [[ -n "$max" ]]; then
        REPLY="Número menor o igual que $max"
      else
        REPLY="Número entero"
      fi
      ;;
    port) REPLY="Puerto: de 1 a 65535" ;;
    publish) REPLY="Puerto publicado: puerto o IP:puerto" ;;
    domain) REPLY="Nombre de dominio" ;;
    url) REPLY="URL: http:// o https://" ;;
    email) REPLY="Dirección de correo" ;;
    timezone) REPLY="Zona horaria: Región/Ciudad o UTC" ;;
  esac
}
