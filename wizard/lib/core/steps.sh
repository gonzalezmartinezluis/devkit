# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/steps: the contract of a step (A6). A step is a file <name>.sh with
# optional functions that the runner calls in each phase:
#
#   <name>_preflight  <name>_ask  <name>_summary  <name>_apply
#   <name>_check      <name>_renew
#
# (hyphens of the step name become underscores). This file loads the step
# files, holds what they declare and gives them their API. The built-in
# step "vars" lives here too.

declare -gA _WIZARD_STEP_FILE=() _WIZARD_STEP_TITLE=() _WIZARD_STEP_REQUIRES=()
declare -gA _WIZARD_STEP_AFTER=() _WIZARD_STEP_COMMANDS=() _WIZARD_STEP_FOLLOWS=()
declare -gA _WIZARD_FOLLOWED=()        # steps added to a partial run -> why
declare -g _WIZARD_LOADING_STEP="" _WIZARD_CURRENT_STEP="" _WIZARD_PHASE="load"
declare -g _WIZARD_STEPS_LOADED=0

# How this run was asked for.
declare -g _WIZARD_INTERACTIVE=0 _WIZARD_PARTIAL=0 _WIZARD_NEW_INSTALL=0
declare -gA _WIZARD_ANSWERS=()         # answers file: key -> value as written
declare -ga _WIZARD_ANSWER_ERRORS=()   # problems found without anyone to ask

declare -gA _WIZARD_ASKED=()           # code names asked in this run
declare -ga _WIZARD_VARS_ASKED=()      # what the step "vars" asked
declare -gA _WIZARD_REGENERATED=()     # code names whose secret was replaced
declare -gA _WIZARD_CHANGED=()         # tags of wizard_mark_changed
declare -ga _WIZARD_NOTES=()           # texts of wizard_note

_wizard_steps_prefix() { REPLY="${1//-/_}"; }

#######################################
# Finds the file of a step: first in the project's setup directory, then
# among the modules shipped with wizard.
# Arguments: STEP
# Outputs: REPLY
# Returns: 1 if there is no such file
#######################################
_wizard_steps_find() {
  local dir
  for dir in "$WIZARD_SETUP_DIR" "$_WIZARD_LIB_DIR/modules"; do
    if [[ -f "$dir/$1.sh" ]]; then
      REPLY="$dir/$1.sh"
      return 0
    fi
  done
  return 1
}

#######################################
# Loads every step file, before anything runs, and checks what they declare.
# Globals: _WIZARD_STEPS
#######################################
_wizard_steps_load() {
  local step other command found missing="" problems=""
  if (( _WIZARD_STEPS_LOADED )); then
    return 0
  fi
  for step in "${_WIZARD_STEPS[@]}"; do
    _WIZARD_STEP_TITLE[$step]="$step"
    _WIZARD_STEP_REQUIRES[$step]=""
    _WIZARD_STEP_AFTER[$step]=""
    _WIZARD_STEP_COMMANDS[$step]=""
    _WIZARD_STEP_FOLLOWS[$step]=""
    if [[ "$step" == vars ]]; then
      _WIZARD_STEP_TITLE[vars]="Datos de la aplicación"
      if [[ -f "$WIZARD_SETUP_DIR/vars.sh" ]]; then
        wizard_fail "«vars» es el paso propio de wizard: $WIZARD_SETUP_DIR/vars.sh no puede llamarse así."
      fi
      continue
    fi
    if ! _wizard_steps_find "$step"; then
      wizard_fail "No existe el paso «$step»: se busca en $WIZARD_SETUP_DIR/$step.sh y entre los módulos de wizard."
    fi
    _WIZARD_STEP_FILE[$step]="$REPLY"
    _WIZARD_LOADING_STEP="$step"
    # shellcheck source=/dev/null
    source "$REPLY"
    _WIZARD_LOADING_STEP=""
  done

  for step in "${_WIZARD_STEPS[@]}"; do
    for other in ${_WIZARD_STEP_REQUIRES[$step]}; do
      if ! wizard_has_step "$other"; then
        problems+="El paso «$step» necesita el paso «$other», que no está en la lista de wizard_steps."$'\n'
      fi
    done
    for other in ${_WIZARD_STEP_AFTER[$step]}; do
      found=0
      for command in "${_WIZARD_STEPS[@]}"; do
        if [[ "$command" == "$step" ]]; then break; fi
        if [[ "$command" == "$other" ]]; then found=1; fi
      done
      if wizard_has_step "$other" && (( ! found )); then
        problems+="El paso «$step» tiene que ir después de «$other» en wizard_steps."$'\n'
      fi
    done
    for command in ${_WIZARD_STEP_COMMANDS[$step]}; do
      if ! command -v "$command" > /dev/null 2>&1; then
        missing+="El paso «$step» necesita la orden «$command», que no está instalada."$'\n'
      fi
    done
  done
  problems+="$missing"
  if [[ -n "$problems" ]]; then
    while IFS= read -r step; do
      wizard_error "$step"
    done <<< "${problems%$'\n'}"
    exit 1
  fi
  _WIZARD_STEPS_LOADED=1
}

