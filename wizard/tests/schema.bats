#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# core/schema: grammar, decorators and coherence rules of A5. Every error
# is reported with file:line.

load test_helper

setup() { setup_project; }

# Prints an attribute of a parsed variable.
attr() {
  export KEY="$1" ATTR="$2"
  wz '_wizard_schema_require; printf "%s\n" "${_WIZARD_ATTR[var.$KEY.$ATTR]}"'
}

@test "the schema of the specification loads" {
  schema <<'SCHEMA'
# Acme Portal · configuración de producción
# @defaultRequired=false @defaultSensitive=false
# ---

# --- Aplicación ---
# Nivel de registro
# @type=enum(DEBUG, INFO, WARNING, ERROR)
LOG_LEVEL=INFO

# Minutos de inactividad antes de cerrar la sesión
# Texto de ayuda adicional, opcional, en una o más líneas.
# @ask @type=number(min=5, max=480)
SESSION_MINUTES=60

# Clave de firma de las sesiones. Regenerarla cierra todas las sesiones.
# @sensitive @generate=hex(32)
JWT_SECRET=
SCHEMA
  wz '
    _wizard_schema_require
    echo "vars: ${_WIZARD_VARS[*]}"
    echo "section: ${_WIZARD_SECTIONS[${_WIZARD_ATTR[var.LOG_LEVEL.section]}]}"
    echo "label: ${_WIZARD_ATTR[var.SESSION_MINUTES.label]}"
    echo "help: ${_WIZARD_ATTR[var.SESSION_MINUTES.help]}"
    echo "type: ${_WIZARD_ATTR[var.SESSION_MINUTES.type]}(${_WIZARD_ATTR[var.SESSION_MINUTES.type_args]})"
    echo "ask: ${_WIZARD_ATTR[var.SESSION_MINUTES.ask]}"
    echo "default: ${_WIZARD_ATTR[var.SESSION_MINUTES.default]}"
    echo "generate: ${_WIZARD_ATTR[var.JWT_SECRET.generate]} sensitive: ${_WIZARD_ATTR[var.JWT_SECRET.sensitive]}"
    echo "header: ${_WIZARD_HEADER[*]}"
  '
  assert_success
  assert_output_contains "vars: LOG_LEVEL SESSION_MINUTES JWT_SECRET"
  assert_output_contains "section: Aplicación"
  assert_output_contains "label: Minutos de inactividad antes de cerrar la sesión"
  assert_output_contains "help: Texto de ayuda adicional, opcional, en una o más líneas."
  assert_output_contains "type: number(min=5,max=480)"
  assert_output_contains "ask: 1"
  assert_output_contains "default: 60"
  assert_output_contains "generate: hex:32 sensitive: 1"
  assert_output_contains "header: Acme Portal · configuración de producción"
}

@test "values: unquoted, single quoted, double quoted, empty and with a comment" {
  schema <<'SCHEMA'
A=plain value
B='single # kept $HOME'
C="double 'no'"   # comment
D=
E=with comment # here
F=#literal
H=""
SCHEMA
  # Written apart so that no editor trims the blanks under test.
  printf 'G=   padded   \n' >> .env.schema
  # C carries a single quote: it is rejected later, so read the raw values.
  wz '
    _wizard_schema_load || true
    for key in A B C D E F G H; do printf "%s=[%s]\n" "$key" "${_WIZARD_ATTR[var.$key.raw]}"; done
  '
  assert_success
  assert_output_contains 'A=[plain value]'
  assert_output_contains 'B=[single # kept $HOME]'
  assert_output_contains "C=[double 'no']"
  assert_output_contains 'D=[]'
  assert_output_contains 'E=[with comment]'
  assert_output_contains 'F=[#literal]'
  assert_output_contains 'G=[padded]'
  assert_output_contains 'H=[]'
}

@test "values are never expanded" {
  schema <<'SCHEMA'
A=$HOME/${USER}/$(id)
SCHEMA
  attr A default
  assert_success
  assert_equal "$output" '$HOME/${USER}/$(id)'
}

@test "a schema needs no header, no sections and no final newline; CRLF is tolerated" {
  printf '# Etiqueta\r\n# @type=port\r\nPORT=8080\r\n\r\nOTHER=x' > .env.schema
  wz '_wizard_schema_require; echo "${_WIZARD_VARS[*]} ${_WIZARD_ATTR[var.PORT.type]} ${_WIZARD_ATTR[var.OTHER.default]} [${_WIZARD_ATTR[var.PORT.label]}]"'
  assert_success
  assert_equal "$output" "PORT OTHER port x [Etiqueta]"
}

