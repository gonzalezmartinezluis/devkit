#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module mtls: the CA for clients, the client certificate with its .p12
# and password, the list of fingerprints and the extra CA. The roles are
# linked to the names of sample-sensia/.env.example:24-27.

load test_helper

mtls_project() {
  local name
  setup_project
  for name in pki mtls tls domain; do
    rm -f "setup/$name.sh"
  done
  pki_test_group
  schema <<'SCHEMA'
# --- Certificados ---
# @role=PKI_DIR
CERTS_DIR=
# @role=CERTS_GID
CERTS_GID=

# --- SOAP y mTLS ---
# @role=MTLS_ENABLED
REQUIRE_MTLS=false
# @role=MTLS_PORT
PORT_WS_MTLS=8443
# @role=MTLS_CLIENT_FINGERPRINTS
AUTH_CERT_WHITELIST=
SCHEMA
}

setup() {
  STEPS="pki mtls"
  mtls_project
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

answers() { printf '%s\n' "$@" > answers.env; }

# The fingerprint as the module writes it: SHA-256, lowercase, no colons.
fp_of() {
  local line
  line="$(openssl x509 -noout -fingerprint -sha256 -in "$1")"
  line="${line#*=}"
  line="${line//:/}"
  printf '%s\n' "${line,,}"
}

install_mtls() {
  answers REQUIRE_MTLS=true "MTLS_CLIENT_CN=Ayuntamiento de Ejemplo" PORT_WS_MTLS=9443
  ./env.sh --answers answers.env > /dev/null
}

@test "on a new install: a CA for clients, the client certificate, its .p12 with the password in a file, and its fingerprint" {
  wrap_openssl
  answers REQUIRE_MTLS=true "MTLS_CLIENT_CN=Ayuntamiento de Ejemplo" PORT_WS_MTLS=9443
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "  mTLS:             sí, en el puerto 9443"
  assert_output_contains "  Cliente mTLS:     certificado nuevo para «Ayuntamiento de Ejemplo» (365 días), con su .p12"
  assert_output_contains "CA «clients» creada (3650 días)"
  assert_output_contains "Emitido clients/client.crt, firmado por la CA «clients» (365 días)."
  assert_output_contains "Generado clients/client.p12, con su contraseña en clients/client.p12.pass."
  assert_output_contains "Certificado de cliente para entregar: $PKI/clients/client.p12; su contraseña está en $PKI/clients/client.p12.pass. Entrégalos por canales distintos."
  local file pass
  for file in ca/clients.crt ca/clients.key clients/client.crt clients/client.key clients/client.p12 clients/client.p12.pass; do
    assert_equal "$(mode_of "$PKI/$file")" 600
  done
  assert_equal "$(mode_of "$PKI/clients")" 700
  run openssl verify -CAfile "$PKI/ca/clients.crt" "$PKI/clients/client.crt"
  assert_success
  run openssl x509 -noout -subject -ext extendedKeyUsage -in "$PKI/clients/client.crt"
  assert_output_contains "CN = Ayuntamiento de Ejemplo"
  assert_output_contains "TLS Web Client Authentication"
  refute_output_contains "Server Authentication"
  # The .p12 opens with the password of its file and carries the CA.
  run openssl pkcs12 -in "$PKI/clients/client.p12" -passin "file:$PKI/clients/client.p12.pass" -nokeys
  assert_success
  assert_equal "$(grep -c 'BEGIN CERTIFICATE' <<< "$output")" 2
  assert_output_contains "friendlyName: Ayuntamiento de Ejemplo"
  pass="$(cat "$PKI/clients/client.p12.pass")"
  [[ "$pass" =~ ^[A-Za-z0-9]{24}$ ]]
  run grep -c -- "-passout env:_MTLS_P12_PASS" "$OPENSSL_LOG"
  assert_equal "$output" 1
  run grep -c -- "$pass" "$OPENSSL_LOG"
  assert_equal "$output" 0
  assert_equal "$(value_of AUTH_CERT_WHITELIST)" "$(fp_of "$PKI/clients/client.crt")"
  assert_equal "$(value_of REQUIRE_MTLS)" true
  assert_equal "$(value_of PORT_WS_MTLS)" 9443
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  refute_output_contains "$pass"
}

@test "the client certificate is reused after asking; replacing it swaps its fingerprint and keeps the others" {
  install_mtls
  local first p12 list newest
  first="$(fp_of "$PKI/clients/client.crt")"
  p12="$(sha256sum < "$PKI/clients/client.p12")"
  sed -i "s/^AUTH_CERT_WHITELIST=.*/AUTH_CERT_WHITELIST='aaaa1111;$first;bbbb2222'/" .env
  run ./env.sh --yes
  assert_success
  assert_output_contains "  Cliente mTLS:     se mantiene el certificado de «Ayuntamiento de Ejemplo»"
  refute_output_contains "Entrégalos"
  assert_equal "$(value_of AUTH_CERT_WHITELIST)" "aaaa1111;$first;bbbb2222"
  assert_equal "$(sha256sum < "$PKI/clients/client.p12")" "$p12"
  # With a person: no reuse, another name.
  type_answers "" "" "n" "Diputación de Ejemplo" "" "s"
  assert_success
  assert_output_contains "¿Reutilizarlo? (S/n)"
  assert_output_contains "Ya hay un certificado de cliente válido («Ayuntamiento de Ejemplo», 365 días)."
  run openssl x509 -noout -subject -nameopt oneline,-esc_msb -in "$PKI/clients/client.crt"
  assert_output_contains "CN = Diputación de Ejemplo"
  list="$(value_of AUTH_CERT_WHITELIST)"
  assert_equal "$list" "aaaa1111;bbbb2222;$(fp_of "$PKI/clients/client.crt")"
  [[ "$list" != *"$first"* ]]
  newest="$(newest_backup)"
  assert_equal "$(fp_of "$PKI/.backup/$newest/clients/client.crt")" "$first"
  [[ -e "$PKI/.backup/$newest/clients/client.p12" ]]
  # Without questions, MTLS_CLIENT_REUSE=n and MTLS_CLIENT_CN do the same.
  answers MTLS_CLIENT_REUSE=n MTLS_CLIENT_CN=Tercero
  run ./env.sh --answers answers.env
  assert_success
  run openssl x509 -noout -subject -in "$PKI/clients/client.crt"
  assert_output_contains "CN = Tercero"
}

@test "a client certificate the current CA for clients did not sign, or about to expire, is not reused" {
  install_mtls
  local first
  first="$(fp_of "$PKI/clients/client.crt")"
  mkdir "$FILES/old-ca"
  mv "$PKI/ca/clients.crt" "$PKI/ca/clients.key" "$FILES/old-ca/"
  run ./env.sh --yes
  assert_success
  assert_output_contains "El certificado de cliente de ahora («Ayuntamiento de Ejemplo») no se reutiliza"
  assert_output_contains "CA «clients» creada"
  refute_output_contains "¿Reutilizarlo?"
  run openssl verify -CAfile "$PKI/ca/clients.crt" "$PKI/clients/client.crt"
  assert_success
  run openssl x509 -noout -subject -in "$PKI/clients/client.crt"
  assert_output_contains "CN = Ayuntamiento de Ejemplo"
  assert_equal "$(value_of AUTH_CERT_WHITELIST)" "$(fp_of "$PKI/clients/client.crt")"
  [[ "$(value_of AUTH_CERT_WHITELIST)" != "$first" ]]
  WIZARD_PKI_RENEW_DAYS=400 run ./env.sh --yes
  assert_success
  assert_output_contains "no se reutiliza"
}

@test "off, the port stays on 127.0.0.1 and the list is untouched; on again, it is published" {
  install_mtls
  local list
  list="$(value_of AUTH_CERT_WHITELIST)"
  answers REQUIRE_MTLS=false
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "  mTLS:             no"
  assert_equal "$(value_of PORT_WS_MTLS)" 127.0.0.1:9443
  assert_equal "$(value_of AUTH_CERT_WHITELIST)" "$list"
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  refute_output_contains "publica el puerto"
  sed -i "s/^PORT_WS_MTLS=.*/PORT_WS_MTLS='9443'/" .env
  run ./env.sh check
  assert_output_contains "mTLS está desactivado y PORT_WS_MTLS publica el puerto fuera del equipo (9443)."
  answers REQUIRE_MTLS=true
  run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of PORT_WS_MTLS)" 9443
  assert_output_contains "se mantiene el certificado de «Ayuntamiento de Ejemplo»"
}