_wizard_steps_declaring() {
  if [[ -z "$_WIZARD_LOADING_STEP" ]]; then
    wizard_fail "$1 solo se puede usar en un fichero de paso, fuera de sus funciones."
  fi
}

#######################################
# Declarations of a step file, outside its functions.
#######################################
wizard_step_title() {
  _wizard_steps_declaring wizard_step_title
  _WIZARD_STEP_TITLE[$_WIZARD_LOADING_STEP]="$*"
}

# The listed steps must be in wizard_steps.
wizard_requires() {
  _wizard_steps_declaring wizard_requires
  _WIZARD_STEP_REQUIRES[$_WIZARD_LOADING_STEP]+=" $*"
}

# If a listed step is in wizard_steps, it must come before this one.
wizard_after() {
  _wizard_steps_declaring wizard_after
  _WIZARD_STEP_AFTER[$_WIZARD_LOADING_STEP]+=" $*"
}

# If a partial run asks for one of the listed steps, this one runs too.
wizard_follows() {
  _wizard_steps_declaring wizard_follows
  _WIZARD_STEP_FOLLOWS[$_WIZARD_LOADING_STEP]+=" $*"
}

wizard_needs_command() {
  _wizard_steps_declaring wizard_needs_command
  _WIZARD_STEP_COMMANDS[$_WIZARD_LOADING_STEP]+=" $*"
}

#######################################
# Adds to a partial run every step that follows (wizard_follows) one of
# the steps of the run, transitively, and keeps the order of wizard_steps.
# Listed steps that are not in wizard_steps are ignored.
# Globals: _WIZARD_REQUESTED_STEPS
# Outputs: _WIZARD_FOLLOWED: each added step -> the steps of the run it
#   follows, in the order of wizard_steps
#######################################
_wizard_steps_add_followers() {
  local step other added=1 why
  local -A in_run=()
  for step in "${_WIZARD_REQUESTED_STEPS[@]}"; do
    in_run[$step]=1
  done
  while (( added )); do
    added=0
    for step in "${_WIZARD_STEPS[@]}"; do
      if [[ -n "${in_run[$step]-}" ]]; then
        continue
      fi
      for other in ${_WIZARD_STEP_FOLLOWS[$step]-}; do
        if [[ -n "${in_run[$other]-}" ]]; then
          in_run[$step]=1
          _WIZARD_FOLLOWED[$step]=1
          added=1
          break
        fi
      done
    done
  done
  _WIZARD_REQUESTED_STEPS=()
  for step in "${_WIZARD_STEPS[@]}"; do
    if [[ -z "${in_run[$step]-}" ]]; then
      continue
    fi
    _WIZARD_REQUESTED_STEPS+=("$step")
    if [[ -n "${_WIZARD_FOLLOWED[$step]-}" ]]; then
      why=""
      for other in "${_WIZARD_STEPS[@]}"; do
        if [[ -n "${in_run[$other]-}" && " ${_WIZARD_STEP_FOLLOWS[$step]} " == *" $other "* ]]; then
          why+=" $other"
        fi
      done
      _WIZARD_FOLLOWED[$step]="${why# }"
    fi
  done
}

#######################################
# Tells whether a step defines the function of a phase.
# Arguments: STEP SUFFIX
# Outputs: REPLY with the name of the function
#######################################
_wizard_steps_function() {
  _wizard_steps_prefix "$1"
  REPLY="${REPLY}_$2"
  declare -F "$REPLY" > /dev/null
}

