# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Own step of the demo: reloads the proxy when the domain's certificate
# changes, when saving and when renewing (docs/modules.md, "Recarga tras
# renovar"). Only if the proxy is running: otherwise it will read the new
# certificate when it starts. It follows tls and letsencrypt, so that
# "./env.sh tls" reloads the proxy too.

wizard_step_title "Recarga del proxy"
wizard_requires compose
wizard_after tls letsencrypt
wizard_follows tls letsencrypt

_reload_proxy() {
  if wizard_is_changed tls-cert && compose_service_running proxy; then
    wizard_info "Recargando nginx con el certificado nuevo…"
    compose_run exec -T proxy nginx -s reload
  fi
}

reload_apply() { _reload_proxy; }
reload_renew() { _reload_proxy; }
