#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module pki: the folder of certificates and keys, its CAs and the
# certificates they sign. A project step "certs" drives the helpers.

load test_helper

setup() {
  STEPS="pki certs"
  setup_project
  rm setup/pki.sh
  pki_test_group
  schema <<'SCHEMA'
# --- Certificados ---
# @role=PKI_DIR
CERTS_DIR=
# @role=CERTS_GID
CERTS_GROUP=
SCHEMA
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

@test "the CA is created once and reused" {
  step certs <<'STEP'
certs_apply() { pki_ca_ensure internal "Test CA"; }
STEP
  run ./env.sh --yes
  assert_success
  assert_output_contains "CA «internal» creada (3650 días), en $PKI/ca."
  local before
  before="$(fingerprint_of "$PKI/ca/internal.crt")"
  run ./env.sh --yes
  assert_success
  assert_output_contains "Se reutiliza la CA «internal»."
  refute_output_contains "creada"
  assert_equal "$(fingerprint_of "$PKI/ca/internal.crt")" "$before"
  # The project's name and the CN; the extensions of a CA, whatever the
  # openssl.cnf of the machine says.
  run openssl x509 -noout -subject -text -in "$PKI/ca/internal.crt"
  assert_output_contains "O = Test Project, CN = Test CA"
  assert_output_contains "CA:TRUE, pathlen:0"
  assert_output_contains "Certificate Sign, CRL Sign"
}

@test "folders and files get the mode and group of A13; the roles keep the project's names" {
  step certs <<'STEP'
certs_apply() {
  pki_ca_ensure internal "Test CA"
  pki_dir_ensure ner
  pki_dir_ensure vault --private
  pki_issue internal ner/server --cn backend-ner --server --san "backend-ner, localhost, 127.0.0.1"
  pki_issue internal vault/client --cn "Cliente de Cádiz" --client
}
STEP
  run ./env.sh --yes
  assert_success
  local gid file
  gid="$(stat -c %g "$PKI")"
  [[ "$gid" != 0 ]]
  assert_equal "$(value_of CERTS_DIR)" "$PKI"
  assert_equal "$(value_of CERTS_GROUP)" "$gid"
  assert_equal "$(mode_of "$PKI")" 750
  assert_equal "$(mode_of "$PKI/ca")" 700
  assert_equal "$(mode_of "$PKI/ca/internal.key")" 600
  assert_equal "$(mode_of "$PKI/ca/internal.crt")" 600
  assert_equal "$(mode_of "$PKI/public")" 750
  assert_equal "$(stat -c %g "$PKI/public")" "$gid"
  assert_equal "$(mode_of "$PKI/clients")" 700
  assert_equal "$(mode_of "$PKI/ner")" 750
  assert_equal "$(stat -c %g "$PKI/ner")" "$gid"
  for file in ner/server.crt ner/server.key; do
    assert_equal "$(mode_of "$PKI/$file")" 640
    assert_equal "$(stat -c %g "$PKI/$file")" "$gid"
  done
  assert_equal "$(mode_of "$PKI/vault")" 700
  for file in vault/client.crt vault/client.key; do
    assert_equal "$(mode_of "$PKI/$file")" 600
  done
  run openssl verify -CAfile "$PKI/ca/internal.crt" "$PKI/ner/server.crt" "$PKI/vault/client.crt"
  assert_success
  run openssl x509 -noout -text -in "$PKI/ner/server.crt"
  assert_output_contains "DNS:backend-ner, DNS:localhost, IP Address:127.0.0.1"
  assert_output_contains "TLS Web Server Authentication"
  run openssl x509 -noout -text -nameopt multiline,utf8,-esc_msb -in "$PKI/vault/client.crt"
  assert_output_contains "commonName                = Cliente de Cádiz"
  assert_output_contains "TLS Web Client Authentication"
  refute_output_contains "Subject Alternative Name"
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
}

@test "pki_issue keeps a valid certificate and issues it again when its names, CA, use or days left change" {
  step certs <<'STEP'
certs_apply() {
  pki_ca_ensure internal "Test CA"
  pki_ca_ensure other "Other CA"
  pki_dir_ensure ner
  # shellcheck disable=SC2086
  pki_issue "${TEST_CA:-internal}" ner/server --cn "${TEST_CN:-backend-ner}" --"${TEST_USE:-server}" \
    --san "${TEST_SAN:-backend-ner,localhost}" ${TEST_FORCE-}
}
STEP
  ./env.sh --yes > /dev/null
  local before
  kept() {
    before="$(fingerprint_of "$PKI/ner/server.crt")"
    run env "$@" ./env.sh --yes
    assert_success
    assert_output_contains "Se mantiene ner/server.crt: sigue valiendo (825 días)."
    assert_equal "$(fingerprint_of "$PKI/ner/server.crt")" "$before"
  }
  issued() {
    before="$(fingerprint_of "$PKI/ner/server.crt")"
    run env "$@" ./env.sh --yes
    assert_success
    assert_output_contains "Emitido ner/server.crt"
    [[ "$(fingerprint_of "$PKI/ner/server.crt")" != "$before" ]]
  }
  kept TEST_NOTHING=1
  kept TEST_SAN="LOCALHOST backend-ner"
  issued TEST_SAN=backend-ner
  issued TEST_NOTHING=1
  issued TEST_CN=backend-ner-2
  issued TEST_NOTHING=1
  issued TEST_USE=client
  issued TEST_NOTHING=1
  issued TEST_CA=other
  issued TEST_NOTHING=1
  issued WIZARD_PKI_RENEW_DAYS=900
  issued TEST_FORCE=--force
  kept TEST_NOTHING=1
  # A new CA with the same name signs a new certificate.
  rm "$PKI/ca/internal.crt" "$PKI/ca/internal.key"
  issued TEST_NOTHING=1
  assert_output_contains "CA «internal» creada"
}

@test "what is replaced goes to .backup/<date>/ with its path; only the WIZARD_BACKUPS most recent copies stay" {
  step certs <<'STEP'
certs_apply() {
  pki_ca_ensure internal "Test CA"
  pki_dir_ensure ner
  # shellcheck disable=SC2086
  pki_issue internal ner/server --cn backend-ner --server ${TEST_FORCE-}
}
STEP
  ./env.sh --yes > /dev/null
  [[ ! -e "$PKI/.backup" ]]
  local crt key newest
  crt="$(fingerprint_of "$PKI/ner/server.crt")"
  key="$(sha256sum < "$PKI/ner/server.key")"
  mkdir -p "$PKI/.backup/20200101-000000" "$PKI/.backup/20200102-000000" "$PKI/.backup/20200103-000000"
  TEST_FORCE=--force run ./env.sh --yes
  assert_success
  run ls "$PKI/.backup"
  assert_equal "${#lines[@]}" 3
  assert_equal "${lines[0]}" 20200102-000000
  assert_equal "${lines[1]}" 20200103-000000
  newest="${lines[2]}"
  [[ "$newest" =~ ^[0-9]{8}-[0-9]{6}$ ]]
  assert_equal "$(mode_of "$PKI/.backup")" 700
  assert_equal "$(mode_of "$PKI/.backup/$newest")" 700
  assert_equal "$(fingerprint_of "$PKI/.backup/$newest/ner/server.crt")" "$crt"
  assert_equal "$(sha256sum < "$PKI/.backup/$newest/ner/server.key")" "$key"
  [[ "$(fingerprint_of "$PKI/ner/server.crt")" != "$crt" ]]
  # With WIZARD_BACKUPS=0, no copies.
  rm -rf "$PKI/.backup"
  WIZARD_BACKUPS=0 TEST_FORCE=--force run ./env.sh --yes
  assert_success
  [[ ! -e "$PKI/.backup" ]]
}

@test "nothing is created before confirming: cancelling at the summary leaves no PKI folder" {
  step certs <<'STEP'
certs_apply() { pki_ca_ensure internal "Test CA"; }
STEP
  type_answers "n"
  assert_success
  assert_output_contains "  PKI:              $PKI (se crea al guardar)"
  assert_output_contains "No se ha cambiado nada."
  [[ ! -e "$PKI" && ! -e .env ]]
  run ./env.sh --yes --dry-run
  assert_success
  [[ ! -e "$PKI" && ! -e .env ]]
}

@test "a PKI folder with the group of root is refused, with what to do" {
  local dir="" candidate
  # Any folder of the group of root does, as root and without being root.
  for candidate in / /etc /usr; do
    if [[ "$(stat -c %g "$candidate")" == 0 ]]; then
      dir="$candidate"
      break
    fi
  done
  if [[ -z "$dir" ]]; then
    skip "no folder here has the group of root (a user namespace?)"
  fi
  sed -i "s|^wizard_steps|WIZARD_PKI_DIR=$dir\nwizard_steps|" env.sh
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "$dir es del grupo root, y ese grupo se daría a los contenedores"
  assert_output_contains "sudo chgrp <grupo> '$dir'"
  [[ ! -e .env ]]
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_failure 1
  assert_output_contains "es del grupo root"
}

@test "inside the project, git must ignore the PKI folder" {
  if ! command -v git > /dev/null; then
    skip "git is not installed"
  fi
  sed -i 's|^wizard_steps|WIZARD_PKI_DIR=local/certs\nwizard_steps|' env.sh
  git -c init.defaultBranch=main init -q .
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "La carpeta de la PKI ($PROJECT/local/certs) está dentro del proyecto y git no la ignora"
  assert_output_contains "Añade «/local/certs/» a .gitignore"
  [[ ! -e local && ! -e .env ]]
  echo "/local/" > .gitignore
  run ./env.sh --yes
  assert_success
  [[ -d local/certs/ca ]]
  assert_equal "$(value_of CERTS_DIR)" "$PROJECT/local/certs"
}

@test "check warns about a certificate that expires soon and fails with one that has expired" {
  step certs <<'STEP'
certs_apply() {
  pki_ca_ensure internal "Test CA"
  pki_dir_ensure ner
  pki_issue internal ner/server --cn backend-ner --server --days 10
}
STEP
  ./env.sh example > /dev/null
  run ./env.sh --yes
  assert_success
  assert_output_contains "$PKI/ner/server.crt caduca en 10 días: hay que renovarlo"
  run ./env.sh check
  assert_success
  assert_output_contains "$PKI/ner/server.crt caduca en 10 días"
  make_cert old portal.example.org -1
  cp "$FILES/old.crt" "$PKI/ner/old.crt"
  chmod 640 "$PKI/ner/old.crt"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "$PKI/ner/old.crt ha caducado."
  # The copies are not checked.
  mkdir -p "$PKI/.backup/20200101-000000"
  mv "$PKI/ner/old.crt" "$PKI/.backup/20200101-000000/"
  run ./env.sh check
  assert_success
}

@test "check: nobody else reads the PKI, the CAs are private, the stored path and group are the folder's" {
  step certs <<'STEP'
certs_apply() {
  pki_ca_ensure internal "Test CA"
  pki_dir_ensure ner
  pki_issue internal ner/server --cn backend-ner --server
}
STEP
  ./env.sh example > /dev/null
  ./env.sh --yes > /dev/null
  run ./env.sh check
  assert_success
  chmod 640 "$PKI/ca/internal.key"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "$PKI/ca/internal.key solo puede leerlo quien instala: chmod 600 '$PKI/ca/internal.key'."
  chmod 600 "$PKI/ca/internal.key"
  chmod 750 "$PKI/ca"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "chmod 700 '$PKI/ca'"
  chmod 700 "$PKI/ca"
  chmod o+r "$PKI/ner/server.crt"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "$PKI/ner/server.crt: otros usuarios tienen permisos"
  chmod o-r "$PKI/ner/server.crt"
  cp .env saved.env
  sed -i "s/^CERTS_GROUP=.*/CERTS_GROUP='12345'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "CERTS_GROUP vale 12345, pero $PKI es del grupo"
  cp saved.env .env
  sed -i "s|^CERTS_DIR=.*|CERTS_DIR='/srv/elsewhere'|" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "CERTS_DIR dice /srv/elsewhere, pero la PKI está en $PKI"
  cp saved.env .env
  run ./env.sh check
  assert_success
  rm -rf "$PKI"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "No existe la carpeta de la PKI ($PKI)"
}

@test "pki_validate_pair: what makes a pair unusable is an error; the rest, warnings" {
  make_ca orgca
  make_cert good portal.example.org 100 orgca
  make_cert other portal.example.org 100
  make_cert expired portal.example.org -1
  make_cert soon portal.example.org 10
  openssl pkey -in "$FILES/good.key" -aes256 -passout pass:s3cr3t-pass -out "$FILES/locked.key"
  echo "no es un certificado" > "$FILES/junk.pem"
  wz '_wizard_steps_load; pki_validate_pair "$FILES/good.crt" "$FILES/good.key" portal.example.org'
  assert_success
  refute_output_contains "[!]"
  refute_output_contains "⚠️"
  wz '_wizard_steps_load; pki_validate_pair "$FILES/junk.pem" "$FILES/good.key"'
  assert_failure 1
  assert_output_contains "$FILES/junk.pem no es un certificado en formato PEM."
  wz '_wizard_steps_load; pki_validate_pair "$FILES/good.crt" "$FILES/other.key"'
  assert_failure 1
  assert_output_contains "La clave $FILES/other.key no es la del certificado."
  wz '_wizard_steps_load; pki_validate_pair "$FILES/good.crt" "$FILES/locked.key"'
  assert_failure 1
  assert_output_contains "La clave $FILES/locked.key está protegida con contraseña, y hace falta sin ella."
  refute_output_contains "s3cr3t-pass"
  wz '_wizard_steps_load; pki_validate_pair "$FILES/good.crt" "$FILES/junk.pem"'
  assert_failure 1
  assert_output_contains "$FILES/junk.pem no es una clave privada en formato PEM sin contraseña."
  wz '_wizard_steps_load; pki_validate_pair "$FILES/expired.crt" "$FILES/expired.key"'
  assert_failure 1
  assert_output_contains "El certificado ha caducado."
  wz '_wizard_steps_load; pki_validate_pair "$FILES/soon.crt" "$FILES/soon.key" portal.example.org'
  assert_success
  assert_output_contains "⚠️  El certificado caduca en 10 días."
  assert_output_contains "⚠️  El fichero solo trae un certificado: si lo emite una CA intermedia, añade los intermedios detrás"
  wz '_wizard_steps_load; pki_validate_pair "$FILES/good.crt" "$FILES/good.key" otro.example.org'
  assert_success
  assert_output_contains "⚠️  El certificado no incluye otro.example.org entre sus nombres: el navegador avisará."
  # REPLY carries the first error, for a --validate.
  wz '_wizard_steps_load; pki_validate_pair "$FILES/good.crt" "$FILES/other.key" 2> /dev/null || echo "REPLY=$REPLY"'
  assert_output_contains "REPLY=la clave $FILES/other.key no es la del certificado"
}

@test "pki_fingerprint, pki_days_left, pki_path and pki_publish_ca" {
  make_cert good portal.example.org 100
  wz '_wizard_steps_load; pki_fingerprint "$FILES/good.crt"; pki_days_left "$FILES/good.crt"; pki_path; pki_path public'
  assert_success
  local expected
  expected="$(fingerprint_of "$FILES/good.crt")"
  expected="${expected#*=}"
  expected="${expected//:/}"
  assert_equal "${lines[0]}" "${expected,,}"
  [[ "${lines[0]}" =~ ^[0-9a-f]{64}$ ]]
  assert_equal "${lines[1]}" 100
  assert_equal "${lines[2]}" "$PKI"
  assert_equal "${lines[3]}" "$PKI/public"
  make_cert gone portal.example.org -1
  wz '_wizard_steps_load; pki_days_left "$FILES/gone.crt"'
  assert_equal "$output" -1
  step certs <<'STEP'
certs_apply() {
  pki_ca_ensure internal "Test CA"
  pki_dir_ensure app
  pki_publish_ca internal app/ca.crt
}
STEP
  run ./env.sh --yes
  assert_success
  assert_equal "$(sha256sum < "$PKI/app/ca.crt")" "$(sha256sum < "$PKI/ca/internal.crt")"
  assert_equal "$(mode_of "$PKI/app/ca.crt")" 640
  assert_equal "$(stat -c %g "$PKI/app/ca.crt")" "$(stat -c %g "$PKI")"
}

@test "the helpers that write work only while applying or renewing" {
  step certs <<'STEP'
certs_ask() { pki_ca_ensure internal "Test CA"; }
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "pki_ca_ensure solo se puede usar al aplicar o al renovar (paso «certs»)."
  [[ ! -e "$PKI" ]]
}

@test "the helpers refuse what they cannot do, and say why" {
  step certs <<'STEP'
certs_apply() {
  pki_ca_ensure internal "Test CA"
  pki_dir_ensure ner
  eval "$TEST_CALL"
}
STEP
  local call expected
  while IFS='|' read -r call expected; do
    TEST_CALL="$call" run ./env.sh --yes
    assert_failure 1
    assert_output_contains "$expected"
  done <<'CASES'
pki_issue internal ner/server --server|pki_issue: falta --cn
pki_issue internal ner/server --cn x --server --client|pki_issue: --server y --client son incompatibles.
pki_issue internal ner/server --cn x|pki_issue: falta --server o --client.
pki_issue internal ner/server --cert a --key b --cn x --server|pki_issue: o BASENAME, o --cert y --key
pki_issue internal --cert ner/a.crt --cn x --server|pki_issue: falta dónde dejar el certificado
pki_issue internal ../outside --cn x --server|pki_issue: ../outside queda fuera de la carpeta de la PKI
pki_issue internal .backup/x --cn x --server|pki_issue: .backup/x queda fuera de la carpeta de la PKI
pki_issue missing ner/server --cn x --server|pki_issue: no existe la CA «missing»
pki_issue internal nodir/server --cn x --server|pki_issue: no existe la carpeta
pki_issue internal ner/server --cn x --server --san under_score|pki_issue: --san: «under_score» no es un nombre ni una dirección IPv4.
pki_issue internal ner/server --cn x --server --san IP:portal.example.org|«IP:portal.example.org» no es un nombre ni una dirección IPv4.
pki_issue internal ner/server --cn x --server --days 0|pki_issue: --days debe ser un número de días.
pki_issue internal ner/server --cn x --server --weird|pki_issue: opción desconocida: --weird
pki_is_current internal ner/server --cn x --server --force|pki_is_current: opción desconocida: --force
pki_dir_ensure ca|pki_dir_ensure: ca es una carpeta privada de la PKI.
pki_dir_ensure ../up|pki_dir_ensure: «../up» no es un nombre válido
pki_install_files /nonexistent ner/x|pki_install_files: no existe o no se puede leer /nonexistent.
pki_install_files env.sh|pki_install_files necesita parejas de origen y destino.
pki_publish_ca missing ner/ca.crt|pki_publish_ca: no existe la CA «missing»
pki_ca_ensure "bad name" x|pki_ca_ensure: «bad name» no es un nombre válido
CASES
  [[ ! -e "$PKI/ner/server.crt" ]]
}

@test "an incomplete or damaged CA is not replaced: the message says what to do" {
  step certs <<'STEP'
certs_apply() { pki_ca_ensure internal "Test CA"; }
STEP
  ./env.sh --yes > /dev/null
  mv "$PKI/ca/internal.crt" "$FILES/"
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "La CA «internal» está incompleta: falta $PKI/ca/internal.crt."
  [[ ! -e "$PKI/ca/internal.crt" ]]
  openssl genrsa -out "$PKI/ca/internal.key" 2048 2> /dev/null
  mv "$FILES/internal.crt" "$PKI/ca/"
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "La CA «internal» está dañada: $PKI/ca/internal.key no es la clave de $PKI/ca/internal.crt."
}

@test "settings that make no sense stop the run before anything is asked" {
  local setting expected
  while IFS='|' read -r setting expected; do
    env "$setting" ./env.sh --yes > out.txt 2>&1 && return 1
    run cat out.txt
    assert_output_contains "$expected"
  done <<'CASES'
WIZARD_PKI_KEY_BITS=1024|WIZARD_PKI_KEY_BITS debe ser un tamaño de clave RSA de 2048 bits o más.
WIZARD_PKI_CA_SUBDIR=a/b|WIZARD_PKI_CA_SUBDIR debe ser el nombre de una carpeta
WIZARD_PKI_PUBLIC_SUBDIR=ca|deben ser carpetas distintas
WIZARD_PKI_CERT_DAYS=0|WIZARD_PKI_CERT_DAYS debe ser un número de días.
WIZARD_PKI_RENEW_DAYS=x|WIZARD_PKI_RENEW_DAYS debe ser un número de días.
CASES
  [[ ! -e "$PKI" && ! -e .env ]]
}
