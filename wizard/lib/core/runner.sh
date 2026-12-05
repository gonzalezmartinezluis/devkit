# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/runner: the cycle of a run (A7). Two halves: everything up to the
# summary happens in memory; nothing changes on disk until the installer
# confirms.

declare -g _WIZARD_DRY_RUN=0
declare -g _WIZARD_REGENERATE=""         # "", "all" or a list of keys
declare -ga _WIZARD_REQUESTED_STEPS=()   # the steps of this run
declare -g _WIZARD_NEXT_STEP=""
declare -g _WIZARD_SECRETS_KEPT=0
declare -g _WIZARD_LOCK_FD=""
declare -g _WIZARD_SAVED=0

#######################################
# Says, for an error message, whether anything may have changed on disk.
# Outputs: REPLY
#######################################
_wizard_runner_note() {
  if (( _WIZARD_SAVED )); then
    REPLY="$WIZARD_ENV_FILE ya estaba guardado."
    return 0
  fi
  case "$_WIZARD_PHASE" in
    apply | renew)
      REPLY="Estaba en curso el paso «$_WIZARD_CURRENT_STEP»: puede haber cambios a medias."
      ;;
    write) REPLY="Se estaba escribiendo $WIZARD_ENV_FILE; el anterior sigue en su sitio o en su copia." ;;
    *) REPLY="No se ha cambiado nada." ;;
  esac
}

# ERR trap. A failure inside $(...) is the business of whoever called it.
_wizard_runner_on_error() {
  local code="$1" file="$2" line="$3"
  if (( BASH_SUBSHELL > 0 )); then
    return 0
  fi
  _wizard_runner_note
  wizard_error "Error inesperado en ${file##*/}:$line (código $code). $REPLY"
  exit "$code"
}

_wizard_runner_on_interrupt() {
  printf '\n'
  _wizard_runner_note
  wizard_error "Cancelado. $REPLY"
  exit 130
}

_wizard_runner_traps() {
  trap '_wizard_runner_on_error "$?" "${BASH_SOURCE[0]}" "$LINENO"' ERR
  trap '_wizard_runner_on_interrupt' INT
  trap '_wizard_cleanup' EXIT
}

#######################################
# Allows a single run at a time over the same .env. The lock is on the
# directory of the .env, so it leaves no file behind, and lasts until the
# process ends.
#######################################
_wizard_runner_lock() {
  local dir
  if ! command -v flock > /dev/null 2>&1; then
    return 0
  fi
  dir="$(dirname -- "$WIZARD_ENV_FILE")"
  if [[ ! -d "$dir" ]]; then
    return 0
  fi
  exec {_WIZARD_LOCK_FD}< "$dir"
  if ! flock -n "$_WIZARD_LOCK_FD"; then
    wizard_fail "Hay otra ejecución de $(_wizard_cli_script) en curso sobre $WIZARD_ENV_FILE."
  fi
}

#######################################
# Loads everything a run works with: defaults, the .env and the migrations
# (steps 4 and 5).
#######################################
_wizard_runner_load_state() {
  _wizard_schema_apply_defaults
  _wizard_envfile_load
  if (( _WIZARD_ENV_EXISTS )); then
    _WIZARD_NEW_INSTALL=0
  else
    _WIZARD_NEW_INSTALL=1
  fi
  _wizard_migrations_load
}

_wizard_runner_banner() {
  if (( _WIZARD_PARTIAL )); then
    printf '%s%s · configuración%s\n' "$_WIZARD_C_CYAN" "$_WIZARD_PROJECT_NAME" "$_WIZARD_C_RESET"
  else
    printf '%s=================================================================%s\n' "$_WIZARD_C_CYAN" "$_WIZARD_C_RESET"
    printf '%s %s · asistente de instalación%s\n' "$_WIZARD_C_CYAN" "$_WIZARD_PROJECT_NAME" "$_WIZARD_C_RESET"
    printf '%s=================================================================%s\n' "$_WIZARD_C_CYAN" "$_WIZARD_C_RESET"
  fi
  if (( _WIZARD_INTERACTIVE )); then
    printf 'Enter acepta lo que va entre corchetes; «-» deja vacío un dato opcional.\n'
  fi
}

