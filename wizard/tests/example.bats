#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# ./env.sh example: .env.example generated from the schema (A11).

load test_helper

setup() {
  STEPS="vars"
  setup_project
}

full_schema() {
  schema <<'SCHEMA'
# Acme Portal · configuración de producción
# Segunda línea de la cabecera.
# @defaultRequired=false @defaultSensitive=false
# ---

# Comentario suelto: se copia tal cual.

# --- Aplicación ---
# Nivel de registro
# @type=enum(DEBUG, INFO, WARNING, ERROR)
LOG_LEVEL=INFO

# Minutos de inactividad antes de cerrar la sesión
# Texto de ayuda adicional,
# en dos líneas.
# @ask @type=number(min=5, max=480)
SESSION_MINUTES=60

# @type=number(min=1)
WORKERS=4

# @type=number(max=9)
RETRIES=

# @type=number
OFFSET=

# Nombre del organismo
# @required @example="Ayuntamiento de Ejemplo"
ORG_NAME=

# Texto con espacios
GREETING=Hola, mundo

# --- Claves ---
# Clave de firma de las sesiones
# @sensitive @generate=hex(32)
JWT_SECRET=

# Contraseña del servidor de correo
# @sensitive @ask
SMTP_PASS=

# Dirección pública
# @computed @type=url
PUBLIC_URL=

# Clave con prefijo
# @sensitive @computed
API_KEY=

# --- Opciones ---
# Cuatro ojos
# @ask @type=boolean @values(true=1, false=0)
FOUR_EYES=0

# @type=boolean
DEBUG_MODE=false

# @type=enum(a, b) @values(a="", b=on)
SWITCH=on

# @type=port
APP_PORT=8080
# @type=publish
PUBLISHED=127.0.0.1:8443
# @type=domain
DOMAIN_NAME=portal.tuorganismo.es
# @type=email
ADMIN_EMAIL=
# @type=timezone
TIME_ZONE=Europe/Madrid
SCHEMA
  export _WIZARD_ZONEINFO_DIR="$PWD/no-zoneinfo"
}

@test "example: writes the file with mode 644" {
  full_schema
  run ./env.sh example
  assert_success
  assert_output_contains ".env.example generado desde .env.schema"
  assert_equal "$(stat -c %a .env.example)" 644
}

@test "example: the whole file, decorators turned into text" {
  full_schema
  ./env.sh example
  run cat .env.example
  assert_equal "$output" "# Generado desde .env.schema. No editar: se regenera con ./env.sh example.
# Acme Portal · configuración de producción
# Segunda línea de la cabecera.

# Comentario suelto: se copia tal cual.

# --- Aplicación ---

# Nivel de registro
# Valores: DEBUG, INFO, WARNING, ERROR
LOG_LEVEL=INFO

# Minutos de inactividad antes de cerrar la sesión
# Texto de ayuda adicional,
# en dos líneas.
# Número entre 5 y 480
SESSION_MINUTES=60

# Número mayor o igual que 1
WORKERS=4

# Número menor o igual que 9
RETRIES=

# Número entero
OFFSET=

# Nombre del organismo
# Obligatorio
# Ejemplo: Ayuntamiento de Ejemplo
ORG_NAME=

# Texto con espacios
GREETING='Hola, mundo'

# --- Claves ---

# Clave de firma de las sesiones
# Secreto: lo genera ./env.sh
JWT_SECRET=

# Contraseña del servidor de correo
# Secreto: se pregunta
SMTP_PASS=

# Dirección pública
# URL: http:// o https://
# Lo calcula ./env.sh
PUBLIC_URL=

# Clave con prefijo
# Secreto: lo calcula ./env.sh
API_KEY=

# --- Opciones ---

# Cuatro ojos
# Valores: 1 (true), 0 (false)
FOUR_EYES=0

# Valores: true, false
DEBUG_MODE=false

# Valores: \"\" (a), on (b)
SWITCH=on

# Puerto: de 1 a 65535
APP_PORT=8080

# Puerto publicado: puerto o IP:puerto
PUBLISHED=127.0.0.1:8443

# Nombre de dominio
DOMAIN_NAME=portal.tuorganismo.es

# Dirección de correo
ADMIN_EMAIL=

# Zona horaria: Región/Ciudad o UTC
TIME_ZONE=Europe/Madrid"
}

@test "example: no decorator survives" {
  full_schema
  ./env.sh example
  run grep -n '^# *@' .env.example
  assert_failure 1
}

@test "example: is deterministic" {
  full_schema
  ./env.sh example
  cp .env.example first
  rm .env.example
  sleep 1
  TZ=Asia/Tokyo LC_ALL=C ./env.sh example
  cmp first .env.example
}

@test "example: an up-to-date file is not rewritten" {
  full_schema
  ./env.sh example
  local inode
  inode="$(stat -c %i .env.example)"
  run ./env.sh example
  assert_success
  assert_output_contains ".env.example ya estaba al día"
  assert_equal "$(stat -c %i .env.example)" "$inode"
  run bash -c 'ls -A | grep "^\.\.env" || true'
  assert_equal "$output" ""
}

@test "example: a stale file is replaced" {
  full_schema
  echo "stale" > .env.example
  chmod 600 .env.example
  run ./env.sh example
  assert_success
  assert_output_contains "generado"
  assert_equal "$(head -c 14 .env.example)" "# Generado des"
  assert_equal "$(stat -c %a .env.example)" 644
}

@test "example: can be loaded as an env file and gives the defaults back" {
  full_schema
  ./env.sh example
  export WIZARD_ENV_FILE=.env.example
  wz_loaded 'echo "$LOG_LEVEL|$GREETING|$FOUR_EYES|$SWITCH|$APP_PORT|[$JWT_SECRET]"'
  assert_success
  assert_equal "$output" "INFO|Hola, mundo|false|b|8080|[]"
}

@test "example: WIZARD_EXAMPLE and WIZARD_SCHEMA choose other files" {
  mkdir conf
  printf 'A=1\n' > conf/app.schema
  export WIZARD_SCHEMA=conf/app.schema WIZARD_EXAMPLE=conf/app.example
  run ./env.sh example
  assert_success
  assert_equal "$(head -n 1 conf/app.example)" "# Generado desde app.schema. No editar: se regenera con ./env.sh example."
  [[ ! -e .env.example ]]
}

@test "example: an invalid schema writes nothing" {
  printf '# @type=port\nA=http\n' > .env.schema
  run ./env.sh example
  assert_failure 1
  [[ ! -e .env.example ]]
}
