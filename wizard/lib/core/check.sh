# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/check: "./env.sh check" (A11). Changes nothing and lists every
# problem before failing. Never prints a value.

# Belong to _wizard_check_run: they add to its "problems" and "warnings".

_wizard_check_example() {
  if [[ ! -f "$WIZARD_EXAMPLE" ]]; then
    problems+=("$WIZARD_EXAMPLE: no existe; se genera con $(_wizard_cli_script) example")
  elif ! _wizard_files_same_as_stdin "$WIZARD_EXAMPLE" < <(_wizard_example_render); then
    problems+=("$WIZARD_EXAMPLE: no coincide con $WIZARD_SCHEMA; se regenera con $(_wizard_cli_script) example")
  fi
}

# Works on the file as it was read by _wizard_runner_load_state.
_wizard_check_envfile() {
  local file="$WIZARD_ENV_FILE" key mode
  if (( ! _WIZARD_ENV_EXISTS )); then
    return 0
  fi
  for key in "${_WIZARD_VARS[@]}"; do
    if [[ -z "${_WIZARD_ENV_RAW[$key]+x}" ]]; then
      problems+=("$file: falta $key")
    elif [[ -n "${_WIZARD_ENV_MALFORMED[$key]-}" ]]; then
      problems+=("$file: $key tiene las comillas mal puestas")
    elif ! _wizard_schema_to_canonical "$key" "${_WIZARD_ENV_RAW[$key]}"; then
      problems+=("$file: $key no es ninguno de los valores que admite el esquema")
    elif [[ -z "$REPLY" && -n "${_WIZARD_ATTR[var.$key.generate]}" ]]; then
      problems+=("$file: $key es un secreto generado y está vacío")
    elif ! _wizard_schema_check_value "$key" "$REPLY"; then
      problems+=("$file: $key $REPLY")
    fi
  done
  for key in "${_WIZARD_ENV_STALE[@]}"; do
    problems+=("$file: queda la clave retirada $key; $(_wizard_cli_script) la quita")
  done
  mode="$(stat -c '%a' -- "$file")"
  if (( 8#$mode != 8#$WIZARD_ENV_MODE )); then
    warnings+=("$file: permisos $mode; deberían ser $WIZARD_ENV_MODE (chmod $WIZARD_ENV_MODE $file)")
  fi
}

#######################################
# Validates the schema, .env.example, the .env if there is one, what each
# step demands of this machine and what each step checks.
# Returns: 1 if anything fails
#######################################
_wizard_check_run() {
  local message step failures=0
  local -a problems=() warnings=()
  _wizard_steps_load
  if ! _wizard_schema_load; then
    problems=("${_WIZARD_SCHEMA_ERRORS[@]}")
  else
    _WIZARD_PHASE="load"
    _wizard_runner_load_state
    _wizard_check_example
    _wizard_check_envfile
    _wizard_schema_warn_exported
  fi
  for message in "${warnings[@]}"; do
    wizard_warn "$message"
  done
  for message in "${problems[@]}"; do
    wizard_error "$message"
  done
  failures=${#problems[@]}

  if (( ${#_WIZARD_SCHEMA_ERRORS[@]} == 0 )); then
    # Each one in a subshell: a step that ends does not hide the rest.
    _WIZARD_PHASE="preflight"
    for step in "${_WIZARD_STEPS[@]}"; do
      if _wizard_steps_function "$step" preflight; then
        _WIZARD_CURRENT_STEP="$step"
        if ! ("$REPLY"); then
          wizard_error "El paso «$step» no encuentra en este equipo lo que necesita."
          failures=$(( failures + 1 ))
        fi
      fi
    done
    if (( _WIZARD_ENV_EXISTS )); then
      for step in "${_WIZARD_STEPS[@]}"; do
        if _wizard_steps_function "$step" check; then
          _WIZARD_PHASE="check"
          _WIZARD_CURRENT_STEP="$step"
          if ! ("$REPLY"); then
            wizard_error "La comprobación del paso «$step» ha fallado."
            failures=$(( failures + 1 ))
          fi
        fi
      done
    fi
  fi

  if (( failures > 0 )); then
    wizard_error "check: $failures problema(s). No se ha cambiado nada."
    return 1
  fi
  if (( _WIZARD_ENV_EXISTS )); then
    wizard_ok "Todo correcto: $WIZARD_SCHEMA, $WIZARD_EXAMPLE y $WIZARD_ENV_FILE."
  else
    wizard_ok "Todo correcto: $WIZARD_SCHEMA y $WIZARD_EXAMPLE (todavía no hay $WIZARD_ENV_FILE)."
  fi
}
