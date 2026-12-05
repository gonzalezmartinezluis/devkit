#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module java-keystore: the keystore with the domain's certificate and the
# truststore with the CAs for clients. Made with openssl and, when it
# lacks -jdktrust, with a fake keytool; rebuilt only when what they hold
# changes. The roles are linked to the names of sample-sensia.

load test_helper

java_project() {
  local name
  setup_project
  for name in domain pki tls mtls java-keystore; do
    rm -f "setup/$name.sh"
  done
  sed -i 's|^wizard_steps|WIZARD_JAVA_KEYSTORE_DIR=ws\nwizard_steps|' env.sh
  pki_test_group
  schema <<'SCHEMA'
# --- Dominio ---
# @role=DOMAIN_NAME
DOMAIN_NAME=

# --- Certificados ---
# @role=PKI_DIR
CERTS_DIR=
# @role=CERTS_GID
CERTS_GID=
# @role=TLS_CERT_FILE
CERT_FILE=
# @role=TLS_KEY_FILE
KEY_FILE=
# @role=KEYSTORE_PASSWORD @generate=hex(16)
KEYSTORE_PASSWORD=
# @role=TRUSTSTORE_PASSWORD @generate=hex(16)
TRUSTSTORE_PASSWORD=

# --- mTLS ---
# @role=MTLS_ENABLED
REQUIRE_MTLS=false
SCHEMA
}

