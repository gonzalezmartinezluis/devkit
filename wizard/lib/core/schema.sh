# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# core/schema: reads the project's .env.schema and the role files of the
# listed modules (A5), links variables to roles and checks coherence.
#
# The schema is data, not a program: it is read line by line and anything
# outside the supported subset is an error with file:line. Errors are
# collected, not thrown, so that "check" can list them all.
#
# Everything parsed lives in _WIZARD_ATTR under composite keys:
#   var.KEY.ATTR    a variable of the project's schema
#   role.NAME.ATTR  a role declared by a module
# Attributes after validation: line, section, label, help, default
# (canonical), type, type_args, required, sensitive, ask, computed,
# generate ("kind:size"), regenerate, example, has_example, role, values,
# store.CANONICAL and canon.STORED (the @values mapping). Flags hold "1" or
# are empty. Roles also carry module, file and bound (the project key).

declare -gA _WIZARD_ATTR=()
declare -ga _WIZARD_VARS=()          # project keys, in file order
declare -ga _WIZARD_ROLES=()         # roles of the listed modules
declare -ga _WIZARD_ITEMS=()         # layout: section:N, var:KEY, comment:N
declare -ga _WIZARD_SECTIONS=("")    # titles; index 0 means "no section"
declare -ga _WIZARD_COMMENTS=()      # free comment blocks
declare -ga _WIZARD_HEADER=()        # text lines of the header
declare -gA _WIZARD_CODE=()          # project key -> name used in code
declare -gA _WIZARD_KEY_OF=()        # name used in code -> project key
declare -ga _WIZARD_SCHEMA_ERRORS=()
declare -ga _WIZARD_EXPORTED=()

declare -ga _WIZARD_TOK_NAMES=() _WIZARD_TOK_FORMS=() _WIZARD_TOK_VALUES=()

# Decorators and how each one is written: flag (@x), value (@x=v) or
# call (@x(args)).
declare -gA _WIZARD_DECORATOR_FORM=(
  [required]=flag [optional]=flag [sensitive]=flag [ask]=flag [computed]=flag
  [example]=value [generate]=value [regenerate]=value [role]=value [type]=value
  [values]=call
)
# The subset a role file admits.
declare -gA _WIZARD_ROLE_DECORATOR=(
  [required]=1 [sensitive]=1 [computed]=1 [example]=1 [generate]=1 [type]=1
)

_wizard_schema_reset() {
  _WIZARD_ATTR=()
  _WIZARD_VARS=()
  _WIZARD_ROLES=()
  _WIZARD_ITEMS=()
  _WIZARD_SECTIONS=("")
  _WIZARD_COMMENTS=()
  _WIZARD_HEADER=()
  _WIZARD_CODE=()
  _WIZARD_KEY_OF=()
  _WIZARD_SCHEMA_ERRORS=()
}

#######################################
# Records a schema error.
# Arguments: FILE LINE MESSAGE (LINE may be empty)
#######################################
_wizard_schema_error() {
  if [[ -n "$2" ]]; then
    _WIZARD_SCHEMA_ERRORS+=("$1:$2: $3")
  else
    _WIZARD_SCHEMA_ERRORS+=("$1: $3")
  fi
}

#######################################
# Checks that a name can be a variable of the .env and a bash global.
# Arguments: NAME
# Outputs: on failure, REPLY
# Returns: 1 if the name is not admitted
#######################################
_wizard_schema_check_name() {
  local LC_ALL=C
  local name="$1"
  local re_name='^[A-Z_][A-Z0-9_]*$'
  if [[ ! "$name" =~ $re_name ]]; then
    REPLY="nombre no válido: «$name» (mayúsculas, cifras y guion bajo; no empieza por una cifra)"
    return 1
  fi
  case "$name" in
    WIZARD_* | _WIZARD_*)
      REPLY="«$name»: los nombres que empiezan por WIZARD_ están reservados"
      return 1
      ;;
    BASH* | LC_* | COMP_* | PS[0-9] | _ \
      | PATH | HOME | IFS | USER | LOGNAME | PWD | OLDPWD | SHELL | ENV | LANG | LANGUAGE | TERM | TMPDIR \
      | UID | EUID | PPID | GROUPS | HOSTNAME | HOSTTYPE | OSTYPE | MACHTYPE | SHLVL | SHELLOPTS \
      | RANDOM | SRANDOM | SECONDS | LINENO | FUNCNAME | PIPESTATUS | DIRSTACK | REPLY \
      | EPOCHSECONDS | EPOCHREALTIME | OPTIND | OPTARG | OPTERR | COLUMNS | LINES \
      | MAIL | MAILPATH | MAILCHECK | CDPATH | GLOBIGNORE | TIMEFORMAT | TMOUT | NO_COLOR \
      | HISTFILE | HISTSIZE | HISTFILESIZE | HISTCONTROL | HISTIGNORE | HISTTIMEFORMAT | HISTCMD)
      REPLY="«$name» es una variable de bash o del entorno: elige otro nombre"
      return 1
      ;;
  esac
}

