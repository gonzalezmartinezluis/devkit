#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module mail: the four modes, the three OAuth2 providers, the change of
# mode, a partial run, and three projects that name their variables in
# three different ways and store the same standard values.

load test_helper

setup() {
  STEPS="mail"
  setup_project
  # The step is the module of wizard, not a file of the project.
  rm setup/mail.sh
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

# 1. Every role, named after it: the block of scaffold as it is.
project_scaffold() {
  ./env.sh scaffold mail > .env.schema
  ./env.sh example > /dev/null
}

# 2. The names of sample-sensia/.env.example:45-62. No grant, no sender name.
project_sensia() {
  schema <<'SCHEMA'
# --- Correo ---
# @role=MAIL_MODE
SMTP_AUTH_METHOD=none
# @role=MAIL_HOST
SMTP_HOST=
# @role=MAIL_PORT
SMTP_PORT=
# @role=MAIL_TLS
SMTP_SECURE=
# @role=MAIL_USERNAME
SMTP_USER=
# @role=MAIL_PASSWORD
SMTP_PASS=
# @role=MAIL_FROM_ADDRESS
EMAIL_FROM=
# @role=MAIL_OAUTH_CLIENT_ID
OAUTH_CLIENT_ID=
# @role=MAIL_OAUTH_CLIENT_SECRET
OAUTH_CLIENT_SECRET=
# @role=MAIL_OAUTH_REFRESH_TOKEN
OAUTH_REFRESH_TOKEN=
# @role=MAIL_OAUTH_TOKEN_URL
OAUTH_TOKEN_URL=
# @role=MAIL_OAUTH_SCOPE
OAUTH_SCOPE=
SCHEMA
  ./env.sh example > /dev/null
}

# 3. An application without OAuth2: those roles are not linked.
project_no_oauth() {
  schema <<'SCHEMA'
# --- Correo ---
# Cómo se envía el correo
# @role=MAIL_MODE
CORREO_MODO=none
# @role=MAIL_HOST
CORREO_SERVIDOR=
# @role=MAIL_PORT
CORREO_PUERTO=
# @role=MAIL_TLS
CORREO_CIFRADO=
# @role=MAIL_USERNAME
CORREO_USUARIO=
# @role=MAIL_PASSWORD
CORREO_CLAVE=
# @role=MAIL_FROM_ADDRESS
CORREO_REMITENTE=
SCHEMA
  ./env.sh example > /dev/null
}

# --- The four modes -----------------------------------------------------------

@test "smtp: server, port 587 by default, user, password and sender" {
  project_scaffold
  type_answers "1" "smtp.example.org" "" "envios@example.org" "s3cr3t-pass" "" "Avisos" ""
  assert_success
  assert_output_contains "  smtp:   servidor SMTP con usuario y contraseña"
  assert_output_contains "🔹 Método de envío del correo:
  1) smtp
  2) relay
  3) oauth2
  4) none
🔹 Elige una opción [4]: "
  assert_output_contains "🔹 Puerto del servidor de correo [587]: "
  assert_output_contains "🔹 Dirección del remitente de los correos [envios@example.org]: "
  assert_output_contains "  Correo:           SMTP con usuario, smtp.example.org:587 (STARTTLS)"
  assert_output_contains "  Remitente:        Avisos <envios@example.org>"
  refute_output_contains "s3cr3t-pass"
  assert_equal "$(value_of MAIL_MODE)" smtp
  assert_equal "$(value_of MAIL_HOST)" smtp.example.org
  assert_equal "$(value_of MAIL_PORT)" 587
  assert_equal "$(value_of MAIL_TLS)" starttls
  assert_equal "$(value_of MAIL_PASSWORD)" s3cr3t-pass
  assert_equal "$(value_of MAIL_FROM_ADDRESS)" envios@example.org
  assert_equal "$(value_of MAIL_OAUTH_CLIENT_ID)" ""
}

