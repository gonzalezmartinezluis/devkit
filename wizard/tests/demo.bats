#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# examples/demo: an invented project, end to end.

load test_helper

# The tests work on a copy, so that no .env is ever written in the repo.
setup() {
  local name
  for name in "${!WIZARD_@}"; do
    case "$name" in
      WIZARD_ROOT | WIZARD_LIB) ;;
      *) unset "$name" ;;
    esac
  done
  PROJECT="$BATS_TEST_TMPDIR/demo"
  cp -r "$WIZARD_ROOT/examples/demo" "$PROJECT"
  cd "$PROJECT" || return 1
  sed -i "s|^source .*|source \"$WIZARD_LIB/wizard.sh\"|" env.sh
  rm -f .env .env.bak.*
  # Docker is the fake one; its "config --variables" is missing, so the
  # variables are read from the demo's own docker-compose.yml.
  fake_docker
  export WIZARD_DOCKER_SOCKET="$FAKE_SOCKET" FAKE_DOCKER_NO_VARIABLES=1
  # The demo keeps its PKI inside (pki/): run as root, it would get the
  # group of root, which the module pki refuses (see pki_test_group).
  if [[ "$(id -g)" == 0 ]]; then
    chgrp 65534 "$PROJECT"
    chmod g+s "$PROJECT"
  fi
  export WIZARD_PKI_CA_BITS=2048
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

@test "demo: env.sh has fewer than 15 lines" {
  [[ "$(wc -l < "$WIZARD_ROOT/examples/demo/env.sh")" -lt 15 ]]
}

@test "demo: the versioned .env.example matches the schema" {
  run ./env.sh check
  assert_success
  assert_output_contains "todavía no hay .env"
  [[ ! -e "$WIZARD_ROOT/examples/demo/.env" ]]
}

@test "demo: help lists the steps with their titles" {
  run ./env.sh help
  assert_success
  assert_output_contains "Biblioteca Municipal · asistente de instalación"
  [[ "$output" =~ domain\ +Dominio\ y\ puertos ]]
  [[ "$output" =~ pki\ +Certificados\ \(PKI\) ]]
  [[ "$output" =~ tls\ +Certificado\ HTTPS ]]
  [[ "$output" =~ letsencrypt\ +Let\'s\ Encrypt ]]
  [[ "$output" =~ vars\ +Datos\ de\ la\ aplicación ]]
  [[ "$output" =~ reminders\ +Avisos\ de\ vencimiento ]]
  [[ "$output" =~ mail\ +Correo\ saliente ]]
  [[ "$output" =~ observability\ +Observabilidad ]]
  [[ "$output" =~ reload\ +Recarga\ del\ proxy ]]
  [[ "$output" =~ compose\ +Docker\ Compose ]]
}

@test "demo: at least three roles are linked to variables with names of their own" {
  run ./env.sh list
  assert_success
  [[ "$output" =~ SITE_DOMAIN\ +DOMAIN_NAME ]]
  [[ "$output" =~ SMTP_MODE\ +MAIL_MODE ]]
  [[ "$output" =~ GRAFANA_ADMIN_PASSWORD\ +GRAFANA_PASSWORD ]]
}

@test "demo: installation without questions from the answers file" {
  run ./env.sh --answers answers/typical.env
  assert_success
  assert_equal "$(value_of LIBRARY_NAME)" "Biblioteca Municipal de Ejemplo"
  assert_equal "$(value_of REMINDERS)" 1
  assert_equal "$(value_of REMINDER_DAYS_BEFORE)" 3
  assert_equal "$(value_of SITE_URL)" https://biblioteca.example.org
  assert_equal "$(value_of SMTP_MODE)" relay
  assert_equal "$(value_of SMTP_PORT)" 25
  assert_equal "$(value_of SMTP_SECURITY)" starttls
  assert_equal "$(value_of COMPOSE_PROFILES)" ""
  [[ "$(value_of SESSION_SECRET)" =~ ^[0-9a-f]{64}$ ]]
  [[ "$(value_of ADMIN_INITIAL_PASSWORD)" =~ ^[a-z2-9]{5}-[a-z2-9]{5}-[a-z2-9]{5}$ ]]
  [[ "$(value_of GRAFANA_ADMIN_PASSWORD)" =~ ^[A-Za-z0-9]{24}$ ]]
  assert_output_contains " Siguiente paso: docker compose up -d"
  # The PKI, inside the demo: a self-signed certificate for the domain.
  assert_equal "$(value_of CERTS_DIR)" "$(realpath "$PROJECT")/pki"
  assert_equal "$(value_of CERTS_GROUP)" "$(stat -c %g pki)"
  assert_equal "$(value_of HTTPS_CERT_FILE)" cert.pem
  assert_equal "$(cat pki/public/cert.pem.origin)" selfsigned
  run openssl x509 -noout -checkhost biblioteca.example.org -in pki/public/cert.pem
  assert_output_contains "does match"
  run grep -c "MODE=.*selfsigned" .env
  assert_equal "$output" 0
  run ./env.sh check
  assert_success
}

@test "demo: the compose file and the schema use the same variables" {
  ./env.sh --answers answers/typical.env > /dev/null
  run ./env.sh check
  assert_success
  assert_output_contains "Docker Compose acepta la configuración y tiene definidas todas sus variables."
  refute_output_contains "El compose no usa"
  run grep -c "compose --env-file .env config --quiet | COMPOSE_PROFILES= COMPOSE_FILE=<unset>" "$FAKE_DOCKER_LOG"
  [[ "$output" -ge 1 ]]
}

@test "demo: --yes on a new installation fails on what is required, without changes" {
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "SITE_DOMAIN es obligatoria y no tiene valor"
  assert_output_contains "LIBRARY_NAME es obligatoria y no tiene valor"
  [[ ! -e .env ]]
}

@test "demo: the complete assistant, typed" {
  type_answers "" "biblioteca.example.org" "" "" "" \
    "Biblioteca de Prueba" "Atlantic/Canary" "30" \
    "s" "40" "7" \
    "1" "smtp.example.org" "" "avisos@example.org" "pw-secreta" "" "Biblioteca" \
    "s" "" \
    ""
  assert_success
  assert_output_contains "Este dato es obligatorio."
  assert_output_contains "--- 1. Dominio y puertos ---"
  assert_output_contains "🔹 Nombre de la biblioteca, como aparece en los avisos (p. ej. Biblioteca Municipal de Ejemplo): "
  assert_output_contains "--- 2. Certificado HTTPS ---"
  assert_output_contains "--- 3. Let's Encrypt ---"
  assert_output_contains "No hace falta: el certificado HTTPS no es de Let's Encrypt."
  assert_output_contains "--- 5. Avisos de vencimiento ---"
  assert_output_contains "No vale: debe ser menor que los días de préstamo (30)."
  assert_output_contains "--- 6. Correo saliente ---"
  assert_output_contains "🔹 Cómo se envían los avisos:
  1) smtp
  2) relay
  3) none"
  assert_output_contains "--- 7. Observabilidad ---"
  refute_output_contains "--- 8."
  assert_output_contains "  Certificado:      autofirmado por la CA interna; se genera al guardar"
  assert_output_contains "  Avisos:           sí, 7 días antes del vencimiento"
  assert_output_contains "  Correo:           SMTP con usuario, smtp.example.org:587 (STARTTLS)"
  assert_output_contains "  Observabilidad:   sí, Grafana en el puerto 9092"
  refute_output_contains "pw-secreta"
  assert_equal "$(value_of TIME_ZONE)" "Atlantic/Canary"
  assert_equal "$(value_of LOAN_DAYS)" 30
  assert_equal "$(value_of REMINDER_DAYS_BEFORE)" 7
  assert_equal "$(value_of LOG_LEVEL)" INFO
  assert_equal "$(value_of MAIL_SENDER)" avisos@example.org
  assert_equal "$(value_of COMPOSE_PROFILES)" obs
  assert_equal "$(value_of LOGS_DOCKER_GID)" "$(stat -c %g "$FAKE_SOCKET")"
}