#######################################
# Splits a decorator comment line into decorators.
# Arguments: TEXT (the line without its leading "#")
# Outputs: _WIZARD_TOK_NAMES, _WIZARD_TOK_FORMS (flag, value or call) and
#   _WIZARD_TOK_VALUES; on error, REPLY
# Returns: 1 if the line is not well formed
#######################################
_wizard_schema_tokenize() {
  local LC_ALL=C
  local rest="$1" name form value
  local re_name='^@([A-Za-z][A-Za-z0-9]*)(.*)$'
  local re_call='^\(([^()]*)\)(.*)$'
  local re_single=$'^\'([^\']*)\'(.*)$'
  local re_double='^"([^"]*)"(.*)$'
  local re_func='^([A-Za-z][A-Za-z0-9]*\([^()]*\))(.*)$'
  local re_bare=$'^([^[:space:]()#"\']+)(.*)$'
  _WIZARD_TOK_NAMES=()
  _WIZARD_TOK_FORMS=()
  _WIZARD_TOK_VALUES=()
  while true; do
    rest="${rest#"${rest%%[![:space:]]*}"}"
    if [[ -z "$rest" || "$rest" == '#'* ]]; then
      return 0
    fi
    if [[ ! "$rest" =~ $re_name ]]; then
      REPLY="se esperaba un decorador (@nombre) y hay «${rest%%[[:space:]]*}»"
      return 1
    fi
    name="${BASH_REMATCH[1]}"
    rest="${BASH_REMATCH[2]}"
    form=flag
    value=""
    if [[ "$rest" == '('* ]]; then
      if [[ ! "$rest" =~ $re_call ]]; then
        REPLY="paréntesis sin cerrar en @$name"
        return 1
      fi
      form=call
      value="${BASH_REMATCH[1]}"
      rest="${BASH_REMATCH[2]}"
    elif [[ "$rest" == '='* ]]; then
      rest="${rest:1}"
      form=value
      if [[ "$rest" =~ $re_single || "$rest" =~ $re_double || "$rest" =~ $re_func || "$rest" =~ $re_bare ]]; then
        value="${BASH_REMATCH[1]}"
        rest="${BASH_REMATCH[2]}"
      else
        REPLY="valor mal escrito en @$name"
        return 1
      fi
    fi
    if [[ -n "$rest" && "$rest" != [[:space:]]* ]]; then
      REPLY="texto inesperado después de @$name"
      return 1
    fi
    _WIZARD_TOK_NAMES+=("$name")
    _WIZARD_TOK_FORMS+=("$form")
    _WIZARD_TOK_VALUES+=("$value")
  done
}

