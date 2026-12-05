#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# examples/parity-sensia: the installation of SensIA built with wizard,
# end to end, against docs/research/sample-sensia (docs/parity.md).

load test_helper

SAMPLE="$WIZARD_ROOT/docs/research/sample-sensia"

# The tests work on a copy, so that no .env nor PKI is ever written in the repo.
setup() {
  local name
  for name in "${!WIZARD_@}"; do
    case "$name" in
      WIZARD_ROOT | WIZARD_LIB) ;;
      *) unset "$name" ;;
    esac
  done
  PROJECT="$BATS_TEST_TMPDIR/parity-sensia"
  cp -r "$WIZARD_ROOT/examples/parity-sensia" "$PROJECT"
  cd "$PROJECT" || return 1
  sed -i "s|^source .*|source \"$WIZARD_LIB/wizard.sh\"|" env.sh
  rm -rf .env .env.bak.* pki
  fake_docker
  export WIZARD_DOCKER_SOCKET="$FAKE_SOCKET" FAKE_DOCKER_NO_VARIABLES=1
  # The PKI is inside (pki/): see pki_test_group.
  if [[ "$(id -g)" == 0 ]]; then
    chgrp 65534 "$PROJECT"
    chmod g+s "$PROJECT"
  fi
  export WIZARD_PKI_CA_BITS=2048
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

# The keys that the original writes, in its order (escribir_env).
original_keys() {
  sed -n '/^escribir_env()/,/^}/p' "$SAMPLE/env.sh" \
    | sed -n '/seccion_env "/,/> "\$tmp"/p' \
    | sed 's/seccion_env "[^"]*"//; s/[\\{}]//g; s/> "\$tmp"//' \
    | tr -s ' ' '\n' | grep -E '^[A-Z_]+$'
}

# Fingerprint of a certificate as the original writes it in AUTH_CERT_WHITELIST.
whitelist_fingerprint() {
  openssl x509 -noout -fingerprint -sha256 -in "$1" | cut -d= -f2 | tr -d ':' | tr 'A-F' 'a-f'
}

# Subjects inside a PKCS12 store, opened with the password in variable $2.
store_subjects() {
  STORE_PASS="$(value_of "$2")" openssl pkcs12 -in "$1" -passin env:STORE_PASS -nokeys 2> /dev/null \
    | grep -E '^subject=|friendlyName'
}

@test "parity-sensia: the versioned .env.example matches the schema" {
  run ./env.sh check
  assert_success
  assert_output_contains "todavía no hay .env"
}

@test "parity-sensia: help lists the steps of the original with their titles" {
  run ./env.sh help
  assert_success
  assert_output_contains "SensIA · asistente de instalación"
  [[ "$output" =~ internal-certs\ +Certificados\ internos ]]
  [[ "$output" =~ mtls\ +Certificados\ de\ cliente\ \(mTLS\) ]]
  [[ "$output" =~ java-keystore\ +Almacenes\ de\ claves\ de\ Java ]]
  [[ "$output" =~ admin\ +Administrador\ inicial ]]
  [[ "$output" =~ tracing\ +Trazas\ \(OpenTelemetry\) ]]
  [[ "$output" =~ reload\ +Recarga\ de\ servicios ]]
}

@test "parity-sensia: the .env has the variables of the original, with its names and in its order" {
  local expected
  expected="$(original_keys)"
  [[ "$(wc -l <<< "$expected")" -eq 37 ]]
  run ./env.sh --answers answers/typical.env
  assert_success
  run grep -oE '^[A-Z_]+=' .env
  assert_equal "$(tr -d = <<< "$output")" "$expected"
  run grep -c "Otras variables" .env
  assert_equal "$output" 0
}