@test "a variable without comments has no label; several decorators fit in one line" {
  schema <<'SCHEMA'
# @required @type=email @example=admin@tuorganismo.es   # trailing comment
ADMIN_EMAIL=
SCHEMA
  wz '_wizard_schema_require; echo "[${_WIZARD_ATTR[var.ADMIN_EMAIL.label]}] ${_WIZARD_ATTR[var.ADMIN_EMAIL.required]} ${_WIZARD_ATTR[var.ADMIN_EMAIL.type]} ${_WIZARD_ATTR[var.ADMIN_EMAIL.example]}"'
  assert_success
  assert_equal "$output" "[] 1 email admin@tuorganismo.es"
}

@test "@flag=true is @flag; @example admits quotes" {
  schema <<'SCHEMA'
# @required=true @example="Ayuntamiento de Ejemplo"
ORG_NAME=
# @optional @example='otro valor'
OTHER=
SCHEMA
  wz '_wizard_schema_require; echo "${_WIZARD_ATTR[var.ORG_NAME.required]}|${_WIZARD_ATTR[var.ORG_NAME.example]}|${_WIZARD_ATTR[var.OTHER.required]}|${_WIZARD_ATTR[var.OTHER.example]}"'
  assert_success
  assert_equal "$output" "1|Ayuntamiento de Ejemplo||otro valor"
}

@test "free comment blocks are allowed anywhere after the header" {
  schema <<'SCHEMA'
# Cabecera
# ---

# Comentario suelto antes de todo.

# --- Sección ---

# Explicación de la sección,
# en dos líneas.

# Etiqueta
A=1

# Otro comentario suelto al final.
SCHEMA
  wz '_wizard_schema_require; echo "${#_WIZARD_COMMENTS[@]} [${_WIZARD_ATTR[var.A.label]}] ${_WIZARD_ITEMS[*]}"'
  assert_success
  assert_equal "$output" "3 [Etiqueta] comment:0 section:1 comment:1 var:A comment:2"
}

@test "every type is accepted as a default value" {
  schema <<'SCHEMA'
# @type=string
T_STRING=cualquier cosa
# @type=number(min=1)
T_NUMBER=42
# @type=boolean
T_BOOLEAN=true
# @type=port
T_PORT=8080
# @type=publish
T_PUBLISH=127.0.0.1:8443
# @type=domain
T_DOMAIN=Portal.TuOrganismo.es
# @type=url
T_URL=https://portal.tuorganismo.es
# @type=email
T_EMAIL=admin@tuorganismo.es
# @type=timezone
T_ZONE=Europe/Madrid
# @type=enum(a, b)
T_ENUM=b
SCHEMA
  export _WIZARD_ZONEINFO_DIR="$PWD/no-zoneinfo"
  attr T_DOMAIN default
  assert_success
  assert_equal "$output" "portal.tuorganismo.es"
}

# --- Grammar errors -------------------------------------------------------

@test "error: unrecognized line" {
  assert_schema_error 2 "línea no reconocida" <<'SCHEMA'
A=1
export B=2
SCHEMA
}

@test "error: indented lines are not part of the subset" {
  assert_schema_error 1 "línea no reconocida" <<'SCHEMA'
  A=1
SCHEMA
}

@test "error: a name cannot start with a digit" {
  assert_schema_error 1 "línea no reconocida" <<'SCHEMA'
1A=1
SCHEMA
}

@test "error: lowercase name" {
  assert_schema_error 1 "nombre no válido" <<'SCHEMA'
log_level=INFO
SCHEMA
}

@test "error: names of bash and of the environment" {
  local name
  for name in PATH HOME IFS USER PWD SHELL LANG LC_ALL BASH_ENV BASHOPTS UID HOSTNAME RANDOM; do
    printf '%s=x\n' "$name" > .env.schema
    run ./env.sh list
    assert_failure 1
    assert_output_contains ".env.schema:1: «$name» es una variable de bash o del entorno"
  done
}

@test "ENV is a valid name: bash only reads it when an interactive shell starts (D66)" {
  schema <<'SCHEMA'
# Entorno del servicio
# @ask @type=enum(production, development)
ENV=production
SCHEMA
  ./env.sh example > /dev/null
  run ./env.sh --yes
  assert_success
  run grep -c "^ENV='production'$" .env
  assert_equal "$output" 1
  printf "ENV=development\n" > answers.env
  run ./env.sh --answers answers.env
  assert_success
  run grep -c "^ENV='development'$" .env
  assert_equal "$output" 1
  run ./env.sh check
  assert_success
}

@test "error: names reserved for wizard" {
  assert_schema_error 1 "WIZARD_ están reservados" <<'SCHEMA'
WIZARD_ENV_FILE=.env
SCHEMA
}

