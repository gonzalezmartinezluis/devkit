# Paridad con los proyectos de referencia

Cada ejemplo `examples/parity-*` es un proyecto montado con wizard que hace lo mismo que el `env.sh` original de `docs/research/sample-*`: las mismas preguntas y decisiones, los mismos ficheros en disco y un `.env` con las mismas variables, los mismos nombres y el mismo orden.

- Los nombres originales se consiguen con `@role`; carpetas, ficheros y perfiles, con los ajustes de cada módulo en `env.sh`.
- **Diferencia admitida**: una variable enlazada a un papel guarda el valor estándar de wizard, no el del original (A2, punto 10). No se añaden variables para reproducir los valores antiguos.
- Las variables propias del proyecto conservan sus valores originales.
- Cada ejemplo lleva sus pruebas de extremo a extremo (`tests/parity-*.bats`), que comparan el `.env` con el `env.sh` original.

| Proyecto | Ejemplo | Estado |
|---|---|---|
| SensIA | [`examples/parity-sensia/`](../examples/parity-sensia/) | Hecho (0.6.0) |
| Plusvalía | `examples/parity-plusvalia/` | Pendiente (iteración 6b) |
| Minerva | `examples/parity-minerva/` | Pendiente (iteración 7) |

## SensIA

Original: `docs/research/sample-sensia/env.sh` y `certbot.sh`. Ejemplo: `examples/parity-sensia/`. Pruebas: `tests/parity-sensia.bats`, que saca la lista y el orden de variables de `escribir_env` (`env.sh:758-791`) y la compara con el `.env` generado.

### Pasos

`wizard_steps domain pki tls letsencrypt internal-certs mtls java-keystore admin mail observability tracing reload compose`: el orden de las preguntas del original (`env.sh:872-881`). Cuatro pasos propios en `setup/`.

| Original | En wizard | Diferencias |
|---|---|---|
| `comprobar_dependencias` `:259` | `preflight` de `compose`; `wizard_needs_command` de `pki`, `letsencrypt` y `compose` | — |
| `preparar_directorios` `:295` | `pki` (carpetas comunes) y `pki_dir_ensure` en los pasos que las usan | Se crean al guardar, no al arrancar |
| `paso_dominio` `:282` | `domain` | El dominio de ejemplo se muestra como «p. ej.», no como valor por defecto |
| `paso_ca` `:338` | `tls` (CA interna), `mtls` (CA de clientes) e `internal-certs` (`pki_publish_ca` a `ws/`, `ner/` y `app/`) | — |
| `paso_ssl` `:409`, `ssl_autofirmado` `:351`, `ssl_organismo` `:368` | `tls` | Un certificado propio que no vale vuelve al menú en vez de terminar |
| `ssl_letsencrypt` `:388` | `letsencrypt` | Certbot lo lanza el módulo, no `certbot.sh` |
| `paso_certificados_internos` `:435` | `setup/internal-certs.sh` con `pki_issue` | Se mantienen mientras valen; el original los reemite en cada ejecución |
| `paso_mtls` `:457` | `mtls` | Reutiliza el certificado de cliente solo si además no caduca pronto |
| `paso_almacenes_java` `:532` | `java-keystore` | Se rehacen solo si cambia lo que llevan; el original, siempre |
| `paso_secretos` `:572` | `@generate` en el esquema y `setup/admin.sh` | Ver «Secretos» |
| `paso_smtp` `:607` | `mail` | Ver «Correo» |
| `paso_observabilidad` `:688` | `observability` y `setup/tracing.sh` | Sin el socket de Docker la deja desactivada |
| `paso_permisos` `:709` | `pki` (cada función deja modo y grupo) | Sin barrido final |
| `paso_resumen` `:728`, `escribir_env` `:758`, `verificar_compose` `:798`, `aviso_final` `:814` | núcleo, `compose_check`, `wizard_note` y `wizard_next_step` | `check` falla si el compose usa una variable sin definir; el original solo avisaba |
| `main` `:846`: «¿Reconfigurar?» si ya hay `.env` | — | wizard no lo pregunta: siempre parte del `.env`; para cambiar una parte, `./env.sh <paso>` |
| `certbot.sh:150-176`: keystore y recarga tras renovar | `java-keystore_renew` y `setup/reload.sh` | `./env.sh renew` también reemite los certificados internos que caducan y reinicia `backend-ner` |