@test "parity-sensia: typical installation, without questions" {
  run ./env.sh --answers answers/typical.env
  assert_success
  assert_equal "$(value_of DOMAIN_NAME)" sensia.example.org
  assert_equal "$(value_of PORT_PROXY_HTTP)" 80
  assert_equal "$(value_of PORT_PROXY_HTTPS)" 443
  assert_equal "$(value_of CERT_FILE)" fullchain.pem
  assert_equal "$(value_of KEY_FILE)" privkey.pem
  assert_equal "$(value_of CERTS_GID)" "$(stat -c %g pki)"
  assert_equal "$(value_of REQUIRE_MTLS)" false
  assert_equal "$(value_of AUTH_CERT_WHITELIST)" ""
  assert_equal "$(value_of PORT_WS_MTLS)" 127.0.0.1:8443
  assert_equal "$(value_of ENV)" production
  assert_equal "$(value_of LOG_LEVEL)" INFO
  assert_equal "$(value_of ENFORCE_SECURITY)" true
  assert_equal "$(value_of HARD_MAINTENANCE)" false
  assert_equal "$(value_of DEFAULT_ADMIN_USER)" admin@sensia.example.org
  assert_equal "$(value_of SMTP_AUTH_METHOD)" relay
  assert_equal "$(value_of SMTP_HOST)" relay.example.org
  assert_equal "$(value_of SMTP_PORT)" 25
  assert_equal "$(value_of SMTP_SECURE)" none
  assert_equal "$(value_of SMTP_USER)" ""
  assert_equal "$(value_of EMAIL_FROM)" noreply@sensia.example.org
  assert_equal "$(value_of COMPOSE_PROFILES)" ""
  assert_equal "$(value_of ENABLE_TRACING)" false
  assert_equal "$(value_of OTEL_SDK_DISABLED)" true
  assert_equal "$(value_of OTEL_TRACES_EXPORTER)" none
  [[ "$(value_of KEYSTORE_PASSWORD)" =~ ^[0-9a-f]{32}$ ]]
  [[ "$(value_of TRUSTSTORE_PASSWORD)" =~ ^[0-9a-f]{32}$ ]]
  [[ "$(value_of SOAP_API_TOKEN)" =~ ^[0-9a-f]{48}$ ]]
  [[ "$(value_of JWT_SECRET)" =~ ^[0-9a-f]{64}$ ]]
  [[ "$(value_of ALTCHA_HMAC_KEY)" =~ ^[0-9a-f]{64}$ ]]
  [[ "$(value_of DEFAULT_ADMIN_PASSWORD)" =~ ^[A-Za-z0-9]{32}$ ]]
  [[ "$(value_of GRAFANA_PASSWORD)" =~ ^[A-Za-z0-9]{32}$ ]]
  refute_output_contains "$(value_of SOAP_API_TOKEN)"
  refute_output_contains "$(value_of DEFAULT_ADMIN_PASSWORD)"
  assert_equal "$(mode_of .env)" 640
  assert_output_contains "Siguiente paso: docker compose up -d --build"
  run ./env.sh check
  assert_success
}

@test "parity-sensia: the files of the original, in its folders and with its permissions" {
  ./env.sh --answers answers/typical.env > /dev/null
  local file
  for file in ca/ca_interna.crt ca/ca_interna.key ca/ca_clientes.crt ca/ca_clientes.key \
    publico/fullchain.pem publico/privkey.pem \
    ws/ca.crt ws/ws_client.crt ws/ws_client.key ws/keystore.p12 ws/truststore.p12 \
    ner/ca.crt ner/ner_server.crt ner/ner_server.key app/ca.crt; do
    [[ -f "pki/$file" ]] || { echo "missing pki/$file" >&2; return 1; }
  done
  assert_equal "$(mode_of pki)" 750
  assert_equal "$(mode_of pki/ca)" 700
  assert_equal "$(mode_of pki/clientes)" 700
  assert_equal "$(mode_of pki/ca/ca_interna.key)" 600
  for file in publico ws ner app; do
    assert_equal "$(mode_of "pki/$file")" 750
    assert_equal "$(stat -c %g "pki/$file")" "$(value_of CERTS_GID)"
  done
  assert_equal "$(mode_of pki/ner/ner_server.key)" 640
  assert_equal "$(mode_of pki/ws/keystore.p12)" 640
  # The CAs, with the subjects of the original.
  run openssl x509 -noout -subject -in pki/ca/ca_interna.crt
  assert_output_contains "O = SensIA, CN = SensIA CA interna"
  run openssl x509 -noout -subject -in pki/ca/ca_clientes.crt
  assert_output_contains "O = SensIA, CN = SensIA CA de clientes"
  cmp pki/ca/ca_interna.crt pki/ws/ca.crt
  cmp pki/ca/ca_interna.crt pki/ner/ca.crt
  cmp pki/ca/ca_interna.crt pki/app/ca.crt
  # The gRPC certificates (sample-sensia/env.sh:438-451).
  run openssl verify -CAfile pki/ca/ca_interna.crt pki/ner/ner_server.crt pki/ws/ws_client.crt
  assert_success
  run openssl x509 -noout -checkhost backend-ner -checkip 127.0.0.1 -in pki/ner/ner_server.crt
  assert_output_contains "Hostname backend-ner does match"
  assert_output_contains "IP 127.0.0.1 does match"
  run openssl x509 -noout -ext extendedKeyUsage -in pki/ws/ws_client.crt
  assert_output_contains "TLS Web Client Authentication"
  # The domain's certificate is in the keystore, with the alias of the original.
  run store_subjects pki/ws/keystore.p12 KEYSTORE_PASSWORD
  assert_output_contains "friendlyName: jetty"
  assert_output_contains "CN = sensia.example.org"
  run store_subjects pki/ws/truststore.p12 TRUSTSTORE_PASSWORD
  assert_output_contains "CN = SensIA CA de clientes"
  refute_output_contains "CA interna"
}

