# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module compose: Docker Compose. Asks nothing; it checks the machine, lets
# other steps turn profiles on and off and choose the compose files, and
# checks that the compose file and the .env agree.
#
# Roles (compose.roles). Neither is asked; a helper that needs one that is
# not linked fails and says so.
#   COMPOSE_PROFILES  profiles, separated by commas
#   COMPOSE_FILE      compose files, separated by colons
# Whatever the project calls them, they reach "docker compose" through the
# environment with the names Compose expects.
#
# Settings:
#   WIZARD_COMPOSE_MIN_DOCKER  minimum Docker Engine version, e.g. 28 or
#                              27.5 (empty: any)
#   WIZARD_COMPOSE_SCAN_FILES  compose files, separated by blanks, where to
#                              look for variables when "docker compose
#                              config --variables" is not available (empty:
#                              those of COMPOSE_FILE, or Compose's defaults)
#
# Helpers:
#   compose_profile_enable NAME   adds the profile, keeping the others
#   compose_profile_disable NAME  removes it, keeping the others
#   compose_profile_has NAME      is it on? (exact element)
#   compose_files_set FILE...     joins them with ":" (they must exist)
#   compose_service_running NAME  is that service running?
#   compose_run ARGS...           runs "docker compose ARGS" with the
#                                 project's .env, profiles and files

wizard_step_title "Docker Compose"
wizard_needs_command docker

: "${WIZARD_COMPOSE_MIN_DOCKER:=}"
: "${WIZARD_COMPOSE_SCAN_FILES:=}"

# A helper that needs a role fails if the project did not link it.
# Arguments: ROLE FUNCTION
_compose_need_role() {
  if ! wizard_role_bound "$1"; then
    wizard_fail "$2 necesita el papel $1 del módulo compose, y no está enlazado en $WIZARD_SCHEMA (./env.sh scaffold compose)."
  fi
}

_compose_check_profile_name() {
  local LC_ALL=C
  if [[ ! "${2-}" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]]; then
    wizard_fail "$1: «${2-}» no es un nombre de perfil válido (letras, cifras y _ . -)."
  fi
}

#######################################
# The profiles that are on, without blanks or empty elements.
# Outputs: _COMPOSE_PROFILE_LIST
#######################################
_compose_profiles() {
  local item
  local -a items=()
  _COMPOSE_PROFILE_LIST=()
  IFS=',' read -r -a items <<< "$COMPOSE_PROFILES"
  for item in "${items[@]}"; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    if [[ -n "$item" ]]; then
      _COMPOSE_PROFILE_LIST+=("$item")
    fi
  done
}

compose_profile_has() {
  local item
  _compose_need_role COMPOSE_PROFILES compose_profile_has
  _compose_check_profile_name compose_profile_has "${1-}"
  _compose_profiles
  for item in "${_COMPOSE_PROFILE_LIST[@]}"; do
    if [[ "$item" == "$1" ]]; then
      return 0
    fi
  done
  return 1
}

compose_profile_enable() {
  local joined
  _compose_need_role COMPOSE_PROFILES compose_profile_enable
  _compose_check_profile_name compose_profile_enable "${1-}"
  _compose_profiles
  if ! compose_profile_has "$1"; then
    _COMPOSE_PROFILE_LIST+=("$1")
  fi
  joined="$(IFS=,; printf '%s' "${_COMPOSE_PROFILE_LIST[*]}")"
  wizard_set COMPOSE_PROFILES "$joined"
}

compose_profile_disable() {
  local item joined
  local -a kept=()
  _compose_need_role COMPOSE_PROFILES compose_profile_disable
  _compose_check_profile_name compose_profile_disable "${1-}"
  _compose_profiles
  for item in "${_COMPOSE_PROFILE_LIST[@]}"; do
    if [[ "$item" != "$1" ]]; then
      kept+=("$item")
    fi
  done
  joined="$(IFS=,; printf '%s' "${kept[*]}")"
  wizard_set COMPOSE_PROFILES "$joined"
}