@test "demo: ./env.sh mail asks only the mail" {
  ./env.sh --answers answers/typical.env > /dev/null
  type_answers "3" "" -- mail
  assert_success
  refute_output_contains "Nombre de la biblioteca"
  refute_output_contains "Dominio del catálogo"
  assert_output_contains "  Correo:           no"
  assert_equal "$(value_of SMTP_MODE)" none
  assert_equal "$(value_of SMTP_SERVER)" ""
  assert_equal "$(value_of SITE_DOMAIN)" biblioteca.example.org
}

@test "demo: reconfiguring only the reminders keeps everything else" {
  ./env.sh --answers answers/typical.env > /dev/null
  local secret
  secret="$(value_of SESSION_SECRET)"
  type_answers "n" "" -- reminders
  assert_success
  refute_output_contains "Nombre de la biblioteca"
  assert_output_contains "  Avisos:           no"
  assert_equal "$(value_of REMINDERS)" 0
  assert_equal "$(value_of REMINDER_DAYS_BEFORE)" ""
  assert_equal "$(value_of LIBRARY_NAME)" "Biblioteca Municipal de Ejemplo"
  assert_equal "$(value_of SESSION_SECRET)" "$secret"
}

@test "demo: the step's own check runs in check" {
  ./env.sh --answers answers/typical.env > /dev/null
  sed -i "s/^REMINDER_DAYS_BEFORE=.*/REMINDER_DAYS_BEFORE='50'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "REMINDER_DAYS_BEFORE debe ser menor que LOAN_DAYS."
}

