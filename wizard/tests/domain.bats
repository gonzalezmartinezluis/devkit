#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module domain: the domain, the published ports and the public address.

load test_helper

setup() {
  STEPS="domain"
  setup_project
  rm setup/domain.sh
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

project_own_names() {
  schema <<'SCHEMA'
# --- Acceso ---
# Dominio del portal
# @role=DOMAIN_NAME
SITE_DOMAIN=
# @role=PORT_HTTP
SITE_HTTP=80
# @role=PORT_HTTPS
SITE_HTTPS=443
# @role=PUBLIC_URL
SITE_URL=
SCHEMA
}

@test "domain, ports and the address derived from them" {
  project_own_names
  type_answers "Portal.Example.ORG" "" "" ""
  assert_success
  assert_output_contains "🔹 Dominio del portal: "
  assert_output_contains "  Dominio:          portal.example.org"
  assert_output_contains "  Puertos:          HTTP 80, HTTPS 443"
  assert_output_contains "  Dirección:        https://portal.example.org"
  assert_equal "$(value_of SITE_DOMAIN)" portal.example.org
  assert_equal "$(value_of SITE_URL)" https://portal.example.org
}

@test "the address carries the port when it is not 443, also with IP:port" {
  project_own_names
  type_answers "portal.example.org" "" "192.168.1.10:8443" ""
  assert_success
  assert_equal "$(value_of SITE_HTTPS)" 192.168.1.10:8443
  assert_equal "$(value_of SITE_URL)" https://portal.example.org:8443
  # Changing the domain changes the address too.
  type_answers "otro.example.org" "" "" ""
  assert_success
  assert_equal "$(value_of SITE_URL)" https://otro.example.org:8443
}

@test "the domain is required and must be a domain; HTTP and HTTPS cannot share a port" {
  project_own_names
  type_answers "" "no vale" "portal.example.org" "" "80" "443" ""
  assert_success
  assert_output_contains "Este dato es obligatorio."
  assert_output_contains "No vale: debe ser un nombre de dominio"
  assert_output_contains "No vale: no puede ser el mismo que el HTTP (80)."
}

@test "an address changed by hand in the .env is kept, with a warning" {
  project_own_names
  printf 'SITE_DOMAIN=portal.example.org\n' > answers.env
  ./env.sh --answers answers.env > /dev/null
  sed -i "s|^SITE_URL=.*|SITE_URL='https://www.example.org/portal'|" .env
  run ./env.sh --yes
  assert_success
  assert_output_contains "SITE_URL se cambió a mano en .env: se mantiene (https://www.example.org/portal)."
  assert_output_contains "  Dirección:        https://www.example.org/portal (cambiada a mano)"
  assert_equal "$(value_of SITE_URL)" https://www.example.org/portal
  # A local address is not a choice: it is replaced.
  sed -i "s|^SITE_URL=.*|SITE_URL='http://localhost:8080'|" .env
  run ./env.sh --yes
  assert_success
  refute_output_contains "se cambió a mano"
  assert_equal "$(value_of SITE_URL)" https://portal.example.org
}

@test "without the port roles, nothing is asked about ports and 443 is assumed" {
  schema <<'SCHEMA'
# @role=DOMAIN_NAME
APP_DOMAIN=
# @role=PUBLIC_URL
APP_URL=
SCHEMA
  type_answers "portal.example.org" ""
  assert_success
  refute_output_contains "Puerto"
  assert_equal "$(value_of APP_URL)" https://portal.example.org
  run grep -c "PORT" .env
  assert_equal "$output" 0
}

@test "without PUBLIC_URL linked the address is computed but not stored" {
  schema <<'SCHEMA'
# @role=DOMAIN_NAME
APP_DOMAIN=
SCHEMA
  type_answers "portal.example.org" ""
  assert_success
  assert_output_contains "  Dirección:        https://portal.example.org"
  run grep -c "URL" .env
  assert_equal "$output" 0
}

@test "DOMAIN_NAME has to be linked; check fails on an empty domain" {
  schema <<'SCHEMA'
# @role=PUBLIC_URL
APP_URL=
SCHEMA
  run ./env.sh list
  assert_failure 1
  assert_output_contains "DOMAIN_NAME"
  project_own_names
  ./env.sh example > /dev/null
  printf 'SITE_DOMAIN=portal.example.org\n' > answers.env
  ./env.sh --answers answers.env > /dev/null
  run ./env.sh check
  assert_success
  sed -i "s/^SITE_DOMAIN=.*/SITE_DOMAIN=''/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "SITE_DOMAIN está vacía: la aplicación necesita su dominio."
}

@test "domain_url is available to other steps" {
  STEPS="domain extra"
  setup_project
  rm setup/domain.sh
  project_own_names
  step extra <<'STEP'
extra_summary() { wizard_summary_line "Enlace" "$(domain_url)/revision/"; }
STEP
  printf 'SITE_DOMAIN=portal.example.org\nSITE_HTTPS=8443\n' > answers.env
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "  Enlace:           https://portal.example.org:8443/revision/"
}

@test "without questions, a missing domain is reported with the rest, without changes" {
  project_own_names
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "SITE_DOMAIN es obligatoria y no tiene valor"
  assert_output_contains "No se ha cambiado nada."
  [[ ! -e .env ]]
}
