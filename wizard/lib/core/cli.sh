# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/cli: command line of a project's env.sh (A9).

_wizard_cli_script() { printf './%s' "$(basename -- "$0")"; }

_wizard_cli_check_settings() {
  local LC_ALL=C
  local re_count='^[0-9]{1,4}$' re_mode='^[0-7]{3,4}$'
  if [[ ! "$WIZARD_BACKUPS" =~ $re_count ]]; then
    wizard_fail "WIZARD_BACKUPS debe ser un número de copias (0 para no guardar ninguna)."
  fi
  if [[ ! "$WIZARD_ENV_MODE" =~ $re_mode ]]; then
    wizard_fail "WIZARD_ENV_MODE debe ser un modo en octal, como 600."
  fi
}

_wizard_cli_help() {
  local script step sep=$'\x1f'
  local -a rows=()
  script="$(_wizard_cli_script)"
  cat <<HELP
$_WIZARD_PROJECT_NAME · asistente de instalación (wizard $(_wizard_version))

Uso: $script [opciones] [orden | paso…]

  $script                    asistente completo
  $script <paso> [<paso>…]   solo esos pasos y los que dependen de ellos; el $WIZARD_ENV_FILE se reescribe entero

Órdenes:
  check                valida sin cambiar nada; código 1 si algo falla
  renew                renueva lo que caduca y lo que depende de ello; no pregunta nada
  example              regenera $WIZARD_EXAMPLE desde $WIZARD_SCHEMA
  list                 tabla de variables: nombre, papel, sección, tipo y marcas; y papeles sin enlazar
  scaffold <módulo>…   bloque de papeles de un módulo, listo para pegar en $WIZARD_SCHEMA
  version              versión de wizard y estado de su copia en el proyecto
  help                 esta ayuda (también -h y --help)

Opciones:
  --answers FICHERO    sin preguntas: respuestas en formato CLAVE=valor
  --yes                sin preguntas: acepta los valores actuales o por defecto
  --dry-run            llega hasta el resumen y no aplica
  --regenerate[=VAR,…] regenera los secretos (todos los permitidos o los indicados)
  --no-color           sin colores (también con la variable de entorno NO_COLOR)

Pasos del proyecto:
HELP
  if (( ${#_WIZARD_STEPS[@]} == 0 )); then
    printf '  (ninguno)\n'
  elif (_wizard_steps_load) > /dev/null 2>&1; then
    _wizard_steps_load
    for step in "${_WIZARD_STEPS[@]}"; do
      rows+=("  $step$sep${_WIZARD_STEP_TITLE[$step]}")
    done
    _wizard_ui_table "${rows[@]}"
  else
    printf '  %s\n' "${_WIZARD_STEPS[*]}"
    printf '  (no se han podido cargar: %s check dice por qué)\n' "$script"
  fi
  printf '\nFicheros:\n'
  _wizard_ui_table \
    "  $WIZARD_SCHEMA${sep}esquema: todas las variables del .env, con su tipo y su documentación" \
    "  $WIZARD_EXAMPLE${sep}ejemplo generado desde el esquema; se versiona" \
    "  $WIZARD_ENV_FILE${sep}configuración de esta instalación; lleva secretos y no se versiona" \
    "  $WIZARD_SETUP_DIR/${sep}pasos propios del proyecto y migrations.sh"
  printf '\nCódigos de salida: 0 correcto, 1 fallo, 2 uso incorrecto, 130 interrupción.\n'
}

#######################################
# Checks this copy of wizard against MANIFEST.sha256 (A17): one line per
# file, as "sha256sum" prints them, with paths relative to the directory of
# wizard.sh. Reports files that changed or are missing, and files that are
# not in the manifest.
# Outputs: REPLY (one finding per line; empty if the copy matches)
# Returns: 1 if the copy does not match
#######################################
_wizard_cli_verify_manifest() {
  local LC_ALL=C
  local dir="$_WIZARD_LIB_DIR" findings="" line path
  local -A listed=()
  local re_line='^[0-9a-f]{64}  (.+)$'
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ $re_line ]]; then
      path="${BASH_REMATCH[1]}"
      listed[${path#./}]=1
    else
      findings+="línea no válida en el manifiesto: $line"$'\n'
    fi
  done < "$dir/MANIFEST.sha256"
  while IFS= read -r line; do
    findings+="${line%: *}: modificado o ausente"$'\n'
  done < <(cd "$dir" && sha256sum --check --quiet MANIFEST.sha256 2> /dev/null || true)
  while IFS= read -r -d '' path; do
    path="${path#"$dir"/}"
    if [[ "$path" != MANIFEST.sha256 && -z "${listed[$path]-}" ]]; then
      findings+="$path: no está en el manifiesto"$'\n'
    fi
  done < <(_wizard_cli_files "$dir")
  REPLY="${findings%$'\n'}"
  [[ -z "$REPLY" ]]
}

# Prints, separated by NUL, every regular file under a directory.
_wizard_cli_files() {
  local entry
  for entry in "$1"/* "$1"/.[!.]*; do
    if [[ -d "$entry" && ! -L "$entry" ]]; then
      _wizard_cli_files "$entry"
    elif [[ -e "$entry" || -L "$entry" ]]; then
      printf '%s\0' "$entry"
    fi
  done
}

_wizard_cli_version() {
  local line
  printf '%s · wizard %s\n' "$_WIZARD_PROJECT_NAME" "$(_wizard_version)"
  if [[ ! -f "$_WIZARD_LIB_DIR/MANIFEST.sha256" ]]; then
    return 0
  fi
  if _wizard_cli_verify_manifest; then
    wizard_ok "La copia de wizard coincide con su manifiesto."
    return 0
  fi
  wizard_warn "La copia de wizard en $_WIZARD_LIB_DIR no coincide con su manifiesto (MANIFEST.sha256):"
  while IFS= read -r line; do
    printf '    %s\n' "$line"
  done <<< "$REPLY"
}

_wizard_cli_list() {
  local key role section marks sep=$'\x1f' unbound=0
  local -a rows=()
  rows+=("NOMBRE${sep}PAPEL${sep}SECCIÓN${sep}TIPO${sep}MARCAS")
  for key in "${_WIZARD_VARS[@]}"; do
    marks=""
    if [[ -n "${_WIZARD_ATTR[var.$key.required]}" ]]; then marks+="${marks:+, }obligatoria"; fi
    if [[ -n "${_WIZARD_ATTR[var.$key.sensitive]}" ]]; then marks+="${marks:+, }secreta"; fi
    if [[ -n "${_WIZARD_ATTR[var.$key.ask]}" ]]; then marks+="${marks:+, }se pregunta"; fi
    if [[ -n "${_WIZARD_ATTR[var.$key.generate]}" ]]; then
      marks+="${marks:+, }generada ${_WIZARD_ATTR[var.$key.generate]%%:*}(${_WIZARD_ATTR[var.$key.generate]##*:})"
    fi
    if [[ -n "${_WIZARD_ATTR[var.$key.regenerate]}" ]]; then marks+="${marks:+, }no se regenera"; fi
    if [[ -n "${_WIZARD_ATTR[var.$key.computed]}" ]]; then marks+="${marks:+, }calculada"; fi
    if [[ -n "${_WIZARD_ATTR[var.$key.values]}" ]]; then marks+="${marks:+, }valores propios"; fi
    role="${_WIZARD_ATTR[var.$key.role]:--}"
    section="${_WIZARD_SECTIONS[${_WIZARD_ATTR[var.$key.section]}]:--}"
    _wizard_type_format "${_WIZARD_ATTR[var.$key.type]}" "${_WIZARD_ATTR[var.$key.type_args]}"
    rows+=("$key$sep$role$sep$section$sep$REPLY$sep$marks")
  done
  printf '%s · variables de %s\n\n' "$_WIZARD_PROJECT_NAME" "$WIZARD_SCHEMA"
  _wizard_ui_table "${rows[@]}"

  rows=("PAPEL${sep}MÓDULO${sep}TIPO${sep}MARCAS")
  for role in "${_WIZARD_ROLES[@]}"; do
    if [[ -n "${_WIZARD_ATTR[role.$role.bound]-}" ]]; then
      continue
    fi
    unbound=1
    marks=""
    if [[ -n "${_WIZARD_ATTR[role.$role.sensitive]}" ]]; then marks+="${marks:+, }secreto"; fi
    if [[ -n "${_WIZARD_ATTR[role.$role.computed]}" ]]; then marks+="${marks:+, }calculado"; fi
    _wizard_type_format "${_WIZARD_ATTR[role.$role.type]}" "${_WIZARD_ATTR[role.$role.type_args]}"
    rows+=("$role$sep${_WIZARD_ATTR[role.$role.module]}$sep$REPLY$sep$marks")
  done
  if (( unbound )); then
    printf '\nPapeles sin enlazar (no están en el .env):\n\n'
    _wizard_ui_table "${rows[@]}"
  fi
}

#######################################
# "./env.sh scaffold MODULE...": prints one variable per role of a module,
# named after the role and linked to it, with the module's proposals. Once
# pasted into the schema the block belongs to the project.
# Arguments: MODULE...
#######################################
_wizard_cli_scaffold() {
  local LC_ALL=C
  local module role message decorators value first=1
  local re_plain='^[A-Za-z0-9_.,:/@%+=-]+$'
  for module in "$@"; do
    if ! _wizard_schema_roles_file "$module"; then
      wizard_fail "El módulo «$module» no tiene fichero de papeles ($module.roles)."
    fi
    _wizard_schema_reset
    _wizard_schema_parse "$REPLY" roles "$module"
    _wizard_schema_validate_roles
    if (( ${#_WIZARD_SCHEMA_ERRORS[@]} > 0 )); then
      for message in "${_WIZARD_SCHEMA_ERRORS[@]}"; do
        wizard_error "$message"
      done
      exit 1
    fi
    if (( ! first )); then
      printf '\n'
    fi
    first=0
    printf '# --- %s ---\n' "${_WIZARD_STEP_TITLE[$module]:-$module}"
    for role in "${_WIZARD_ROLES[@]}"; do
      printf '\n'
      if [[ -n "${_WIZARD_ATTR[role.$role.label]}" ]]; then
        _wizard_example_comment "${_WIZARD_ATTR[role.$role.label]}"
      fi
      if [[ -n "${_WIZARD_ATTR[role.$role.help]}" ]]; then
        _wizard_example_comment "${_WIZARD_ATTR[role.$role.help]}"
      fi
      decorators="@role=$role"
      if [[ -n "${_WIZARD_ATTR[role.$role.generate]}" ]]; then
        value="${_WIZARD_ATTR[role.$role.generate]}"
        decorators+=" @generate=${value%%:*}(${value##*:})"
      fi
      if [[ -n "${_WIZARD_ATTR[role.$role.has_example]}" ]]; then
        value="${_WIZARD_ATTR[role.$role.example]}"
        if [[ "$value" =~ $re_plain ]]; then
          decorators+=" @example=$value"
        else
          decorators+=" @example=\"$value\""
        fi
      fi
      printf '# %s\n' "$decorators"
      value="${_WIZARD_ATTR[role.$role.default]}"
      if [[ -z "$value" || "$value" =~ $re_plain ]]; then
        printf '%s=%s\n' "$role" "$value"
      else
        printf "%s='%s'\n" "$role" "$value"
      fi
    done
  done
}

#######################################
# Reads an answers file: KEY=value lines, like a .env, with the project's
# names and values, plus the keys of wizard_prompt and wizard_confirm.
# Arguments: FILE
#######################################
_wizard_cli_load_answers() {
  local LC_ALL=C
  local file="$1" line key rest number=0
  local re_item='^([A-Za-z_][A-Za-z0-9_]*)=(.*)$'
  if [[ ! -f "$file" || ! -r "$file" ]]; then
    _wizard_ui_usage_error "No existe o no se puede leer el fichero de respuestas: $file"
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    number=$(( number + 1 ))
    line="${line%$'\r'}"
    if [[ ! "$line" =~ $re_item ]]; then
      continue
    fi
    key="${BASH_REMATCH[1]}"
    rest="${BASH_REMATCH[2]}"
    if ! _wizard_envfile_parse_value "$rest"; then
      wizard_fail "$file:$number: $key: $REPLY. No se ha cambiado nada."
    fi
    # SC2004: _WIZARD_ANSWERS is an associative array (declared in steps.sh).
    # shellcheck disable=SC2004
    _WIZARD_ANSWERS[$key]="$REPLY"
  done < "$file"
}

#######################################
# Runs the command line.
# Arguments: "$@" of env.sh
#######################################
_wizard_cli_main() {
  local arg command="" answers="" yes=0 step word run_options=""
  local -a words=()
  umask 077
  _WIZARD_PROJECT_DIR="$PWD"
  while (( $# > 0 )); do
    arg="$1"
    shift
    case "$arg" in
      --no-color) _WIZARD_NO_COLOR=1 ;;
      -h | --help) words=(help "${words[@]}") ;;
      --yes)
        yes=1
        run_options+=" --yes"
        ;;
      --dry-run)
        _WIZARD_DRY_RUN=1
        run_options+=" --dry-run"
        ;;
      --answers | --answers=*)
        if [[ "$arg" == --answers=* ]]; then
          answers="${arg#*=}"
        elif (( $# > 0 )); then
          answers="$1"
          shift
        fi
        if [[ -z "$answers" ]]; then
          _wizard_ui_init
          _wizard_ui_usage_error "--answers necesita un fichero."
        fi
        run_options+=" --answers"
        ;;
      --regenerate)
        _WIZARD_REGENERATE=all
        run_options+=" --regenerate"
        ;;
      --regenerate=*)
        _WIZARD_REGENERATE="${arg#*=}"
        if [[ -z "$_WIZARD_REGENERATE" ]]; then
          _wizard_ui_init
          _wizard_ui_usage_error "--regenerate= necesita al menos una variable."
        fi
        run_options+=" --regenerate"
        ;;
      -*)
        _wizard_ui_init
        _wizard_ui_usage_error "Opción desconocida: $arg"
        ;;
      *) words+=("$arg") ;;
    esac
  done
  _wizard_ui_init
  if [[ -z "$_WIZARD_PROJECT_NAME" ]]; then
    wizard_fail "Falta wizard_project \"Nombre\" antes de wizard_run en $(_wizard_cli_script)."
  fi
  _wizard_cli_check_settings
  _wizard_runner_traps

  command="${words[0]-}"
  case "$command" in
    help | version | list | example | check | renew | scaffold)
      if [[ -n "$run_options" && "$command" != help ]]; then
        run_options="${run_options# }"
        _wizard_ui_usage_error "La orden «$command» no admite ${run_options// /, }: son opciones del asistente."
      fi
      if [[ "$command" == scaffold ]] && (( ${#words[@]} < 2 )); then
        _wizard_ui_usage_error "scaffold necesita al menos un módulo: $(_wizard_cli_script) scaffold <módulo>…"
      fi
      if [[ "$command" != help && "$command" != scaffold ]] && (( ${#words[@]} > 1 )); then
        _wizard_ui_usage_error "La orden «$command» no lleva argumentos."
      fi
      ;;
  esac

  case "$command" in
    help) _wizard_cli_help ;;
    version) _wizard_cli_version ;;
    list)
      _wizard_schema_require
      _wizard_cli_list
      ;;
    example)
      _wizard_schema_require
      _wizard_example_write
      ;;
    check)
      if ! _wizard_check_run; then
        exit 1
      fi
      ;;
    renew) _wizard_runner_renew ;;
    scaffold)
      if (_wizard_steps_load) > /dev/null 2>&1; then
        _wizard_steps_load
      fi
      _wizard_cli_scaffold "${words[@]:1}"
      ;;
    *)
      for word in "${words[@]}"; do
        if ! wizard_has_step "$word"; then
          _wizard_ui_usage_error "Orden o paso desconocido: $word"
        fi
      done
      _WIZARD_REQUESTED_STEPS=()
      if (( ${#words[@]} > 0 )); then
        _WIZARD_PARTIAL=1
        # In the order of wizard_steps, whatever the order they were typed in.
        for step in "${_WIZARD_STEPS[@]}"; do
          for word in "${words[@]}"; do
            if [[ "$word" == "$step" ]]; then
              _WIZARD_REQUESTED_STEPS+=("$step")
              break
            fi
          done
        done
      else
        _WIZARD_PARTIAL=0
        _WIZARD_REQUESTED_STEPS=("${_WIZARD_STEPS[@]}")
      fi
      if [[ -n "$answers" ]]; then
        _wizard_cli_load_answers "$answers"
      fi
      if (( yes )) || [[ -n "$answers" ]]; then
        _WIZARD_INTERACTIVE=0
      elif _wizard_ui_stdin_is_terminal; then
        _WIZARD_INTERACTIVE=1
      else
        _wizard_ui_usage_error "La entrada no es un terminal y el asistente necesita preguntar. Para ejecutarlo sin preguntas: --yes (valores actuales o por defecto) o --answers FICHERO."
      fi
      _wizard_runner_run
      ;;
  esac
}