@test "demo: the .env of an earlier version is migrated" {
  cat > .env <<'ENV'
SITE_DOMAIN='biblioteca.example.org'
LIBRARY_NAME='Biblioteca Antigua'
LOAN_PERIOD='14'
LEGACY_SKIN='sepia'
ENV
  run ./env.sh --yes
  assert_success
  assert_output_contains "LOAN_PERIOD ha pasado a llamarse LOAN_DAYS"
  assert_output_contains "LEGACY_SKIN ya no se usa"
  assert_equal "$(value_of LOAN_DAYS)" 14
  run grep -c "LOAN_PERIOD\|LEGACY_SKIN" .env
  assert_equal "$output" 0
}

@test "demo: the admin's initial password is never regenerated" {
  ./env.sh --answers answers/typical.env > /dev/null
  local admin session
  admin="$(value_of ADMIN_INITIAL_PASSWORD)"
  session="$(value_of SESSION_SECRET)"
  run ./env.sh --yes --regenerate
  assert_success
  assert_equal "$(value_of ADMIN_INITIAL_PASSWORD)" "$admin"
  [[ "$(value_of SESSION_SECRET)" != "$session" ]]
}

@test "demo: ./env.sh tls choosing Let's Encrypt asks for it and reloads the proxy (wizard_follows)" {
  ./env.sh --answers answers/typical.env > /dev/null
  FILES="$BATS_TEST_TMPDIR/files"
  mkdir -p "$FILES" "$BATS_TEST_TMPDIR/letsencrypt" "$BATS_TEST_TMPDIR/next"
  make_ca leca
  make_cert first biblioteca.example.org 90 leca
  cp "$FILES/first.crt" "$BATS_TEST_TMPDIR/next/fullchain.pem"
  cp "$FILES/first.key" "$BATS_TEST_TMPDIR/next/privkey.pem"
  export FAKE_DOCKER_RUNNING=proxy FAKE_DOCKER_PROJECT=biblioteca FAKE_DOCKER_VOLUMES=biblioteca_acme-webroot \
    FAKE_DOCKER_LE_DIR="$BATS_TEST_TMPDIR/letsencrypt" FAKE_DOCKER_LE_NEXT="$BATS_TEST_TMPDIR/next"
  : > "$FAKE_DOCKER_LOG"
  printf 'TLS_MODE=letsencrypt\nLETSENCRYPT_EMAIL=biblioteca@example.org\n' > le.env
  run ./env.sh --answers le.env tls
  assert_success
  assert_output_contains "Se añade el paso «letsencrypt» (Let's Encrypt) porque depende de «tls»."
  assert_output_contains "Se añade el paso «reload» (Recarga del proxy) porque depende de «tls» y «letsencrypt»."
  refute_output_contains "Avisos de vencimiento"
  assert_output_contains "Recargando nginx con el certificado nuevo…"
  assert_equal "$(cat pki/public/cert.pem.origin)" letsencrypt
  run grep -c "exec -T proxy nginx -s reload" "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
  run ./env.sh check
  assert_success
}

@test "demo: Let's Encrypt with the proxy running reloads it; renew reloads it only when the certificate changes" {
  FILES="$BATS_TEST_TMPDIR/files"
  mkdir -p "$FILES" "$BATS_TEST_TMPDIR/letsencrypt" "$BATS_TEST_TMPDIR/next"
  make_ca leca
  make_cert first biblioteca.example.org 90 leca
  cp "$FILES/first.crt" "$BATS_TEST_TMPDIR/next/fullchain.pem"
  cp "$FILES/first.key" "$BATS_TEST_TMPDIR/next/privkey.pem"
  export FAKE_DOCKER_RUNNING=proxy FAKE_DOCKER_PROJECT=biblioteca FAKE_DOCKER_VOLUMES=biblioteca_acme-webroot \
    FAKE_DOCKER_LE_DIR="$BATS_TEST_TMPDIR/letsencrypt" FAKE_DOCKER_LE_NEXT="$BATS_TEST_TMPDIR/next"
  sed 's/^TLS_MODE=selfsigned$/TLS_MODE=letsencrypt\nLETSENCRYPT_EMAIL=biblioteca@example.org/' answers/typical.env > le.env
  run ./env.sh --answers le.env
  assert_success
  assert_output_contains "  Let's Encrypt:    biblioteca.example.org; avisos a biblioteca@example.org"
  assert_output_contains "Recargando nginx con el certificado nuevo…"
  assert_equal "$(cat pki/public/cert.pem.origin)" letsencrypt
  run grep -c "exec -T proxy nginx -s reload" "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
  run ./env.sh check
  assert_success
  run ./env.sh renew
  assert_success
  refute_output_contains "Recargando"
  make_cert second biblioteca.example.org 90 leca
  cp "$FILES/second.crt" "$BATS_TEST_TMPDIR/next/fullchain.pem"
  cp "$FILES/second.key" "$BATS_TEST_TMPDIR/next/privkey.pem"
  run ./env.sh renew
  assert_success
  assert_output_contains "Certificado de Let's Encrypt renovado."
  assert_output_contains "Recargando nginx con el certificado nuevo…"
  run grep -c "exec -T proxy nginx -s reload" "$FAKE_DOCKER_LOG"
  assert_equal "$output" 2
}