@test "error: a key defined twice" {
  assert_schema_error 3 "A ya está definida en la línea 1" <<'SCHEMA'
A=1
B=2
A=3
SCHEMA
}

@test "error: unknown decorator" {
  assert_schema_error 1 "decorador desconocido: @secret" <<'SCHEMA'
# @secret
A=
SCHEMA
}

@test "error: repeated decorator" {
  assert_schema_error 2 "@type está repetido en A" <<'SCHEMA'
# @type=port
# @type=number
A=80
SCHEMA
}

@test "error: a decorator written in the wrong form" {
  assert_schema_error 1 "@required no lleva valor" <<'SCHEMA'
# @required=false
A=
SCHEMA
  assert_schema_error 1 "@type necesita un valor" <<'SCHEMA'
# @type
A=
SCHEMA
  assert_schema_error 1 "@values se escribe con paréntesis" <<'SCHEMA'
# @type=boolean @values=1
A=
SCHEMA
  assert_schema_error 1 "@ask no lleva valor" <<'SCHEMA'
# @ask(always)
A=
SCHEMA
}

@test "error: malformed decorator lines" {
  assert_schema_error 1 "se esperaba un decorador" <<'SCHEMA'
# @ask siempre
A=
SCHEMA
  assert_schema_error 1 "texto inesperado después de @type" <<'SCHEMA'
# @type=enum(a, b
A=a
SCHEMA
  assert_schema_error 1 "paréntesis sin cerrar en @values" <<'SCHEMA'
# @values(true=1, false=0
A=
SCHEMA
  assert_schema_error 1 "valor mal escrito en @example" <<'SCHEMA'
# @example="sin cerrar
A=
SCHEMA
}

@test "error: a decorator in a free comment reveals a stray blank line" {
  assert_schema_error 2 "decorador en un comentario suelto" <<'SCHEMA'
# Etiqueta
# @type=port

PORT=80
SCHEMA
}

@test "error: the header only admits its two decorators" {
  assert_schema_error 2 "la cabecera solo admite" <<'SCHEMA'
# Proyecto
# @defaultRequired=true
# ---
A=1
SCHEMA
  assert_schema_error 1 "la cabecera solo admite" <<'SCHEMA'
# @defaultSensitive=false @import(./other)
# ---
A=1
SCHEMA
}

@test "error: a divider outside the header" {
  assert_schema_error 4 "solo cierra la cabecera" <<'SCHEMA'
# Proyecto
# ---
A=1
# ---
B=2
SCHEMA
  assert_schema_error 3 "solo cierra la cabecera" <<'SCHEMA'
A=1

# ---
SCHEMA
}

@test "error: malformed section title" {
  assert_schema_error 1 "sección mal escrita" <<'SCHEMA'
# --- Aplicación
A=1
SCHEMA
}

@test "error: wrong quotes in a value" {
  assert_schema_error 1 "comillas sin cerrar" <<'SCHEMA'
A='sin cerrar
SCHEMA
  assert_schema_error 1 "texto después de las comillas" <<'SCHEMA'
A="uno" dos
SCHEMA
}

@test "error: a missing schema" {
  run ./env.sh list
  assert_failure 1
  assert_output_contains ".env.schema: no existe o no se puede leer"
}

@test "all errors are listed, not only the first" {
  schema <<'SCHEMA'
# @type=port
A=http
# @unknown
B=1
lower=1
SCHEMA
  run ./env.sh list
  assert_failure 1
  assert_output_contains ".env.schema:2: "
  assert_output_contains ".env.schema:3: "
  assert_output_contains ".env.schema:5: "
  assert_output_contains "3 error(es)"
}

# --- Types and coherence --------------------------------------------------

@test "error: unknown or malformed type" {
  assert_schema_error 2 "tipo desconocido: «integer»" <<'SCHEMA'
# @type=integer
A=1
SCHEMA
  assert_schema_error 2 "no admite argumentos" <<'SCHEMA'
# @type=port(80)
A=80
SCHEMA
  assert_schema_error 2 "min (10) es mayor que max (5)" <<'SCHEMA'
# @type=number(min=10, max=5)
A=7
SCHEMA
  assert_schema_error 2 "valor de enum repetido" <<'SCHEMA'
# @type=enum(a, a)
A=a
SCHEMA
  assert_schema_error 2 "enum necesita sus valores" <<'SCHEMA'
# @type=enum
A=a
SCHEMA
}

