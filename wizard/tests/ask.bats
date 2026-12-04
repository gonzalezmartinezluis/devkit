#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Questions: wizard_ask, wizard_prompt and wizard_confirm, as typed by the
# installer (conventions of A6).

load test_helper

setup() {
  STEPS="q vars"
  setup_project
  schema <<'SCHEMA'
# Nombre del organismo
# Aparece en los avisos.
# Segunda línea de ayuda.
# @example="Ayuntamiento de Ejemplo"
ORG_NAME=

# Puerto
# @type=port
PORT=8080

# Opcional con valor
OPTIONAL=algo

# Obligatoria
# @required
NEEDED=x

# Contraseña del servicio
# @sensitive
PASSWORD=

# Activar avisos
# @type=boolean
NOTIFY=true

# Conversor
# @type=enum(A, B, C)
CONVERTER=B

# Cuatro ojos
# @type=boolean @values(true=1, false=0)
FOUR_EYES=0
SCHEMA
}

# A step that asks one variable with the given options.
ask_only() {
  step q <<STEP
only_odd() { (( \$1 % 2 == 1 )) || { echo "debe ser impar"; return 1; }; }
q_ask() { wizard_ask $*; }
STEP
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

@test "text: Enter keeps what is shown in brackets" {
  ask_only PORT
  type_answers "" "s"
  assert_success
  assert_output_contains "🔹 Puerto [8080]: "
  assert_equal "$(value_of PORT)" 8080
}

@test "text: a typed value replaces the current one; blanks around it are dropped" {
  ask_only PORT
  type_answers "  9090  " "s"
  assert_success
  assert_equal "$(value_of PORT)" 9090
}

@test "text: the help of the variable and its example are shown" {
  ask_only ORG_NAME
  type_answers "Mi organismo" "s"
  assert_success
  assert_output_contains "  Aparece en los avisos."
  assert_output_contains "  Segunda línea de ayuda."
  assert_output_contains "🔹 Nombre del organismo (p. ej. Ayuntamiento de Ejemplo): "
  assert_equal "$(value_of ORG_NAME)" "Mi organismo"
}

@test "text: «-» empties an optional variable that has a value" {
  ask_only OPTIONAL
  type_answers "-" "s"
  assert_success
  assert_equal "$(value_of OPTIONAL)" ""
  grep -q "^OPTIONAL=''$" .env
}

@test "text: a value that is not valid shows why and the question is repeated" {
  ask_only PORT
  type_answers "http" "70000" "443" "s"
  assert_success
  assert_equal "$(grep -c 'No vale: debe ser un puerto entre 1 y 65535' <<< "$output")" 2
  assert_equal "$(grep -o '🔹 Puerto' <<< "$output" | wc -l)" 3
  assert_equal "$(value_of PORT)" 443
}

@test "text: single quotes are not accepted" {
  ask_only ORG_NAME
  type_answers "L'Hospitalet" "Hospitalet" "s"
  assert_success
  assert_output_contains "No vale: no puede llevar comillas simples (')."
  assert_equal "$(value_of ORG_NAME)" "Hospitalet"
}

@test "required: an empty answer is not accepted" {
  printf "NEEDED=''\n" > .env
  ask_only NEEDED
  type_answers "" "" "ahora sí" "s"
  assert_success
  assert_equal "$(grep -c 'Este dato es obligatorio' <<< "$output")" 2
  assert_equal "$(value_of NEEDED)" "ahora sí"
}

@test "--required makes any variable mandatory for this question" {
  ask_only ORG_NAME --required
  type_answers "" "X" "s"
  assert_success
  assert_output_contains "Este dato es obligatorio"
  assert_equal "$(value_of ORG_NAME)" "X"
}

@test "--default is used only if the variable is empty" {
  ask_only ORG_NAME --default Propuesto
  type_answers "" "s"
  assert_success
  assert_output_contains "🔹 Nombre del organismo [Propuesto]: "
  assert_equal "$(value_of ORG_NAME)" "Propuesto"
  ask_only PORT --default 1
  type_answers "" "s"
  assert_equal "$(value_of PORT)" 8080
}

@test "--validate: the step's own rule gives the reason" {
  ask_only PORT --validate only_odd
  type_answers "8080" "8081" "s"
  assert_success
  assert_output_contains "No vale: debe ser impar."
  assert_equal "$(value_of PORT)" 8081
}

@test "secret: asked without showing it; never printed afterwards" {
  ask_only PASSWORD
  type_answers "S3cr3t-Zx9" "s"
  assert_success
  assert_output_contains "🔹 Contraseña del servicio: "
  refute_output_contains "Zx9"
  assert_equal "$(value_of PASSWORD)" "S3cr3t-Zx9"
}

@test "secret: with a value, Enter keeps it and the value is not shown" {
  printf "PASSWORD='S3cr3t-Zx9'\n" > .env
  ask_only PASSWORD
  type_answers "" "s"
  assert_success
  assert_output_contains "🔹 Contraseña del servicio [Enter para mantener el actual]: "
  refute_output_contains "Zx9"
  assert_equal "$(value_of PASSWORD)" "S3cr3t-Zx9"
}

@test "boolean: asked as s/n with the current value as default" {
  ask_only NOTIFY
  type_answers "" "s"
  assert_success
  assert_output_contains "🔹 Activar avisos (S/n): "
  assert_equal "$(value_of NOTIFY)" true
  type_answers "n" "s"
  assert_equal "$(value_of NOTIFY)" false
  type_answers "quizá" "SI" "s"
  assert_output_contains "🔹 Activar avisos (s/N): "
  assert_output_contains "Responde s o n."
  assert_equal "$(value_of NOTIFY)" true
}

@test "boolean with @values: asked as s/n, stored with the project's value" {
  ask_only FOUR_EYES
  type_answers "s" "s"
  assert_success
  assert_output_contains "🔹 Cuatro ojos (s/N): "
  assert_equal "$(value_of FOUR_EYES)" 1
}

@test "enum: a numbered menu with the current option as default" {
  ask_only CONVERTER
  type_answers "" "s"
  assert_success
  assert_output_contains "🔹 Conversor:
  1) A
  2) B
  3) C
