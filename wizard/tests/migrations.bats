#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# setup/migrations.sh: wizard_renamed, wizard_retired and code that adapts
# the .env of an earlier version of the project.

load test_helper

setup() {
  STEPS="vars"
  setup_project
  schema <<'SCHEMA'
# @type=number(min=1)
LOAN_DAYS=21

# @type=boolean @values(true=1, false=0)
REMINDERS=0

# @type=enum(light, dark)
THEME=light

KEPT=x
SCHEMA
  cat > setup/migrations.sh <<'MIGRATIONS'
wizard_renamed LOAN_PERIOD LOAN_DAYS
wizard_renamed AVISOS REMINDERS
wizard_retired LEGACY_SKIN OLD_FLAG
MIGRATIONS
  ./env.sh example > /dev/null
  cat > .env <<'ENV'
LOAN_PERIOD='14'
AVISOS='1'
LEGACY_SKIN='blue'
THEME='dark'
KEPT='y'
HAND_ADDED='stays'
ENV
  chmod 600 .env
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

@test "wizard_renamed moves the value to the new key; wizard_retired drops the key" {
  run ./env.sh --yes
  assert_success
  assert_output_contains "LOAN_PERIOD ha pasado a llamarse LOAN_DAYS: se conserva su valor."
  assert_output_contains "AVISOS ha pasado a llamarse REMINDERS: se conserva su valor."
  assert_output_contains "LEGACY_SKIN ya no se usa: se ha retirado."
  refute_output_contains "OLD_FLAG"
  assert_equal "$(value_of LOAN_DAYS)" 14
  assert_equal "$(value_of REMINDERS)" 1
  assert_equal "$(value_of THEME)" dark
  assert_equal "$(value_of KEPT)" y
  run cat .env
  refute_output_contains "LOAN_PERIOD"
  refute_output_contains "AVISOS"
  refute_output_contains "LEGACY_SKIN"
  assert_output_contains "HAND_ADDED='stays'"
  # Once migrated there is nothing left to tell.
  run ./env.sh --yes
  refute_output_contains "ha pasado a llamarse"
  refute_output_contains "se ha retirado"
}

@test "the renamed value reaches code in its canonical form, also as the previous value" {
  wz '_wizard_schema_require; _wizard_runner_load_state; echo "$LOAN_DAYS $REMINDERS $(wizard_previous REMINDERS)"'
  assert_success
  assert_equal "$output" "14 true true"
}

@test "if the file already has the new key, the old one is only retired" {
  echo "LOAN_DAYS='30'" >> .env
  run ./env.sh --yes
  assert_success
  assert_output_contains "LOAN_PERIOD ya no se usa (su sustituta, LOAN_DAYS, ya estaba en el fichero): se ha retirado."
  assert_equal "$(value_of LOAN_DAYS)" 30
  run grep -c LOAN_PERIOD .env
  assert_equal "$output" 0
}

@test "a renamed value that the new type does not admit is caught by validation" {
  sed -i "s/^LOAN_PERIOD=.*/LOAN_PERIOD='dos semanas'/" .env
  local before
  before="$(sha256sum .env)"
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "LOAN_DAYS debe ser un número entero"
  assert_equal "$(sha256sum .env)" "$before"
}

@test "check fails while retired or renamed keys remain, and passes after a run" {
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env: queda la clave retirada LOAN_PERIOD; ./env.sh la quita"
  assert_output_contains ".env: queda la clave retirada AVISOS"
  assert_output_contains ".env: queda la clave retirada LEGACY_SKIN"
  assert_output_contains ".env: falta LOAN_DAYS"
  refute_output_contains "HAND_ADDED"
  ./env.sh --yes > /dev/null
  run ./env.sh check
  assert_success
}

@test "migrations may carry code that adapts values with wizard_set" {
  cat >> setup/migrations.sh <<'MIGRATIONS'
# 2.0: the theme "dark" was renamed; periods were given in weeks before 1.5.
if [[ "$(wizard_previous KEPT)" == y ]]; then
  wizard_set KEPT migrated
fi
MIGRATIONS
  run ./env.sh --yes
  assert_success
  assert_equal "$(value_of KEPT)" migrated
}

@test "the rules are only valid in migrations.sh and only for keys outside the schema" {
  wz '_wizard_schema_require; wizard_renamed A LOAN_DAYS'
  assert_failure 1
  assert_output_contains "wizard_renamed solo se puede usar en setup/migrations.sh"
  wz '_wizard_schema_require; wizard_retired A'
  assert_failure 1
  echo "wizard_renamed OLD NOT_IN_SCHEMA" > setup/migrations.sh
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "wizard_renamed: «NOT_IN_SCHEMA» no es una variable del esquema"
  echo "wizard_renamed THEME LOAN_DAYS" > setup/migrations.sh
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "wizard_renamed: THEME sigue en el esquema"
  echo "wizard_retired KEPT" > setup/migrations.sh
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "wizard_retired: KEPT sigue en el esquema"
}

@test "without migrations.sh unknown keys are simply kept" {
  rm setup/migrations.sh
  run ./env.sh --yes
  assert_success
  grep -q "^LOAN_PERIOD='14'$" .env
  grep -q "^LEGACY_SKIN='blue'$" .env
}
