# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/secrets: generators of secret values (A8). Generating a secret is a
# general action, so it lives in the core; the tool behind it is named in
# one place only, _wizard_secrets_random_hex, and every generator derives
# its value from those bytes with plain bash. Generated values never
# contain quotes or blanks, so they are always safe inside the single
# quotes of the .env.

declare -ga _WIZARD_SECRET_KINDS=(hex base64 urlsafe password digits readable)
declare -g _WIZARD_SECRET_KIND="" _WIZARD_SECRET_SIZE=""
declare -g _WIZARD_SECRET_MAX_SIZE=1024

# Keys of the variables whose value was generated in this run.
declare -ga _WIZARD_GENERATED=()

#######################################
# Parses a generator as written after @generate=.
# Arguments: SPEC, e.g. "hex(32)"
# Outputs: _WIZARD_SECRET_KIND and _WIZARD_SECRET_SIZE; on error, REPLY
# Returns: 1 if the generator is not valid
#######################################
_wizard_secrets_parse() {
  local LC_ALL=C
  local spec="$1"
  local re_spec='^([a-z0-9]+)\(([0-9]{1,6})\)$'
  if [[ ! "$spec" =~ $re_spec ]]; then
    REPLY="generador mal escrito: «$spec» (se escribe tipo(n), p. ej. hex(32))"
    return 1
  fi
  local kind="${BASH_REMATCH[1]}" size="${BASH_REMATCH[2]}"
  _wizard_secrets_validate "$kind" "$size" || return 1
  _WIZARD_SECRET_KIND="$kind"
  _WIZARD_SECRET_SIZE="$(( 10#$size ))"
}