#######################################
# Parses a schema or a role file into _WIZARD_ATTR.
# Arguments: FILE KIND [MODULE]; KIND is "project" or "roles"
#######################################
_wizard_schema_parse() {
  local LC_ALL=C
  local file="$1" kind="$2" module="${3-}"
  local line lineno=0 section=0 first_block=1
  local -a block=() block_at=()
  local re_blank='^[[:space:]]*$'
  local re_divider='^#[[:space:]]*-{3,}[[:space:]]*$'
  local re_section='^#[[:space:]]*---[[:space:]]+(.*[^[:space:]])[[:space:]]+---[[:space:]]*$'
  local re_dashes='^#[[:space:]]*---'
  local re_item='^([A-Za-z_][A-Za-z0-9_]*)=(.*)$'

  if [[ ! -f "$file" || ! -r "$file" ]]; then
    _wizard_schema_error "$file" "" "no existe o no se puede leer"
    return 0
  fi

  # SC2094: "$file" is only named in error messages inside the loop; nothing
  # writes to it.
  # shellcheck disable=SC2094
  while IFS= read -r line || [[ -n "$line" ]]; do
    lineno=$((lineno + 1))
    line="${line%$'\r'}"
    if [[ "$line" =~ $re_blank ]]; then
      _wizard_schema_flush_comment
    elif [[ "$line" =~ $re_divider ]]; then
      if [[ "$kind" == project ]] && (( first_block )); then
        _wizard_schema_header
        block=()
        block_at=()
        first_block=0
      else
        _wizard_schema_error "$file" "$lineno" "el divisor «# ---» solo cierra la cabecera, al principio del esquema"
        _wizard_schema_flush_comment
      fi
    elif [[ "$line" =~ $re_section ]]; then
      local title="${BASH_REMATCH[1]}"
      _wizard_schema_flush_comment
      first_block=0
      if [[ "$kind" == project ]]; then
        _WIZARD_SECTIONS+=("$title")
        section=$(( ${#_WIZARD_SECTIONS[@]} - 1 ))
        _WIZARD_ITEMS+=("section:$section")
      fi
    elif [[ "$line" =~ $re_dashes ]]; then
      _wizard_schema_error "$file" "$lineno" "sección mal escrita; se escribe «# --- Título ---»"
    elif [[ "$line" == '#'* ]]; then
      block+=("$line")
      block_at+=("$lineno")
    elif [[ "$line" =~ $re_item ]]; then
      _wizard_schema_entry "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
      block=()
      block_at=()
      first_block=0
    else
      _wizard_schema_error "$file" "$lineno" "línea no reconocida: se esperaba un comentario, una sección o CLAVE=valor"
    fi
  done < "$file"
  _wizard_schema_flush_comment
}

# The helpers below belong to _wizard_schema_parse and use its local
# variables (file, kind, module, lineno, section, block, block_at).

_wizard_schema_is_decorator_line() {
  local re_decorator='^#[[:space:]]*@'
  [[ "$1" =~ $re_decorator ]]
}

# Text of a comment line: without "#" and one optional blank.
_wizard_schema_comment_text() {
  REPLY="${1#\#}"
  REPLY="${REPLY# }"
}

# A comment block that is not attached to a variable: kept as a free
# comment. Decorators in it are an error: they reveal a stray blank line.
_wizard_schema_flush_comment() {
  local i text="" bad=0
  if (( ${#block[@]} == 0 )); then
    return 0
  fi
  for i in "${!block[@]}"; do
    if _wizard_schema_is_decorator_line "${block[i]}"; then
      _wizard_schema_error "$file" "${block_at[i]}" \
        "decorador en un comentario suelto: los decoradores van pegados a su variable, sin línea en blanco"
      bad=1
    else
      _wizard_schema_comment_text "${block[i]}"
      text+="${text:+$'\n'}$REPLY"
    fi
  done
  if [[ "$kind" == project ]] && (( ! bad )); then
    _WIZARD_COMMENTS+=("$text")
    _WIZARD_ITEMS+=("comment:$(( ${#_WIZARD_COMMENTS[@]} - 1 ))")
  fi
  block=()
  block_at=()
  first_block=0
}

_wizard_schema_header() {
  local i j
  for i in "${!block[@]}"; do
    if ! _wizard_schema_is_decorator_line "${block[i]}"; then
      _wizard_schema_comment_text "${block[i]}"
      _WIZARD_HEADER+=("$REPLY")
      continue
    fi
    if ! _wizard_schema_tokenize "${block[i]#\#}"; then
      _wizard_schema_error "$file" "${block_at[i]}" "$REPLY"
      continue
    fi
    for j in "${!_WIZARD_TOK_NAMES[@]}"; do
      case "${_WIZARD_TOK_NAMES[j]}=${_WIZARD_TOK_VALUES[j]}" in
        defaultRequired=false | defaultSensitive=false) ;;
        *)
          _wizard_schema_error "$file" "${block_at[i]}" \
            "la cabecera solo admite @defaultRequired=false y @defaultSensitive=false, no @${_WIZARD_TOK_NAMES[j]}"
          ;;
      esac
    done
  done
}

# A "KEY=value" line with the comment block above it.
_wizard_schema_entry() {
  local key="$1" raw="$2"
  local ns=var i j name form value label="" help="" has_label=0
  if [[ "$kind" == roles ]]; then
    ns=role
  fi

  if ! _wizard_schema_check_name "$key"; then
    _wizard_schema_error "$file" "$lineno" "$REPLY"
    return 0
  fi
  if [[ -n "${_WIZARD_ATTR[$ns.$key.line]-}" ]]; then
    if [[ "$ns" == var ]]; then
      _wizard_schema_error "$file" "$lineno" \
        "la variable $key ya está definida en la línea ${_WIZARD_ATTR[$ns.$key.line]}"
    else
      _wizard_schema_error "$file" "$lineno" \
        "el papel $key ya está definido en ${_WIZARD_ATTR[$ns.$key.file]}:${_WIZARD_ATTR[$ns.$key.line]}"
    fi
    return 0
  fi

  for i in "${!block[@]}"; do
    if ! _wizard_schema_is_decorator_line "${block[i]}"; then
      _wizard_schema_comment_text "${block[i]}"
      if (( ! has_label )); then
        label="$REPLY"
        has_label=1
      else
        help+="${help:+$'\n'}$REPLY"
      fi
      continue
    fi
    if ! _wizard_schema_tokenize "${block[i]#\#}"; then
      _wizard_schema_error "$file" "${block_at[i]}" "$REPLY"
      continue
    fi
    for j in "${!_WIZARD_TOK_NAMES[@]}"; do
      name="${_WIZARD_TOK_NAMES[j]}"
      form="${_WIZARD_TOK_FORMS[j]}"
      value="${_WIZARD_TOK_VALUES[j]}"
      if [[ -z "${_WIZARD_DECORATOR_FORM[$name]-}" ]]; then
        _wizard_schema_error "$file" "${block_at[i]}" "decorador desconocido: @$name"
        continue
      fi
      if [[ "$ns" == role && -z "${_WIZARD_ROLE_DECORATOR[$name]-}" ]]; then
        _wizard_schema_error "$file" "${block_at[i]}" "@$name no se admite en un fichero de papeles"
        continue
      fi
      # @flag=true is the long spelling of @flag.
      if [[ "${_WIZARD_DECORATOR_FORM[$name]}" == flag && "$form" == value && "$value" == true ]]; then
        form=flag
      fi
      if [[ "$form" != "${_WIZARD_DECORATOR_FORM[$name]}" ]]; then
        case "${_WIZARD_DECORATOR_FORM[$name]}" in
          flag) REPLY="@$name no lleva valor" ;;
          value) REPLY="@$name necesita un valor: @$name=…" ;;
          *) REPLY="@$name se escribe con paréntesis: @$name(…)" ;;
        esac
        _wizard_schema_error "$file" "${block_at[i]}" "$REPLY"
        continue
      fi
      if [[ -n "${_WIZARD_ATTR[$ns.$key.d.$name]+x}" ]]; then
        _wizard_schema_error "$file" "${block_at[i]}" "@$name está repetido en $key"
        continue
      fi
      if [[ "$form" == flag ]]; then
        value=1
      fi
      _WIZARD_ATTR[$ns.$key.d.$name]="$value"
    done
  done

  if ! _wizard_envfile_parse_value "$raw"; then
    _wizard_schema_error "$file" "$lineno" "$key: $REPLY"
    REPLY=""
  fi
  _WIZARD_ATTR[$ns.$key.raw]="$REPLY"
  _WIZARD_ATTR[$ns.$key.line]="$lineno"
  _WIZARD_ATTR[$ns.$key.file]="$file"
  _WIZARD_ATTR[$ns.$key.label]="$label"
  _WIZARD_ATTR[$ns.$key.help]="$help"
  if [[ "$ns" == var ]]; then
    _WIZARD_ATTR[var.$key.section]="$section"
    _WIZARD_VARS+=("$key")
    _WIZARD_ITEMS+=("var:$key")
  else
    _WIZARD_ATTR[role.$key.module]="$module"
    _WIZARD_ROLES+=("$key")
  fi
}

#######################################
# Finds the role file of a step: first in the project's setup directory,
# then among the modules shipped with wizard.
# Arguments: STEP
# Outputs: REPLY
# Returns: 1 if the step declares no roles
#######################################
_wizard_schema_roles_file() {
  local dir
  for dir in "$WIZARD_SETUP_DIR" "$_WIZARD_LIB_DIR/modules"; do
    if [[ -f "$dir/$1.roles" ]]; then
      REPLY="$dir/$1.roles"
      return 0
    fi
  done
  return 1
}

#######################################
# Validates the type, generator and proposed value of every role.
#######################################
_wizard_schema_validate_roles() {
  local role file line raw
  for role in "${_WIZARD_ROLES[@]}"; do
    file="${_WIZARD_ATTR[role.$role.file]}"
    line="${_WIZARD_ATTR[role.$role.line]}"
    raw="${_WIZARD_ATTR[role.$role.raw]}"

    if _wizard_type_parse "${_WIZARD_ATTR[role.$role.d.type]-string}"; then
      _WIZARD_ATTR[role.$role.type]="$_WIZARD_TYPE_NAME"
      _WIZARD_ATTR[role.$role.type_args]="$_WIZARD_TYPE_ARGS"
    else
      _wizard_schema_error "$file" "$line" "$role: $REPLY"
      _WIZARD_ATTR[role.$role.type]=string
      _WIZARD_ATTR[role.$role.type_args]=""
      raw=""
    fi
    _WIZARD_ATTR[role.$role.required]="${_WIZARD_ATTR[role.$role.d.required]-}"
    _WIZARD_ATTR[role.$role.sensitive]="${_WIZARD_ATTR[role.$role.d.sensitive]-}"
    _WIZARD_ATTR[role.$role.computed]="${_WIZARD_ATTR[role.$role.d.computed]-}"
    _WIZARD_ATTR[role.$role.example]="${_WIZARD_ATTR[role.$role.d.example]-}"
    _WIZARD_ATTR[role.$role.has_example]="${_WIZARD_ATTR[role.$role.d.example]+1}"
    _WIZARD_ATTR[role.$role.generate]=""

    if [[ -n "${_WIZARD_ATTR[role.$role.d.generate]+x}" ]]; then
      if ! _wizard_secrets_parse "${_WIZARD_ATTR[role.$role.d.generate]}"; then
        _wizard_schema_error "$file" "$line" "$role: $REPLY"
      elif [[ -z "${_WIZARD_ATTR[role.$role.sensitive]}" ]]; then
        _wizard_schema_error "$file" "$line" "$role: @generate exige @sensitive"
      elif [[ -n "${_WIZARD_ATTR[role.$role.computed]}" ]]; then
        _wizard_schema_error "$file" "$line" "$role: @generate y @computed son incompatibles"
      else
        _WIZARD_ATTR[role.$role.generate]="$_WIZARD_SECRET_KIND:$_WIZARD_SECRET_SIZE"
      fi
    fi

    _wizard_schema_validate_default role "$role" "$raw"
  done
}

#######################################
# Checks a default value and stores its canonical form.
# Arguments: NAMESPACE NAME CANONICAL_VALUE
#######################################
_wizard_schema_validate_default() {
  local ns="$1" name="$2" value="$3" flag
  local file="${_WIZARD_ATTR[$ns.$name.file]}" line="${_WIZARD_ATTR[$ns.$name.line]}"
  _WIZARD_ATTR[$ns.$name.default]=""
  if [[ -z "$value" ]]; then
    return 0
  fi
  for flag in sensitive generate computed; do
    if [[ -n "${_WIZARD_ATTR[$ns.$name.$flag]-}" ]]; then
      _wizard_schema_error "$file" "$line" \
        "$name: una variable @$flag va vacía en el esquema (su valor nunca se escribe aquí)"
      return 0
    fi
  done
  if [[ "$value" == *"'"* ]]; then
    _wizard_schema_error "$file" "$line" "$name: el valor no puede llevar comillas simples (')"
    return 0
  fi
  _wizard_type_normalize "${_WIZARD_ATTR[$ns.$name.type]}" "$value"
  value="$REPLY"
  if ! _wizard_type_check "${_WIZARD_ATTR[$ns.$name.type]}" "${_WIZARD_ATTR[$ns.$name.type_args]}" "$value"; then
    _wizard_schema_error "$file" "$line" "$name: el valor por defecto no cumple su tipo: $REPLY"
    return 0
  fi
  _WIZARD_ATTR[$ns.$name.default]="$value"
}

#######################################
# Links each @role variable to its role and gives every variable the name
# its value has in code: the role for a linked variable, its own name
# otherwise.
#######################################
_wizard_schema_link() {
  local key role other name file="$WIZARD_SCHEMA" line
  for key in "${_WIZARD_VARS[@]}"; do
    line="${_WIZARD_ATTR[var.$key.line]}"
    role="${_WIZARD_ATTR[var.$key.d.role]-}"
    _WIZARD_CODE[$key]="$key"
    _WIZARD_ATTR[var.$key.role]=""
    if [[ -n "${_WIZARD_ATTR[var.$key.d.role]+x}" ]]; then
      if [[ -z "${_WIZARD_ATTR[role.$role.line]-}" ]]; then
        _wizard_schema_error "$file" "$line" \
          "$key: el papel «$role» no existe en ningún módulo de la lista de pasos"
        continue
      fi
      other="${_WIZARD_ATTR[role.$role.bound]-}"
      if [[ -n "$other" ]]; then
        _wizard_schema_error "$file" "$line" \
          "$key: el papel $role ya está enlazado a $other (línea ${_WIZARD_ATTR[var.$other.line]})"
        continue
      fi
      _WIZARD_ATTR[role.$role.bound]="$key"
      _WIZARD_ATTR[var.$key.role]="$role"
      _WIZARD_CODE[$key]="$role"
    fi
    # In code a role name always means the role: a variable may only carry
    # the name of a role if it is linked to that very role.
    if [[ -n "${_WIZARD_ATTR[role.$key.line]-}" && "${_WIZARD_ATTR[var.$key.role]}" != "$key" ]]; then
      _wizard_schema_error "$file" "$line" \
        "$key se llama igual que el papel $key del módulo ${_WIZARD_ATTR[role.$key.module]}: enlázala con @role=$key o cámbiale el nombre"
    fi
  done
  for key in "${_WIZARD_VARS[@]}"; do
    _WIZARD_KEY_OF[${_WIZARD_CODE[$key]}]="$key"
  done
  for name in "${_WIZARD_ROLES[@]}"; do
    if [[ -n "${_WIZARD_ATTR[role.$name.required]-}" && -z "${_WIZARD_ATTR[role.$name.bound]-}" ]]; then
      _wizard_schema_error "$file" "" \
        "falta enlazar el papel obligatorio $name del módulo ${_WIZARD_ATTR[role.$name.module]} (@role=$name)"
    fi
  done
}

#######################################
# Parses @values(a=X, b=Y) of a variable and stores the mapping.
# Arguments: KEY ARGS
# Outputs: on error, REPLY
# Returns: 1 if the mapping is not complete and one to one
#######################################
_wizard_schema_parse_values() {
  local LC_ALL=C
  local key="$1" args="$2" part canonical stored item found missing=""
  local -a parts=() allowed=()
  local -A seen_canonical=() seen_stored=()
  local re_pair='^([^=]+)=(.*)$'
  local re_single=$'^\'([^\']*)\'$'
  local re_double='^"([^"]*)"$'
  local re_bare=$'^[^[:space:]"\']+$'

  _wizard_type_values "${_WIZARD_ATTR[var.$key.type]}" "${_WIZARD_ATTR[var.$key.type_args]}"
  if [[ -z "$REPLY" ]]; then
    REPLY="@values solo se admite en variables boolean o enum"
    return 1
  fi
  IFS=',' read -r -a allowed <<< "$REPLY"
  IFS=',' read -r -a parts <<< "$args"
  for part in "${parts[@]}"; do
    _wizard_trim "$part"
    if [[ ! "$REPLY" =~ $re_pair ]]; then
      REPLY="@values se escribe valor=guardado: «$REPLY»"
      return 1
    fi
    stored="${BASH_REMATCH[2]}"
    _wizard_trim "${BASH_REMATCH[1]}"
    canonical="$REPLY"
    _wizard_trim "$stored"
    stored="$REPLY"
    if [[ "$stored" =~ $re_single || "$stored" =~ $re_double ]]; then
      stored="${BASH_REMATCH[1]}"
    elif [[ ! "$stored" =~ $re_bare ]]; then
      REPLY="@values: el valor guardado de «$canonical» está mal escrito (uno vacío se escribe \"\")"
      return 1
    fi
    found=0
    for item in "${allowed[@]}"; do
      if [[ "$item" == "$canonical" ]]; then found=1; fi
    done
    if (( ! found )); then
      REPLY="@values: «$canonical» no es un valor del tipo"
      return 1
    fi
    if [[ -n "${seen_canonical[$canonical]-}" ]]; then
      REPLY="@values: «$canonical» está repetido"
      return 1
    fi
    if [[ -n "${seen_stored[x$stored]-}" ]]; then
      REPLY="@values: dos valores se guardan igual («$stored»); la correspondencia debe ser uno a uno"
      return 1
    fi
    seen_canonical[$canonical]=1
    seen_stored[x$stored]=1
    _WIZARD_ATTR[var.$key.store.$canonical]="$stored"
    _WIZARD_ATTR[var.$key.canon.$stored]="$canonical"
  done
  for item in "${allowed[@]}"; do
    if [[ -z "${seen_canonical[$item]-}" ]]; then
      missing+="${missing:+, }$item"
    fi
  done
  if [[ -n "$missing" ]]; then
    REPLY="@values debe dar un valor guardado a todos los valores; faltan: $missing"
    return 1
  fi
}

#######################################
# Translates between the value code works with and the one stored in files.
# Only variables with @values differ.
# Arguments: KEY VALUE
# Outputs: REPLY (VALUE itself when there is nothing to translate)
# Returns: 1 if VALUE has no counterpart
#######################################
_wizard_schema_to_stored() {
  local key="$1" value="$2"
  REPLY="$value"
  if [[ -z "${_WIZARD_ATTR[var.$key.values]-}" ]]; then
    return 0
  fi
  if [[ -n "${_WIZARD_ATTR[var.$key.store.$value]+x}" ]]; then
    REPLY="${_WIZARD_ATTR[var.$key.store.$value]}"
    return 0
  fi
  [[ -z "$value" ]]
}

_wizard_schema_to_canonical() {
  local key="$1" value="$2"
  REPLY="$value"
  if [[ -z "${_WIZARD_ATTR[var.$key.values]-}" ]]; then
    return 0
  fi
  if [[ -n "${_WIZARD_ATTR[var.$key.canon.$value]+x}" ]]; then
    REPLY="${_WIZARD_ATTR[var.$key.canon.$value]}"
    return 0
  fi
  [[ -z "$value" ]]
}

#######################################
# Applies the coherence rules of A5 to every variable of the project.
#######################################
_wizard_schema_validate_vars() {
  local key role file="$WIZARD_SCHEMA" line name raw
  for key in "${_WIZARD_VARS[@]}"; do
    line="${_WIZARD_ATTR[var.$key.line]}"
    role="${_WIZARD_ATTR[var.$key.role]}"
    raw="${_WIZARD_ATTR[var.$key.raw]}"
    _WIZARD_ATTR[var.$key.type]=string
    _WIZARD_ATTR[var.$key.type_args]=""
    for name in sensitive computed ask generate regenerate values; do
      _WIZARD_ATTR[var.$key.$name]=""
    done
    _WIZARD_ATTR[var.$key.required]="${_WIZARD_ATTR[var.$key.d.required]-}"
    _WIZARD_ATTR[var.$key.example]="${_WIZARD_ATTR[var.$key.d.example]-}"
    _WIZARD_ATTR[var.$key.has_example]="${_WIZARD_ATTR[var.$key.d.example]+1}"

    if [[ -n "${_WIZARD_ATTR[var.$key.d.role]+x}" ]]; then
      # The role sets what the data is; the project only decides how the
      # variable is filled.
      for name in type sensitive ask computed values; do
        if [[ -n "${_WIZARD_ATTR[var.$key.d.$name]+x}" ]]; then
          _wizard_schema_error "$file" "$line" \
            "$key: @$name no se admite junto a @role (lo fija el papel o lo pregunta el módulo)"
        fi
      done
      if [[ -z "$role" ]]; then
        # The link failed and is already reported: nothing else can be checked.
        _WIZARD_ATTR[var.$key.default]=""
        continue
      fi
      _WIZARD_ATTR[var.$key.type]="${_WIZARD_ATTR[role.$role.type]}"
      _WIZARD_ATTR[var.$key.type_args]="${_WIZARD_ATTR[role.$role.type_args]}"
      _WIZARD_ATTR[var.$key.sensitive]="${_WIZARD_ATTR[role.$role.sensitive]}"
      _WIZARD_ATTR[var.$key.computed]="${_WIZARD_ATTR[role.$role.computed]}"
      if [[ -z "${_WIZARD_ATTR[var.$key.label]}" ]]; then
        _WIZARD_ATTR[var.$key.label]="${_WIZARD_ATTR[role.$role.label]}"
        _WIZARD_ATTR[var.$key.help]="${_WIZARD_ATTR[role.$role.help]}"
      fi
    else
      if _wizard_type_parse "${_WIZARD_ATTR[var.$key.d.type]-string}"; then
        _WIZARD_ATTR[var.$key.type]="$_WIZARD_TYPE_NAME"
        _WIZARD_ATTR[var.$key.type_args]="$_WIZARD_TYPE_ARGS"
      else
        _wizard_schema_error "$file" "$line" "$key: $REPLY"
        raw=""
      fi
      _WIZARD_ATTR[var.$key.sensitive]="${_WIZARD_ATTR[var.$key.d.sensitive]-}"
      _WIZARD_ATTR[var.$key.computed]="${_WIZARD_ATTR[var.$key.d.computed]-}"
      _WIZARD_ATTR[var.$key.ask]="${_WIZARD_ATTR[var.$key.d.ask]-}"
    fi

    if [[ -n "${_WIZARD_ATTR[var.$key.d.required]+x}" && -n "${_WIZARD_ATTR[var.$key.d.optional]+x}" ]]; then
      _wizard_schema_error "$file" "$line" "$key: @required y @optional son incompatibles"
    fi

    if [[ -n "${_WIZARD_ATTR[var.$key.d.generate]+x}" ]]; then
      if ! _wizard_secrets_parse "${_WIZARD_ATTR[var.$key.d.generate]}"; then
        _wizard_schema_error "$file" "$line" "$key: $REPLY"
      elif [[ -z "${_WIZARD_ATTR[var.$key.sensitive]}" ]]; then
        _wizard_schema_error "$file" "$line" "$key: @generate exige @sensitive"
      elif [[ -n "${_WIZARD_ATTR[var.$key.computed]}" ]]; then
        _wizard_schema_error "$file" "$line" "$key: @generate y @computed son incompatibles"
      elif [[ -n "${_WIZARD_ATTR[var.$key.ask]}" ]]; then
        _wizard_schema_error "$file" "$line" "$key: @generate y @ask son incompatibles"
      else
        _WIZARD_ATTR[var.$key.generate]="$_WIZARD_SECRET_KIND:$_WIZARD_SECRET_SIZE"
      fi
    fi
    if [[ -n "${_WIZARD_ATTR[var.$key.computed]}" && -n "${_WIZARD_ATTR[var.$key.ask]}" ]]; then
      _wizard_schema_error "$file" "$line" "$key: @computed y @ask son incompatibles"
    fi

    if [[ -n "${_WIZARD_ATTR[var.$key.d.regenerate]+x}" ]]; then
      if [[ "${_WIZARD_ATTR[var.$key.d.regenerate]}" != never ]]; then
        _wizard_schema_error "$file" "$line" "$key: @regenerate solo admite el valor never"
      elif [[ -z "${_WIZARD_ATTR[var.$key.d.generate]+x}" ]]; then
        _wizard_schema_error "$file" "$line" "$key: @regenerate=never solo tiene sentido junto a @generate"
      else
        _WIZARD_ATTR[var.$key.regenerate]=never
      fi
    fi

    if [[ -z "$role" && -n "${_WIZARD_ATTR[var.$key.d.values]+x}" ]]; then
      if _wizard_schema_parse_values "$key" "${_WIZARD_ATTR[var.$key.d.values]}"; then
        _WIZARD_ATTR[var.$key.values]=1
        if ! _wizard_schema_to_canonical "$key" "$raw"; then
          _wizard_schema_error "$file" "$line" \
            "$key: el valor por defecto no es ninguno de los que guarda @values"
          raw=""
        else
          raw="$REPLY"
        fi
      else
        _wizard_schema_error "$file" "$line" "$key: $REPLY"
        raw=""
      fi
    fi

    _wizard_schema_validate_default var "$key" "$raw"
  done

  # @ask variables are asked by the step "vars": without it nobody would.
  if ! wizard_has_step vars; then
    for key in "${_WIZARD_VARS[@]}"; do
      if [[ -n "${_WIZARD_ATTR[var.$key.ask]}" ]]; then
        _wizard_schema_error "$file" "${_WIZARD_ATTR[var.$key.line]}" \
          "$key: las variables @ask las pregunta el paso «vars», que no está en wizard_steps"
        break
      fi
    done
  fi
}

#######################################
# Loads the project's schema and the roles of the listed steps.
# Globals: WIZARD_SCHEMA, _WIZARD_STEPS
# Outputs: the schema tables and _WIZARD_SCHEMA_ERRORS
# Returns: 1 if the schema has errors
#######################################
_wizard_schema_load() {
  local step
  _wizard_schema_reset
  _wizard_schema_parse "$WIZARD_SCHEMA" project
  # SC2153: _WIZARD_STEPS is set by wizard_steps, in wizard.sh.
  # shellcheck disable=SC2153
  for step in "${_WIZARD_STEPS[@]}"; do
    if _wizard_schema_roles_file "$step"; then
      _wizard_schema_parse "$REPLY" roles "$step"
    fi
  done
  _wizard_schema_validate_roles
  _wizard_schema_link
  _wizard_schema_validate_vars
  (( ${#_WIZARD_SCHEMA_ERRORS[@]} == 0 ))
}

#######################################
# Loads the schema and ends with the list of errors if it is not valid.
#######################################
_wizard_schema_require() {
  local message
  if _wizard_schema_load; then
    return 0
  fi
  for message in "${_WIZARD_SCHEMA_ERRORS[@]}"; do
    wizard_error "$message"
  done
  wizard_fail "El esquema tiene ${#_WIZARD_SCHEMA_ERRORS[@]} error(es). No se ha cambiado nada."
}

#######################################
# Gives every variable its default value, as code sees it: a global named
# after the role for linked variables and after the key for the rest.
# Roles nobody linked exist too, with the module's proposal, so that the
# module's code never trips on an unset variable; they are never saved.
#######################################
_wizard_schema_apply_defaults() {
  local key role
  for key in "${_WIZARD_VARS[@]}"; do
    printf -v "${_WIZARD_CODE[$key]}" '%s' "${_WIZARD_ATTR[var.$key.default]-}"
  done
  for role in "${_WIZARD_ROLES[@]}"; do
    if [[ -z "${_WIZARD_ATTR[role.$role.bound]-}" ]]; then
      printf -v "$role" '%s' "${_WIZARD_ATTR[role.$role.default]-}"
    fi
  done
}

#######################################
# Finds the variables that are also exported in the environment of whoever
# runs env.sh. bash keeps them exported once the assistant gives them their
# value, so every program the assistant starts sees the assistant's value
# instead of the one of the environment.
# Outputs: _WIZARD_EXPORTED (names as code sees them: role or key)
#######################################
_wizard_schema_find_exported() {
  local name key role
  local -A exported=()
  _WIZARD_EXPORTED=()
  while IFS= read -r name; do
    exported[$name]=1
  done < <(compgen -e)
  for key in "${_WIZARD_VARS[@]}"; do
    if [[ -n "${exported[${_WIZARD_CODE[$key]}]-}" ]]; then
      _WIZARD_EXPORTED+=("${_WIZARD_CODE[$key]}")
    fi
  done
  for role in "${_WIZARD_ROLES[@]}"; do
    if [[ -z "${_WIZARD_ATTR[role.$role.bound]-}" && -n "${exported[$role]-}" ]]; then
      _WIZARD_EXPORTED+=("$role")
    fi
  done
}

#######################################
# Warns about each variable found by _wizard_schema_find_exported.
#######################################
_wizard_schema_warn_exported() {
  local name
  _wizard_schema_find_exported
  for name in "${_WIZARD_EXPORTED[@]}"; do
    wizard_warn "$name está exportada en tu entorno y también es una variable del asistente:" \
      "los programas que este lance verán el valor del asistente, no el de tu entorno." \
      "Para evitarlo: env -u $name $(_wizard_cli_script) …"
  done
}

#######################################
# Validates the value a variable would be saved with.
# Arguments: KEY CANONICAL_VALUE
# Outputs: on failure, REPLY with the reason (never the value)
# Returns: 1 if the value is not valid
#######################################
_wizard_schema_check_value() {
  local key="$1" value="$2"
  if [[ -z "$value" ]]; then
    if [[ -n "${_WIZARD_ATTR[var.$key.required]-}" ]]; then
      REPLY="es obligatoria y está vacía"
      return 1
    fi
    return 0
  fi
  if [[ "$value" == *"'"* ]]; then
    REPLY="no puede llevar comillas simples (')"
    return 1
  fi
  _wizard_type_normalize "${_WIZARD_ATTR[var.$key.type]}" "$value"
  _wizard_type_check "${_WIZARD_ATTR[var.$key.type]}" "${_WIZARD_ATTR[var.$key.type_args]}" "$REPLY"
}