@test "smtp: port 465 means TLS from the start" {
  project_scaffold
  type_answers "1" "smtp.example.org" "465" "envios@example.org" "s3cr3t-pass" "" "Avisos" ""
  assert_success
  assert_output_contains "smtp.example.org:465 (TLS)"
  assert_equal "$(value_of MAIL_TLS)" tls
}

@test "relay: port 25 by default, no user, and the question about STARTTLS" {
  project_scaffold
  type_answers "2" "relay.example.org" "" "n" "avisos@example.org" "Avisos" ""
  assert_success
  assert_output_contains "El relay tiene que aceptar correo de la IP de este equipo."
  assert_output_contains "🔹 Puerto del servidor de correo [25]: "
  assert_output_contains "🔹 ¿El relay admite STARTTLS (cifrado)? (S/n): "
  assert_output_contains "  Correo:           relay sin autenticación, relay.example.org:25 (sin cifrar)"
  refute_output_contains "Usuario del servidor de correo"
  assert_equal "$(value_of MAIL_MODE)" relay
  assert_equal "$(value_of MAIL_PORT)" 25
  assert_equal "$(value_of MAIL_TLS)" none
  assert_equal "$(value_of MAIL_USERNAME)" ""
}

@test "relay: without MAIL_TLS linked, STARTTLS is not asked" {
  project_scaffold
  sed -i '/@role=MAIL_TLS/,/^MAIL_TLS=/d' .env.schema
  type_answers "2" "relay.example.org" "" "avisos@example.org" "Avisos" ""
  assert_success
  refute_output_contains "STARTTLS (cifrado)"
  assert_output_contains "relay.example.org:25 (STARTTLS)"
  run grep -c "MAIL_TLS" .env
  assert_equal "$output" 0
}

@test "none: nothing else is asked and everything is emptied" {
  project_scaffold
  printf 'MAIL_MODE=smtp\nMAIL_HOST=smtp.example.org\nMAIL_PORT=587\nMAIL_USERNAME=u@example.org\nMAIL_PASSWORD=p\nMAIL_FROM_ADDRESS=u@example.org\nMAIL_FROM_NAME=Avisos\n' > answers.env
  ./env.sh --answers answers.env > /dev/null
  type_answers "4" ""
  assert_success
  assert_output_contains "Sin correo, la aplicación no podrá enviar ningún mensaje."
  assert_output_contains "  Correo:           no"
  refute_output_contains "Remitente"
  local key
  for key in MAIL_HOST MAIL_PORT MAIL_TLS MAIL_USERNAME MAIL_PASSWORD MAIL_FROM_ADDRESS MAIL_FROM_NAME; do
    assert_equal "$(value_of "$key")" ""
  done
  assert_equal "$(value_of MAIL_MODE)" none
}

# --- OAuth2: three providers ---------------------------------------------------------

@test "oauth2 with Microsoft 365: the tenant gives the token URL; client_credentials" {
  project_scaffold
  type_answers "3" "" "contoso.onmicrosoft.com" "envios@contoso.es" "client-1" "client-secret-1" "" "Avisos" ""
  assert_success
  assert_output_contains "🔹 Proveedor de OAuth2:
  1) microsoft365
  2) google
  3) other