🔹 Elige una opción [2]: "
  assert_equal "$(value_of CONVERTER)" B
}

@test "enum: the option is chosen by number or by name" {
  ask_only CONVERTER
  type_answers "3" "s"
  assert_equal "$(value_of CONVERTER)" C
  type_answers "A" "s"
  assert_equal "$(value_of CONVERTER)" A
}

@test "enum: a value that is not in the list is rejected when asking" {
  ask_only CONVERTER
  type_answers "D" "7" "0" "1" "s"
  assert_success
  assert_equal "$(grep -c 'No vale: debe ser uno de: A, B, C' <<< "$output")" 3
  assert_equal "$(value_of CONVERTER)" A
}

@test "--options: the menu offers only those values, in that order" {
  ask_only CONVERTER --options "'C A'"
  # The current value, B, is not offered: Enter does not accept it.
  type_answers "" "B" "2" "s"
  assert_success
  assert_output_contains "🔹 Conversor:
  1) C
  2) A
🔹 Elige una opción: "
  assert_equal "$(grep -c 'No vale: debe ser uno de: C, A.' <<< "$output")" 2
  assert_equal "$(value_of CONVERTER)" A
  type_answers "1" "s"
  assert_output_contains "🔹 Elige una opción [2]: "
  assert_equal "$(value_of CONVERTER)" C
}

@test "--options: without questions, a value that is not offered is an error" {
  ask_only CONVERTER --options "'A C'"
  printf 'CONVERTER=B\n' > answers.env
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "CONVERTER debe ser uno de: A, C"
  [[ ! -e .env ]]
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "CONVERTER debe ser uno de: A, C"
  printf 'CONVERTER=C\n' > answers.env
  run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of CONVERTER)" C
}

@test "--options: only for enum, with values of the type, each once" {
  ask_only PORT --options 80
  type_answers ""
  assert_failure 1
  assert_output_contains "wizard_ask PORT: --options solo vale para variables de tipo enum."
  ask_only CONVERTER --options "'A D'"
  type_answers ""
  assert_failure 1
  assert_output_contains "wizard_ask CONVERTER: --options: «D» no es un valor del tipo (A, B, C)."
  ask_only CONVERTER --options "'A A'"
  type_answers ""
  assert_failure 1
  assert_output_contains "wizard_ask CONVERTER: --options: «A» está repetido."
  ask_only CONVERTER --options "''"
  type_answers ""
  assert_failure 1
  assert_output_contains "wizard_ask CONVERTER: --options necesita al menos un valor."
  ask_only CONVERTER --options
  type_answers ""
  assert_failure 1
  assert_output_contains "wizard_ask: --options necesita la lista de valores."
}