### Ajustes de `env.sh`

| Ajuste | Valor | Por qué |
|---|---|---|
| `WIZARD_ENV_MODE` | `640` | El original deja el `.env` legible por el grupo (`env.sh:788`) |
| `WIZARD_PKI_DIR` | `pki` | Dentro del ejemplo e ignorada por git, como en la demo (D67). En el proyecto, `../pki`, el valor por defecto |
| `WIZARD_PKI_PUBLIC_SUBDIR`, `WIZARD_PKI_CLIENTS_SUBDIR` | `publico`, `clientes` | Carpetas del original (`env.sh:20-25`) |
| `WIZARD_TLS_CA_NAME`, `WIZARD_MTLS_CA_NAME` | `ca_interna`, `ca_clientes` | Nombres de las CA (`env.sh:28-29`) |
| `WIZARD_TLS_CERT_NAME`, `WIZARD_TLS_KEY_NAME` | `fullchain.pem`, `privkey.pem` | Nombres fijos (D68) |
| `WIZARD_MTLS_CLIENT_NAME` | `cliente_mtls` | `env.sh:30` |
| `WIZARD_JAVA_KEYSTORE_DIR`, `WIZARD_JAVA_KEYSTORE_ALIAS` | `ws`, `jetty` | `env.sh:539-540` |
| `WIZARD_LETSENCRYPT_PROXY_SERVICE` | `proxy-nginx` | `env.sh:400`. Los volúmenes `certbot-data` y `acme-webroot` coinciden con los valores por defecto |
| `WIZARD_PKI_ORGANIZATION` | (nombre del proyecto: `SensIA`) | Sujeto de las CA: «O = SensIA, CN = SensIA CA interna» y «… CA de clientes», como `env.sh:332` |

### Variables

En el orden del `.env`. «Papel» vacío: variable propia.

