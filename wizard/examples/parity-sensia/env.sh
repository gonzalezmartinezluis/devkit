#!/usr/bin/env bash
# Paridad con SensIA (docs/research/sample-sensia/env.sh), montada con wizard.
# Diferencias: docs/parity.md. Ayuda: ./env.sh help
# SC2034: wizard reads the settings.
# shellcheck disable=SC2034
set -Eeuo pipefail
cd "$(dirname "$0")"
# Un proyecto real lleva su copia: source vendor/wizard/wizard.sh
# shellcheck source=/dev/null
source ../../lib/wizard.sh

wizard_project "SensIA"
WIZARD_ENV_MODE=640               # el original deja el .env legible por el grupo
WIZARD_PKI_DIR="pki"              # dentro del ejemplo (.gitignore); en el proyecto, ../pki
WIZARD_PKI_PUBLIC_SUBDIR=publico
WIZARD_PKI_CLIENTS_SUBDIR=clientes
WIZARD_TLS_CA_NAME=ca_interna
WIZARD_TLS_CERT_NAME=fullchain.pem
WIZARD_TLS_KEY_NAME=privkey.pem
WIZARD_LETSENCRYPT_PROXY_SERVICE=proxy-nginx
WIZARD_MTLS_CA_NAME=ca_clientes
WIZARD_MTLS_CLIENT_NAME=cliente_mtls
WIZARD_JAVA_KEYSTORE_DIR=ws
WIZARD_JAVA_KEYSTORE_ALIAS=jetty
wizard_steps domain pki tls letsencrypt internal-certs mtls java-keystore admin mail \
  observability tracing reload compose
wizard_next_step "docker compose up -d --build (si ha cambiado el .env, añade --force-recreate)"
wizard_run "$@"