setup() {
  STEPS="domain pki tls mtls java-keystore"
  java_project
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

answers() { printf '%s\n' "$@" > answers.env; }

install_java() {
  answers DOMAIN_NAME=portal.example.org REQUIRE_MTLS=true MTLS_CLIENT_CN=Cliente
  ./env.sh --answers answers.env > /dev/null
}

# What a store holds, with the password of a variable of the .env.
# Usage: store_certs STORE VAR
store_certs() {
  P="$(value_of "$2")" openssl pkcs12 -in "$1" -nokeys -passin env:P 2> /dev/null
}

@test "the keystore holds the domain's certificate and the truststore the CA for clients, made with openssl -jdktrust" {
  wrap_openssl jdktrust
  answers DOMAIN_NAME=portal.example.org REQUIRE_MTLS=true MTLS_CLIENT_CN=Cliente
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "  Almacenes Java:   $PKI/ws/{keystore.p12,truststore.p12}; se rehacen si cambia lo que llevan"
  assert_output_contains "Generado ws/keystore.p12, con el certificado del dominio."
  assert_output_contains "Generado ws/truststore.p12, con 1 CA."
  local ks ts gid file
  ks="$(value_of KEYSTORE_PASSWORD)"
  ts="$(value_of TRUSTSTORE_PASSWORD)"
  [[ "$ks" =~ ^[0-9a-f]{32}$ && "$ts" =~ ^[0-9a-f]{32}$ ]]
  run store_certs "$PKI/ws/keystore.p12" KEYSTORE_PASSWORD
  assert_success
  assert_output_contains "friendlyName: server"
  assert_output_contains "CN = portal.example.org"
  run bash -c 'P="$1" openssl pkcs12 -in "$2" -nocerts -nodes -passin env:P | openssl pkey -pubout' _ "$ks" "$PKI/ws/keystore.p12"
  assert_equal "$output" "$(openssl pkey -pubout -in "$PKI/public/key.pem")"
  run store_certs "$PKI/ws/truststore.p12" TRUSTSTORE_PASSWORD
  assert_success
  assert_output_contains "CN = Test Project CA de clientes"
  assert_equal "$(grep -c 'BEGIN CERTIFICATE' <<< "$output")" 1
  run cat "$OPENSSL_LOG"
  assert_output_contains "pkcs12 -export -in $PKI/public/cert.pem -inkey $PKI/public/key.pem -name server -out $PKI/ws/.wizard."
  assert_output_contains "pkcs12 -export -nokeys -jdktrust anyExtendedKeyUsage -in $PKI/ws/.wizard."
  assert_output_contains "-passout env:_JAVA_KEYSTORE_PASS"
  refute_output_contains "$ks"
  refute_output_contains "$ts"
  gid="$(stat -c %g "$PKI")"
  assert_equal "$(mode_of "$PKI/ws")" 750
  for file in keystore.p12 keystore.p12.source truststore.p12 truststore.p12.source; do
    assert_equal "$(mode_of "$PKI/ws/$file")" 640
    assert_equal "$(stat -c %g "$PKI/ws/$file")" "$gid"
  done
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  refute_output_contains "$ks"
}

@test "the stores are rewritten only if what they hold changes: a new certificate, a new password, another CA" {
  install_java
  local ks ts
  ks="$(sha256sum < "$PKI/ws/keystore.p12")"
  ts="$(sha256sum < "$PKI/ws/truststore.p12")"
  run ./env.sh --yes
  assert_success
  assert_output_contains "Se mantiene ws/keystore.p12: está al día con el certificado del dominio."
  assert_output_contains "Se mantiene ws/truststore.p12: está al día con sus CA."
  assert_equal "$(sha256sum < "$PKI/ws/keystore.p12")" "$ks"
  assert_equal "$(sha256sum < "$PKI/ws/truststore.p12")" "$ts"
  # A new password: the keystore is made again and opens with it.
  run ./env.sh --yes --regenerate=KEYSTORE_PASSWORD
  assert_success
  assert_output_contains "Generado ws/keystore.p12"
  [[ "$(sha256sum < "$PKI/ws/keystore.p12")" != "$ks" ]]
  assert_equal "$(sha256sum < "$PKI/ws/truststore.p12")" "$ts"
  run store_certs "$PKI/ws/keystore.p12" KEYSTORE_PASSWORD
  assert_success
  # Another domain: another certificate, another keystore.
  ks="$(sha256sum < "$PKI/ws/keystore.p12")"
  answers DOMAIN_NAME=otro.example.org
  run ./env.sh --answers answers.env
  assert_success
  [[ "$(sha256sum < "$PKI/ws/keystore.p12")" != "$ks" ]]
  run store_certs "$PKI/ws/keystore.p12" KEYSTORE_PASSWORD
  assert_output_contains "CN = otro.example.org"
  # An extra CA for clients: the truststore carries both.
  make_ca orgca
  answers "MTLS_EXTRA_CA=$FILES/orgca.crt"
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "Generado ws/truststore.p12, con 2 CA."
  run store_certs "$PKI/ws/truststore.p12" TRUSTSTORE_PASSWORD
  assert_output_contains "CN = orgca"
}

@test "without -jdktrust, the truststore is made with keytool (here a fake one), with the password in the environment" {
  wrap_openssl nojdktrust
  fake_keytool
  answers DOMAIN_NAME=portal.example.org REQUIRE_MTLS=true MTLS_CLIENT_CN=Cliente
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "Generado ws/truststore.p12, con 1 CA."
  local ts
  ts="$(value_of TRUSTSTORE_PASSWORD)"
  run cat "$FAKE_KEYTOOL_LOG"
  assert_output_contains "-importcert -noprompt -alias clients -file $PKI/ca/clients.crt -keystore $PKI/ws/.wizard."
  assert_output_contains " -storetype PKCS12 -storepass:env _JAVA_KEYSTORE_PASS | password in the environment: yes"
  refute_output_contains "$ts"
  run grep -c -- "-jdktrust anyExtendedKeyUsage" "$OPENSSL_LOG"
  assert_equal "$output" 0
  assert_equal "$(head -n 1 "$PKI/ws/truststore.p12")" "FAKE-PKCS12 $(printf '%s' "$ts" | sha256sum | cut -d' ' -f1)"
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  # Kept the next time: keytool only lists it.
  : > "$FAKE_KEYTOOL_LOG"
  run ./env.sh --yes
  assert_success
  assert_output_contains "Se mantiene ws/truststore.p12"
  run grep -c -- "-importcert" "$FAKE_KEYTOOL_LOG"
  assert_equal "$output" 0
}

@test "with a real keytool, if there is one, the truststore opens with keytool" {
  if ! command -v keytool > /dev/null 2>&1; then
    skip "no keytool here"
  fi
  wrap_openssl nojdktrust
  install_java
  run bash -c 'P="$1" keytool -list -storetype PKCS12 -keystore "$2" -storepass:env P' _ \
    "$(value_of TRUSTSTORE_PASSWORD)" "$PKI/ws/truststore.p12"
  assert_success
  assert_output_contains "clients,"
  assert_output_contains "trustedCertEntry"
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
}

@test "without -jdktrust nor keytool, it stops before anything changes" {
  wrap_openssl nojdktrust
  tools_path
  answers DOMAIN_NAME=portal.example.org REQUIRE_MTLS=true MTLS_CLIENT_CN=Cliente
  PATH="$TOOLS" run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "Para el almacén de confianza de Java hace falta OpenSSL 3.2 o posterior (pkcs12 -jdktrust) o keytool, que viene con Java, y no hay ninguno de los dos."
  [[ ! -e .env && ! -e "$PKI" ]]
}

@test "renew rebuilds the keystore only if the certificate changed" {
  STEPS="domain pki tls mtls java-keystore reload"
  java_project
  step reload <<'STEP'
reload_renew() { if wizard_is_changed java-keystore; then echo "RESTART java"; fi; }
STEP
  install_java
  local ks ts
  ks="$(sha256sum < "$PKI/ws/keystore.p12")"
  ts="$(sha256sum < "$PKI/ws/truststore.p12")"
  run ./env.sh renew
  assert_success
  refute_output_contains "keystore"
  refute_output_contains "RESTART"
  assert_equal "$(sha256sum < "$PKI/ws/keystore.p12")" "$ks"
  WIZARD_PKI_RENEW_DAYS=900 run ./env.sh renew
  assert_success
  assert_output_contains "Emitido public/cert.pem"
  assert_output_contains "Generado ws/keystore.p12, con el certificado del dominio."
  assert_output_contains "RESTART java"
  [[ "$(sha256sum < "$PKI/ws/keystore.p12")" != "$ks" ]]
  assert_equal "$(sha256sum < "$PKI/ws/truststore.p12")" "$ts"
  run store_certs "$PKI/ws/keystore.p12" KEYSTORE_PASSWORD
  assert_equal "$(openssl x509 -noout -fingerprint -sha256 <<< "$output")" "$(fingerprint_of "$PKI/public/cert.pem")"
}

@test "empty passwords (no @generate) stop before saving and check says which" {
  sed -i 's/^# @role=KEYSTORE_PASSWORD @generate=hex(16)$/# @role=KEYSTORE_PASSWORD/' .env.schema
  answers DOMAIN_NAME=portal.example.org REQUIRE_MTLS=false
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "KEYSTORE_PASSWORD está vacía: ponle @generate=hex(16) en .env.schema o escríbela en .env."
  assert_output_contains "Faltan las contraseñas de los almacenes de Java. No se ha cambiado nada."
  [[ ! -e .env && ! -e "$PKI" ]]
  # Written by hand in the .env, it is used.
  printf "KEYSTORE_PASSWORD='0123456789abcdef'\n" > .env
  answers DOMAIN_NAME=portal.example.org REQUIRE_MTLS=false
  run ./env.sh --answers answers.env
  assert_success
  sed -i "s/^KEYSTORE_PASSWORD=.*/KEYSTORE_PASSWORD=''/" .env
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_failure 1
  assert_output_contains "KEYSTORE_PASSWORD está vacía"
}

@test "check: a store that does not open with its password, or is not up to date, fails and says how to fix it" {
  install_java
  ./env.sh example > /dev/null
  cp .env saved.env
  sed -i "s/^KEYSTORE_PASSWORD=.*/KEYSTORE_PASSWORD='ffffffffffffffffffffffffffffffff'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "$PKI/ws/keystore.p12 no se abre con KEYSTORE_PASSWORD: ./env.sh java-keystore lo rehace."
  cp saved.env .env
  # A certificate put in place by hand: the keystore falls behind.
  make_cert own portal.example.org 365
  cp "$FILES/own.crt" "$PKI/public/cert.pem"
  cp "$FILES/own.key" "$PKI/public/key.pem"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "$PKI/ws/keystore.p12 no está al día con el certificado del dominio: ./env.sh java-keystore lo rehace."
  run ./env.sh --yes java-keystore
  assert_success
  run ./env.sh check
  assert_success
  rm "$PKI/ws/truststore.p12"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "Falta $PKI/ws/truststore.p12: lo genera ./env.sh java-keystore."
}

@test "./env.sh tls rebuilds the keystore, and ./env.sh mtls the truststore: java-keystore follows tls, letsencrypt and mtls" {
  install_java
  local ks ts
  ks="$(sha256sum < "$PKI/ws/keystore.p12")"
  ts="$(sha256sum < "$PKI/ws/truststore.p12")"
  make_cert own portal.example.org 365
  answers TLS_MODE=custom "TLS_CERT_SOURCE=$FILES/own.crt" "TLS_KEY_SOURCE=$FILES/own.key"
  run ./env.sh --answers answers.env tls
  assert_success
  assert_output_contains "Se añade el paso «java-keystore» (Almacenes de claves de Java) porque depende de «tls»."
  refute_output_contains "Se añade el paso «mtls»"
  assert_output_contains "Generado ws/keystore.p12, con el certificado del dominio."
  assert_output_contains "Se mantiene ws/truststore.p12: está al día con sus CA."
  refute_output_contains "no está al día"
  [[ "$(sha256sum < "$PKI/ws/keystore.p12")" != "$ks" ]]
  assert_equal "$(sha256sum < "$PKI/ws/truststore.p12")" "$ts"
  run store_certs "$PKI/ws/keystore.p12" KEYSTORE_PASSWORD
  assert_equal "$(openssl x509 -noout -fingerprint -sha256 <<< "$output")" "$(fingerprint_of "$FILES/own.crt")"
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  # Another CA for clients: ./env.sh mtls rebuilds the truststore and keeps the keystore.
  ks="$(sha256sum < "$PKI/ws/keystore.p12")"
  make_ca orgca
  answers "MTLS_EXTRA_CA=$FILES/orgca.crt"
  run ./env.sh --answers answers.env mtls
  assert_success
  assert_output_contains "Se añade el paso «java-keystore» (Almacenes de claves de Java) porque depende de «mtls»."
  assert_output_contains "Generado ws/truststore.p12, con 2 CA."
  assert_output_contains "Se mantiene ws/keystore.p12"
  assert_equal "$(sha256sum < "$PKI/ws/keystore.p12")" "$ks"
  run ./env.sh check
  assert_success
}

@test "settings: the folder is required; WIZARD_JAVA_TRUSTSTORE_CAS chooses the CAs; other names" {
  sed -i '/^WIZARD_JAVA_KEYSTORE_DIR=/d' env.sh
  run ./env.sh check
  assert_failure 1
  assert_output_contains "Falta WIZARD_JAVA_KEYSTORE_DIR en env.sh"
  STEPS="domain pki tls java-keystore"
  java_project
  sed -i '/REQUIRE_MTLS/d; /@role=MTLS_ENABLED/d' .env.schema
  run ./env.sh check
  assert_failure 1
  assert_output_contains "WIZARD_JAVA_TRUSTSTORE_CAS está vacío y no está el paso mtls"
  sed -i 's|^wizard_steps|WIZARD_JAVA_TRUSTSTORE_CAS=internal\nWIZARD_JAVA_KEYSTORE_FILE=jetty.p12\nWIZARD_JAVA_TRUSTSTORE_FILE=trust.p12\nWIZARD_JAVA_KEYSTORE_ALIAS=jetty\nwizard_steps|' env.sh
  answers DOMAIN_NAME=portal.example.org
  run ./env.sh --answers answers.env
  assert_success
  run store_certs "$PKI/ws/jetty.p12" KEYSTORE_PASSWORD
  assert_output_contains "friendlyName: jetty"
  run store_certs "$PKI/ws/trust.p12" TRUSTSTORE_PASSWORD
  assert_output_contains "CN = Test Project CA interna"
  sed -i 's|^WIZARD_JAVA_KEYSTORE_DIR=ws|WIZARD_JAVA_KEYSTORE_DIR=ca|' env.sh
  run ./env.sh check
  assert_failure 1
  assert_output_contains "WIZARD_JAVA_KEYSTORE_DIR es una carpeta privada de la PKI"
}