#######################################
# Says which steps a partial run added (wizard_follows) and why.
#######################################
_wizard_runner_followers_notice() {
  local step name why last
  for step in "${_WIZARD_REQUESTED_STEPS[@]}"; do
    why="${_WIZARD_FOLLOWED[$step]-}"
    if [[ -z "$why" ]]; then
      continue
    fi
    name="«$step»"
    if [[ "${_WIZARD_STEP_TITLE[$step]}" != "$step" ]]; then
      name+=" (${_WIZARD_STEP_TITLE[$step]})"
    fi
    why="«${why// /», «}»"
    if [[ "$why" == *", "* ]]; then
      last="${why##*, }"
      why="${why%, *} y $last"
    fi
    wizard_info "Se añade el paso $name porque depende de $why."
  done
}

# --regenerate=A,B is checked before anything is asked.
_wizard_runner_check_regenerate() {
  local item
  local -a wanted=()
  if [[ -z "$_WIZARD_REGENERATE" || "$_WIZARD_REGENERATE" == all ]]; then
    return 0
  fi
  IFS=',' read -r -a wanted <<< "$_WIZARD_REGENERATE"
  for item in "${wanted[@]}"; do
    if [[ -z "$item" || -z "${_WIZARD_CODE[$item]+x}" || -z "${_WIZARD_ATTR[var.$item.generate]}" ]]; then
      _wizard_ui_usage_error "--regenerate: «$item» no es una variable generada del esquema."
    fi
    if [[ -n "${_WIZARD_ATTR[var.$item.regenerate]}" ]]; then
      _wizard_ui_usage_error "--regenerate: $item está marcada @regenerate=never. Si de verdad hay que cambiarla, vacíala en $WIZARD_ENV_FILE."
    fi
  done
}

# Step 6: the questions of each step, with a numbered heading.
_wizard_runner_ask() {
  local step number=0
  _WIZARD_PHASE="ask"
  for step in "${_WIZARD_REQUESTED_STEPS[@]}"; do
    if [[ "$step" == vars ]] && ! _wizard_steps_vars_pending; then
      continue
    fi
    if _wizard_steps_function "$step" ask; then
      number=$(( number + 1 ))
      if (( _WIZARD_INTERACTIVE )); then
        _wizard_ui_title "$number. ${_WIZARD_STEP_TITLE[$step]}"
      fi
      _wizard_steps_call "$step" ask
    fi
  done
}

