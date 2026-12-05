# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Own step of parity-sensia (sample-sensia/certbot.sh:150-176): reloads
# nginx when the domain's certificate changes, and restarts backend-ws when
# its keystore or the internal certificates change (and backend-ner with the
# latter). Only the services that are running. It follows the steps that
# change them, so "./env.sh tls" reloads as well (docs/modules.md).

wizard_step_title "Recarga de servicios"
wizard_requires compose
wizard_after tls letsencrypt internal-certs java-keystore
wizard_follows tls letsencrypt internal-certs java-keystore

_reload_services() {
  if wizard_is_changed tls-cert && compose_service_running proxy-nginx; then
    wizard_info "Recargando nginx (sin cortar conexiones)…"
    compose_run exec -T proxy-nginx nginx -s reload
  fi
  if { wizard_is_changed java-keystore || wizard_is_changed internal-certs; } \
    && compose_service_running backend-ws; then
    wizard_info "Reiniciando backend-ws para que cargue los certificados nuevos…"
    compose_run restart backend-ws
  fi
  if wizard_is_changed internal-certs && compose_service_running backend-ner; then
    wizard_info "Reiniciando backend-ner para que cargue su certificado nuevo…"
    compose_run restart backend-ner
  fi
}

reload_apply() { _reload_services; }
reload_renew() { _reload_services; }
