#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# A module works, without touching its code, whatever the project calls
# its variables, and with optional roles left out. Also: scaffold.

load test_helper

# The module lives where the modules of wizard do: in a copy of lib/.
setup() {
  STEPS="notify vars"
  setup_project
  rm setup/notify.sh
  mkdir -p vendor
  cp -r "$WIZARD_LIB" vendor/wizard
  cp "$WIZARD_ROOT/tests/fixtures/modules/notify."* vendor/wizard/modules/
  sed -i "s|^source .*|source vendor/wizard/wizard.sh|" env.sh
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

# Three projects that use the same module.
project_scaffold() {
  ./env.sh scaffold notify > .env.schema
}

project_own_names() {
  schema <<'SCHEMA'
# --- Alertas ---
# Cómo se avisa
# @role=NOTIFY_MODE
ALERTAS_CANAL=none

# @role=NOTIFY_URL
ALERTAS_DESTINO=

# @role=NOTIFY_SIGNING_KEY @generate=urlsafe(24)
ALERTAS_FIRMA=

# @role=NOTIFY_TIMEOUT
ALERTAS_ESPERA=5

# @role=NOTIFY_SUMMARY
ALERTAS_TEXTO=
SCHEMA
}

project_minimal() {
  schema <<'SCHEMA'
# @role=NOTIFY_MODE
HOOK_MODE=none
# @role=NOTIFY_URL
HOOK_URL=
SCHEMA
}

@test "scaffold prints the roles of a module as a block that passes check as it is" {
  run ./env.sh scaffold notify
  assert_success
  assert_equal "$output" "# --- Avisos ---

# Canal de los avisos
# @role=NOTIFY_MODE
NOTIFY_MODE=none

# Dirección del webhook
# @role=NOTIFY_URL @example=https://hooks.example.org/avisos
NOTIFY_URL=

# Clave con la que se firman los avisos
# @role=NOTIFY_SIGNING_KEY @generate=hex(16)
NOTIFY_SIGNING_KEY=

# Segundos de espera
# @role=NOTIFY_TIMEOUT
NOTIFY_TIMEOUT=10

# Resumen del canal, para la aplicación
# @role=NOTIFY_SUMMARY
NOTIFY_SUMMARY="
  # Pasted into a schema that, until then, was not valid: the required role
  # was not linked.
  printf '# Proyecto\n# ---\n\nOWN=1\n\n' > .env.schema
  run ./env.sh check
  assert_failure 1
  assert_output_contains "falta enlazar el papel obligatorio NOTIFY_MODE"
  ./env.sh scaffold notify >> .env.schema
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  run ./env.sh --yes
  assert_success
  run ./env.sh check
  assert_success
}

@test "scaffold: several modules, quoted examples, and its errors" {
  cat > setup/other.roles <<'ROLES'
# Nombre visible
# @example="Mi organismo"
OTHER_NAME='valor con espacios'
ROLES
  run ./env.sh scaffold notify other
  assert_success
  assert_output_contains "# --- Avisos ---"
  assert_output_contains "# --- other ---"
  assert_output_contains '# @role=OTHER_NAME @example="Mi organismo"'
  assert_output_contains "OTHER_NAME='valor con espacios'"
  run ./env.sh scaffold
  assert_failure 2
  assert_output_contains "scaffold necesita al menos un módulo"
  run ./env.sh scaffold nothing
  assert_failure 1
  assert_output_contains "El módulo «nothing» no tiene fichero de papeles"
  printf '# @type=port\nBAD=http\n' > setup/bad.roles
  run ./env.sh scaffold bad
  assert_failure 1
  assert_output_contains "setup/bad.roles:2: BAD: el valor por defecto no cumple su tipo"
}

@test "the same module code runs in three projects that name its variables differently" {
  local project
  for project in project_scaffold project_own_names project_minimal; do
    rm -f .env .env.bak.* .env.example
    "$project"
    ./env.sh example > /dev/null
    type_answers "2" "https://hooks.example.org/x" "" ""
    assert_success
    assert_output_contains "🔹 Canal de los avisos:" || assert_output_contains "🔹 Cómo se avisa:"
    assert_output_contains "→ https://hooks.example.org/x"
    run ./env.sh check
    assert_success
  done
}

@test "with the scaffold names the .env keeps the standard values of the module" {
  project_scaffold
  type_answers "2" "https://hooks.example.org/x" "20" ""
  assert_success
  assert_equal "$(value_of NOTIFY_MODE)" webhook
  assert_equal "$(value_of NOTIFY_URL)" https://hooks.example.org/x
  assert_equal "$(value_of NOTIFY_TIMEOUT)" 20
  assert_equal "$(value_of NOTIFY_SUMMARY)" "webhook cada 20s"
  [[ "$(value_of NOTIFY_SIGNING_KEY)" =~ ^[0-9a-f]{32}$ ]]
}

@test "with the project's own names the .env keeps the same standard values under those names" {
  project_own_names
  type_answers "2" "https://hooks.example.org/x" "20" ""
  assert_success
  assert_output_contains "🔹 Cómo se avisa:"
  assert_equal "$(value_of ALERTAS_CANAL)" webhook
  assert_equal "$(value_of ALERTAS_DESTINO)" https://hooks.example.org/x
  assert_equal "$(value_of ALERTAS_ESPERA)" 20
  assert_equal "$(value_of ALERTAS_TEXTO)" "webhook cada 20s"
  # The project chose another generator for the role's secret.
  [[ "$(value_of ALERTAS_FIRMA)" =~ ^[A-Za-z0-9_-]{32}$ ]]
  run grep -c "NOTIFY_" .env
  assert_equal "$output" 0
}

@test "with optional roles left out the module neither asks for them nor saves them" {
  project_minimal
  type_answers "2" "https://hooks.example.org/x" ""
  assert_success
  refute_output_contains "Segundos de espera"
  # The module still works with the role's proposal.
  assert_output_contains "  Avisos:           webhook cada 10s → https://hooks.example.org/x"
  assert_equal "$(env_body)" "
HOOK_MODE='webhook'
HOOK_URL='https://hooks.example.org/x'"
}

@test "--answers uses the names of each project" {
  project_own_names
  printf 'ALERTAS_CANAL=webhook\nALERTAS_DESTINO=https://hooks.example.org/y\nALERTAS_ESPERA=30\n' > answers.env
  run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of ALERTAS_CANAL)" webhook
  assert_equal "$(value_of ALERTAS_ESPERA)" 30
  assert_equal "$(value_of ALERTAS_TEXTO)" "webhook cada 30s"

  # Role names are not names of this project: they answer nothing.
  rm .env
  printf 'NOTIFY_MODE=webhook\nNOTIFY_URL=https://hooks.example.org/y\n' > answers.env
  run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of ALERTAS_CANAL)" none

  printf 'ALERTAS_CANAL=email\nALERTAS_ESPERA=900\n' > answers.env
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "ALERTAS_CANAL debe ser uno de: none, webhook"
}

