#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module tls: the domain's HTTPS certificate, self-signed or the
# organisation's own, in the public folder of the PKI.

load test_helper

# A project with the three modules (and the steps in STEPS), its roles
# linked to names of its own.
tls_project() {
  local name
  setup_project
  for name in domain pki tls; do
    rm -f "setup/$name.sh"
  done
  pki_test_group
  schema <<'SCHEMA'
# --- Acceso ---
# @role=DOMAIN_NAME
SITE_DOMAIN=
# @role=PUBLIC_URL
SITE_URL=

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
}

setup() {
  STEPS="domain pki tls"
  tls_project
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

# Writes answers.env from the arguments, one KEY=value each.
answers() { printf '%s\n' "$@" > answers.env; }

install_selfsigned() {
  answers SITE_DOMAIN=portal.example.org
  ./env.sh --answers answers.env > /dev/null
}

# An own certificate of an organisation, installed. Arguments: NAME
install_own() {
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=custom \
    "TLS_CERT_SOURCE=$FILES/$1.crt" "TLS_KEY_SOURCE=$FILES/$1.key"
  ./env.sh --answers answers.env > /dev/null
}

@test "self-signed on a new install: a CA and a certificate for the domain, with the names of the settings" {
  sed -i 's|^wizard_steps|WIZARD_TLS_CERT_NAME=certificado.pem\nWIZARD_TLS_KEY_NAME=clave.pem\nwizard_steps|' env.sh
  answers SITE_DOMAIN=portal.example.org
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "  Certificado:      autofirmado por la CA interna; se genera al guardar"
  assert_output_contains "  CA interna:       $PKI/ca/internal.crt (hay que importarla en los equipos)"
  assert_output_contains "Emitido public/certificado.pem, firmado por la CA «internal» (825 días)."
  assert_output_contains "Certificado autofirmado: importa la CA interna ($PKI/ca/internal.crt) en los equipos que abren la aplicación."
  assert_equal "$(value_of HTTPS_MODE)" selfsigned
  assert_equal "$(value_of HTTPS_CERT)" certificado.pem
  assert_equal "$(value_of HTTPS_KEY)" clave.pem
  local gid file
  gid="$(stat -c %g "$PKI")"
  for file in certificado.pem clave.pem certificado.pem.origin; do
    assert_equal "$(mode_of "$PKI/public/$file")" 640
    assert_equal "$(stat -c %g "$PKI/public/$file")" "$gid"
  done
  assert_equal "$(cat "$PKI/public/certificado.pem.origin")" selfsigned
  run openssl verify -CAfile "$PKI/ca/internal.crt" "$PKI/public/certificado.pem"
  assert_success
  run openssl x509 -noout -checkhost portal.example.org -subject -in "$PKI/public/certificado.pem"
  assert_output_contains "does match"
  assert_output_contains "O = Test Project, CN = portal.example.org"
  run openssl x509 -noout -subject -in "$PKI/ca/internal.crt"
  assert_output_contains "O = Test Project, CN = Test Project CA interna"
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
}

@test "a self-signed certificate is kept while it is valid for the domain; another domain gets a new one" {
  install_selfsigned
  local before newest
  before="$(fingerprint_of "$PKI/public/cert.pem")"
  run ./env.sh --yes
  assert_success
  assert_output_contains "  Certificado:      autofirmado por la CA interna; se mantiene el de ahora"
  assert_output_contains "Se mantiene public/cert.pem: sigue valiendo (825 días)."
  assert_equal "$(fingerprint_of "$PKI/public/cert.pem")" "$before"
  type_answers "" "" "n"
  assert_success
  assert_output_contains "🔹 Elige una opción [1]: "
  assert_output_contains "Se mantiene el certificado autofirmado de ahora: vale para portal.example.org."
  answers SITE_DOMAIN=otro.example.org
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "autofirmado por la CA interna; se genera al guardar"
  assert_output_contains "Se reutiliza la CA «internal»."
  [[ "$(fingerprint_of "$PKI/public/cert.pem")" != "$before" ]]
  run openssl x509 -noout -checkhost otro.example.org -in "$PKI/public/cert.pem"
  assert_output_contains "does match"
  newest="$(newest_backup)"
  assert_equal "$(fingerprint_of "$PKI/.backup/$newest/public/cert.pem")" "$before"
}

@test "an own certificate is validated and copied with the mode and group of the public folder" {
  make_ca orgca
  make_cert own portal.example.org 200 orgca
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=custom \
    "TLS_CERT_SOURCE=$FILES/own.crt" "TLS_KEY_SOURCE=$FILES/own.key"
  run ./env.sh --answers answers.env
  assert_success
  refute_output_contains "⚠️"
  refute_output_contains "CA interna"
  assert_output_contains "  Certificado:      propio, de $FILES/own.crt"
  assert_output_contains "Certificado del dominio instalado en $PKI/public."
  [[ ! -e "$PKI/ca/internal.crt" ]]
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$(sha256sum < "$FILES/own.crt")"
  assert_equal "$(sha256sum < "$PKI/public/key.pem")" "$(sha256sum < "$FILES/own.key")"
  assert_equal "$(mode_of "$PKI/public/key.pem")" 640
  assert_equal "$(stat -c %g "$PKI/public/key.pem")" "$(stat -c %g "$PKI")"
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" custom
  assert_equal "$(value_of HTTPS_MODE)" custom
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  # Again without answers: what is installed is proposed, validated and kept.
  run ./env.sh --yes
  assert_success
  assert_output_contains "  Certificado:      propio; se mantiene el de ahora"
  refute_output_contains "instalado"
  # Going to self-signed keeps a copy of the own one, with its origin.
  answers HTTPS_MODE=selfsigned
  run ./env.sh --answers answers.env
  assert_success
  local newest
  newest="$(newest_backup)"
  assert_equal "$(sha256sum < "$PKI/.backup/$newest/public/cert.pem")" "$(sha256sum < "$FILES/own.crt")"
  assert_equal "$(cat "$PKI/.backup/$newest/public/cert.pem.origin")" custom
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" selfsigned
}

@test "an own certificate expired, with somebody else's key or with a password is rejected and the menu comes back" {
  make_ca orgca
  make_cert own portal.example.org 200 orgca
  make_cert expired portal.example.org -1 orgca
  make_cert other portal.example.org 200
  openssl pkey -in "$FILES/own.key" -aes256 -passout pass:s3cr3t-pass -out "$FILES/locked.key"
  type_answers "portal.example.org" \
    "custom" "$FILES/own.crt" "$FILES/other.key" \
    "2" "$FILES/own.crt" "$FILES/locked.key" \
    "custom" "$FILES/expired.crt" "$FILES/expired.key" \
    "selfsigned" "n"
  assert_success
  assert_output_contains "  custom:      propio del organismo (ficheros PEM)"
  assert_output_contains "[!] La clave $FILES/other.key no es la del certificado."
  assert_output_contains "[!] La clave $FILES/locked.key está protegida con contraseña, y hace falta sin ella."
  assert_output_contains "[!] El certificado ha caducado."
  assert_output_contains "Ese certificado no vale: elige otra opción o indica otros ficheros."
  assert_equal "$(grep -c '🔹 Certificado HTTPS del dominio:' <<< "$output")" 4
  assert_output_contains "  Certificado:      autofirmado por la CA interna; se genera al guardar"
  assert_output_contains "No se ha cambiado nada."
  refute_output_contains "s3cr3t-pass"
  [[ ! -e .env && ! -e "$PKI" ]]
}

@test "without questions, an own certificate that is not valid is reported and nothing changes" {
  make_ca orgca
  make_cert own portal.example.org 200 orgca
  make_cert other portal.example.org 200
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=custom \
    "TLS_CERT_SOURCE=$FILES/own.crt" "TLS_KEY_SOURCE=$FILES/other.key"
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "TLS_KEY_SOURCE la clave $FILES/other.key no es la del certificado"
  assert_output_contains "No se ha cambiado nada."
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=custom \
    "TLS_CERT_SOURCE=$FILES/missing.crt" "TLS_KEY_SOURCE=$FILES/own.key"
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "TLS_CERT_SOURCE no existe ese fichero o no se puede leer"
  refute_output_contains "TLS_KEY_SOURCE"
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=custom
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "TLS_CERT_SOURCE es obligatoria y no está en el fichero de respuestas"
  [[ ! -e .env && ! -e "$PKI" ]]
}

@test "the menu proposes the mode installed now, also when TLS_MODE is not stored; then the answer key is TLS_MODE" {
  sed -i '/HTTPS_MODE/d; s/^# @role=TLS_MODE$//' .env.schema
  make_ca orgca
  make_cert own portal.example.org 200 orgca
  answers SITE_DOMAIN=portal.example.org TLS_MODE=custom \
    "TLS_CERT_SOURCE=$FILES/own.crt" "TLS_KEY_SOURCE=$FILES/own.key"
  run ./env.sh --answers answers.env
  assert_success
  run grep -c MODE .env
  assert_equal "$output" 0
  type_answers "" "" "" "" "n"
  assert_success
  assert_output_contains "🔹 Elige una opción [2]: "
  assert_output_contains "🔹 Certificado [$PKI/public/cert.pem]: "
  assert_output_contains "🔹 Clave privada [$PKI/public/key.pem]: "
  assert_output_contains "  Certificado:      propio; se mantiene el de ahora"
  # Without the origin file, a certificate the internal CA did not sign is
  # taken for an own one.
  rm "$PKI/public/cert.pem.origin"
  type_answers "" "" "" "" "n"
  assert_output_contains "🔹 Elige una opción [2]: "
}

@test "Let's Encrypt is offered only if its step is in the list; that step installs with tls_install" {
  type_answers "portal.example.org" "" "n"
  assert_success
  refute_output_contains "letsencrypt"
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "HTTPS_MODE debe ser uno de: selfsigned, custom"
  STEPS="domain pki tls letsencrypt reload"
  tls_project
  make_ca orgca
  make_cert issued portal.example.org 90 orgca
  # A stand-in for the module of iteration 5.
  step letsencrypt <<'STEP'
letsencrypt_apply() {
  if [[ "$TLS_MODE" == letsencrypt ]]; then
    tls_install "$FILES/issued.crt" "$FILES/issued.key" letsencrypt
  fi
}
STEP
  step reload <<'STEP'
reload_apply() {
  if wizard_is_changed tls-cert; then echo "RELOAD proxy"; fi
}
STEP
  type_answers "portal.example.org" "3" "n"
  assert_success
  assert_output_contains "  3) letsencrypt"
  assert_output_contains "  letsencrypt: Let's Encrypt (el dominio en el DNS público y el puerto 80 accesible desde Internet)"
  assert_output_contains "  Certificado:      Let's Encrypt"
  answers SITE_DOMAIN=portal.example.org HTTPS_MODE=letsencrypt
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "RELOAD proxy"
  [[ ! -e "$PKI/ca/internal.crt" ]]
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" letsencrypt
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$(sha256sum < "$FILES/issued.crt")"
  # Nothing changes: nothing is marked; renew leaves Let's Encrypt to its module.
  run ./env.sh --yes
  assert_success
  refute_output_contains "RELOAD"
  run ./env.sh renew
  assert_success
  refute_output_contains "Emitido"
}

@test "check: the certificate exists, goes with its key and is valid for the domain; pki warns of its expiry" {
  install_selfsigned
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  cp .env saved.env
  cp "$PKI/public/key.pem" "$FILES/saved.key"
  openssl genrsa -out "$PKI/public/key.pem" 2048 2> /dev/null
  chmod 640 "$PKI/public/key.pem"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "$PKI/public/key.pem no es la clave del certificado $PKI/public/cert.pem."
  cp "$FILES/saved.key" "$PKI/public/key.pem"
  sed -i "s/^SITE_DOMAIN=.*/SITE_DOMAIN='otro.example.org'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "El certificado $PKI/public/cert.pem no vale para otro.example.org: vuelve a ejecutar ./env.sh tls."
  cp saved.env .env
  sed -i "s/^HTTPS_CERT=.*/HTTPS_CERT='other.pem'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "HTTPS_CERT o HTTPS_KEY no son los ficheros del certificado (cert.pem, key.pem)"
  cp saved.env .env
  WIZARD_PKI_RENEW_DAYS=900 run ./env.sh check
  assert_success
  assert_output_contains "$PKI/public/cert.pem caduca en 825 días"
  mv "$PKI/public/cert.pem" "$FILES/"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "Falta el certificado del dominio o su clave ($PKI/public/cert.pem, $PKI/public/key.pem): los instala ./env.sh tls."
}

@test "check: the stored mode must be the one of the installed certificate, and says what to run" {
  install_selfsigned
  ./env.sh example > /dev/null
  sed -i "s/^HTTPS_MODE=.*/HTTPS_MODE='custom'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "HTTPS_MODE dice «custom», pero el certificado instalado es «selfsigned»: vuelve a ejecutar ./env.sh tls."
  sed -i "s/^HTTPS_MODE=.*/HTTPS_MODE='letsencrypt'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "HTTPS_MODE dice «letsencrypt», pero el certificado instalado es «selfsigned»: lo pide ./env.sh tls letsencrypt."
}

@test "renew issues the self-signed certificate again only when it is about to expire, and marks tls-cert" {
  STEPS="domain pki tls reload"
  tls_project
  step reload <<'STEP'
reload_renew() {
  if wizard_is_changed tls-cert; then echo "RELOAD proxy"; fi
}
STEP
  install_selfsigned
  local before env_before newest
  before="$(fingerprint_of "$PKI/public/cert.pem")"
  env_before="$(sha256sum < .env)"
  run ./env.sh renew
  assert_success
  assert_output_contains "Se mantiene public/cert.pem: sigue valiendo (825 días)."
  refute_output_contains "RELOAD"
  assert_equal "$(fingerprint_of "$PKI/public/cert.pem")" "$before"
  WIZARD_PKI_RENEW_DAYS=900 run ./env.sh renew
  assert_success
  assert_output_contains "Emitido public/cert.pem, firmado por la CA «internal» (825 días)."
  assert_output_contains "RELOAD proxy"
  [[ "$(fingerprint_of "$PKI/public/cert.pem")" != "$before" ]]
  assert_equal "$(sha256sum < .env)" "$env_before"
  newest="$(newest_backup)"
  assert_equal "$(fingerprint_of "$PKI/.backup/$newest/public/cert.pem")" "$before"
  # Without its CA it cannot be renewed: it says how to make both again.
  rm "$PKI/ca/internal.crt" "$PKI/ca/internal.key"
  WIZARD_PKI_RENEW_DAYS=900 run ./env.sh renew
  assert_failure 1
  assert_output_contains "Falta la CA interna ($PKI/ca/internal.crt): ./env.sh tls la vuelve a crear"
}

@test "renew only warns about an own certificate that is about to expire" {
  make_ca orgca
  make_cert soon portal.example.org 10 orgca
  install_own soon
  local before
  before="$(sha256sum < "$PKI/public/cert.pem")"
  run ./env.sh renew
  assert_success
  assert_output_contains "El certificado propio caduca en 10 días: pide uno nuevo e instálalo con ./env.sh tls."
  assert_equal "$(sha256sum < "$PKI/public/cert.pem")" "$before"
}

@test "tls needs domain and pki, after them" {
  STEPS="pki tls domain"
  tls_project
  run ./env.sh check
  assert_failure 1
  assert_output_contains "El paso «tls» tiene que ir después de «domain» en wizard_steps."
  STEPS="domain tls"
  tls_project
  run ./env.sh check
  assert_failure 1
  assert_output_contains "El paso «tls» necesita el paso «pki», que no está en la lista de wizard_steps."
}

@test "domain, pki and tls run with nothing but the tools of A2" {
  local tool
  mkdir tools
  for tool in bash env flock grep sed openssl \
    basename cat chgrp chmod cp date dirname id mkdir mktemp mv realpath rm sha256sum stat; do
    ln -s "$(PATH=/usr/bin:/bin command -v "$tool")" "tools/$tool"
  done
  make_ca orgca
  make_cert own portal.example.org 200 orgca
  PATH="$PWD/tools" ./env.sh example > /dev/null
  answers SITE_DOMAIN=portal.example.org
  local command
  for command in "--answers answers.env" "--yes tls" check renew; do
    # shellcheck disable=SC2086
    PATH="$PWD/tools" WIZARD_PKI_RENEW_DAYS=900 run ./env.sh $command
    assert_success
    refute_output_contains "command not found"
    refute_output_contains "orden no encontrada"
  done
  answers HTTPS_MODE=custom "TLS_CERT_SOURCE=$FILES/own.crt" "TLS_KEY_SOURCE=$FILES/own.key"
  PATH="$PWD/tools" run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(cat "$PKI/public/cert.pem.origin")" custom
}