@test "error: the default value does not match its type" {
  local case type value
  export _WIZARD_ZONEINFO_DIR="$PWD/no-zoneinfo"
  for case in "number:doce" "number(min=5, max=480):3" "boolean:yes" "port:70000" "publish:host:80" \
    "domain:no_valido" "url:portal.es" "email:admin" "timezone:Madrid" "enum(a, b):c"; do
    type="${case%%:*}"
    value="${case#*:}"
    printf '# Etiqueta\n# @type=%s\nA=%s\n' "$type" "$value" > .env.schema
    run ./env.sh list
    assert_failure 1
    assert_output_contains ".env.schema:3: A: el valor por defecto no cumple su tipo"
  done
}

@test "an empty default is valid for any type" {
  schema <<'SCHEMA'
# @type=port
A=
# @type=enum(a, b)
B=
# @type=boolean
C=
SCHEMA
  run ./env.sh list
  assert_success
}

@test "error: @sensitive, @generate and @computed need an empty value in the schema" {
  assert_schema_error 2 "una variable @sensitive va vacía en el esquema" <<'SCHEMA'
# @sensitive
A=hunter2
SCHEMA
  assert_schema_error 2 "va vacía en el esquema" <<'SCHEMA'
# @sensitive @generate=hex(8)
A=abcd
SCHEMA
  assert_schema_error 2 "una variable @computed va vacía en el esquema" <<'SCHEMA'
# @computed
A=https://portal.es
SCHEMA
}

@test "the error about a secret default never shows the value" {
  schema <<'SCHEMA'
# @sensitive
A=hunter2
SCHEMA
  run ./env.sh list
  assert_failure 1
  refute_output_contains hunter2
}

@test "error: @generate and @computed are incompatible with @ask" {
  assert_schema_error 2 "@generate y @ask son incompatibles" <<'SCHEMA'
# @sensitive @generate=hex(8) @ask
A=
SCHEMA
  assert_schema_error 2 "@computed y @ask son incompatibles" <<'SCHEMA'
# @computed @ask
A=
SCHEMA
}

@test "error: @generate needs @sensitive and excludes @computed" {
  assert_schema_error 2 "@generate exige @sensitive" <<'SCHEMA'
# @generate=hex(8)
A=
SCHEMA
  assert_schema_error 2 "@generate y @computed son incompatibles" <<'SCHEMA'
# @sensitive @computed @generate=hex(8)
A=
SCHEMA
}

@test "error: malformed generators" {
  assert_schema_error 2 "generador desconocido: «uuid»" <<'SCHEMA'
# @sensitive @generate=uuid(4)
A=
SCHEMA
  assert_schema_error 2 "generador mal escrito" <<'SCHEMA'
# @sensitive @generate=hex
A=
SCHEMA
  assert_schema_error 2 "el tamaño de hex debe estar entre 1 y 1024" <<'SCHEMA'
# @sensitive @generate=hex(0)
A=
SCHEMA
}

@test "every generator is accepted in the schema" {
  schema <<'SCHEMA'
# @sensitive @generate=hex(32)
A=
# @sensitive @generate=base64(32)
B=
# @sensitive @generate=urlsafe(32)
C=
# @sensitive @generate=password(24) @regenerate=never
D=
# @sensitive @generate=digits(6)
E=
# @sensitive @generate=readable(20)
F=
SCHEMA
  wz '_wizard_schema_require; echo "${_WIZARD_ATTR[var.D.generate]} ${_WIZARD_ATTR[var.D.regenerate]} ${_WIZARD_ATTR[var.F.generate]}"'
  assert_success
  assert_equal "$output" "password:24 never readable:20"
}

@test "error: @regenerate only admits never and needs @generate" {
  assert_schema_error 2 "@regenerate solo admite el valor never" <<'SCHEMA'
# @sensitive @generate=hex(8) @regenerate=always
A=
SCHEMA
  assert_schema_error 2 "@regenerate=never solo tiene sentido junto a @generate" <<'SCHEMA'
# @sensitive @regenerate=never
A=
SCHEMA
}

@test "error: @required and @optional together" {
  assert_schema_error 2 "@required y @optional son incompatibles" <<'SCHEMA'
# @required @optional
A=
SCHEMA
}

@test "error: a default value with a single quote" {
  assert_schema_error 1 "no puede llevar comillas simples" <<'SCHEMA'
A="it's"
SCHEMA
}

@test "a @sensitive @computed variable is a secret with its own format" {
  schema <<'SCHEMA'
# @sensitive @computed
API_KEY=
SCHEMA
  wz '_wizard_schema_require; echo "${_WIZARD_ATTR[var.API_KEY.sensitive]}${_WIZARD_ATTR[var.API_KEY.computed]}"'
  assert_success
  assert_equal "$output" "11"
}