@test "check runs the module's check with the names of each project" {
  project_own_names
  ./env.sh example > /dev/null
  ./env.sh --yes > /dev/null
  sed -i "s/^ALERTAS_CANAL=.*/ALERTAS_CANAL='webhook'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "ALERTAS_DESTINO está vacía y los avisos están activados."
  assert_output_contains "La comprobación del paso «notify» ha fallado."
  refute_output_contains "NOTIFY_URL"

  project_minimal
  ./env.sh example > /dev/null
  printf "HOOK_MODE='webhook'\nHOOK_URL=''\n" > .env
  chmod 600 .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "HOOK_URL está vacía y los avisos están activados."
}

@test "an unlinked role can still be asked by its module; it is never saved" {
  project_minimal
  cat > setup/notify.sh <<'STEP'
notify_ask() {
  wizard_ask NOTIFY_MODE
  wizard_ask NOTIFY_TIMEOUT
}
notify_summary() { wizard_summary_line "Espera" "$NOTIFY_TIMEOUT"; }
STEP
  type_answers "" "99" "45" ""
  assert_success
  assert_output_contains "🔹 Segundos de espera [10]: "
  assert_output_contains "No vale: debe ser menor o igual que 60."
  assert_output_contains "  Espera:           45"
  run grep -c "45\|TIMEOUT" .env
  assert_equal "$output" 0
  # Without questions its answer key is the role name.
  echo "NOTIFY_TIMEOUT=7" > answers.env
  run ./env.sh --answers answers.env
  assert_output_contains "  Espera:           7"
}