🔹 Elige una opción [1]: "
  assert_output_contains "Microsoft 365: hace falta una aplicación en Entra ID"
  refute_output_contains "Testigo de refresco"
  refute_output_contains "client-secret-1"
  assert_output_contains "  Correo:           OAuth2 (client_credentials), smtp.office365.com:587 (STARTTLS)"
  assert_equal "$(value_of MAIL_MODE)" oauth2
  assert_equal "$(value_of MAIL_HOST)" smtp.office365.com
  assert_equal "$(value_of MAIL_OAUTH_TOKEN_URL)" "https://login.microsoftonline.com/contoso.onmicrosoft.com/oauth2/v2.0/token"
  assert_equal "$(value_of MAIL_OAUTH_GRANT)" client_credentials
  assert_equal "$(value_of MAIL_OAUTH_SCOPE)" "https://outlook.office365.com/.default"
  assert_equal "$(value_of MAIL_OAUTH_CLIENT_SECRET)" client-secret-1
  assert_equal "$(value_of MAIL_OAUTH_REFRESH_TOKEN)" ""
  assert_equal "$(value_of MAIL_PASSWORD)" ""
  # The next time, the provider and the tenant are those of the URL.
  type_answers "3" "" "" "" "" "" "" "" ""
  assert_success
  assert_output_contains "🔹 ID del tenant (directorio) de Entra ID [contoso.onmicrosoft.com]: "
  assert_output_contains "🔹 Elige una opción [1]: "
}

@test "oauth2 with Google Workspace: refresh_token, and the refresh token is asked" {
  project_scaffold
  type_answers "3" "2" "envios@example.org" "client-2" "client-secret-2" "refresh-2" "" "Avisos" ""
  assert_success
  assert_output_contains "Google Workspace: hace falta un cliente OAuth y un testigo de refresco"
  refute_output_contains "ID del tenant"
  refute_output_contains "refresh-2"
  assert_equal "$(value_of MAIL_HOST)" smtp.gmail.com
  assert_equal "$(value_of MAIL_PORT)" 587
  assert_equal "$(value_of MAIL_OAUTH_TOKEN_URL)" "https://oauth2.googleapis.com/token"
  assert_equal "$(value_of MAIL_OAUTH_GRANT)" refresh_token
  assert_equal "$(value_of MAIL_OAUTH_REFRESH_TOKEN)" refresh-2
  assert_equal "$(value_of MAIL_OAUTH_SCOPE)" ""
  type_answers "3" "" "" "" "" "" "" "" ""
  assert_success
  assert_output_contains "🔹 Elige una opción [2]: "
}

@test "oauth2 with another provider: server, port, grant, token URL and scope are asked" {
  project_scaffold
  type_answers "3" "3" "mail.example.org" "" "" "https://sso.example.org/token" "smtp.send" \
    "envios@example.org" "client-3" "client-secret-3" "" "Avisos" ""
  assert_success
  assert_output_contains "🔹 Tipo de concesión de OAuth2:
  1) client_credentials
  2) refresh_token
🔹 Elige una opción [1]: "
  refute_output_contains "Testigo de refresco"
  assert_equal "$(value_of MAIL_HOST)" mail.example.org
  assert_equal "$(value_of MAIL_PORT)" 587
  assert_equal "$(value_of MAIL_OAUTH_GRANT)" client_credentials
  assert_equal "$(value_of MAIL_OAUTH_TOKEN_URL)" "https://sso.example.org/token"
  assert_equal "$(value_of MAIL_OAUTH_SCOPE)" smtp.send
  # With refresh_token, the refresh token is asked too.
  type_answers "3" "" "" "" "2" "" "" "" "" "" "refresh-3" "" "" ""
  assert_success
  assert_output_contains "🔹 Elige una opción [3]: "
  assert_equal "$(value_of MAIL_OAUTH_GRANT)" refresh_token
  assert_equal "$(value_of MAIL_OAUTH_REFRESH_TOKEN)" refresh-3
}

@test "oauth2: a tenant that is not valid is asked again" {
  project_scaffold
  type_answers "3" "1" "no vale/x" "contoso.onmicrosoft.com" "envios@contoso.es" "c" "s" "" "Avisos" ""
  assert_success
  assert_output_contains "No vale: debe ser el identificador del directorio (un GUID) o su dominio."
}