#######################################
# Calls the function of a phase, if the step has one.
# Arguments: STEP SUFFIX
#######################################
_wizard_steps_call() {
  if _wizard_steps_function "$1" "$2"; then
    _WIZARD_CURRENT_STEP="$1"
    "$REPLY"
  fi
}

# --- State ----------------------------------------------------------------------

wizard_is_new_install() { (( _WIZARD_NEW_INSTALL )); }
wizard_is_partial() { (( _WIZARD_PARTIAL )); }
wizard_is_interactive() { (( _WIZARD_INTERACTIVE )); }

wizard_has_step() {
  local step
  for step in "${_WIZARD_STEPS[@]}"; do
    if [[ "$step" == "${1-}" ]]; then return 0; fi
  done
  return 1
}

#######################################
# Finds what a name means in code: a variable of the schema (by its role
# if it is linked, by its key otherwise) or a role nobody linked.
# Arguments: NAME
# Outputs: _WIZARD_REF_NS ("var" or "role") and _WIZARD_REF_NAME (the key
#   or the role), to read _WIZARD_ATTR[$ns.$name.*]
# Returns: 1 if the name is neither
#######################################
_wizard_steps_resolve() {
  local name="${1-}"
  if [[ -n "$name" && -n "${_WIZARD_KEY_OF[$name]-}" ]]; then
    _WIZARD_REF_NS=var
    _WIZARD_REF_NAME="${_WIZARD_KEY_OF[$name]}"
    return 0
  fi
  if [[ -n "$name" && -n "${_WIZARD_ATTR[role.$name.line]-}" && -z "${_WIZARD_ATTR[role.$name.bound]-}" ]]; then
    _WIZARD_REF_NS=role
    _WIZARD_REF_NAME="$name"
    return 0
  fi
  return 1
}
declare -g _WIZARD_REF_NS="" _WIZARD_REF_NAME=""

# Is the role linked to a variable of the project?
wizard_role_bound() {
  [[ -n "${_WIZARD_ATTR[role.${1-}.bound]-}" ]]
}

# Prints the name a variable has in the project's files.
wizard_var_name() {
  printf '%s\n' "${_WIZARD_KEY_OF[${1-}]:-${1-}}"
}

# Prints the value a variable had in the .env when the run began.
wizard_previous() {
  printf '%s\n' "${_WIZARD_PREVIOUS[${1-}]-}"
}

# Was the secret replaced in this run (it had a value and has a new one)?
wizard_was_regenerated() {
  [[ -n "${_WIZARD_REGENERATED[${1-}]-}" ]]
}

wizard_mark_changed() { _WIZARD_CHANGED[${1:?}]=1; }
wizard_is_changed() { [[ -n "${_WIZARD_CHANGED[${1-}]-}" ]]; }

#######################################
# Validates a value: no single quotes, its type and the step's own rule.
# Arguments: TYPE ARGS VALUE [VALIDATE]; TYPE may also be "file"
# Outputs: REPLY with the value in its canonical spelling; on failure, with
#   the reason (never the value)
# Returns: 1 if the value is not valid
#######################################
_wizard_steps_check_value() {
  local type="$1" args="$2" value="$3" validate="${4-}" reason
  if [[ "$value" == *"'"* ]]; then
    REPLY="no puede llevar comillas simples (')"
    return 1
  fi
  if [[ "$type" == file ]]; then
    if [[ ! -f "$value" || ! -r "$value" ]]; then
      REPLY="no existe ese fichero o no se puede leer"
      return 1
    fi
  else
    _wizard_type_normalize "$type" "$value"
    value="$REPLY"
    _wizard_type_check "$type" "$args" "$value" || return 1
  fi
  if [[ -n "$validate" ]]; then
    if ! reason="$("$validate" "$value")"; then
      REPLY="${reason:-no es un valor admitido}"
      return 1
    fi
  fi
  REPLY="$value"
}

