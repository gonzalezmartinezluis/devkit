# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/envfile: reads and writes the .env (A10) and generates .env.example
# (A11). Files carry the project's names and stored values; code works with
# role names and canonical values. The translation happens only here.

declare -gA _WIZARD_ENV_RAW=()        # key -> stored value found in the file
declare -gA _WIZARD_ENV_MALFORMED=()  # keys whose value is badly quoted
declare -ga _WIZARD_ENV_UNKNOWN=()    # lines of keys the schema does not know
declare -gA _WIZARD_PREVIOUS=()       # code name -> value when the run began
declare -g _WIZARD_ENV_EXISTS=0

#######################################
# Parses the value of a "KEY=value" line: unquoted, 'single' or "double"
# quoted; one line; no expansion and no escapes. Unquoted, " #" starts a
# comment.
# Arguments: RAW (the text after "=")
# Outputs: REPLY with the value; on error, with the reason
# Returns: 1 if the quotes are wrong
#######################################
_wizard_envfile_parse_value() {
  local LC_ALL=C
  local raw="$1" trimmed
  local re_single=$'^\'([^\']*)\'[[:space:]]*(#.*)?$'
  local re_double='^"([^"]*)"[[:space:]]*(#.*)?$'
  trimmed="${raw#"${raw%%[![:space:]]*}"}"
  case "$trimmed" in
    \'* | \"*)
      if [[ "$trimmed" =~ $re_single || "$trimmed" =~ $re_double ]]; then
        REPLY="${BASH_REMATCH[1]}"
        return 0
      fi
      REPLY="comillas sin cerrar o texto después de las comillas"
      return 1
      ;;
  esac
  _wizard_trim "${raw%%[[:space:]]#*}"
}

#######################################
# Reads an env file without touching any variable.
# Arguments: FILE
# Outputs: _WIZARD_ENV_EXISTS, _WIZARD_ENV_RAW (the last definition of a
#   key wins), _WIZARD_ENV_MALFORMED and _WIZARD_ENV_UNKNOWN
#######################################
_wizard_envfile_read() {
  local LC_ALL=C
  local file="$1" line key rest
  local re_item='^([A-Za-z_][A-Za-z0-9_]*)=(.*)$'
  _WIZARD_ENV_RAW=()
  _WIZARD_ENV_MALFORMED=()
  _WIZARD_ENV_UNKNOWN=()
  _WIZARD_ENV_EXISTS=0
  if [[ ! -f "$file" ]]; then
    return 0
  fi
  if [[ ! -r "$file" ]]; then
    wizard_fail "No se puede leer $file."
  fi
  _WIZARD_ENV_EXISTS=1
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    if [[ ! "$line" =~ $re_item ]]; then
      continue
    fi
    key="${BASH_REMATCH[1]}"
    rest="${BASH_REMATCH[2]}"
    if [[ -z "${_WIZARD_CODE[$key]+x}" ]]; then
      _WIZARD_ENV_UNKNOWN+=("$line")
    elif _wizard_envfile_parse_value "$rest"; then
      _WIZARD_ENV_RAW[$key]="$REPLY"
      unset "_WIZARD_ENV_MALFORMED[$key]"
    else
      _WIZARD_ENV_RAW[$key]=""
      _WIZARD_ENV_MALFORMED[$key]=1
    fi
  done < "$file"
}

#######################################
# Loads the .env over the defaults: a key that is present and empty counts
# as empty; an absent key keeps its default. Values are translated to what
# code sees. A stored value with no counterpart is loaded as it is, so that
# validation can point at the variable.
# Globals: WIZARD_ENV_FILE
# Outputs: the variables and _WIZARD_PREVIOUS
#######################################
_wizard_envfile_load() {
  local key code
  _wizard_envfile_read "$WIZARD_ENV_FILE"
  _WIZARD_PREVIOUS=()
  for key in "${_WIZARD_VARS[@]}"; do
    if [[ -z "${_WIZARD_ENV_RAW[$key]+x}" ]]; then
      continue
    fi
    _wizard_schema_to_canonical "$key" "${_WIZARD_ENV_RAW[$key]}" || true
    code="${_WIZARD_CODE[$key]}"
    printf -v "$code" '%s' "$REPLY"
    _WIZARD_PREVIOUS[$code]="$REPLY"
  done
}