_wizard_secrets_validate() {
  local LC_ALL=C
  local kind="$1" size="$2" item known=0
  local re_size='^[0-9]{1,6}$'
  for item in "${_WIZARD_SECRET_KINDS[@]}"; do
    if [[ "$item" == "$kind" ]]; then known=1; fi
  done
  if (( ! known )); then
    REPLY="generador desconocido: «$kind» (generadores: ${_WIZARD_SECRET_KINDS[*]})"
    return 1
  fi
  if [[ ! "$size" =~ $re_size ]] || (( 10#$size < 1 || 10#$size > _WIZARD_SECRET_MAX_SIZE )); then
    REPLY="el tamaño de $kind debe estar entre 1 y $_WIZARD_SECRET_MAX_SIZE"
    return 1
  fi
}

#######################################
# The single source of randomness of wizard: N random bytes, in hexadecimal.
# This is the only place of the core that names the tool that provides them.
# Arguments: BYTES
# Outputs: REPLY (2 * BYTES lowercase hexadecimal characters)
# Returns: 1 if the bytes could not be obtained
#######################################
_wizard_secrets_random_hex() {
  local LC_ALL=C
  local bytes="$1"
  local re_hex='^[0-9a-f]+$'
  REPLY="$(openssl rand -hex "$bytes")" || return 1
  [[ "$REPLY" =~ $re_hex ]] && (( ${#REPLY} == bytes * 2 ))
}

#######################################
# Encodes bytes given in hexadecimal as standard base64 (RFC 4648), with
# padding.
# Arguments: HEX
# Outputs: REPLY
#######################################
_wizard_secrets_hex_to_base64() {
  local hex="$1" out="" group
  local alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  while (( ${#hex} >= 6 )); do
    group=$(( 16#${hex:0:6} ))
    hex="${hex:6}"
    out+="${alphabet:group >> 18 & 63:1}${alphabet:group >> 12 & 63:1}"
    out+="${alphabet:group >> 6 & 63:1}${alphabet:group & 63:1}"
  done
  if (( ${#hex} == 4 )); then
    group=$(( 16#$hex << 8 ))
    out+="${alphabet:group >> 18 & 63:1}${alphabet:group >> 12 & 63:1}${alphabet:group >> 6 & 63:1}="
  elif (( ${#hex} == 2 )); then
    group=$(( 16#$hex << 16 ))
    out+="${alphabet:group >> 18 & 63:1}${alphabet:group >> 12 & 63:1}=="
  fi
  REPLY="$out"
}

#######################################
# Draws characters uniformly from an alphabet (rejection sampling over
# random bytes, so there is no modulo bias).
# Arguments: ALPHABET COUNT
# Outputs: REPLY
# Returns: 1 if the random bytes could not be obtained
#######################################
_wizard_secrets_pick() {
  local alphabet="$1" count="$2" out="" hex byte
  local size=${#alphabet}
  local limit=$(( 256 - 256 % size ))
  while (( ${#out} < count )); do
    _wizard_secrets_random_hex $(( count - ${#out} + 4 )) || return 1
    hex="$REPLY"
    while [[ -n "$hex" ]] && (( ${#out} < count )); do
      byte=$(( 16#${hex:0:2} ))
      hex="${hex:2}"
      if (( byte < limit )); then
        out+="${alphabet:byte % size:1}"
      fi
    done
  done
  REPLY="$out"
}

#######################################
# Generates a value without a subshell.
# Arguments: KIND SIZE (already validated)
# Outputs: REPLY
# Returns: 1 if the random bytes could not be obtained
#######################################
_wizard_secrets_make() {
  local kind="$1" size="$2" first chunk rest
  case "$kind" in
    hex)
      _wizard_secrets_random_hex "$size" || return 1
      ;;
    base64)
      _wizard_secrets_random_hex "$size" || return 1
      _wizard_secrets_hex_to_base64 "$REPLY"
      ;;
    urlsafe)
      _wizard_secrets_random_hex "$size" || return 1
      _wizard_secrets_hex_to_base64 "$REPLY"
      REPLY="${REPLY//+/-}"
      REPLY="${REPLY//\//_}"
      REPLY="${REPLY//=/}"
      ;;
    password)
      _wizard_secrets_pick "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789" "$size" || return 1
      ;;
    digits)
      _wizard_secrets_pick "123456789" 1 || return 1
      first="$REPLY"
      REPLY=""
      if (( size > 1 )); then
        _wizard_secrets_pick "0123456789" $(( size - 1 )) || return 1
      fi
      REPLY="$first$REPLY"
      ;;
    readable)
      _wizard_secrets_pick "abcdefghjkmnpqrstuvwxyz23456789" "$size" || return 1
      rest="$REPLY"
      REPLY=""
      while [[ -n "$rest" ]]; do
        chunk="${rest:0:5}"
        rest="${rest:5}"
        REPLY+="${REPLY:+-}$chunk"
      done
      ;;
  esac
  [[ -n "$REPLY" ]]
}

#######################################
# Prints a new secret value.
# Arguments: KIND N (see A8: hex, base64, urlsafe, password, digits, readable)
#######################################
wizard_generate() {
  local kind="${1-}" size="${2-}"
  if ! _wizard_secrets_validate "$kind" "$size"; then
    wizard_fail "wizard_generate: $REPLY."
  fi
  if ! _wizard_secrets_make "$kind" "$(( 10#$size ))"; then
    wizard_fail "wizard_generate: no se han podido obtener bytes aleatorios."
  fi
  printf '%s\n' "$REPLY"
}

#######################################
# Generates in memory every @generate variable that is empty. Existing
# values are kept: repeating a run never changes a secret.
# Outputs: _WIZARD_GENERATED (keys of the variables generated now)
#######################################
_wizard_secrets_fill() {
  local key code spec
  _WIZARD_GENERATED=()
  for key in "${_WIZARD_VARS[@]}"; do
    spec="${_WIZARD_ATTR[var.$key.generate]-}"
    if [[ -z "$spec" ]]; then continue; fi
    code="${_WIZARD_CODE[$key]}"
    if [[ -n "${!code-}" ]]; then continue; fi
    if ! _wizard_secrets_make "${spec%%:*}" "${spec##*:}"; then
      wizard_fail "No se ha podido generar $key: no se han podido obtener bytes aleatorios."
    fi
    printf -v "$code" '%s' "$REPLY"
    _WIZARD_GENERATED+=("$key")
  done
}