#######################################
# Gives a variable a value, checking its type.
# Arguments: VAR VALUE
#######################################
wizard_set() {
  local var="${1-}" value="${2-}"
  if ! _wizard_steps_resolve "$var"; then
    wizard_fail "wizard_set: «$var» no es una variable del esquema ni un papel de un módulo."
  fi
  if [[ -n "$value" ]]; then
    if ! _wizard_steps_check_value "${_WIZARD_ATTR[$_WIZARD_REF_NS.$_WIZARD_REF_NAME.type]}" \
      "${_WIZARD_ATTR[$_WIZARD_REF_NS.$_WIZARD_REF_NAME.type_args]}" "$value"; then
      wizard_fail "wizard_set: el valor para $(wizard_var_name "$var") no vale: $REPLY."
    fi
    value="$REPLY"
  fi
  printf -v "$var" '%s' "$value"
}

# Empties variables.
wizard_clear() {
  local var
  for var in "$@"; do
    if ! _wizard_steps_resolve "$var"; then
      wizard_fail "wizard_clear: «$var» no es una variable del esquema ni un papel de un módulo."
    fi
    printf -v "$var" '%s' ""
  done
}

# --- Questions ---------------------------------------------------------------------

# A name a step may use for a variable of its own.
_wizard_steps_free_name() {
  local LC_ALL=C
  local re_name='^[A-Za-z_][A-Za-z0-9_]*$'
  [[ "$1" =~ $re_name && "$1" != WIZARD_* && "$1" != _WIZARD_* ]]
}

# Without anyone to ask, problems are collected and shown together.
_wizard_steps_answer_error() {
  _WIZARD_ANSWER_ERRORS+=("$1 $2")
}

#######################################
# Asks a variable of the schema. Text, type and validation come from the
# schema (or from the role). Without questions, the value comes from the
# answers file, under the name the variable has in the project.
# Arguments: VAR [--default V] [--required] [--validate FN] [--options LIST]
#   --default V     used only if the variable is empty
#   --required      an empty answer is not accepted
#   --validate FN   FN gets the value and returns 0, or prints why not and
#                   returns 1
#   --options LIST  only for enum: the values offered, separated by blanks
#                   and in the order of the menu; any other value is rejected
#######################################
wizard_ask() {
  local var="${1-}" default="" required="" validate="" options="" has_options=0
  local ns name key label current value type_args
  shift || true
  while (( $# > 0 )); do
    case "$1" in
      --default) default="${2-}"; shift 2 || wizard_fail "wizard_ask: --default necesita un valor." ;;
      --required) required=1; shift ;;
      --validate) validate="${2-}"; shift 2 || wizard_fail "wizard_ask: --validate necesita una función." ;;
      --options)
        options="${2-}"
        has_options=1
        shift 2 || wizard_fail "wizard_ask: --options necesita la lista de valores."
        ;;
      *) wizard_fail "wizard_ask: opción desconocida: $1" ;;
    esac
  done
  if ! _wizard_steps_resolve "$var"; then
    wizard_fail "wizard_ask: «$var» no es una variable del esquema ni un papel de un módulo."
  fi
  ns="$_WIZARD_REF_NS"
  name="$_WIZARD_REF_NAME"
  key="$name"
  type_args="${_WIZARD_ATTR[$ns.$name.type_args]}"
  if (( has_options )); then
    _wizard_steps_options "$var" "${_WIZARD_ATTR[$ns.$name.type]}" "$type_args" "$options"
    type_args="$REPLY"
  fi
  if [[ "$ns" == var && -n "${_WIZARD_ATTR[var.$name.required]}" ]]; then
    required=1
  fi
  label="${_WIZARD_ATTR[$ns.$name.label]:-$key}"
  current="${!var-}"
  if [[ -z "$current" ]]; then
    current="$default"
  fi
  _WIZARD_ASKED[$var]=1

  if (( _WIZARD_INTERACTIVE )); then
    _wizard_ui_ask "$label" "${_WIZARD_ATTR[$ns.$name.help]}" "${_WIZARD_ATTR[$ns.$name.type]}" \
      "$type_args" "$current" "$required" "${_WIZARD_ATTR[$ns.$name.sensitive]}" \
      "${_WIZARD_ATTR[$ns.$name.example]}" "$validate"
    printf -v "$var" '%s' "$REPLY"
    return 0
  fi

  value="$current"
  if [[ -n "${_WIZARD_ANSWERS[$key]+x}" ]]; then
    value="${_WIZARD_ANSWERS[$key]}"
    if [[ "$ns" == var ]] && ! _wizard_schema_to_canonical "$key" "$value"; then
      _wizard_steps_answer_error "$key" "no es ninguno de los valores que admite el esquema"
      return 0
    fi
    if [[ "$ns" == var ]]; then
      value="$REPLY"
    fi
  fi
  if [[ -z "$value" ]]; then
    if [[ -n "$required" ]]; then
      _wizard_steps_answer_error "$key" "es obligatoria y no tiene valor"
      return 0
    fi
  elif _wizard_steps_check_value "${_WIZARD_ATTR[$ns.$name.type]}" "$type_args" "$value" "$validate"; then
    value="$REPLY"
  else
    _wizard_steps_answer_error "$key" "$REPLY"
    return 0
  fi
  printf -v "$var" '%s' "$value"
}