# --- Migrations (setup/migrations.sh) ---------------------------------------------
#
# Rules that adapt the .env of an earlier version of the project. They talk
# about keys of the file, so they use the project's names.

declare -ga _WIZARD_ENV_STALE=()        # retired or renamed keys still in the file
declare -ga _WIZARD_MIGRATION_NOTES=()  # what to tell when the file is rewritten
declare -g _WIZARD_MIGRATING=0

# Removes a key from the lines kept apart as unknown.
# Outputs: REPLY with its value; returns 1 if the file did not have it
_wizard_migrations_take() {
  local key="$1" line found=1 value=""
  local -a kept=()
  for line in "${_WIZARD_ENV_UNKNOWN[@]}"; do
    if [[ "$line" == "$key="* ]]; then
      found=0
      _wizard_envfile_parse_value "${line#*=}" || REPLY=""
      value="$REPLY"
    else
      kept+=("$line")
    fi
  done
  _WIZARD_ENV_UNKNOWN=("${kept[@]}")
  REPLY="$value"
  return "$found"
}

_wizard_migrations_only() {
  if (( ! _WIZARD_MIGRATING )); then
    wizard_fail "$1 solo se puede usar en $WIZARD_SETUP_DIR/migrations.sh."
  fi
}

#######################################
# A key changed its name: the value of OLD passes to NEW, unless the file
# already has NEW.
# Arguments: OLD NEW (names in the project's files)
#######################################
wizard_renamed() {
  local old="${1-}" new="${2-}" code
  _wizard_migrations_only wizard_renamed
  if [[ $# -ne 2 || -z "${_WIZARD_CODE[$new]+x}" ]]; then
    wizard_fail "wizard_renamed: «$new» no es una variable del esquema (uso: wizard_renamed ANTIGUA NUEVA)."
  fi
  if [[ -n "${_WIZARD_CODE[$old]+x}" ]]; then
    wizard_fail "wizard_renamed: $old sigue en el esquema; no puede ser un nombre antiguo."
  fi
  if ! _wizard_migrations_take "$old"; then
    return 0
  fi
  _WIZARD_ENV_STALE+=("$old")
  if [[ -n "${_WIZARD_ENV_RAW[$new]+x}" ]]; then
    _WIZARD_MIGRATION_NOTES+=("$old ya no se usa (su sustituta, $new, ya estaba en el fichero): se ha retirado.")
    return 0
  fi
  code="${_WIZARD_CODE[$new]}"
  _wizard_schema_to_canonical "$new" "$REPLY" || true
  printf -v "$code" '%s' "$REPLY"
  _WIZARD_PREVIOUS[$code]="$REPLY"
  _WIZARD_MIGRATION_NOTES+=("$old ha pasado a llamarse $new: se conserva su valor.")
}

#######################################
# Keys that are no longer used: they are not written again.
# Arguments: VAR... (names in the project's files)
#######################################
wizard_retired() {
  local key
  _wizard_migrations_only wizard_retired
  for key in "$@"; do
    if [[ -n "${_WIZARD_CODE[$key]+x}" ]]; then
      wizard_fail "wizard_retired: $key sigue en el esquema; no puede estar retirada."
    fi
    if _wizard_migrations_take "$key"; then
      _WIZARD_ENV_STALE+=("$key")
      _WIZARD_MIGRATION_NOTES+=("$key ya no se usa: se ha retirado.")
    fi
  done
}

#######################################
# Runs the project's migrations, if any, over the loaded .env. Besides the
# two rules, the file may hold code that adapts values with wizard_set.
#######################################
_wizard_migrations_load() {
  _WIZARD_ENV_STALE=()
  _WIZARD_MIGRATION_NOTES=()
  if [[ ! -f "$WIZARD_SETUP_DIR/migrations.sh" ]]; then
    return 0
  fi
  _WIZARD_MIGRATING=1
  # shellcheck source=/dev/null
  source "$WIZARD_SETUP_DIR/migrations.sh"
  _WIZARD_MIGRATING=0
}

#######################################
# Writes the .env from the current values: sections and variables in the
# order of the schema, the project's names and stored values, always in
# single quotes; unknown keys are kept at the end. The file is replaced
# atomically after a copy of the previous one.
# Globals: WIZARD_ENV_FILE, WIZARD_ENV_MODE, WIZARD_BACKUPS
#######################################
_wizard_envfile_write() {
  local file="$WIZARD_ENV_FILE" dir base tmp key code value count
  local -A stored=()

  for key in "${_WIZARD_VARS[@]}"; do
    code="${_WIZARD_CODE[$key]}"
    value="${!code-}"
    if ! _wizard_schema_to_stored "$key" "$value"; then
      wizard_fail "$key tiene un valor que su @values no sabe guardar. No se ha cambiado nada."
    fi
    value="$REPLY"
    if [[ "$value" == *"'"* ]]; then
      wizard_fail "$key lleva una comilla simple ('): no se puede guardar. No se ha cambiado nada."
    fi
    if [[ "$value" == *$'\n'* || "$value" == *$'\r'* ]]; then
      wizard_fail "$key ocupa más de una línea: no se puede guardar. No se ha cambiado nada."
    fi
    stored[$key]="$value"
  done

  dir="$(dirname -- "$file")"
  base="$(basename -- "$file")"
  if [[ ! -d "$dir" ]]; then
    wizard_fail "No existe el directorio de $file. No se ha cambiado nada."
  fi
  tmp="$(mktemp "$dir/.$base.XXXXXX")" || wizard_fail "No se puede escribir en $dir. No se ha cambiado nada."
  _WIZARD_TMP_FILES+=("$tmp")
  chmod "$WIZARD_ENV_MODE" "$tmp"
  _wizard_envfile_render > "$tmp"

  for key in "${_WIZARD_VARS[@]}"; do
    count="$(grep -c "^$key=" "$tmp" || true)"
    if [[ "$count" != 1 ]]; then
      rm -f -- "$tmp"
      wizard_fail "$key aparece $count veces en el .env generado (error de wizard). No se ha cambiado nada."
    fi
  done

  if [[ -f "$file" ]]; then
    _wizard_files_backup "$file"
    if [[ -n "$REPLY" ]]; then
      wizard_info "Copia del fichero anterior: $(basename -- "$REPLY")"
    fi
  fi
  mv -f -- "$tmp" "$file"
}

# Belongs to _wizard_envfile_write: uses its "stored" table.
_wizard_envfile_render() {
  local item key line open=0
  printf '# %sgenerado por wizard %s el %s\n' \
    "${_WIZARD_PROJECT_NAME:+$_WIZARD_PROJECT_NAME · }" "$(_wizard_version)" "$(date '+%Y-%m-%d %H:%M')"
  printf '# Valores entre comillas simples: nada dentro de ellas se interpreta.\n'
  for item in "${_WIZARD_ITEMS[@]}"; do
    case "$item" in
      section:*)
        printf '\n# --- %s ---\n' "${_WIZARD_SECTIONS[${item#section:}]}"
        open=1
        ;;
      var:*)
        key="${item#var:}"
        if (( ! open )); then
          printf '\n'
          open=1
        fi
        printf "%s='%s'\n" "$key" "${stored[$key]}"
        ;;
    esac
  done
  if (( ${#_WIZARD_ENV_UNKNOWN[@]} > 0 )); then
    printf '\n# --- Otras variables (añadidas a mano; el asistente las conserva) ---\n'
    for line in "${_WIZARD_ENV_UNKNOWN[@]}"; do
      printf '%s\n' "$line"
    done
  fi
}

# Prints text as comment lines.
_wizard_example_comment() {
  local line
  while IFS= read -r line; do
    if [[ -n "$line" ]]; then
      printf '# %s\n' "$line"
    else
      printf '#\n'
    fi
  done <<< "$1"
}

# Prints what the decorators of a variable mean, as comment lines.
_wizard_example_hints() {
  local key="$1" item list=""
  local -a items=()
  local type="${_WIZARD_ATTR[var.$key.type]}" args="${_WIZARD_ATTR[var.$key.type_args]}"

  _wizard_type_values "$type" "$args"
  if [[ -n "$REPLY" ]]; then
    IFS=',' read -r -a items <<< "$REPLY"
    for item in "${items[@]}"; do
      if [[ -n "${_WIZARD_ATTR[var.$key.values]}" ]]; then
        _wizard_schema_to_stored "$key" "$item" || true
        list+="${list:+, }${REPLY:-\"\"} ($item)"
      else
        list+="${list:+, }$item"
      fi
    done
    printf '# Valores: %s\n' "$list"
  else
    _wizard_type_describe "$type" "$args"
    if [[ -n "$REPLY" ]]; then
      printf '# %s\n' "$REPLY"
    fi
  fi
  if [[ -n "${_WIZARD_ATTR[var.$key.required]}" ]]; then
    printf '# Obligatorio\n'
  fi
  if [[ -n "${_WIZARD_ATTR[var.$key.generate]}" ]]; then
    printf '# Secreto: lo genera ./env.sh\n'
  elif [[ -n "${_WIZARD_ATTR[var.$key.computed]}" && -n "${_WIZARD_ATTR[var.$key.sensitive]}" ]]; then
    printf '# Secreto: lo calcula ./env.sh\n'
  elif [[ -n "${_WIZARD_ATTR[var.$key.computed]}" ]]; then
    printf '# Lo calcula ./env.sh\n'
  elif [[ -n "${_WIZARD_ATTR[var.$key.sensitive]}" ]]; then
    printf '# Secreto: se pregunta\n'
  fi
  if [[ -n "${_WIZARD_ATTR[var.$key.has_example]}" ]]; then
    printf '# Ejemplo: %s\n' "${_WIZARD_ATTR[var.$key.example]}"
  fi
}

#######################################
# Prints .env.example: the schema with its sections and comments, the
# decorators turned into text and the project's stored values. The output
# depends only on the schema (no dates).
#######################################
_wizard_example_render() {
  local LC_ALL=C
  local item key line value
  local re_plain='^[A-Za-z0-9_.,:/@%+=-]+$'
  printf '# Generado desde %s. No editar: se regenera con ./env.sh example.\n' "$(basename -- "$WIZARD_SCHEMA")"
  for line in "${_WIZARD_HEADER[@]}"; do
    _wizard_example_comment "$line"
  done
  for item in "${_WIZARD_ITEMS[@]}"; do
    printf '\n'
    case "$item" in
      section:*)
        printf '# --- %s ---\n' "${_WIZARD_SECTIONS[${item#section:}]}"
        ;;
      comment:*)
        _wizard_example_comment "${_WIZARD_COMMENTS[${item#comment:}]}"
        ;;
      var:*)
        key="${item#var:}"
        if [[ -n "${_WIZARD_ATTR[var.$key.label]}" ]]; then
          _wizard_example_comment "${_WIZARD_ATTR[var.$key.label]}"
        fi
        if [[ -n "${_WIZARD_ATTR[var.$key.help]}" ]]; then
          _wizard_example_comment "${_WIZARD_ATTR[var.$key.help]}"
        fi
        _wizard_example_hints "$key"
        _wizard_schema_to_stored "$key" "${_WIZARD_ATTR[var.$key.default]}" || true
        value="$REPLY"
        if [[ -z "$value" || "$value" =~ $re_plain ]]; then
          printf '%s=%s\n' "$key" "$value"
        else
          printf "%s='%s'\n" "$key" "$value"
        fi
        ;;
    esac
  done
}

#######################################
# Writes .env.example (mode 644) if it differs from what the schema gives.
# Globals: WIZARD_EXAMPLE
#######################################
_wizard_example_write() {
  local file="$WIZARD_EXAMPLE" dir base tmp
  dir="$(dirname -- "$file")"
  base="$(basename -- "$file")"
  tmp="$(mktemp "$dir/.$base.XXXXXX")" || wizard_fail "No se puede escribir en $dir."
  _WIZARD_TMP_FILES+=("$tmp")
  _wizard_example_render > "$tmp"
  if [[ -f "$file" ]] && _wizard_files_same_as_stdin "$file" < "$tmp"; then
    rm -f -- "$tmp"
    wizard_ok "$file ya estaba al día."
    return 0
  fi
  chmod 644 "$tmp"
  mv -f -- "$tmp" "$file"
  wizard_ok "$file generado desde $WIZARD_SCHEMA."
}