@test "off on a new install, only the CA for clients is made" {
  answers REQUIRE_MTLS=false
  run ./env.sh --answers answers.env
  assert_success
  [[ -f "$PKI/ca/clients.crt" ]]
  [[ ! -e "$PKI/clients/client.crt" ]]
  assert_equal "$(value_of PORT_WS_MTLS)" 127.0.0.1:8443
  assert_equal "$(value_of AUTH_CERT_WHITELIST)" ""
}

@test "an extra CA of the organisation is validated, copied next to the CA for clients and kept" {
  make_ca orgca
  answers REQUIRE_MTLS=true MTLS_CLIENT_CN=Cliente "MTLS_EXTRA_CA=$FILES/orgca.key"
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "MTLS_EXTRA_CA no es un certificado en formato PEM"
  [[ ! -e "$PKI" ]]
  answers REQUIRE_MTLS=true MTLS_CLIENT_CN=Cliente "MTLS_EXTRA_CA=$FILES/orgca.crt"
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "  CA adicional:     $FILES/orgca.crt"
  assert_output_contains "CA adicional de clientes instalada en ca/clients_extra.crt."
  assert_equal "$(sha256sum < "$PKI/ca/clients_extra.crt")" "$(sha256sum < "$FILES/orgca.crt")"
  assert_equal "$(mode_of "$PKI/ca/clients_extra.crt")" 600
  run ./env.sh --yes
  assert_success
  assert_output_contains "  CA adicional:     se mantiene la de ahora"
  type_answers "" "" "" "" "n"
  assert_output_contains "Hay una CA adicional ($PKI/ca/clients_extra.crt): Enter la mantiene."
}