compose_files_set() {
  local file joined=""
  _compose_need_role COMPOSE_FILE compose_files_set
  if (( $# == 0 )); then
    wizard_fail "compose_files_set necesita al menos un fichero."
  fi
  for file in "$@"; do
    if [[ -z "$file" || "$file" == *:* ]]; then
      wizard_fail "compose_files_set: «$file» no es un nombre de fichero admitido."
    fi
    if [[ ! -f "$file" ]]; then
      wizard_fail "compose_files_set: no existe $file."
    fi
    joined+="${joined:+:}$file"
  done
  wizard_set COMPOSE_FILE "$joined"
}

#######################################
# Runs "docker compose" with the project's .env and with its profiles and
# files under the names Compose expects. The only place that runs it.
# Arguments: arguments of "docker compose"
#######################################
_compose_run() {
  local -a assignments=() options=()
  if wizard_role_bound COMPOSE_PROFILES; then
    assignments+=("COMPOSE_PROFILES=$COMPOSE_PROFILES")
  fi
  if wizard_role_bound COMPOSE_FILE && [[ -n "$COMPOSE_FILE" ]]; then
    assignments+=("COMPOSE_FILE=$COMPOSE_FILE")
  fi
  if [[ -f "$WIZARD_ENV_FILE" ]]; then
    options=(--env-file "$WIZARD_ENV_FILE")
  fi
  env "${assignments[@]}" docker compose "${options[@]}" "$@"
}

compose_run() {
  _compose_run "$@"
}

compose_service_running() {
  local services line
  if ! services="$(_compose_run ps --status running --services 2> /dev/null)"; then
    return 1
  fi
  while IFS= read -r line; do
    if [[ "$line" == "${1-}" ]]; then
      return 0
    fi
  done <<< "$services"
  return 1
}

#######################################
# Compares versions such as 28.0.1 or 27.5.1+dfsg, component by component.
# Arguments: HAVE WANT
# Returns: 0 if HAVE >= WANT
#######################################
_compose_version_at_least() {
  local LC_ALL=C
  local have="$1" want="$2" i a b
  local -a have_parts=() want_parts=()
  if [[ ! "$have" =~ ^([0-9]+(\.[0-9]+)*) ]]; then
    return 1
  fi
  IFS=. read -r -a have_parts <<< "${BASH_REMATCH[1]}"
  IFS=. read -r -a want_parts <<< "$want"
  for i in "${!want_parts[@]}"; do
    a=$(( 10#${have_parts[i]:-0} ))
    b=$(( 10#${want_parts[i]} ))
    if (( a != b )); then
      (( a > b ))
      return
    fi
  done
  return 0
}

compose_preflight() {
  local LC_ALL=C
  local version failed=0
  if ! docker compose version --short > /dev/null 2>&1; then
    wizard_error "Falta Docker Compose v2 («docker compose»)."
    failed=1
  fi
  if ! docker info > /dev/null 2>&1; then
    wizard_error "No hay acceso a Docker: ¿está en marcha? ¿Has cerrado la sesión después de entrar en el grupo docker?"
    failed=1
  elif [[ -n "$WIZARD_COMPOSE_MIN_DOCKER" ]]; then
    if [[ ! "$WIZARD_COMPOSE_MIN_DOCKER" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
      wizard_fail "WIZARD_COMPOSE_MIN_DOCKER debe ser una versión, como 28 o 27.5."
    fi
    version="$(docker version --format '{{.Server.Version}}' 2> /dev/null || true)"
    if ! _compose_version_at_least "$version" "$WIZARD_COMPOSE_MIN_DOCKER"; then
      wizard_error "Docker ${version:-de versión desconocida}: hace falta el $WIZARD_COMPOSE_MIN_DOCKER o posterior."
      failed=1
    fi
  fi
  if (( failed )); then
    wizard_fail "Instala o arregla lo que falta y vuelve a ejecutar ./$(basename -- "$0")."
  fi
}

#######################################
# The compose files where to look for variables by hand.
# Outputs: _COMPOSE_SCAN_LIST
#######################################
_compose_scan_files() {
  local file
  local -a candidates=()
  _COMPOSE_SCAN_LIST=()
  if [[ -n "$WIZARD_COMPOSE_SCAN_FILES" ]]; then
    read -r -a candidates <<< "$WIZARD_COMPOSE_SCAN_FILES"
  elif wizard_role_bound COMPOSE_FILE && [[ -n "$COMPOSE_FILE" ]]; then
    IFS=: read -r -a candidates <<< "$COMPOSE_FILE"
  else
    candidates=(compose.yaml compose.yml docker-compose.yaml docker-compose.yml
      compose.override.yaml compose.override.yml docker-compose.override.yaml docker-compose.override.yml)
  fi
  for file in "${candidates[@]}"; do
    if [[ -f "$file" ]]; then
      _COMPOSE_SCAN_LIST+=("$file")
    fi
  done
}

#######################################
# The variables the compose file uses: from "docker compose config
# --variables" if this version has it, from the files otherwise. "$$" is
# an escaped dollar, not a variable.
# Outputs: _COMPOSE_USED (names, each once)
#######################################
_compose_used_variables() {
  local LC_ALL=C
  local output line name file
  local -A seen=()
  _COMPOSE_USED=()
  if output="$(_compose_run config --variables 2> /dev/null)"; then
    while IFS= read -r line; do
      name="${line%%[[:space:]]*}"
      if [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && "$name" != NAME && -z "${seen[$name]-}" ]]; then
        seen[$name]=1
        _COMPOSE_USED+=("$name")
      fi
    done <<< "$output"
    return 0
  fi
  _compose_scan_files
  for file in "${_COMPOSE_SCAN_LIST[@]}"; do
    while IFS= read -r name; do
      name="${name#\$}"
      name="${name#\{}"
      if [[ -n "$name" && -z "${seen[$name]-}" ]]; then
        seen[$name]=1
        _COMPOSE_USED+=("$name")
      fi
    done < <(sed 's/\$\$//g' "$file" | grep -oE '\$\{?[A-Za-z_][A-Za-z0-9_]*' || true)
  done
}

#######################################
# Checks that Compose accepts the configuration with the .env, that every
# variable it uses is defined and declared in the schema, and tells which
# variables of the schema it does not use.
#######################################
compose_check() {
  local LC_ALL=C
  local output line key failed=0
  local re_unset='"([A-Za-z_][A-Za-z0-9_]*)\\?" variable is not set'
  local -A used=()
  local -a unused=()

  if ! output="$(_compose_run config --quiet 2>&1)"; then
    wizard_error "Docker Compose no acepta la configuración con $WIZARD_ENV_FILE:"
    while IFS= read -r line; do
      printf '    %s\n' "$line" >&2
    done <<< "$output"
    return 1
  fi
  while IFS= read -r line; do
    if [[ "$line" =~ $re_unset ]]; then
      wizard_error "El compose usa ${BASH_REMATCH[1]} y $WIZARD_ENV_FILE no la define."
      failed=1
    fi
  done <<< "$output"

  _compose_used_variables
  for key in "${_COMPOSE_USED[@]}"; do
    used[$key]=1
    # The keys of the schema are read from the core: this module ships with
    # it, in the same version (decisions.md, D33).
    if [[ -z "${_WIZARD_CODE[$key]+x}" ]]; then
      wizard_error "El compose usa $key, que no está en $WIZARD_SCHEMA."
      failed=1
    fi
  done
  for key in "${_WIZARD_VARS[@]}"; do
    if [[ -z "${used[$key]-}" && "${_WIZARD_CODE[$key]}" != COMPOSE_PROFILES \
      && "${_WIZARD_CODE[$key]}" != COMPOSE_FILE ]]; then
      unused+=("$key")
    fi
  done
  if (( failed )); then
    return 1
  fi
  wizard_ok "Docker Compose acepta la configuración y tiene definidas todas sus variables."
  if (( ${#unused[@]} > 0 )); then
    printf -v line '%s, ' "${unused[@]}"
    wizard_info "El compose no usa ${#unused[@]} variable(s) de $WIZARD_SCHEMA (la aplicación puede leerlas por otra vía): ${line%, }"
  fi
}