#######################################
# Checks the list of --options of wizard_ask against the type of the
# variable: an enum, and only values of it, each once.
# Arguments: VAR TYPE TYPE_ARGS LIST
# Outputs: REPLY with the values in the internal spelling of enum arguments
#   (separated by commas)
#######################################
_wizard_steps_options() {
  local var="$1" type="$2" type_args="$3" item seen out=""
  local -a items=() offered=()
  if [[ "$type" != enum ]]; then
    wizard_fail "wizard_ask $var: --options solo vale para variables de tipo enum."
  fi
  read -r -a items <<< "$4"
  if (( ${#items[@]} == 0 )); then
    wizard_fail "wizard_ask $var: --options necesita al menos un valor."
  fi
  for item in "${items[@]}"; do
    if ! _wizard_type_check_enum "$type_args" "$item"; then
      wizard_fail "wizard_ask $var: --options: «$item» no es un valor del tipo (${type_args//,/, })."
    fi
    for seen in "${offered[@]}"; do
      if [[ "$seen" == "$item" ]]; then
        wizard_fail "wizard_ask $var: --options: «$item» está repetido."
      fi
    done
    offered+=("$item")
    out+="${out:+,}$item"
  done
  REPLY="$out"
}

#######################################
# Asks something that does not go to the .env and leaves it in the global
# variable VAR. Without questions, the value is the key VAR of the answers
# file.
# Arguments: VAR LABEL [--type T] [--default V] [--required] [--secret]
#   [--validate FN]
#   --type T  a type of the schema, or "file" (an existing, readable file)
#######################################
wizard_prompt() {
  local var="${1-}" label="${2-}" type=string args="" default="" required="" secret="" validate=""
  local current value
  if [[ $# -lt 2 || -z "$label" ]]; then
    wizard_fail "wizard_prompt necesita la variable y el texto de la pregunta."
  fi
  shift 2
  while (( $# > 0 )); do
    case "$1" in
      --type) type="${2-}"; shift 2 || wizard_fail "wizard_prompt: --type necesita un tipo." ;;
      --default) default="${2-}"; shift 2 || wizard_fail "wizard_prompt: --default necesita un valor." ;;
      --required) required=1; shift ;;
      --secret) secret=1; shift ;;
      --validate) validate="${2-}"; shift 2 || wizard_fail "wizard_prompt: --validate necesita una función." ;;
      *) wizard_fail "wizard_prompt: opción desconocida: $1" ;;
    esac
  done
  if ! _wizard_steps_free_name "$var"; then
    wizard_fail "wizard_prompt: «$var» no es un nombre de variable admitido."
  fi
  if _wizard_steps_resolve "$var"; then
    wizard_fail "wizard_prompt: $var es una variable del esquema; se pregunta con wizard_ask."
  fi
  if [[ "$type" != file ]]; then
    if ! _wizard_type_parse "$type"; then
      wizard_fail "wizard_prompt $var: $REPLY."
    fi
    type="$_WIZARD_TYPE_NAME"
    args="$_WIZARD_TYPE_ARGS"
  fi
  current="${!var-}"
  if [[ -z "$current" ]]; then
    current="$default"
  fi

  if (( _WIZARD_INTERACTIVE )); then
    _wizard_ui_ask "$label" "" "$type" "$args" "$current" "$required" "$secret" "" "$validate"
    printf -v "$var" '%s' "$REPLY"
    return 0
  fi

  value="$current"
  if [[ -n "${_WIZARD_ANSWERS[$var]+x}" ]]; then
    value="${_WIZARD_ANSWERS[$var]}"
  fi
  if [[ -z "$value" ]]; then
    if [[ -n "$required" ]]; then
      _wizard_steps_answer_error "$var" "es obligatoria y no está en el fichero de respuestas"
      return 0
    fi
  elif _wizard_steps_check_value "$type" "$args" "$value" "$validate"; then
    value="$REPLY"
  else
    _wizard_steps_answer_error "$var" "$REPLY"
    return 0
  fi
  printf -v "$var" '%s' "$value"
}

#######################################
# Asks a yes/no question.
# Arguments: QUESTION [s|n] [ANSWER_KEY]
#   s|n         what Enter means (default n)
#   ANSWER_KEY  key of the answers file that answers it without questions;
#               otherwise the default applies
# Returns: 0 if the answer is yes
#######################################
wizard_confirm() {
  local question="${1-}" default=false key="${3-}"
  if [[ "${2:-n}" == s ]]; then
    default=true
  fi
  if (( _WIZARD_INTERACTIVE )); then
    _wizard_ui_ask_yes_no "$question" "$default"
  elif [[ -n "$key" && -n "${_WIZARD_ANSWERS[$key]+x}" ]]; then
    if ! _wizard_ui_parse_yes_no "${_WIZARD_ANSWERS[$key]}"; then
      _wizard_steps_answer_error "$key" "debe ser s o n"
      REPLY="$default"
    fi
  else
    REPLY="$default"
  fi
  [[ "$REPLY" == true ]]
}

# --- Output ---------------------------------------------------------------------------

#######################################
# Prints a line of the summary.
# Arguments: LABEL VALUE
#######################################
wizard_summary_line() {
  local label="${1-}:" pad
  _wizard_ui_width "$label"
  pad=$(( 18 - REPLY ))
  if (( pad < 1 )); then
    pad=1
  fi
  printf '  %s%*s%s\n' "$label" "$pad" "" "${2-}"
}

# Keeps a text for the final notice.
wizard_note() {
  _WIZARD_NOTES+=("$*")
}

# --- The built-in step "vars" ------------------------------------------------------------
#
# Asks, section by section and in the order of the schema, every @ask
# variable that no step has asked before it in this run.

# Is there any @ask variable that nobody has asked yet?
_wizard_steps_vars_pending() {
  local key
  for key in "${_WIZARD_VARS[@]}"; do
    if [[ -n "${_WIZARD_ATTR[var.$key.ask]}" && -z "${_WIZARD_ASKED[${_WIZARD_CODE[$key]}]-}" ]]; then
      return 0
    fi
  done
  return 1
}

vars_ask() {
  local key code section previous=-1
  _WIZARD_VARS_ASKED=()
  for key in "${_WIZARD_VARS[@]}"; do
    code="${_WIZARD_CODE[$key]}"
    if [[ -z "${_WIZARD_ATTR[var.$key.ask]}" || -n "${_WIZARD_ASKED[$code]-}" ]]; then
      continue
    fi
    section="${_WIZARD_ATTR[var.$key.section]}"
    if [[ "$section" != "$previous" && -n "${_WIZARD_SECTIONS[$section]}" ]] && (( _WIZARD_INTERACTIVE )); then
      printf '· %s\n' "${_WIZARD_SECTIONS[$section]}"
    fi
    previous="$section"
    wizard_ask "$code"
    _WIZARD_VARS_ASKED+=("$key")
  done
}

vars_summary() {
  local key code value
  for key in "${_WIZARD_VARS_ASKED[@]}"; do
    code="${_WIZARD_CODE[$key]}"
    value="${!code-}"
    if [[ -n "${_WIZARD_ATTR[var.$key.sensitive]}" ]]; then
      if [[ -n "$value" ]]; then value="definida"; else value="vacía"; fi
    elif [[ "${_WIZARD_ATTR[var.$key.type]}" == boolean ]]; then
      case "$value" in
        true) value="sí" ;;
        false) value="no" ;;
      esac
    fi
    wizard_summary_line "${_WIZARD_ATTR[var.$key.label]:-$key}" "$value"
  done
}