@test "parity-sensia: the variant with mTLS, OAuth2 and observability" {
  run ./env.sh --answers answers/mtls-oauth2.env
  assert_success
  assert_equal "$(value_of PORT_PROXY_HTTP)" 8080
  assert_equal "$(value_of PORT_PROXY_HTTPS)" 4443
  assert_equal "$(value_of REQUIRE_MTLS)" true
  assert_equal "$(value_of PORT_WS_MTLS)" 9443
  assert_output_contains "cliente_mtls.p12"
  assert_equal "$(value_of AUTH_CERT_WHITELIST)" "$(whitelist_fingerprint pki/clientes/cliente_mtls.crt)"
  assert_equal "$(mode_of pki/clientes/cliente_mtls.p12)" 600
  assert_equal "$(mode_of pki/clientes/cliente_mtls.p12.pass)" 600
  run openssl pkcs12 -in pki/clientes/cliente_mtls.p12 -passin file:pki/clientes/cliente_mtls.p12.pass -nokeys
  assert_success
  assert_output_contains "CN = Ayuntamiento de Ejemplo"
  assert_equal "$(value_of DEFAULT_ADMIN_USER)" soporte@example.org
  assert_equal "$(value_of SMTP_AUTH_METHOD)" oauth2
  assert_equal "$(value_of SMTP_HOST)" smtp.office365.com
  assert_equal "$(value_of SMTP_PORT)" 587
  assert_equal "$(value_of SMTP_SECURE)" starttls
  assert_equal "$(value_of SMTP_USER)" sensia@example.org
  assert_equal "$(value_of SMTP_PASS)" ""
  assert_equal "$(value_of EMAIL_FROM)" sensia@example.org
  assert_equal "$(value_of OAUTH_TOKEN_URL)" https://login.microsoftonline.com/example.onmicrosoft.com/oauth2/v2.0/token
  assert_equal "$(value_of OAUTH_SCOPE)" "https://outlook.office365.com/SMTP.Send offline_access"
  [[ -n "$(value_of OAUTH_REFRESH_TOKEN)" ]]
  refute_output_contains "secreto-de-pega"
  refute_output_contains "testigo-de-pega"
  assert_equal "$(value_of COMPOSE_PROFILES)" obs
  assert_equal "$(value_of ENABLE_TRACING)" true
  assert_equal "$(value_of OTEL_SDK_DISABLED)" false
  assert_equal "$(value_of OTEL_TRACES_EXPORTER)" otlp
  run ./env.sh check
  assert_success
}

@test "parity-sensia: a second run keeps certificates, stores and secrets (the original issues the internal ones again)" {
  ./env.sh --answers answers/mtls-oauth2.env > /dev/null
  local before after
  before="$(sha256sum pki/ner/ner_server.crt pki/ws/ws_client.crt pki/publico/fullchain.pem \
    pki/ws/keystore.p12 pki/ws/truststore.p12 pki/clientes/cliente_mtls.p12; grep -v '^#' .env)"
  run ./env.sh --answers answers/mtls-oauth2.env
  assert_success
  assert_output_contains "ner_server y ws_client siguen valiendo: se mantienen."
  after="$(sha256sum pki/ner/ner_server.crt pki/ws/ws_client.crt pki/publico/fullchain.pem \
    pki/ws/keystore.p12 pki/ws/truststore.p12 pki/clientes/cliente_mtls.p12; grep -v '^#' .env)"
  assert_equal "$after" "$before"
}

