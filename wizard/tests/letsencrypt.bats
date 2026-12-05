#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module letsencrypt, with the fake docker: the cases of
# sample-minerva/ci/prueba-certbot.sh:83-89, adapted (issue by webroot and
# by port, Let's Encrypt failing, renewal with and without a new
# certificate, an incomplete pair that leaves the previous one), the move
# from staging to the real certificate, and the rest of A13.

load test_helper

IMAGE="certbot/certbot:v5.8.0@sha256:f70ad0adbb7e117f0fe42a63c553f28ea451edabc0148757b6efcd9735acaa20"

# A project with domain, pki, tls, letsencrypt, a step that reloads the
# proxy (and follows tls and letsencrypt, like the demo's) and compose;
# the certbot volume is $FAKE_LE.
le_project() {
  local name
  setup_project
  for name in domain pki tls letsencrypt compose; do
    rm -f "setup/$name.sh"
  done
  pki_test_group
  fake_docker
  FAKE_LE="$BATS_TEST_TMPDIR/letsencrypt"
  mkdir -p "$FAKE_LE"
  export FAKE_DOCKER_LE_DIR="$FAKE_LE" FAKE_DOCKER_PROJECT=portal FAKE_DOCKER_VOLUMES=portal_acme-webroot FAKE_LE
  if [[ -e setup/reload.sh ]]; then
    step reload <<'STEP'
wizard_requires compose
wizard_after tls letsencrypt
wizard_follows tls letsencrypt
reload_apply() { if wizard_is_changed tls-cert; then echo "RELOAD proxy"; fi; }
reload_renew() { if wizard_is_changed tls-cert; then echo "RELOAD proxy"; fi; }
STEP
  fi
  schema <<'SCHEMA'
# --- Acceso ---
# @role=DOMAIN_NAME
SITE_DOMAIN=
# @role=PORT_HTTP
SITE_HTTP_PORT=80

# --- Certificado ---
# @role=PKI_DIR
CERTS_DIR=
# @role=CERTS_GID
CERTS_GROUP=
# @role=TLS_MODE
HTTPS_MODE=
# @role=TLS_CERT_FILE
HTTPS_CERT=
# @role=TLS_KEY_FILE
HTTPS_KEY=
SCHEMA
  make_ca leca
}