| Variable | Papel | Paso | Valor en wizard frente al original |
|---|---|---|---|
| `DOMAIN_NAME` | `DOMAIN_NAME` | `domain` | Igual |
| `CERT_FILE` | `TLS_CERT_FILE` | `tls` | Siempre `fullchain.pem`; el original guarda `<dominio>.crt` (autofirmado), el nombre del fichero aportado (propio) o `fullchain.pem` (Let's Encrypt) (D68) |
| `KEY_FILE` | `TLS_KEY_FILE` | `tls` | Siempre `privkey.pem`; mismo caso |
| `PORT_PROXY_HTTP` | `PORT_HTTP` | `domain` | Igual |
| `PORT_PROXY_HTTPS` | `PORT_HTTPS` | `domain` | Igual |
| `CERTS_GID` | `CERTS_GID` | `pki` | Igual. `pki` además se para si el grupo es el de root |
| `KEYSTORE_PASSWORD` | `KEYSTORE_PASSWORD` | `java-keystore` | Igual (`hex(16)`, nunca se regenera) |
| `TRUSTSTORE_PASSWORD` | `TRUSTSTORE_PASSWORD` | `java-keystore` | Igual |
| `SOAP_API_TOKEN` | | esquema | Igual (`hex(24)`) |
| `REQUIRE_MTLS` | `MTLS_ENABLED` | `mtls` | Igual (`true`, `false`) |
| `AUTH_CERT_WHITELIST` | `MTLS_CLIENT_FINGERPRINTS` | `mtls` | Igual (huellas separadas por `;`) |
| `PORT_WS_MTLS` | `MTLS_PORT` | `mtls` | Igual (`127.0.0.1:` delante sin mTLS) |
| `ENV` | | esquema | Igual. Ahora es un nombre válido (D66) |
| `LOG_LEVEL` | | esquema | Igual, limitado a `DEBUG`, `INFO`, `WARNING` y `ERROR` |
| `ENFORCE_SECURITY` | | esquema | Igual |
| `JWT_SECRET` | | esquema | Igual (`hex(32)`) |
| `ALTCHA_HMAC_KEY` | | esquema | Igual (`hex(32)`) |
| `DEFAULT_ADMIN_USER` | | `admin` | Igual (`admin@<dominio sin www.>` por defecto, solo ASCII) |
| `DEFAULT_ADMIN_PASSWORD` | | esquema | 32 caracteres `[A-Za-z0-9]`; el original, `base64(24)` sin `/+=` (de 29 a 32). Nunca se regenera, como en el original |
| `HARD_MAINTENANCE` | | esquema | Igual |
| `SMTP_AUTH_METHOD` | `MAIL_MODE` | `mail` | `smtp`, `oauth2`, `relay`, `none`; el original, `PLAIN`, `OAUTH2`, `NONE` y vacío |
| `SMTP_HOST` | `MAIL_HOST` | `mail` | Vacío sin correo; el original, `localhost` |
| `SMTP_PORT` | `MAIL_PORT` | `mail` | Vacío sin correo; el original, `9999` |
| `SMTP_SECURE` | `MAIL_TLS` | `mail` | `tls` (465), `starttls` o `none`; el original, `true` (465) o `false` (D69) |
| `SMTP_USER` | `MAIL_USERNAME` | `mail` | Igual |
| `SMTP_PASS` | `MAIL_PASSWORD` | `mail` | Igual |
| `EMAIL_FROM` | `MAIL_FROM_ADDRESS` | `mail` | Por defecto, el usuario si es un correo y, si no, `noreply@<dominio>`; el original, siempre `noreply@<dominio>` |
| `OAUTH_CLIENT_ID` … `OAUTH_SCOPE` | `MAIL_OAUTH_*` | `mail` | Igual; la URL del token la arma `mail` según el proveedor |
| `COMPOSE_PROFILES` | `COMPOSE_PROFILES` | `observability` | Añade o quita `obs` sin tocar otros perfiles; el original la sobrescribe con `obs` o vacío |
| `ENABLE_TRACING` | | `tracing` | Igual |
| `OTEL_SDK_DISABLED` | | `tracing` | Igual |
| `OTEL_TRACES_EXPORTER` | | `tracing` | Igual (`otlp`, `none`) |
| `GRAFANA_PASSWORD` | `GRAFANA_PASSWORD` | `observability` | 32 caracteres, como `DEFAULT_ADMIN_PASSWORD`. Nunca se regenera |

Papeles sin enlazar, porque el original no tiene esas variables: `PUBLIC_URL`, `PKI_DIR`, `TLS_MODE` (el modo se lee del fichero `fullchain.pem.origin`), `LETSENCRYPT_EMAIL` y `LETSENCRYPT_STAGING` (se preguntan cada vez, como en el original), `MAIL_FROM_NAME`, `MAIL_OAUTH_GRANT`, `OBSERVABILITY_ENABLED` (la decisión va en el perfil), `GRAFANA_PORT`, `DOCKER_GID` y `COMPOSE_FILE`.

### Secretos

- Los siete del original, con `@generate`. «¿Regenerar?» ofrece los mismos tres que el original (`SOAP_API_TOKEN`, `JWT_SECRET`, `ALTCHA_HMAC_KEY`): los demás llevan `@regenerate=never`. El aviso del original sobre los integradores y las sesiones va en las etiquetas, que la pregunta enseña.
- El aviso final lista todos los secretos nuevos con su etiqueta; el original, tres fijos.

### Correo

`mail` con los nombres del original y sus valores estándar. Lo que cambia en las preguntas:

- OAuth2 pregunta el proveedor (Microsoft 365, Google Workspace u otro) y arma el servidor, el puerto y la URL del token; el original propone `smtp.gmail.com` y el 465.
- En relay pregunta si admite STARTTLS; el original no lo pregunta.
- Sin correo deja vacías las variables; el original escribe `localhost` y `9999`.

### Ficheros en disco

Los mismos que el original, con sus nombres, en las mismas carpetas de la PKI y con los mismos permisos: `ca/` y `clientes/` 700 con ficheros 600; `publico/`, `ws/`, `ner/` y `app/` 750 con ficheros 640 y el grupo `CERTS_GID`. Diferencias:

- `publico/`: `fullchain.pem` y `privkey.pem` en todos los modos (D68), y junto a ellos `fullchain.pem.origin` con el modo.
- `ws/`: junto a cada almacén, `keystore.p12.source` y `truststore.p12.source`, con el resumen de lo que lleva (D61).
- Sujeto de `ner_server` y `ws_client`: «O = SensIA, CN = …»; el original, «CN = …, O = Enterprise, C = ES». Mismos nombres alternativos y usos.
- Lo sustituido se copia a `pki/.backup/<fecha>/`; las copias del `.env` se limitan a tres (`WIZARD_BACKUPS`). El original no copia la PKI y guarda todas las del `.env`.
