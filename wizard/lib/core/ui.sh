# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/ui: messages for the person who installs. Texts in Spanish (Spain).
# Visual style taken from the original assistants.

declare -g _WIZARD_NO_COLOR="${_WIZARD_NO_COLOR-0}"
declare -g _WIZARD_C_GREEN="" _WIZARD_C_RED="" _WIZARD_C_YELLOW="" _WIZARD_C_CYAN="" _WIZARD_C_RESET=""

#######################################
# Enables colours only when stdout is a terminal and neither --no-color
# nor NO_COLOR ask otherwise.
#######################################
_wizard_ui_init() {
  if [[ -t 1 && -z "${NO_COLOR-}" && "$_WIZARD_NO_COLOR" != 1 ]]; then
    _WIZARD_C_GREEN=$'\033[0;32m'
    _WIZARD_C_RED=$'\033[0;31m'
    _WIZARD_C_YELLOW=$'\033[1;33m'
    _WIZARD_C_CYAN=$'\033[0;36m'
    _WIZARD_C_RESET=$'\033[0m'
  else
    _WIZARD_C_GREEN="" _WIZARD_C_RED="" _WIZARD_C_YELLOW="" _WIZARD_C_CYAN="" _WIZARD_C_RESET=""
  fi
}
_wizard_ui_init

wizard_info() { printf '%s[*] %s%s\n' "$_WIZARD_C_CYAN" "$*" "$_WIZARD_C_RESET"; }
wizard_ok() { printf '%s✅ %s%s\n' "$_WIZARD_C_GREEN" "$*" "$_WIZARD_C_RESET"; }
wizard_warn() { printf '%s⚠️  %s%s\n' "$_WIZARD_C_YELLOW" "$*" "$_WIZARD_C_RESET"; }
wizard_error() { printf '%s[!] %s%s\n' "$_WIZARD_C_RED" "$*" "$_WIZARD_C_RESET" >&2; }

#######################################
# Prints an error and ends with exit code 1.
#######################################
wizard_fail() {
  wizard_error "$*"
  exit 1
}

_wizard_ui_title() { printf '\n%s--- %s ---%s\n' "$_WIZARD_C_CYAN" "$*" "$_WIZARD_C_RESET"; }

#######################################
# Prints an error about the command line and ends with exit code 2.
#######################################
_wizard_ui_usage_error() {
  wizard_error "$*"
  printf 'Ayuda: ./%s help\n' "$(basename "$0")" >&2
  exit 2
}

#######################################
# Counts the characters of a UTF-8 text whatever the locale is: servers
# often run with LANG=C, where bash counts bytes.
# Arguments: TEXT
# Outputs: REPLY
#######################################
_wizard_ui_width() {
  local LC_ALL=C
  local text="${1//[$'\x80'-$'\xbf']/}"
  REPLY=${#text}
}

#######################################
# Prints rows as an aligned table. Each argument is one row with its cells
# separated by the ASCII unit separator (\x1f); the first row is the heading.
# Arguments: ROW...
#######################################
_wizard_ui_table() {
  local row cell line i
  local -a cells widths=()
  for row in "$@"; do
    IFS=$'\x1f' read -r -a cells <<< "$row"
    for i in "${!cells[@]}"; do
      _wizard_ui_width "${cells[i]}"
      if (( REPLY > ${widths[i]:-0} )); then
        widths[i]=$REPLY
      fi
    done
  done
  for row in "$@"; do
    IFS=$'\x1f' read -r -a cells <<< "$row"
    line=""
    for i in "${!cells[@]}"; do
      cell="${cells[i]}"
      if (( i < ${#cells[@]} - 1 )); then
        _wizard_ui_width "$cell"
        printf -v cell '%s%*s' "$cell" $(( widths[i] - REPLY + 2 )) ""
      fi
      line+="$cell"
    done
    printf '%s\n' "$line"
  done
}

# --- Questions ----------------------------------------------------------------
#
# Conventions (A6): Enter accepts what is shown in brackets; "-" empties an
# optional value; a secret that has a value is kept with Enter; a value that
# is not valid shows why and the question is asked again.

# Test hook: treat stdin as a terminal.
declare -g _WIZARD_ASSUME_TTY="${_WIZARD_ASSUME_TTY-0}"

_wizard_ui_stdin_is_terminal() {
  [[ -t 0 || "$_WIZARD_ASSUME_TTY" == 1 ]]
}

_wizard_ui_eof() {
  printf '\n'
  _wizard_runner_note
  wizard_fail "Se ha terminado la entrada antes de acabar. $REPLY"
}

#######################################
# Reads one line typed by the installer.
# Arguments: PROMPT [secret]
# Outputs: REPLY (without surrounding blanks, unless it is a secret)
#######################################
_wizard_ui_read() {
  printf '%s' "$1"
  if [[ "${2-}" == secret ]]; then
    IFS= read -r -s REPLY || [[ -n "$REPLY" ]] || _wizard_ui_eof
    printf '\n'
  else
    IFS= read -r REPLY || [[ -n "$REPLY" ]] || _wizard_ui_eof
    _wizard_trim "$REPLY"
  fi
}

#######################################
# Understands a yes or no, as typed or as written in an answers file.
# Arguments: TEXT
# Outputs: REPLY (true or false)
# Returns: 1 if it is neither
#######################################
_wizard_ui_parse_yes_no() {
  case "${1,,}" in
    s | si | sí | sÍ | y | yes | true | 1) REPLY=true ;;
    n | no | false | 0) REPLY=false ;;
    *) return 1 ;;
  esac
}

#######################################
# Asks a yes/no question until it gets an answer.
# Arguments: QUESTION DEFAULT (true, false or empty)
# Outputs: REPLY (true or false; empty only if DEFAULT is empty and Enter
#   is pressed)
#######################################
_wizard_ui_ask_yes_no() {
  local question="$1" default="$2" hint="s/n"
  case "$default" in
    true) hint="S/n" ;;
    false) hint="s/N" ;;
  esac
  while true; do
    _wizard_ui_read "🔹 $question ($hint): "
    if [[ -z "$REPLY" ]]; then
      REPLY="$default"
      return 0
    fi
    if _wizard_ui_parse_yes_no "$REPLY"; then
      return 0
    fi
    wizard_error "Responde s o n."
  done
}