@test "wizard_ask rejects names that are not in the schema, and unknown options" {
  ask_only NOPE
  type_answers ""
  assert_failure 1
  assert_output_contains "wizard_ask: «NOPE» no es una variable del esquema ni un papel de un módulo."
  ask_only PORT --secret
  type_answers ""
  assert_failure 1
  assert_output_contains "wizard_ask: opción desconocida: --secret"
}

@test "wizard_prompt: asks something that does not go to the .env" {
  step q <<'STEP'
q_ask() {
  wizard_prompt q_tenant "Identificador del tenant" --required
  wizard_prompt q_port "Puerto de pruebas" --type port --default 8025
  wizard_prompt q_mode "Modo" --type "enum(fast, safe)" --default safe
  wizard_prompt q_secret "Clave de un solo uso" --secret
}
q_summary() { wizard_summary_line "Tenant" "$q_tenant · $q_port · $q_mode · ${#q_secret} caracteres"; }
STEP
  type_answers "" "contoso" "abc" "" "1" "S3cr3t-Zx9" "s"
  assert_success
  assert_output_contains "Este dato es obligatorio"
  assert_output_contains "🔹 Puerto de pruebas [8025]: "
  assert_output_contains "No vale: debe ser un puerto"
  assert_output_contains "  Tenant:           contoso · 8025 · fast · 10 caracteres"
  refute_output_contains "Zx9"
  run grep -c "q_\|contoso\|Zx9" .env
  assert_equal "$output" 0
}

@test "wizard_prompt --type file: an existing, readable file" {
  echo "{}" > key.json
  step q <<'STEP'
q_ask() { wizard_prompt q_key "Fichero de la clave" --type file --required; }
q_summary() { wizard_summary_line "Clave" "$q_key"; }
STEP
  type_answers "missing.json" "setup" "key.json" "s"
  assert_success
  assert_equal "$(grep -c 'No vale: no existe ese fichero o no se puede leer' <<< "$output")" 2
  assert_output_contains "  Clave:            key.json"
}

@test "wizard_prompt rejects schema variables, bad names and bad types" {
  wz_loaded 'wizard_prompt PORT "Puerto"'
  assert_failure 1
  assert_output_contains "PORT es una variable del esquema; se pregunta con wizard_ask"
  wz_loaded 'wizard_prompt "bad name" "Texto"'
  assert_failure 1
  wz_loaded 'wizard_prompt WIZARD_X "Texto"'
  assert_failure 1
  wz_loaded 'wizard_prompt q_x "Texto" --type integer'
  assert_failure 1
  assert_output_contains "tipo desconocido"
  wz_loaded 'wizard_prompt q_x'
  assert_failure 1
}

@test "wizard_confirm: Enter takes the default; s and n answer" {
  step q <<'STEP'
q_ask() {
  wizard_confirm "¿Primera?" s && echo "first=yes" || echo "first=no"
  wizard_confirm "¿Segunda?" && echo "second=yes" || echo "second=no"
  wizard_confirm "¿Tercera?" n && echo "third=yes" || echo "third=no"
}
STEP
  type_answers "" "" "s" "s"
  assert_success
  assert_output_contains "🔹 ¿Primera? (S/n): "
  assert_output_contains "🔹 ¿Segunda? (s/N): "
  assert_output_contains "first=yes"
  assert_output_contains "second=no"
  assert_output_contains "third=yes"
}

@test "if the input ends before the questions do, nothing changes" {
  ask_only PORT
  run bash -c ': | _WIZARD_ASSUME_TTY=1 ./env.sh'
  assert_failure 1
  assert_output_contains "Se ha terminado la entrada antes de acabar. No se ha cambiado nada."
  [[ ! -e .env ]]
}

@test "on a real terminal the assistant asks without any option" {
  command -v script > /dev/null || skip "script(1) is not available"
  ask_only PORT
  run bash -c 'printf "\n\n" | script -qec "./env.sh" /dev/null'
  assert_success
  assert_output_contains "Puerto [8080]"
  assert_output_contains ".env guardado"
  assert_equal "$(value_of PORT)" 8080
}
