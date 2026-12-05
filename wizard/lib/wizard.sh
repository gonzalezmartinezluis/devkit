# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# wizard: installation assistant library for projects deployed with a .env file.
#
# Entry point and public API. A project's env.sh sources this file:
#
#   source vendor/wizard/wizard.sh
#   wizard_project "Acme Portal"
#   wizard_steps domain mail vars
#   wizard_run "$@"
#
# Public functions are prefixed with wizard_; everything internal, with
# _wizard_. Project settings are WIZARD_* variables set before wizard_run.

if [[ -z "${BASH_VERSINFO[0]-}" ]] \
  || (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4) )); then
  echo "[!] wizard necesita bash 4.4 o posterior (este es ${BASH_VERSION:-desconocido})." >&2
  exit 1
fi

_WIZARD_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Core settings (A9). The project may set them before wizard_run.
: "${WIZARD_ENV_FILE:=.env}"
: "${WIZARD_SCHEMA:=.env.schema}"
: "${WIZARD_EXAMPLE:=.env.example}"
: "${WIZARD_SETUP_DIR:=setup}"
: "${WIZARD_BACKUPS:=3}"
: "${WIZARD_ENV_MODE:=600}"

declare -g _WIZARD_PROJECT_NAME=""
declare -ga _WIZARD_STEPS=()

# Commands of the command line; no step may use these names. "vars" is the
# built-in step: it may appear in wizard_steps, but no step file may define it.
declare -ga _WIZARD_RESERVED_NAMES=(check renew example list scaffold help version vars)

for _wizard_core_file in ui types secrets schema files envfile steps runner check cli; do
  # shellcheck source=/dev/null
  source "$_WIZARD_LIB_DIR/core/$_wizard_core_file.sh"
done
unset _wizard_core_file

#######################################
# Sets the project name shown in headers, help and generated files.
# Arguments: NAME
#######################################
wizard_project() {
  if [[ $# -ne 1 || -z "$1" ]]; then
    wizard_fail "wizard_project necesita el nombre del proyecto."
  fi
  if [[ "$1" == *$'\n'* ]]; then
    wizard_fail "wizard_project: el nombre del proyecto ocupa una sola línea."
  fi
  _WIZARD_PROJECT_NAME="$1"
}

#######################################
# Declares the steps and modules the project uses, in order. This is the
# only place where that list lives.
# Arguments: STEP...
#######################################
wizard_steps() {
  local LC_ALL=C
  local step reserved seen
  _WIZARD_STEPS=()
  for step in "$@"; do
    if [[ ! "$step" =~ ^[a-z][a-z0-9-]*$ ]]; then
      wizard_fail "wizard_steps: «$step» no es un nombre de paso válido (minúsculas, cifras y guiones)."
    fi
    for reserved in "${_WIZARD_RESERVED_NAMES[@]}"; do
      if [[ "$step" == "$reserved" && "$step" != vars ]]; then
        wizard_fail "wizard_steps: «$step» es un nombre reservado."
      fi
    done
    if [[ "$step" == wizard ]]; then
      wizard_fail "wizard_steps: «wizard» es un nombre reservado."
    fi
    for seen in "${_WIZARD_STEPS[@]}"; do
      if [[ "$step" == "$seen" ]]; then
        wizard_fail "wizard_steps: el paso «$step» está repetido."
      fi
    done
    _WIZARD_STEPS+=("$step")
  done
}

#######################################
# Sets what the final notice suggests doing next.
# Arguments: TEXT, e.g. "docker compose up -d"
#######################################
wizard_next_step() {
  _WIZARD_NEXT_STEP="$*"
}

#######################################
# Runs the command line of the project's env.sh.
# Arguments: "$@"
#######################################
wizard_run() {
  _wizard_cli_main "$@"
}

#######################################
# Prints the version of this copy of wizard.
# VERSION sits next to wizard.sh in vendor/wizard/ and one level up in the
# development tree.
#######################################
_wizard_version() {
  local file version=""
  for file in "$_WIZARD_LIB_DIR/VERSION" "$_WIZARD_LIB_DIR/../VERSION"; do
    if [[ -r "$file" ]]; then
      IFS= read -r version < "$file" || true
      break
    fi
  done
  printf '%s\n' "${version:-desconocida}"
}