@test "oauth2 without questions: the provider is «other» and every value comes from the answers file" {
  project_scaffold
  cat > answers.env <<'ANSWERS'
MAIL_MODE=oauth2
MAIL_HOST=smtp.office365.com
MAIL_PORT=587
MAIL_OAUTH_GRANT=client_credentials
MAIL_OAUTH_TOKEN_URL=https://login.microsoftonline.com/t1/oauth2/v2.0/token
MAIL_OAUTH_SCOPE=https://outlook.office365.com/.default
MAIL_USERNAME=envios@example.org
MAIL_OAUTH_CLIENT_ID=c
MAIL_OAUTH_CLIENT_SECRET=s
MAIL_FROM_ADDRESS=envios@example.org
MAIL_FROM_NAME=Avisos
ANSWERS
  run ./env.sh --answers answers.env
  assert_success
  refute_output_contains "Microsoft 365: hace falta"
  assert_equal "$(value_of MAIL_OAUTH_TOKEN_URL)" "https://login.microsoftonline.com/t1/oauth2/v2.0/token"
  assert_equal "$(value_of MAIL_OAUTH_SCOPE)" "https://outlook.office365.com/.default"
  # An installed Microsoft 365 is reconfigured from its tenant, without questions.
  printf 'MAIL_OAUTH_TENANT=t2\n' > answers.env
  run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of MAIL_OAUTH_TOKEN_URL)" "https://login.microsoftonline.com/t2/oauth2/v2.0/token"
  printf 'MAIL_OAUTH_PROVIDER=yahoo\n' > answers.env
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "MAIL_OAUTH_PROVIDER debe ser uno de: microsoft365, google, other"
}

# --- Changing mode --------------------------------------------------------------------

@test "changing mode empties what no longer applies and proposes the new standard port" {
  project_scaffold
  type_answers "3" "2" "envios@example.org" "client-2" "client-secret-2" "refresh-2" "" "Avisos" ""
  assert_success
  # From OAuth2 to SMTP: the OAuth2 data goes; port 587 stays the default.
  type_answers "1" "smtp.example.org" "" "" "s3cr3t-pass" "" "" ""
  assert_success
  assert_output_contains "🔹 Puerto del servidor de correo [587]: "
  local key
  for key in MAIL_OAUTH_GRANT MAIL_OAUTH_TOKEN_URL MAIL_OAUTH_CLIENT_ID MAIL_OAUTH_CLIENT_SECRET \
    MAIL_OAUTH_REFRESH_TOKEN MAIL_OAUTH_SCOPE; do
    assert_equal "$(value_of "$key")" ""
  done
  assert_equal "$(value_of MAIL_USERNAME)" envios@example.org
  # From SMTP to the relay: no user, no password, and port 25.
  type_answers "2" "" "" "" "" "" ""
  assert_success
  assert_output_contains "🔹 Puerto del servidor de correo [25]: "
  assert_equal "$(value_of MAIL_USERNAME)" ""
  assert_equal "$(value_of MAIL_PASSWORD)" ""
  assert_equal "$(value_of MAIL_PORT)" 25
  # A port of its own is kept.
  type_answers "1" "" "2525" "envios@example.org" "p" "" "" ""
  assert_success
  type_answers "2" "" "" "" "" "" ""
  assert_success
  assert_output_contains "🔹 Puerto del servidor de correo [2525]: "
}

# --- Partial run ---------------------------------------------------------------

@test "./env.sh mail asks only the mail" {
  STEPS="vars mail"
  setup_project
  rm setup/mail.sh
  ./env.sh scaffold mail > .env.schema
  cat >> .env.schema <<'SCHEMA'

# Nombre del organismo
# @ask
ORG_NAME=Ayuntamiento
SCHEMA
  run ./env.sh --yes
  assert_success
  type_answers "2" "relay.example.org" "" "" "avisos@example.org" "Avisos" "" -- mail
  assert_success
  refute_output_contains "Nombre del organismo"
  assert_output_contains "--- 1. Correo saliente ---"
  assert_equal "$(value_of MAIL_MODE)" relay
  assert_equal "$(value_of ORG_NAME)" Ayuntamiento
}