setup() {
  STEPS="domain pki tls letsencrypt reload compose"
  le_project
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

answers() { printf '%s\n' "$@" > answers.env; }

# What Let's Encrypt issues next: NAME, a pair for portal.example.org signed
# by the CA leca. With "cert-only", the key does not come.
# Usage: le_next NAME [cert-only]
le_next() {
  make_cert "$1" portal.example.org 90 leca
  FAKE_DOCKER_LE_NEXT="$BATS_TEST_TMPDIR/next-$1"
  mkdir -p "$FAKE_DOCKER_LE_NEXT"
  cp "$FILES/$1.crt" "$FAKE_DOCKER_LE_NEXT/fullchain.pem"
  if [[ "${2-}" != cert-only ]]; then
    cp "$FILES/$1.key" "$FAKE_DOCKER_LE_NEXT/privkey.pem"
  fi
  export FAKE_DOCKER_LE_NEXT
}

install_le() {
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt LETSENCRYPT_EMAIL=admin@example.org
  ./env.sh --answers answers.env > /dev/null
}

docker_runs() { grep -c '^run ' "$FAKE_DOCKER_LOG" || true; }

@test "issue by webroot with the proxy running: the pair is read without network nor capabilities and installed" {
  le_next first
  export FAKE_DOCKER_RUNNING=proxy
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt LETSENCRYPT_EMAIL=admin@example.org
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "  Let's Encrypt:    portal.example.org; avisos a admin@example.org"
  assert_output_contains "Validación por el proxy (webroot): está en marcha."
  assert_output_contains "Certificado del dominio instalado en $PKI/public."
  assert_output_contains "RELOAD proxy"
  assert_output_contains "El certificado de Let's Encrypt caduca a los 90 días: programa ./env.sh renew"
  run cat "$FAKE_DOCKER_LOG"
  assert_output_contains "volume ls -q --filter label=com.docker.compose.project=portal --filter label=com.docker.compose.volume=acme-webroot"
  assert_output_contains "run --rm --security-opt no-new-privileges -v certbot-data:/etc/letsencrypt -v portal_acme-webroot:/var/www/certbot $IMAGE certonly --webroot -w /var/www/certbot --non-interactive --agree-tos --no-eff-email -m admin@example.org -d portal.example.org --cert-name portal.example.org --keep-until-expiring |"
  assert_output_contains "run --rm --security-opt no-new-privileges --network none --cap-drop ALL --entrypoint cat -v certbot-data:/etc/letsencrypt:ro $IMAGE /etc/letsencrypt/live/portal.example.org/fullchain.pem"
  assert_output_contains "--entrypoint cat -v certbot-data:/etc/letsencrypt:ro $IMAGE /etc/letsencrypt/live/portal.example.org/privkey.pem"
  refute_output_contains "delete"
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$(sha256sum < "$FILES/first.crt")"
  assert_equal "$(sha256sum < "$PKI/public/key.pem")" "$(sha256sum < "$FILES/first.key")"
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" letsencrypt
  assert_equal "$(mode_of "$PKI/public/key.pem")" 640
  assert_equal "$(stat -c %g "$PKI/public/key.pem")" "$(stat -c %g "$PKI")"
  [[ ! -e "$PKI/ca/internal.crt" ]]
  run ls -A "$PKI/public"
  refute_output_contains ".wizard."
  assert_equal "$(value_of HTTPS_MODE)" letsencrypt
  # The email and staging are not linked: asked on every run, never stored.
  run grep -c LETSENCRYPT .env
  assert_equal "$output" 0
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
}

@test "issue through the port of PORT_HTTP when the proxy is stopped" {
  le_next first
  answers SITE_DOMAIN=portal.example.org SITE_HTTP_PORT=10.0.0.5:8080 HTTPS_MODE=letsencrypt \
    LETSENCRYPT_EMAIL=admin@example.org
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "HTTP se publica en el puerto 8080 y Let's Encrypt valida siempre por el 80"
  assert_output_contains "Validación por el puerto 8080: el proxy no está en marcha y certbot lo atiende él mismo."
  run cat "$FAKE_DOCKER_LOG"
  assert_output_contains "run --rm --security-opt no-new-privileges -v certbot-data:/etc/letsencrypt -p 10.0.0.5:8080:80 $IMAGE certonly --standalone --non-interactive"
  refute_output_contains "volume ls"
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$(sha256sum < "$FILES/first.crt")"
}

@test "Let's Encrypt fails: the certificate there was stays, and the .env is not written" {
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=selfsigned
  ./env.sh --answers answers.env > /dev/null
  local cert env
  cert="$(fingerprint_of "$PKI/public/cert.pem")"
  env="$(sha256sum < .env)"
  export FAKE_DOCKER_FAIL=certbot
  le_next first
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt LETSENCRYPT_EMAIL=admin@example.org
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "the client lacks sufficient authorization"
  assert_output_contains "Let's Encrypt no ha emitido el certificado (mira los mensajes de certbot): se mantiene el que había."
  refute_output_contains "RELOAD"
  assert_equal "$(fingerprint_of "$PKI/public/cert.pem")" "$cert"
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" selfsigned
  assert_equal "$(sha256sum < .env)" "$env"
}

@test "renew with a new certificate installs it, marks tls-cert and leaves the .env alone" {
  le_next first
  install_le
  local env newest
  env="$(sha256sum < .env)"
  : > "$FAKE_DOCKER_LOG"
  le_next second
  run ./env.sh renew
  assert_success
  assert_output_contains "Validación por el puerto 80"
  assert_output_contains "Certificado de Let's Encrypt renovado."
  assert_output_contains "RELOAD proxy"
  run cat "$FAKE_DOCKER_LOG"
  assert_output_contains "run --rm --security-opt no-new-privileges -v certbot-data:/etc/letsencrypt -p 80:80 $IMAGE renew --cert-name portal.example.org --standalone --non-interactive |"
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$(sha256sum < "$FILES/second.crt")"
  assert_equal "$(sha256sum < .env)" "$env"
  newest="$(newest_backup)"
  assert_equal "$(sha256sum < "$PKI/.backup/$newest/public/cert.pem")" "$(sha256sum < "$FILES/first.crt")"
  # With the proxy running, renew validates through it.
  : > "$FAKE_DOCKER_LOG"
  FAKE_DOCKER_RUNNING=proxy run ./env.sh renew
  assert_success
  run cat "$FAKE_DOCKER_LOG"
  assert_output_contains "-v portal_acme-webroot:/var/www/certbot $IMAGE renew --cert-name portal.example.org --webroot -w /var/www/certbot --non-interactive"
}

@test "renew without a new certificate changes nothing and reloads nothing" {
  le_next first
  install_le
  unset FAKE_DOCKER_LE_NEXT
  local before
  before="$(sha256sum < "$PKI/public/cert.pem")"
  run ./env.sh renew
  assert_success
  assert_output_contains "El certificado de Let's Encrypt no necesitaba renovarse."
  refute_output_contains "RELOAD"
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$before"
  [[ ! -e "$PKI/.backup" ]]
  # A full run with the same answers asks again (--keep-until-expiring) and
  # changes nothing either.
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "El certificado de Let's Encrypt de ahora sigue valiendo: no hay cambios."
  refute_output_contains "RELOAD"
}

@test "an incomplete pair leaves the previous one, when renewing and when installing" {
  le_next first
  install_le
  le_next second cert-only
  run ./env.sh renew
  assert_failure 1
  assert_output_contains "No se ha podido leer del volumen certbot-data un certificado de portal.example.org con su clave: se mantiene el que había."
  refute_output_contains "RELOAD"
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$(sha256sum < "$FILES/first.crt")"
  assert_equal "$(sha256sum < "$PKI/public/key.pem")" "$(sha256sum < "$FILES/first.key")"
  run ls -A "$PKI/public"
  refute_output_contains ".wizard."
  # The key cannot be read at all: the self-signed certificate stays.
  rm -rf "${FAKE_LE:?}"/* "$PKI" .env
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=selfsigned
  ./env.sh --answers answers.env > /dev/null
  local cert
  cert="$(fingerprint_of "$PKI/public/cert.pem")"
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt LETSENCRYPT_EMAIL=admin@example.org
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "No se ha podido leer del volumen certbot-data un certificado"
  assert_equal "$(fingerprint_of "$PKI/public/cert.pem")" "$cert"
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" selfsigned
  assert_equal "$(value_of HTTPS_MODE)" selfsigned
}

@test "staging asks with --staging; then the real one discards the staging certificate" {
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$FILES/staging.key" -out "$FILES/staging.crt" \
    -subj "/O=(STAGING) Let's Encrypt/CN=(STAGING) Fake Root" -days 30 \
    -addext basicConstraints=critical,CA:TRUE 2> /dev/null
  make_cert test portal.example.org 90 staging
  FAKE_DOCKER_LE_NEXT="$BATS_TEST_TMPDIR/next-test"
  mkdir -p "$FAKE_DOCKER_LE_NEXT"
  cp "$FILES/test.crt" "$FAKE_DOCKER_LE_NEXT/fullchain.pem"
  cp "$FILES/test.key" "$FAKE_DOCKER_LE_NEXT/privkey.pem"
  export FAKE_DOCKER_LE_NEXT
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt LETSENCRYPT_EMAIL=admin@example.org \
    LETSENCRYPT_STAGING=true
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "  Let's Encrypt:    portal.example.org, del entorno de pruebas (los navegadores no lo aceptan)"
  assert_output_contains "Certificado de pruebas de Let's Encrypt: los navegadores no lo aceptan."
  run grep -c -- "--keep-until-expiring --staging |" "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
  run grep -c delete "$FAKE_DOCKER_LOG"
  assert_equal "$output" 0
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  assert_output_contains "El certificado de portal.example.org es del entorno de pruebas de Let's Encrypt"
  # Asking again for staging keeps it; asking for the real one deletes it first.
  : > "$FAKE_DOCKER_LOG"
  le_next real
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt LETSENCRYPT_EMAIL=admin@example.org
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "Se descarta el certificado de pruebas de portal.example.org para pedir el real."
  run cat "$FAKE_DOCKER_LOG"
  assert_output_contains "--entrypoint cat -v certbot-data:/etc/letsencrypt:ro $IMAGE /etc/letsencrypt/renewal/portal.example.org.conf"
  assert_output_contains "run --rm --security-opt no-new-privileges -v certbot-data:/etc/letsencrypt --network none $IMAGE delete --cert-name portal.example.org --non-interactive"
  refute_output_contains "--staging"
  [[ "$(grep -n ' delete ' "$FAKE_DOCKER_LOG" | cut -d: -f1)" -lt "$(grep -n ' certonly ' "$FAKE_DOCKER_LOG" | cut -d: -f1)" ]]
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$(sha256sum < "$FILES/real.crt")"
  run ./env.sh check
  assert_success
  refute_output_contains "entorno de pruebas"
}

@test "./env.sh tls choosing Let's Encrypt asks for the certificate: letsencrypt follows tls" {
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=selfsigned
  ./env.sh --answers answers.env > /dev/null
  : > "$FAKE_DOCKER_LOG"
  le_next first
  answers HTTPS_MODE=letsencrypt LETSENCRYPT_EMAIL=admin@example.org
  run ./env.sh --answers answers.env tls
  assert_success
  assert_output_contains "Se añade el paso «letsencrypt» (Let's Encrypt) porque depende de «tls»."
  assert_output_contains "Se añade el paso «reload» porque depende de «tls» y «letsencrypt»."
  assert_output_contains "  Let's Encrypt:    portal.example.org; avisos a admin@example.org"
  assert_output_contains "Certificado del dominio instalado en $PKI/public."
  assert_output_contains "RELOAD proxy"
  run grep -c ' certonly ' "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$(sha256sum < "$FILES/first.crt")"
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" letsencrypt
  assert_equal "$(value_of HTTPS_MODE)" letsencrypt
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  # Back to self-signed: letsencrypt runs too, and has nothing to do.
  : > "$FAKE_DOCKER_LOG"
  answers HTTPS_MODE=selfsigned
  run ./env.sh --answers answers.env tls
  assert_success
  assert_output_contains "Se añade el paso «letsencrypt» (Let's Encrypt) porque depende de «tls»."
  refute_output_contains "Let's Encrypt:"
  assert_equal "$(docker_runs)" 0
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" selfsigned
  run ./env.sh check
  assert_success
  # letsencrypt alone does not run tls.
  run ./env.sh --yes letsencrypt
  assert_success
  refute_output_contains "Se añade el paso «tls»"
  assert_output_contains "Se añade el paso «reload» porque depende de «letsencrypt»."
}

@test "renew does nothing when the installed certificate is not from Let's Encrypt" {
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=selfsigned
  ./env.sh --answers answers.env > /dev/null
  : > "$FAKE_DOCKER_LOG"
  run ./env.sh renew
  assert_success
  assert_equal "$(docker_runs)" 0
}

@test "with a person: warnings, the email proposed from the domain, and nothing to ask without Let's Encrypt" {
  le_next first
  type_answers "portal.example.org" "" "letsencrypt" "" "" "s"
  assert_success
  assert_output_contains "--- 3. Let's Encrypt ---"
  assert_output_contains "portal.example.org tiene que resolver a este equipo en el DNS público, y el puerto 80 tiene que ser accesible desde Internet."
  assert_output_contains "🔹 Correo de contacto para Let's Encrypt [admin@portal.example.org]: "
  assert_output_contains "Emite certificados que los navegadores no aceptan"
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" letsencrypt
  run grep -c -- "-m admin@portal.example.org " "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
  type_answers "" "" "selfsigned" "n"
  assert_success
  assert_output_contains "No hace falta: el certificado HTTPS no es de Let's Encrypt."
  refute_output_contains "Correo de contacto"
}

@test "the email and staging, linked to variables of the project, are stored" {
  cat >> .env.schema <<'SCHEMA'

# --- Let's Encrypt ---
# @role=LETSENCRYPT_EMAIL
ACME_EMAIL=
# @role=LETSENCRYPT_STAGING
ACME_STAGING=false
SCHEMA
  le_next first
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt ACME_EMAIL=certs@example.org
  run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of ACME_EMAIL)" certs@example.org
  assert_equal "$(value_of ACME_STAGING)" false
  : > "$FAKE_DOCKER_LOG"
  run ./env.sh --yes
  assert_success
  run grep -c -- "-m certs@example.org " "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
}

@test "the webroot volume of the project must exist, and only once" {
  le_next first
  export FAKE_DOCKER_RUNNING=proxy FAKE_DOCKER_VOLUMES=""
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt LETSENCRYPT_EMAIL=admin@example.org
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "No existe el volumen «acme-webroot» del proyecto «portal» (WIZARD_LETSENCRYPT_WEBROOT_VOLUME)"
  FAKE_DOCKER_VOLUMES="portal_acme-webroot other_acme-webroot" run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "Hay más de un volumen «acme-webroot» del proyecto «portal»: portal_acme-webroot, other_acme-webroot."
  [[ ! -e .env ]]
}

@test "the settings name the image, the volumes and the proxy; the image should be pinned" {
  sed -i 's|^wizard_steps|WIZARD_LETSENCRYPT_VOLUME=portal-certbot\nWIZARD_LETSENCRYPT_WEBROOT_VOLUME=acme\nWIZARD_LETSENCRYPT_PROXY_SERVICE=nginx\nwizard_steps|' env.sh
  le_next first
  export FAKE_DOCKER_RUNNING=nginx FAKE_DOCKER_VOLUMES=portal_acme
  install_le
  run cat "$FAKE_DOCKER_LOG"
  assert_output_contains "label=com.docker.compose.volume=acme"
  assert_output_contains "run --rm --security-opt no-new-privileges -v portal-certbot:/etc/letsencrypt -v portal_acme:/var/www/certbot $IMAGE certonly --webroot"
  WIZARD_LETSENCRYPT_IMAGE=certbot/certbot:latest run ./env.sh check
  assert_output_contains "WIZARD_LETSENCRYPT_IMAGE no está fijada por su resumen"
  WIZARD_LETSENCRYPT_IMAGE="certbot certbot" run ./env.sh check
  assert_failure 1
  assert_output_contains "WIZARD_LETSENCRYPT_IMAGE debe ser una imagen de certbot"
  sed -i '/^WIZARD_LETSENCRYPT_VOLUME=/d' env.sh
  WIZARD_LETSENCRYPT_VOLUME="certbot data" run ./env.sh check
  assert_failure 1
  assert_output_contains "WIZARD_LETSENCRYPT_VOLUME debe ser un nombre (letras, cifras y _ . -)."
}

@test "one run at a time: renew does not start while another run holds the lock" {
  le_next first
  install_le
  : > "$FAKE_DOCKER_LOG"
  exec {lock}< "$PROJECT"
  flock -n "$lock"
  run ./env.sh renew
  exec {lock}<&-
  assert_failure 1
  assert_output_contains "Hay otra ejecución de ./env.sh en curso"
  assert_equal "$(docker_runs)" 0
}

@test "letsencrypt needs tls and compose, after tls, and the commands docker and flock" {
  STEPS="domain pki letsencrypt tls compose"
  le_project
  run ./env.sh check
  assert_failure 1
  assert_output_contains "El paso «letsencrypt» tiene que ir después de «tls» en wizard_steps."
  STEPS="domain pki tls letsencrypt"
  le_project
  run ./env.sh check
  assert_failure 1
  assert_output_contains "El paso «letsencrypt» necesita el paso «compose», que no está en la lista de wizard_steps."
  STEPS="domain pki tls letsencrypt compose"
  le_project
  tools_path
  cp "$BATS_TEST_TMPDIR/bin/docker" "$BATS_TEST_TMPDIR/tools/docker"
  rm "$BATS_TEST_TMPDIR/tools/flock"
  PATH="$BATS_TEST_TMPDIR/tools" run ./env.sh check
  assert_failure 1
  assert_output_contains "El paso «letsencrypt» necesita la orden «flock», que no está instalada."
}

@test "letsencrypt runs with nothing but the tools of A2 and docker" {
  le_next first
  tools_path
  ./env.sh example > /dev/null
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt LETSENCRYPT_EMAIL=admin@example.org
  local command
  for command in "--answers answers.env" renew check; do
    # shellcheck disable=SC2086
    PATH="$TOOLS" run ./env.sh $command
    assert_success
    refute_output_contains "command not found"
    refute_output_contains "orden no encontrada"
  done
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" letsencrypt
}