@test "check: the CA, the client certificate, its fingerprint in the list and its .p12" {
  install_mtls
  ./env.sh example > /dev/null
  cp .env saved.env
  sed -i "s/^AUTH_CERT_WHITELIST=.*/AUTH_CERT_WHITELIST='aaaa1111'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "AUTH_CERT_WHITELIST no tiene la huella del certificado de cliente $PKI/clients/client.crt: vuelve a ejecutar ./env.sh mtls."
  cp saved.env .env
  rm "$PKI/clients/client.p12"
  run ./env.sh check
  assert_success
  assert_output_contains "Falta $PKI/clients/client.p12 o su contraseña: ./env.sh mtls los vuelve a generar."
  run ./env.sh --yes mtls
  assert_success
  assert_output_contains "se mantiene el certificado"
  assert_output_contains "Generado clients/client.p12"
  run openssl pkcs12 -in "$PKI/clients/client.p12" -passin "file:$PKI/clients/client.p12.pass" -noout
  assert_success
  mv "$PKI/clients/client.crt" "$FILES/"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "El certificado de cliente $PKI/clients/client.crt no existe o no lo firmó la CA de clientes: ./env.sh mtls emite otro."
}

@test "settings: other names and separator; the CA for clients is never the CA of tls" {
  sed -i 's|^wizard_steps|WIZARD_MTLS_CA_NAME=ca_clientes\nWIZARD_MTLS_CLIENT_NAME=cliente_mtls\nWIZARD_MTLS_FINGERPRINT_SEPARATOR=,\nWIZARD_MTLS_CLIENT_DAYS=30\nwizard_steps|' env.sh
  install_mtls
  [[ -f "$PKI/ca/ca_clientes.crt" && -f "$PKI/clients/cliente_mtls.p12" && -f "$PKI/clients/cliente_mtls.p12.pass" ]]
  run openssl x509 -noout -checkend $(( 29 * 86400 )) -in "$PKI/clients/cliente_mtls.crt"
  assert_success
  run openssl x509 -noout -checkend $(( 31 * 86400 )) -in "$PKI/clients/cliente_mtls.crt"
  assert_failure
  sed -i "s/^AUTH_CERT_WHITELIST=.*/AUTH_CERT_WHITELIST='aaaa1111'/" .env
  answers MTLS_CLIENT_REUSE=s
  run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of AUTH_CERT_WHITELIST)" "aaaa1111,$(fp_of "$PKI/clients/cliente_mtls.crt")"
  sed -i '/^WIZARD_MTLS_FINGERPRINT_SEPARATOR=/d' env.sh
  WIZARD_MTLS_FINGERPRINT_SEPARATOR=x run ./env.sh check
  assert_failure 1
  assert_output_contains "WIZARD_MTLS_FINGERPRINT_SEPARATOR debe ser un signo, como ; o ,"
  STEPS="domain pki tls mtls"
  mtls_project
  printf '\n# @role=DOMAIN_NAME\nSITE_DOMAIN=\n' >> .env.schema
  sed -i 's|^wizard_steps|WIZARD_MTLS_CA_NAME=internal\nwizard_steps|' env.sh
  run ./env.sh check
  assert_failure 1
  assert_output_contains "WIZARD_MTLS_CA_NAME no puede ser la CA del certificado del dominio («internal»)"
}