# --- Three projects, the same module ------------------------------------------------------

# Installs SMTP on port 465 without questions, with the project's names.
# Arguments: MODE HOST PORT USER PASSWORD FROM
install_smtp() {
  printf '%s=smtp\n%s=smtp.example.org\n%s=465\n%s=envios@example.org\n%s=s3cr3t-pass\n%s=envios@example.org\n' "$@" > answers.env
  printf 'MAIL_FROM_NAME=Avisos\n' >> answers.env
  run ./env.sh --answers answers.env
  assert_success
  refute_output_contains "s3cr3t-pass"
}

@test "three projects, three ways to name the variables, the same standard values" {
  project_scaffold
  install_smtp MAIL_MODE MAIL_HOST MAIL_PORT MAIL_USERNAME MAIL_PASSWORD MAIL_FROM_ADDRESS
  assert_equal "$(value_of MAIL_MODE)" smtp
  assert_equal "$(value_of MAIL_TLS)" tls
  run ./env.sh check
  assert_success

  rm .env
  project_sensia
  install_smtp SMTP_AUTH_METHOD SMTP_HOST SMTP_PORT SMTP_USER SMTP_PASS EMAIL_FROM
  assert_equal "$(value_of SMTP_AUTH_METHOD)" smtp
  assert_equal "$(value_of SMTP_SECURE)" tls
  assert_equal "$(value_of SMTP_PASS)" s3cr3t-pass
  run grep -c '^MAIL_' .env
  assert_equal "$output" 0
  run ./env.sh check
  assert_success

  rm .env
  project_no_oauth
  install_smtp CORREO_MODO CORREO_SERVIDOR CORREO_PUERTO CORREO_USUARIO CORREO_CLAVE CORREO_REMITENTE
  assert_equal "$(value_of CORREO_MODO)" smtp
  assert_equal "$(value_of CORREO_CIFRADO)" tls
  run grep -c '^MAIL_\|^OAUTH_' .env
  assert_equal "$output" 0
  run ./env.sh check
  assert_success
}

@test "the relay stores the same values in the three projects" {
  local project mode host tls
  for project in scaffold sensia no_oauth; do
    rm -f .env .env.bak.*
    "project_$project"
    case "$project" in
      scaffold) mode=MAIL_MODE host=MAIL_HOST tls=MAIL_TLS ;;
      sensia) mode=SMTP_AUTH_METHOD host=SMTP_HOST tls=SMTP_SECURE ;;
      no_oauth) mode=CORREO_MODO host=CORREO_SERVIDOR tls=CORREO_CIFRADO ;;
    esac
    printf '%s=relay\n%s=relay.example.org\nMAIL_RELAY_STARTTLS=n\nMAIL_FROM_ADDRESS=a@example.org\nEMAIL_FROM=a@example.org\nCORREO_REMITENTE=a@example.org\nMAIL_FROM_NAME=Avisos\n' \
      "$mode" "$host" > answers.env
    run ./env.sh --answers answers.env
    assert_success
    assert_equal "$(value_of "$mode")" relay
    assert_equal "$(value_of "$tls")" none
  done
}

@test "a project that does not link the OAuth2 roles is not offered that mode" {
  project_no_oauth
  type_answers "1" "smtp.example.org" "" "envios@example.org" "p" "" ""
  assert_success
  assert_output_contains "🔹 Cómo se envía el correo:
  1) smtp
  2) relay
  3) none
🔹 Elige una opción [3]: "
  refute_output_contains "oauth2"
  printf 'CORREO_MODO=oauth2\n' > answers.env
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "CORREO_MODO debe ser uno de: smtp, relay, none"
  # Nor a relay, if the project does not link the server.
  sed -i '/@role=MAIL_HOST/,/^CORREO_SERVIDOR=/d' .env.schema
  rm .env
  type_answers "" ""
  assert_success
  assert_output_contains "🔹 Cómo se envía el correo:
  1) none