@test "parity-sensia: --regenerate renews the tokens, never the passwords the original keeps" {
  ./env.sh --answers answers/typical.env > /dev/null
  local key kept=(KEYSTORE_PASSWORD TRUSTSTORE_PASSWORD DEFAULT_ADMIN_PASSWORD GRAFANA_PASSWORD)
  local renewed=(SOAP_API_TOKEN JWT_SECRET ALTCHA_HMAC_KEY)
  declare -A old=()
  for key in "${kept[@]}" "${renewed[@]}"; do
    old[$key]="$(value_of "$key")"
  done
  run ./env.sh --yes --regenerate
  assert_success
  for key in "${kept[@]}"; do
    assert_equal "$(value_of "$key")" "${old[$key]}"
  done
  for key in "${renewed[@]}"; do
    [[ "$(value_of "$key")" != "${old[$key]}" ]]
  done
  run ./env.sh check
  assert_success
}

@test "parity-sensia: ./env.sh observability sets the tracing variables too (wizard_follows)" {
  ./env.sh --answers answers/typical.env > /dev/null
  printf 'OBSERVABILITY_ENABLED=true\n' > obs.env
  run ./env.sh --answers obs.env observability
  assert_success
  assert_output_contains "Se añade el paso «tracing» (Trazas (OpenTelemetry)) porque depende de «observability»."
  assert_equal "$(value_of COMPOSE_PROFILES)" obs
  assert_equal "$(value_of ENABLE_TRACING)" true
  assert_equal "$(value_of OTEL_SDK_DISABLED)" false
  assert_equal "$(value_of OTEL_TRACES_EXPORTER)" otlp
  run ./env.sh check
  assert_success
  sed -i "s/^ENABLE_TRACING=.*/ENABLE_TRACING='false'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "Las variables de trazas no corresponden al perfil «obs»: ejecuta ./env.sh observability."
}

@test "parity-sensia: ./env.sh tls with the organisation's certificate rebuilds the keystore and reloads nginx and backend-ws" {
  ./env.sh --answers answers/typical.env > /dev/null
  local keystore truststore
  keystore="$(sha256sum < pki/ws/keystore.p12)"
  truststore="$(sha256sum < pki/ws/truststore.p12)"
  FILES="$BATS_TEST_TMPDIR/files"
  mkdir -p "$FILES"
  make_ca orgca
  make_cert org sensia.example.org 365 orgca
  printf 'TLS_MODE=custom\nTLS_CERT_SOURCE=%s\nTLS_KEY_SOURCE=%s\n' "$FILES/org.crt" "$FILES/org.key" > tls.env
  export FAKE_DOCKER_RUNNING="proxy-nginx backend-ws backend-ner"
  : > "$FAKE_DOCKER_LOG"
  run ./env.sh --answers tls.env tls
  assert_success
  assert_output_contains "Se añade el paso «java-keystore»"
  assert_output_contains "Se añade el paso «reload» (Recarga de servicios)"
  refute_output_contains "Se añade el paso «internal-certs»"
  assert_equal "$(cat pki/publico/fullchain.pem.origin)" custom
  assert_equal "$(value_of CERT_FILE)" fullchain.pem
  [[ "$(sha256sum < pki/ws/keystore.p12)" != "$keystore" ]]
  assert_equal "$(sha256sum < pki/ws/truststore.p12)" "$truststore"
  run grep -c "exec -T proxy-nginx nginx -s reload" "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
  run grep -c "compose .* restart backend-ws" "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
  run grep -c "restart backend-ner" "$FAKE_DOCKER_LOG"
  assert_equal "$output" 0
  run ./env.sh check
  assert_success
}

@test "parity-sensia: renew with nothing about to expire changes and reloads nothing" {
  ./env.sh --answers answers/typical.env > /dev/null
  local before
  before="$(sha256sum pki/ner/ner_server.crt pki/ws/ws_client.crt pki/publico/fullchain.pem pki/ws/keystore.p12)"
  export FAKE_DOCKER_RUNNING="proxy-nginx backend-ws backend-ner"
  : > "$FAKE_DOCKER_LOG"
  run ./env.sh renew
  assert_success
  refute_output_contains "Recargando"
  refute_output_contains "Reiniciando"
  assert_equal "$(sha256sum pki/ner/ner_server.crt pki/ws/ws_client.crt pki/publico/fullchain.pem pki/ws/keystore.p12)" "$before"
}

@test "parity-sensia: the compose file and the schema use the same variables" {
  ./env.sh --answers answers/typical.env > /dev/null
  run ./env.sh check
  assert_success
  assert_output_contains "Docker Compose acepta la configuración y tiene definidas todas sus variables."
  refute_output_contains "El compose no usa"
}
