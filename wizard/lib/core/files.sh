# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/files: writing files safely. Nothing here knows what the files are.

declare -ga _WIZARD_TMP_FILES=()
declare -g _WIZARD_PROJECT_DIR=""

#######################################
# Removes the temporary files of this run. Meant for the EXIT trap.
#######################################
_wizard_cleanup() {
  local file
  for file in "${_WIZARD_TMP_FILES[@]}"; do
    rm -f -- "$file"
  done
}

#######################################
# Tells whether a file holds exactly what is given on stdin.
# Arguments: FILE
# Returns: 1 if the contents differ
#######################################
_wizard_files_same_as_stdin() {
  local given current
  given="$(sha256sum)"
  current="$(sha256sum < "$1")"
  [[ "$given" == "$current" ]]
}

#######################################
# Copies a file about to be replaced, next to it, and keeps only the most
# recent copies: they may hold secrets.
# Arguments: FILE
# Outputs: REPLY with the name of the copy; empty if copies are disabled
#######################################
_wizard_files_backup() {
  local file="$1" copy
  local -a copies=()
  REPLY=""
  if (( WIZARD_BACKUPS == 0 )); then
    return 0
  fi
  copy="$file.bak.$(date +%Y%m%d-%H%M%S)"
  cp -p -- "$file" "$copy"
  chmod 600 "$copy"
  # The date in the name gives the order.
  copies=("$file".bak.*)
  if (( ${#copies[@]} > WIZARD_BACKUPS )); then
    rm -f -- "${copies[@]:0:${#copies[@]}-WIZARD_BACKUPS}"
  fi
  REPLY="$copy"
}

#######################################
# Installs a file atomically: a temporary file in the directory of DEST and
# a rename. Does nothing if DEST already has that content, apart from
# setting mode and group. Only in the apply and renew phases.
# Arguments: SRC DEST [--mode M] [--group G] [--backup]
#   --mode M    permissions of DEST (default 600)
#   --group G   group of DEST, by name or number
#   --backup    keep a dated copy of the file that is replaced
#######################################
wizard_install_file() {
  local src="${1-}" dest="${2-}" mode=600 group="" backup=0 dir base tmp
  if [[ $# -lt 2 ]]; then
    wizard_fail "wizard_install_file necesita el origen y el destino."
  fi
  shift 2
  while (( $# > 0 )); do
    case "$1" in
      --mode) mode="${2-}"; shift 2 || wizard_fail "wizard_install_file: --mode necesita un valor." ;;
      --group) group="${2-}"; shift 2 || wizard_fail "wizard_install_file: --group necesita un valor." ;;
      --backup) backup=1; shift ;;
      *) wizard_fail "wizard_install_file: opción desconocida: $1" ;;
    esac
  done
  if [[ "$_WIZARD_PHASE" != apply && "$_WIZARD_PHASE" != renew ]]; then
    wizard_fail "wizard_install_file solo se puede usar al aplicar o al renovar (paso «$_WIZARD_CURRENT_STEP»)."
  fi
  if [[ ! -f "$src" || ! -r "$src" ]]; then
    wizard_fail "wizard_install_file: no existe o no se puede leer $src."
  fi
  dir="$(dirname -- "$dest")"
  base="$(basename -- "$dest")"
  if [[ ! -d "$dir" ]]; then
    wizard_fail "wizard_install_file: no existe el directorio $dir."
  fi

  if [[ ! -f "$dest" ]] || ! _wizard_files_same_as_stdin "$dest" < "$src"; then
    tmp="$(mktemp "$dir/.$base.XXXXXX")" || wizard_fail "No se puede escribir en $dir."
    _WIZARD_TMP_FILES+=("$tmp")
    cp -- "$src" "$tmp"
    chmod "$mode" "$tmp"
    if [[ -n "$group" ]]; then
      chgrp -- "$group" "$tmp"
    fi
    if (( backup )) && [[ -f "$dest" ]]; then
      _wizard_files_backup "$dest"
    fi
    mv -f -- "$tmp" "$dest"
    return 0
  fi
  chmod "$mode" "$dest"
  if [[ -n "$group" ]]; then
    chgrp -- "$group" "$dest"
  fi
}

#######################################
# Tells whether a path lies inside the project (the directory of env.sh),
# where it could end up in version control.
# Arguments: PATH (it does not need to exist)
#######################################
wizard_path_in_repo() {
  local path root
  path="$(realpath -m -- "${1-}")"
  root="$(realpath -m -- "${_WIZARD_PROJECT_DIR:-$PWD}")"
  [[ "$path" == "$root" || "$path" == "$root"/* ]]
}