🔹 Elige una opción [1]: "
}

@test "sensia: without a grant, the refresh token decides: refresh_token, also with Microsoft 365" {
  project_sensia
  type_answers "3" "1" "contoso.onmicrosoft.com" "openid email" "envios@contoso.es" "c" "s" "refresh-1" "" ""
  assert_success
  assert_output_contains "🔹 Ámbito de OAuth2 (scope), si el proveedor lo pide: "
  assert_output_contains "OAuth2 (refresh_token), smtp.office365.com:587 (STARTTLS)"
  assert_equal "$(value_of SMTP_AUTH_METHOD)" oauth2
  assert_equal "$(value_of OAUTH_REFRESH_TOKEN)" refresh-1
  assert_equal "$(value_of OAUTH_SCOPE)" "openid email"
  run grep -c 'GRANT' .env
  assert_equal "$output" 0
}

@test "without a refresh token to store, Google is not offered and the grant is client_credentials" {
  project_scaffold
  sed -i '/@role=MAIL_OAUTH_REFRESH_TOKEN/,/^MAIL_OAUTH_REFRESH_TOKEN=/d' .env.schema
  type_answers "3" "2" "mail.example.org" "" "" "https://sso.example.org/token" "" \
    "envios@example.org" "c" "s" "" "Avisos" ""
  assert_success
  assert_output_contains "🔹 Proveedor de OAuth2:
  1) microsoft365
  2) other
🔹 Elige una opción [1]: "
  assert_output_contains "🔹 Tipo de concesión de OAuth2:
  1) client_credentials
🔹 Elige una opción [1]: "
  assert_equal "$(value_of MAIL_OAUTH_GRANT)" client_credentials
}

# --- check ------------------------------------------------------------------

@test "check: names, with the project's name, what the mode needs and is empty" {
  project_sensia
  install_smtp SMTP_AUTH_METHOD SMTP_HOST SMTP_PORT SMTP_USER SMTP_PASS EMAIL_FROM
  sed -i "s/^SMTP_PASS=.*/SMTP_PASS=''/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "SMTP_PASS está vacía y el correo es «smtp»."
  assert_output_contains "La comprobación del paso «mail» ha fallado."
}

@test "check: a stored mode the project cannot use any more fails" {
  project_scaffold
  install_smtp MAIL_MODE MAIL_HOST MAIL_PORT MAIL_USERNAME MAIL_PASSWORD MAIL_FROM_ADDRESS
  sed -i "s/^MAIL_MODE=.*/MAIL_MODE='oauth2'/" .env
  sed -i '/@role=MAIL_OAUTH_CLIENT_ID/,/^MAIL_OAUTH_CLIENT_ID=/d' .env.schema
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_failure 1
  assert_output_contains "MAIL_MODE vale «oauth2», pero el proyecto no tiene enlazados los papeles que necesita ese modo (admite: smtp, relay, none)."
}

@test "without questions, every wrong value is listed together, without changes" {
  project_scaffold
  printf 'MAIL_MODE=smtp\nMAIL_HOST=no vale\nMAIL_PORT=99999\nMAIL_USERNAME=u\nMAIL_FROM_ADDRESS=x\nMAIL_FROM_NAME=A\n' > answers.env
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "MAIL_HOST debe ser un nombre de dominio"
  assert_output_contains "MAIL_PORT debe ser"
  assert_output_contains "MAIL_PASSWORD es obligatoria y no tiene valor"
  assert_output_contains "MAIL_FROM_ADDRESS debe ser una dirección de correo"
  refute_output_contains "wizard_set"
  [[ ! -e .env ]]
  printf 'MAIL_MODE=oauth2\nMAIL_OAUTH_PROVIDER=microsoft365\n' > answers.env
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "MAIL_OAUTH_TENANT es obligatoria"
  refute_output_contains "wizard_set"
  [[ ! -e .env ]]
}