#######################################
# Asks for a value until it is valid.
# Arguments: LABEL HELP TYPE ARGS CURRENT REQUIRED SECRET EXAMPLE VALIDATE
#   REQUIRED and SECRET are flags ("1" or empty); VALIDATE is the name of a
#   function or empty.
# Outputs: REPLY
#######################################
_wizard_ui_ask() {
  local label="$1" help="$2" type="$3" args="$4" current="$5" required="$6" secret="$7" example="$8"
  local validate="$9" input value line i shown
  local -a options=()

  if [[ -n "$help" ]]; then
    while IFS= read -r line; do
      printf '  %s\n' "$line"
    done <<< "$help"
  fi
  if [[ "$type" == enum && -z "$secret" ]]; then
    IFS=',' read -r -a options <<< "$args"
    printf '🔹 %s:\n' "$label"
    for i in "${!options[@]}"; do
      printf '  %d) %s\n' $(( i + 1 )) "${options[i]}"
    done
  fi

  while true; do
    if [[ -n "$secret" ]]; then
      _wizard_ui_read "🔹 $label${current:+ [Enter para mantener el actual]}: " secret
      input="$REPLY"
    elif [[ "$type" == boolean ]]; then
      _wizard_ui_ask_yes_no "$label" "$current"
      input="$REPLY"
    elif [[ "$type" == enum ]]; then
      shown=""
      for i in "${!options[@]}"; do
        if [[ "${options[i]}" == "$current" ]]; then shown=$(( i + 1 )); fi
      done
      _wizard_ui_read "🔹 Elige una opción${shown:+ [$shown]}: "
      input="$REPLY"
      if [[ "$input" =~ ^[0-9]+$ ]] && (( 10#$input >= 1 && 10#$input <= ${#options[@]} )); then
        input="${options[10#$input - 1]}"
      fi
    else
      shown=""
      if [[ -n "$current" ]]; then
        shown=" [$current]"
      elif [[ -n "$example" ]]; then
        shown=" (p. ej. $example)"
      fi
      _wizard_ui_read "🔹 $label$shown: "
      input="$REPLY"
    fi

    if [[ -z "$input" ]]; then
      value="$current"
    elif [[ "$input" == - && -z "$required" && -n "$current" ]]; then
      value=""
    else
      value="$input"
    fi
    if [[ -z "$value" ]]; then
      if [[ -n "$required" ]]; then
        wizard_error "Este dato es obligatorio."
        continue
      fi
      REPLY=""
      return 0
    fi
    if _wizard_steps_check_value "$type" "$args" "$value" "$validate"; then
      return 0
    fi
    wizard_error "No vale: $REPLY."
  done
}