#######################################
# Step 7: secrets. Existing values are kept unless regeneration is asked
# for; then the empty ones are generated in memory.
#######################################
_wizard_runner_secrets() {
  local key code item total=0
  local -a candidates=() chosen=() wanted=() rows=()

  for key in "${_WIZARD_VARS[@]}"; do
    code="${_WIZARD_CODE[$key]}"
    if [[ -n "${_WIZARD_ATTR[var.$key.generate]}" && -n "${!code-}" && -z "${_WIZARD_ATTR[var.$key.regenerate]}" ]]; then
      candidates+=("$key")
    fi
  done

  if [[ "$_WIZARD_REGENERATE" == all ]]; then
    chosen=("${candidates[@]}")
  elif [[ -n "$_WIZARD_REGENERATE" ]]; then
    IFS=',' read -r -a wanted <<< "$_WIZARD_REGENERATE"
    for item in "${wanted[@]}"; do
      code="${_WIZARD_CODE[$item]}"
      if [[ -n "${!code-}" ]]; then
        chosen+=("$item")
      fi
    done
  elif (( _WIZARD_INTERACTIVE && ! _WIZARD_PARTIAL )) && (( ${#candidates[@]} > 0 )); then
    _wizard_ui_title "Secretos"
    printf '  Hay secretos de una instalación anterior y se conservan:\n'
    for key in "${candidates[@]}"; do
      rows+=("    $key"$'\x1f'"${_WIZARD_ATTR[var.$key.label]}")
    done
    _wizard_ui_table "${rows[@]}"
    printf '  Regenerarlos puede cerrar sesiones o dejar sin acceso a lo que ya los usa.\n'
    if wizard_confirm "¿Regenerar?" n; then
      chosen=("${candidates[@]}")
    fi
  fi

  for key in "${chosen[@]}"; do
    code="${_WIZARD_CODE[$key]}"
    printf -v "$code" '%s' ""
    # SC2004: _WIZARD_REGENERATED is an associative array (declared in steps.sh).
    # shellcheck disable=SC2004
    _WIZARD_REGENERATED[$code]=1
  done
  for key in "${_WIZARD_VARS[@]}"; do
    code="${_WIZARD_CODE[$key]}"
    if [[ -n "${_WIZARD_ATTR[var.$key.generate]}" && -n "${!code-}" ]]; then
      total=$(( total + 1 ))
    fi
  done
  _WIZARD_SECRETS_KEPT="$total"
  _wizard_secrets_fill
}

#######################################
# Step 8: validates every value. Names the variable, never the value.
# Arguments: "final" to demand also what steps compute while applying
# Returns: 1 if something is not valid (the problems are printed)
#######################################
_wizard_runner_validate() {
  local key code value problem failed=0
  for problem in "${_WIZARD_ANSWER_ERRORS[@]}"; do
    wizard_error "$problem"
    failed=1
  done
  for key in "${_WIZARD_VARS[@]}"; do
    code="${_WIZARD_CODE[$key]}"
    value="${!code-}"
    if [[ -z "$value" && -n "${_WIZARD_ATTR[var.$key.computed]}" && "${1-}" != final ]]; then
      continue
    fi
    if ! _wizard_schema_to_stored "$key" "$value"; then
      wizard_error "$key no es ninguno de los valores que admite el esquema"
      failed=1
    elif ! _wizard_schema_check_value "$key" "$value"; then
      wizard_error "$key $REPLY"
      failed=1
    fi
  done
  return "$failed"
}

# Step 9: what is about to be saved.
_wizard_runner_summary() {
  local step generated=0 key
  _WIZARD_PHASE="summary"
  _wizard_ui_title "Resumen"
  for step in "${_WIZARD_REQUESTED_STEPS[@]}"; do
    _wizard_steps_call "$step" summary
  done
  for key in "${_WIZARD_VARS[@]}"; do
    if [[ -n "${_WIZARD_ATTR[var.$key.generate]}" ]]; then
      generated=1
    fi
  done
  if (( generated )); then
    # SC2153: _WIZARD_GENERATED is set by _wizard_secrets_fill.
    # shellcheck disable=SC2153
    wizard_summary_line "Secretos" "$_WIZARD_SECRETS_KEPT conservados, ${#_WIZARD_GENERATED[@]} nuevos"
  fi
}

#######################################
# Runs the check of every step, each in a subshell so that one that ends
# does not hide the rest.
# Returns: 1 if any check fails
#######################################
_wizard_runner_checks() {
  local step failed=0
  _WIZARD_PHASE="check"
  for step in "${_WIZARD_STEPS[@]}"; do
    if _wizard_steps_function "$step" check; then
      _WIZARD_CURRENT_STEP="$step"
      if ! ("$REPLY"); then
        wizard_error "La comprobación del paso «$step» ha fallado."
        failed=1
      fi
    fi
  done
  return "$failed"
}

# Step 11: what the installer has to know before leaving.
_wizard_runner_farewell() {
  local key note line="================================================================="
  local -a rows=()
  if (( ${#_WIZARD_GENERATED[@]} == 0 && ${#_WIZARD_NOTES[@]} == 0 )) && [[ -z "$_WIZARD_NEXT_STEP" ]]; then
    return 0
  fi
  printf '\n%s%s%s\n' "$_WIZARD_C_YELLOW" "$line" "$_WIZARD_C_RESET"
  if (( ${#_WIZARD_GENERATED[@]} > 0 )); then
    printf ' Los secretos generados no se muestran por pantalla. Consúltalos en %s:\n' "$WIZARD_ENV_FILE"
    for key in "${_WIZARD_GENERATED[@]}"; do
      rows+=("   $key"$'\x1f'"${_WIZARD_ATTR[var.$key.label]}")
    done
    _wizard_ui_table "${rows[@]}"
  fi
  for note in "${_WIZARD_NOTES[@]}"; do
    printf ' %s\n' "$note"
  done
  if [[ -n "$_WIZARD_NEXT_STEP" ]]; then
    printf '%s Siguiente paso: %s%s\n' "$_WIZARD_C_GREEN" "$_WIZARD_NEXT_STEP" "$_WIZARD_C_RESET"
  fi
  printf '%s%s%s\n' "$_WIZARD_C_YELLOW" "$line" "$_WIZARD_C_RESET"
}

#######################################
# The assistant: complete, or only the steps asked for.
# Globals: _WIZARD_REQUESTED_STEPS, _WIZARD_PARTIAL, _WIZARD_INTERACTIVE,
#   _WIZARD_DRY_RUN, _WIZARD_REGENERATE
#######################################
_wizard_runner_run() {
  local step note checks_failed=0

  _wizard_steps_load
  if (( _WIZARD_PARTIAL )); then
    _wizard_steps_add_followers
  fi
  _wizard_schema_require
  _wizard_runner_check_regenerate
  _wizard_runner_banner
  _wizard_runner_followers_notice

  _WIZARD_PHASE="preflight"
  for step in "${_WIZARD_REQUESTED_STEPS[@]}"; do
    _wizard_steps_call "$step" preflight
  done

  _WIZARD_PHASE="load"
  _wizard_runner_load_state
  _wizard_schema_warn_exported
  if (( _WIZARD_NEW_INSTALL )); then
    wizard_info "Instalación nueva: se parte de los valores por defecto de $WIZARD_SCHEMA."
  else
    wizard_info "Punto de partida: el $WIZARD_ENV_FILE de ahora."
  fi

  _wizard_runner_ask
  _WIZARD_PHASE="secrets"
  _wizard_runner_secrets
  _WIZARD_PHASE="validate"
  if ! _wizard_runner_validate; then
    wizard_fail "Hay valores que no valen. No se ha cambiado nada."
  fi

  _wizard_runner_summary
  if (( _WIZARD_DRY_RUN )); then
    wizard_warn "Simulación (--dry-run): no se ha cambiado nada."
    return 0
  fi
  if (( _WIZARD_INTERACTIVE )) && ! wizard_confirm "¿Guardar?" s; then
    wizard_warn "No se ha cambiado nada."
    return 0
  fi

  _wizard_runner_lock
  _WIZARD_PHASE="apply"
  _wizard_ui_title "Guardando"
  for step in "${_WIZARD_REQUESTED_STEPS[@]}"; do
    _wizard_steps_call "$step" apply
  done
  _WIZARD_PHASE="write"
  if ! _wizard_runner_validate final; then
    wizard_fail "Hay valores que no valen después de aplicar los pasos. $WIZARD_ENV_FILE no se ha escrito."
  fi
  _wizard_envfile_write
  for note in "${_WIZARD_MIGRATION_NOTES[@]}"; do
    wizard_warn "$note"
  done
  wizard_ok "$WIZARD_ENV_FILE guardado."
  _WIZARD_SAVED=1

  if ! _wizard_runner_checks; then
    checks_failed=1
  fi
  _WIZARD_PHASE="done"
  _wizard_runner_farewell
  if (( checks_failed )); then
    wizard_fail "La configuración se ha guardado, pero hay comprobaciones que fallan: revisa los mensajes de arriba."
  fi
}

#######################################
# "./env.sh renew": renews what expires, without questions and without
# rewriting the .env. Meant for cron.
#######################################
_wizard_runner_renew() {
  local step
  _wizard_steps_load
  _wizard_schema_require
  _WIZARD_PHASE="load"
  _wizard_runner_load_state
  if (( _WIZARD_NEW_INSTALL )); then
    wizard_fail "No hay $WIZARD_ENV_FILE: primero hay que instalar con $(_wizard_cli_script)."
  fi
  _wizard_runner_lock
  _WIZARD_PHASE="renew"
  for step in "${_WIZARD_STEPS[@]}"; do
    _wizard_steps_call "$step" renew
  done
  _WIZARD_PHASE="done"
}
