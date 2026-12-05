# Módulos

Referencia de los módulos que trae wizard 0.5.1. Un módulo es un paso reutilizable (`lib/modules/<nombre>.sh`) con su fichero de papeles (`<nombre>.roles`). Se usa poniéndolo en `wizard_steps` y enlazando sus papeles en `.env.schema`.

| Módulo | Qué hace | Pregunta |
|---|---|---|
| [`domain`](#domain) | Dominio, puertos publicados y dirección pública | Sí |
| [`mail`](#mail) | Correo saliente: SMTP, relay, OAuth2 o nada | Sí |
| [`compose`](#compose) | Docker Compose: requisitos, perfiles, ficheros y comprobación del compose | No |
| [`observability`](#observability) | Grafana y los registros, activados o no | Sí |
| [`pki`](#pki) | La carpeta de los certificados, sus CA y los certificados que firman | No |
| [`tls`](#tls) | El certificado HTTPS del dominio: autofirmado, propio o de Let's Encrypt | Sí |
| [`letsencrypt`](#letsencrypt) | Pide y renueva el certificado de Let's Encrypt con certbot | Sí |
| [`mtls`](#mtls) | Certificados de cliente (mTLS): su CA, el primer certificado con su `.p12` y la lista de huellas | Sí |
| [`java-keystore`](#java-keystore) | Almacenes PKCS12 de un servicio Java: keystore y truststore | No |
| [`gpu`](#gpu) | Aceleración por GPU: cpu, NVIDIA, ROCm o Vulkan | Sí |

## Cómo se usa un módulo

1. Se añade a la lista de pasos de `env.sh`, en el orden en que debe preguntar: `wizard_steps domain vars mail observability compose`.
2. `./env.sh scaffold <módulo>` imprime una variable por papel, ya enlazada. Se pega en `.env.schema` y se adapta: se cambia el nombre de la variable, su posición, su valor por defecto y su texto, y se borra lo que la aplicación no use.
3. `./env.sh example` y `./env.sh check`.

Reglas que valen para todos (detalle en [`schema.md`](schema.md) y [`step-contract.md`](step-contract.md)):

- **Papeles.** Lo que sigue son nombres de papel, no variables del `.env`. Los marcados «obligatorio» tienen que estar enlazados; los demás solo si el proyecto quiere esa variable. Un papel sin enlazar no se pregunta ni se guarda; en el código vale la propuesta del módulo.
- **Valores.** Los valores de cada `enum` son los que se guardan en el `.env`, sin traducción e iguales en todos los proyectos. Los `boolean` guardan `true` o `false`.
- **Ajustes.** Variables `WIZARD_…` que el proyecto fija en `env.sh` antes de `wizard_run`. Todas tienen valor por defecto.
- **Claves de respuesta.** Sin preguntas (`--answers`), un papel enlazado se responde con el nombre de su variable; uno sin enlazar, con el nombre del papel. Las preguntas que no son papeles tienen su propia clave, indicada en cada módulo.

## `domain`

El nombre con el que se abre la aplicación y los puertos que publica el proxy.

| Papel | Tipo | Notas |
|---|---|---|
| `DOMAIN_NAME` | `domain` | **Obligatorio.** Se pregunta siempre; se pasa a minúsculas |
| `PORT_HTTP` | `publish` | Se pregunta si está enlazado; si no, vale 80 |
| `PORT_HTTPS` | `publish` | Se pregunta si está enlazado; si no, vale 443. No puede coincidir con el HTTP |
| `PUBLIC_URL` | `url`, calculado | `https://dominio`, con `:puerto` si el HTTPS no es el 443 |

- Si alguien cambió `PUBLIC_URL` a mano en el `.env` (no coincide con la que saldría de los valores anteriores), se mantiene con un aviso, y el resumen lo dice. Una dirección local (`http://localhost…`, `http://127.0.0.1…`) no cuenta como cambio a mano: se sustituye.
- `check` falla si el dominio está vacío.
- Función de ayuda: `domain_url` imprime `https://dominio[:puerto]` con los valores actuales, para otros pasos.

```bash
# @role=DOMAIN_NAME
SITE_DOMAIN=
# @role=PORT_HTTPS
SITE_HTTPS_PORT=443
# @role=PUBLIC_URL
SITE_URL=
```

## `mail`

Correo saliente.

| Papel | Tipo | Notas |
|---|---|---|
| `MAIL_MODE` | `enum(none, smtp, relay, oauth2)` | **Obligatorio** |
| `MAIL_HOST` | `domain` | Servidor |
| `MAIL_PORT` | `port` | 587 por defecto; 25 en un relay |
| `MAIL_TLS` | `enum(starttls, tls, none)`, calculado | `tls` con el 465; en un relay se pregunta; `starttls` en los demás casos |
| `MAIL_USERNAME` | `string` | |
| `MAIL_PASSWORD` | secreto | |
| `MAIL_FROM_ADDRESS` | `email` | Propone el usuario si es una dirección; si no, `noreply@` del dominio del módulo `domain` |
| `MAIL_FROM_NAME` | `string` | |
| `MAIL_OAUTH_GRANT` | `enum(client_credentials, refresh_token)` | |
| `MAIL_OAUTH_TOKEN_URL` | `url` | |
| `MAIL_OAUTH_CLIENT_ID` | `string` | |
| `MAIL_OAUTH_CLIENT_SECRET` | secreto | |
| `MAIL_OAUTH_REFRESH_TOKEN` | secreto | |
| `MAIL_OAUTH_SCOPE` | `string` | |

**Qué modos se ofrecen.** Un modo solo aparece en el menú si el proyecto ha enlazado los papeles que necesita. `none` se ofrece siempre. Así, un proyecto cuya aplicación no admite OAuth2 simplemente no enlaza esos papeles.

| Modo | Necesita enlazados |
|---|---|
| `smtp` | `MAIL_HOST`, `MAIL_PORT`, `MAIL_USERNAME`, `MAIL_PASSWORD` |
| `relay` | `MAIL_HOST`, `MAIL_PORT` |
| `oauth2` | `MAIL_HOST`, `MAIL_PORT`, `MAIL_USERNAME`, `MAIL_OAUTH_TOKEN_URL`, `MAIL_OAUTH_CLIENT_ID`, `MAIL_OAUTH_CLIENT_SECRET` |

**Flujo.**

- Menú con el modo actual por defecto, con una línea que explica cada modo.
- `smtp`: servidor, puerto, usuario y contraseña.
- `relay`: aviso de que debe aceptar la IP del equipo; servidor y puerto; si `MAIL_TLS` está enlazado, «¿El relay admite STARTTLS?».
- `oauth2`: proveedor (no se guarda: se deduce de la URL del testigo).
  - Microsoft 365: pide el tenant y de ahí salen el servidor (`smtp.office365.com:587`) y la URL; concesión `client_credentials` y ámbito `https://outlook.office365.com/.default`.
  - Google Workspace: `smtp.gmail.com:587`, la URL de Google y concesión `refresh_token`. Solo se ofrece si `MAIL_OAUTH_REFRESH_TOKEN` está enlazado.
  - Otro: servidor, puerto, concesión, URL y ámbito.
  - Después, el buzón (usuario), el cliente, su secreto y, con `refresh_token`, el testigo de refresco.
- Remitente (dirección y nombre), si están enlazados.
- `none`: no pregunta nada más.
- **Al cambiar de modo** se vacía lo que ya no aplica: al pasar a `smtp`, todo lo de OAuth2; a `relay`, además el usuario y la contraseña; a `oauth2`, la contraseña; a `none`, todo. Un puerto estándar (25, 465, 587) se vuelve a proponer según el modo nuevo; uno propio se mantiene.
- **Sin `MAIL_OAUTH_GRANT`** la concesión es `refresh_token` si `MAIL_OAUTH_REFRESH_TOKEN` está enlazado y `client_credentials` si no. Con Microsoft 365 y `refresh_token`, el ámbito se pregunta.
- **Sin `MAIL_TLS`** no se pregunta por STARTTLS.

**Claves de respuesta propias:**

| Clave | Valores | Si falta |
|---|---|---|
| `MAIL_OAUTH_PROVIDER` | `microsoft365`, `google`, `other` | El de la URL del testigo actual; si no hay, `other`, que toma cada valor del fichero de respuestas |
| `MAIL_OAUTH_TENANT` | GUID o dominio del directorio | El de la URL actual |
| `MAIL_RELAY_STARTTLS` | `s` o `n` | Lo que hay ahora en `MAIL_TLS` (sí si está vacío) |

**`check`**: falla si el modo guardado necesita papeles que el proyecto ya no enlaza, o si está vacío algo que el modo necesita (incluido el remitente, si está enlazado). Nombra las variables con el nombre del proyecto.

```bash
# Con los nombres de una aplicación que ya existe (sample-sensia):
# @role=MAIL_MODE
SMTP_AUTH_METHOD=none
# @role=MAIL_TLS
SMTP_SECURE=
# @role=MAIL_PASSWORD
SMTP_PASS=
```

En ese caso `SMTP_AUTH_METHOD` guardará `none`, `smtp`, `relay` u `oauth2`, y `SMTP_SECURE`, `starttls`, `tls` o `none`. Si la aplicación necesita otro texto, el proyecto añade una variable `@computed` y la rellena en un paso propio.

## `compose`

Docker Compose. No pregunta nada.

| Papel | Tipo | Notas |
|---|---|---|
| `COMPOSE_PROFILES` | `string` | Perfiles activados, separados por comas |
| `COMPOSE_FILE` | `string` | Ficheros de Compose, separados por dos puntos. Vacío: los que Compose busca por su cuenta |

Se llamen como se llamen en el proyecto, el módulo se los pasa a `docker compose` por el entorno con los nombres que Compose espera, junto con `--env-file` del `.env`. Que el arranque del proyecto los lea es cosa del proyecto: si no se llaman así en el `.env`, Compose no los verá por su cuenta.

| Ajuste | Por defecto | Qué es |
|---|---|---|
| `WIZARD_COMPOSE_MIN_DOCKER` | vacío | Versión mínima de Docker Engine (`28`, `27.5`) |
| `WIZARD_COMPOSE_SCAN_FILES` | vacío | Ficheros, separados por blancos, donde buscar las variables si Compose no tiene `config --variables`. Vacío: los de `COMPOSE_FILE` o, si no, los nombres por defecto de Compose |

Funciones de ayuda para otros pasos. Las que necesitan un papel sin enlazar fallan y lo explican.

| Función | Qué hace |
|---|---|
| `compose_profile_enable NOMBRE` | Añade el perfil al final, sin tocar los demás |
| `compose_profile_disable NOMBRE` | Lo quita, sin tocar los demás |
| `compose_profile_has NOMBRE` | ¿Está? Compara elementos completos: `obs` no es `ob` |
| `compose_files_set FICHERO…` | Los une con `:`; cada uno tiene que existir |
| `compose_service_running SERVICIO` | ¿Está en marcha? Con `docker compose ps` |
| `compose_run ARGUMENTOS…` | Ejecuta `docker compose ARGUMENTOS…` con el `.env`, los perfiles y los ficheros del proyecto (p. ej. `compose_run exec -T proxy nginx -s reload`) |

Al reescribir la lista de perfiles se quitan los blancos y los elementos vacíos (`'llm, obs,,mail'` queda `llm,obs,mail`).

- **`preflight`**: `docker compose` v2, acceso a Docker y, si se fija, la versión mínima. Además, el paso declara que necesita la orden `docker`.
- **`check`**, al final de cada ejecución y en `./env.sh check`:
  - `docker compose --env-file .env config --quiet`: falla si Compose no acepta la configuración, y enseña su mensaje;
  - falla con cada variable que el compose usa y el `.env` no define (el aviso «variable is not set» de Compose);
  - falla con cada variable que el compose usa y no está en el esquema;
  - informa, sin fallar, de las variables del esquema que el compose no usa (la aplicación puede leerlas por otra vía).
  - La lista de variables sale de `docker compose config --variables` si la versión lo tiene; si no, de buscar `$VAR` y `${VAR…}` en los ficheros (`$$` es un dólar escapado).

## `observability`

Grafana y los registros de los servicios.

| Papel | Tipo | Notas |
|---|---|---|
| `OBSERVABILITY_ENABLED` | `boolean` | La decisión |
| `GRAFANA_PORT` | `port` | Se pregunta si está enlazado y se activa. Propone 3000 |
| `GRAFANA_PASSWORD` | secreto | Propone `@generate=password(24)`. No se pregunta nunca: se genera o se escribe a mano |
| `DOCKER_GID` | `number`, calculado | Grupo del socket de Docker, o 65534 si no existe |

| Ajuste | Por defecto | Qué es |
|---|---|---|
| `WIZARD_OBSERVABILITY_PROFILE` | `obs` | Perfil de Compose. Vacío: no se usan perfiles |
| `WIZARD_DOCKER_SOCKET` | `/var/run/docker.sock` | Socket por el que se leen los registros |

- **Dónde se guarda la decisión**: en la variable enlazada a `OBSERVABILITY_ENABLED`, en el perfil de Compose o en ambos. Con perfil hace falta el paso `compose` y el papel `COMPOSE_PROFILES` enlazado; sin perfil y sin papel, `preflight` falla. Al releer manda el papel si está enlazado; si no, el perfil.
- Pregunta «¿Activar?» con lo actual por defecto. Sin el papel, la clave de respuesta es `OBSERVABILITY_ENABLED` (`true` o `false`).
- Sin el socket de Docker la deja desactivada y lo explica.
- **`check`**: falla si el papel y el perfil no dicen lo mismo, si está activada y no hay socket, o si está activada y la contraseña de Grafana (enlazada) está vacía.

```bash
# La decisión, solo en el perfil «obs»:
# @role=GRAFANA_PORT
GRAFANA_HTTP_PORT=9092
# @role=GRAFANA_PASSWORD @generate=password(24)
GRAFANA_ADMIN_PASSWORD=
# @role=DOCKER_GID
LOGS_DOCKER_GID=
# @role=COMPOSE_PROFILES
COMPOSE_PROFILES=
```

## `pki`

La carpeta de lo que no va en el `.env` (las claves y los certificados de las autoridades de certificación, el certificado del dominio, los de los servicios) y las funciones que lo crean, lo mantienen y lo sustituyen. No pregunta nada: lo usan otros módulos (`tls`) y los pasos propios del proyecto.

| Papel | Tipo | Notas |
|---|---|---|
| `PKI_DIR` | `string`, calculado | Ruta absoluta de la carpeta |
| `CERTS_GID` | `number`, calculado | Grupo de la carpeta: con él leen los contenedores los certificados (`group_add`) |

| Ajuste | Por defecto | Qué es |
|---|---|---|
| `WIZARD_PKI_DIR` | `../pki` | La carpeta, relativa al proyecto. Fuera del repositorio, mejor |
| `WIZARD_PKI_CA_SUBDIR` | `ca` | Las CA |
| `WIZARD_PKI_PUBLIC_SUBDIR` | `public` | El certificado del dominio |
| `WIZARD_PKI_CLIENTS_SUBDIR` | `clients` | Certificados de cliente para entregar |
| `WIZARD_PKI_ORGANIZATION` | el nombre del proyecto | `O=` de todos los certificados |
| `WIZARD_PKI_CA_DAYS` | 3650 | Vigencia de una CA |
| `WIZARD_PKI_CERT_DAYS` | 825 | Vigencia de un certificado |
| `WIZARD_PKI_CA_BITS` | 4096 | Tamaño de la clave RSA de una CA |
| `WIZARD_PKI_KEY_BITS` | 2048 | Tamaño de la clave RSA de un certificado |
| `WIZARD_PKI_RENEW_DAYS` | 30 | Con menos días por delante, lo emitido se renueva y `check` avisa |

**Estructura.**

```
PKI_DIR/            750, grupo CERTS_GID (nunca el de root)
├── ca/             700, ficheros 600: las CA. No se monta en ningún contenedor
├── public/         750, ficheros 640, grupo CERTS_GID: el certificado del dominio
├── clients/        700, ficheros 600: certificados de cliente
├── <servicio>/     carpetas de los servicios, con pki_dir_ensure
└── .backup/<fecha>/  700: lo sustituido
```

Un fichero toma el modo de su carpeta: 640 y el grupo `CERTS_GID` donde el grupo puede leer; 600 en una carpeta privada.

**Reglas.**

- **Nada antes de confirmar.** Las funciones que escriben solo funcionan al aplicar o al renovar; cancelar en el resumen no crea ni la carpeta. Si no existe, se crea al guardar.
- **Reutilizar.** Una CA existente se reutiliza siempre; un certificado, mientras siga valiendo (`pki_issue`).
- **De una vez.** Lo nuevo se escribe en temporales de la misma carpeta y se mueve; un certificado y su clave se sustituyen juntos.
- **Copias.** Lo que se sustituye pasa antes a `.backup/<fecha>/`, con su ruta dentro de la PKI. Se conservan las `WIZARD_BACKUPS` copias más recientes (las mismas que del `.env`; con 0, ninguna).
- **Grupo.** Si la carpeta es del grupo de root, el asistente se para y dice cómo corregirlo; también si quien instala no pertenece a su grupo, porque no podría dárselo a los certificados.
- **Dentro del proyecto.** Si la carpeta cae dentro del proyecto, git tiene que ignorarla; si no, el asistente se para (también en `check`). Sin git, solo avisa.
- Las funciones que escriben crean antes la estructura, así que sirven también en una ejecución parcial (`./env.sh tls`) y dejan al día `PKI_DIR` y `CERTS_GID`.

**Funciones de ayuda.** Las rutas son absolutas o relativas a la carpeta, y siempre dentro de ella.

| Función | Qué hace |
|---|---|
| `pki_path [NOMBRE]` | Imprime la ruta de la carpeta, o la de `NOMBRE` dentro de ella. Sirve en cualquier fase |
| `pki_dir_ensure NOMBRE [--private]` | Crea la carpeta de un servicio: 750 y el grupo, o 700 con `--private` |
| `pki_ca_ensure NOMBRE CN` | Crea la CA `ca/NOMBRE.{key,crt}` si falta, con extensiones explícitas que no dependen del `openssl.cnf` del equipo. Una CA a la que le falta un fichero, o cuya clave no es la de su certificado, no se sustituye: el asistente se para y dice qué hacer |
| `pki_issue CA (BASE \| --cert F --key F) --cn CN (--server \| --client) [--san LISTA] [--days N] [--force]` | Clave y certificado firmados por la CA: `BASE.crt` y `BASE.key`, o los ficheros que se digan. Deja en `REPLY` `issued` o `kept` |
| `pki_is_current CA (BASE \| --cert F --key F) --cn CN (--server \| --client) [--san LISTA]` | ¿Mantendría `pki_issue` lo que hay? No escribe: sirve en `ask` |
| `pki_install_files ORIGEN DESTINO [ORIGEN DESTINO]…` | Copia ficheros a la PKI, de una vez y con la copia de lo sustituido. Lo que ya es igual no se reescribe. `REPLY`: cuántos ha sustituido |
| `pki_publish_ca CA DESTINO` | Copia el certificado público de la CA, p. ej. a la carpeta de un servicio |
| `pki_validate_pair CERT CLAVE [DOMINIO]` | Errores (devuelve 1): no es PEM, la clave no es la suya, tiene contraseña o ha caducado. Avisos: caduca pronto, no incluye el dominio, no trae la cadena. `REPLY`: el primer error |
| `pki_fingerprint CERT` | Huella SHA-256 en minúsculas y sin separadores |
| `pki_days_left CERT` | Días que le quedan, redondeados; negativos si ha caducado |

**`pki_issue`** mantiene el certificado si lo firmó esa CA, coincide la clave, el CN, los nombres alternativos y el uso, y le quedan más de `WIZARD_PKI_RENEW_DAYS` días; si no, o con `--force`, lo emite de nuevo. `--days` solo cuenta al emitir.

- `--san "backend-ner, localhost, 127.0.0.1"`: nombres separados por comas o blancos; `DNS:` e `IP:` delante son opcionales (solo IPv4). Un certificado de servidor sin `--san` lleva su CN, si es un nombre o una IP.
- `--server`: `serverAuth`, con `digitalSignature` y `keyEncipherment`. `--client`: `clientAuth`, con `digitalSignature`.
- Sujeto `/O=<WIZARD_PKI_ORGANIZATION>/CN=<CN>`; número de serie aleatorio, sin fichero `.srl` junto a la CA.

**`check`** falla si no existe la carpeta, si `PKI_DIR` o `CERTS_GID` no son los de la carpeta, si es del grupo de root, si otros usuarios tienen permisos sobre algo de ella, si las carpetas de las CA o de los clientes no son privadas, o si un certificado ha caducado. Avisa de cada certificado que caduque en menos de `WIZARD_PKI_RENEW_DAYS` días. Mira todos los certificados de la carpeta, salvo las copias.

```bash
# setup/internal-certs.sh: el certificado gRPC de un servicio (como sample-sensia/env.sh:435)
wizard_step_title "Certificados internos"
wizard_requires pki
wizard_after pki

internal_certs_apply() {
  pki_ca_ensure internal "Acme CA interna"
  pki_dir_ensure ner
  pki_issue internal ner/ner_server --cn backend-ner --server --san "backend-ner, localhost, 127.0.0.1"
  pki_publish_ca internal ner/ca.crt
}
```

## `tls`

El certificado HTTPS del dominio, en la carpeta pública de la PKI: autofirmado por una CA interna, propio del organismo o de Let's Encrypt. Va después de `domain` y `pki`, y los necesita.

| Papel | Tipo | Notas |
|---|---|---|
| `TLS_MODE` | `enum(selfsigned, custom, letsencrypt)` | Sin enlazar, el modo se lee del fichero de origen y su clave de respuesta es `TLS_MODE` |
| `TLS_CERT_FILE` | calculado | Nombre del certificado instalado (con la cadena, si la tiene) |
| `TLS_KEY_FILE` | calculado | Nombre de su clave |

| Ajuste | Por defecto | Qué es |
|---|---|---|
| `WIZARD_TLS_CERT_NAME` | `cert.pem` | Fichero del certificado, en la carpeta pública |
| `WIZARD_TLS_KEY_NAME` | `key.pem` | Fichero de la clave |
| `WIZARD_TLS_CA_NAME` | `internal` | La CA que firma el autofirmado |

Junto al certificado queda `<certificado>.origin` (`cert.pem.origin`), con una palabra: de dónde vino (`selfsigned`, `custom` o `letsencrypt`). Lo usan `renew` y, si `TLS_MODE` no está enlazado, la pregunta. Sin él (un certificado puesto a mano), lo que firmó la CA interna se toma por autofirmado y lo demás, por propio.

**Flujo.**

- Menú con el modo actual por defecto, para no sustituir por error un certificado de verdad. Let's Encrypt solo se ofrece si el paso `letsencrypt` está en la lista.
- `selfsigned`: si el certificado de ahora lo firmó la CA interna, vale para el dominio y le quedan más de `WIZARD_PKI_RENEW_DAYS` días, se mantiene; si no, al guardar se crea la CA (si falta) y un certificado nuevo. El resumen y el aviso final recuerdan importar la CA en los equipos.
- `custom`: pide el certificado (con los intermedios detrás) y la clave, sin contraseña. Si el actual ya es propio, propone los instalados. Los valida con `pki_validate_pair`: si no valen, vuelve al menú; los avisos no lo impiden. Se copian al guardar.
- `letsencrypt`: lo pide e instala el módulo `letsencrypt`.
- Cuando el certificado cambia, marca `tls-cert` (`wizard_mark_changed`): otros pasos pueden recargar el proxy o rehacer un almacén.

**Claves de respuesta propias:** `TLS_CERT_SOURCE` y `TLS_KEY_SOURCE`, las rutas del certificado propio. Sin preguntas, un par que no vale se anota con los demás errores y no se cambia nada.

**`check`**: el certificado y la clave existen, la clave es la suya, vale para el dominio, los nombres guardados son los de los ajustes y, si `TLS_MODE` está enlazado, el modo guardado es el del certificado instalado (si no, propone `./env.sh tls`, que con Let's Encrypt ejecuta también `letsencrypt`). La caducidad la vigila `pki_check`, con todos los certificados de la PKI.

**`renew`**: el autofirmado se emite de nuevo si le quedan menos de `WIZARD_PKI_RENEW_DAYS` días (si falta la CA, se para: crear otra desde cron cambiaría la confianza sin que nadie lo sepa); del propio solo avisa; el de Let's Encrypt lo renueva su módulo.

Función de ayuda: `tls_install CERT CLAVE ORIGEN` instala un par como certificado del dominio (copia de lo sustituido, permisos, fichero de origen y `tls-cert`). La usa `letsencrypt`.

```bash
# Con los nombres de ficheros de una aplicación que ya existe (sample-plusvalias), en env.sh:
WIZARD_PKI_DIR="local/certificados"     # dentro del proyecto: git tiene que ignorarla
WIZARD_PKI_PUBLIC_SUBDIR="publico"
WIZARD_TLS_CERT_NAME="certificado.pem"
WIZARD_TLS_KEY_NAME="clave.pem"
WIZARD_TLS_CA_NAME="ca_interna"
```

## `letsencrypt`

El certificado del dominio de Let's Encrypt, pedido y renovado por certbot en un contenedor efímero. `tls` lo ofrece en su menú si este paso está en la lista; este paso pregunta lo que hace falta y lo instala con `tls_install`. Necesita `tls` y `compose` (va después de `tls`) y las órdenes `docker` y `flock`. Sigue a `tls` (`wizard_follows tls`): `./env.sh tls` ejecuta también este paso, así que elegir Let's Encrypt en el menú basta para pedir el certificado.

| Papel | Tipo | Notas |
|---|---|---|
| `LETSENCRYPT_EMAIL` | `email` | Correo de contacto. Propone `admin@` del dominio |
| `LETSENCRYPT_STAGING` | `boolean` | Entorno de pruebas: sus certificados no los aceptan los navegadores |

Sin enlazar, los dos se preguntan cada vez que se pide el certificado y no se guardan, como en los samples; su clave de respuesta es entonces el nombre del papel.

| Ajuste | Por defecto | Qué es |
|---|---|---|
| `WIZARD_LETSENCRYPT_IMAGE` | `certbot/certbot:v5.8.0@sha256:f70ad0ad…` | Imagen de certbot, fijada por su resumen. Sin `@sha256:`, `preflight` avisa |
| `WIZARD_LETSENCRYPT_VOLUME` | `certbot-data` | Volumen de Docker con la cuenta y los certificados de Let's Encrypt |
| `WIZARD_LETSENCRYPT_WEBROOT_VOLUME` | `acme-webroot` | Volumen del compose que el proxy sirve en `/.well-known/acme-challenge/` |
| `WIZARD_LETSENCRYPT_PROXY_SERVICE` | `proxy` | Servicio del compose del proxy |

**Flujo.**

- Solo si el modo de `tls` es `letsencrypt`; si no, no pregunta nada («No hace falta»).
- Avisos: el dominio tiene que resolver al equipo en el DNS público y el puerto 80 ser accesible desde Internet; si HTTP se publica en otro puerto, que algo delante lo redirija.
- Correo de contacto y entorno de pruebas.
- Al guardar:
  - **Validación**: por el proxy (webroot) si el servicio del proxy está en marcha; si no, certbot atiende él mismo el puerto de `PORT_HTTP` (`-p PORT_HTTP:80`). El volumen del webroot se busca por las etiquetas de Compose del proyecto y del volumen; si no existe o hay más de uno, para.
  - Si se pide el real y había uno de pruebas (`acme-staging` en su `renewal/<dominio>.conf`), se borra antes con `certbot delete`.
  - `certbot certonly … --cert-name <dominio> --keep-until-expiring`: no pide otro mientras el de ahora siga valiendo.
  - El par se lee del volumen con un contenedor sin red ni capacidades que no monta nada del equipo (`--network none --cap-drop ALL`, volumen de solo lectura). Si no se puede leer entero, o la clave no es la del certificado, se queda el que había.
  - Se instala solo si ha cambiado (`tls_install`, que marca `tls-cert`), con la copia de lo sustituido y los permisos de la carpeta pública.
- Si Let's Encrypt falla, el asistente para: el certificado de antes sigue en su sitio y el `.env` no se escribe.
- Solo corre al aplicar o al renovar, con el bloqueo de la ejecución: nunca hay dos peticiones a la vez.

**`renew`**: nada si el certificado instalado no es de Let's Encrypt (lo dice su fichero de origen). Si lo es, `certbot renew` con el mismo método de validación; si el certificado cambia, lo instala y marca `tls-cert`.

**`check`**: avisa si el certificado instalado es del entorno de pruebas.

```bash
# En env.sh, con los nombres de un compose que ya existe:
WIZARD_LETSENCRYPT_VOLUME="portal-certbot"
WIZARD_LETSENCRYPT_WEBROOT_VOLUME="acme"
WIZARD_LETSENCRYPT_PROXY_SERVICE="nginx"
```

## `mtls`

Un servicio que exige certificado de cliente (mTLS) en un puerto propio. Necesita `pki` y va después.

| Papel | Tipo | Notas |
|---|---|---|
| `MTLS_ENABLED` | `boolean` | **Obligatorio.** La decisión |
| `MTLS_PORT` | `publish` | Desactivado, queda en `127.0.0.1:<puerto>`; al activarlo se vuelve a publicar |
| `MTLS_CLIENT_FINGERPRINTS` | calculado | Huellas SHA-256 admitidas (minúsculas, sin `:`), separadas por `WIZARD_MTLS_FINGERPRINT_SEPARATOR` |

| Ajuste | Por defecto | Qué es |
|---|---|---|
| `WIZARD_MTLS_CLIENT_DAYS` | 365 | Vigencia del certificado de cliente |
| `WIZARD_MTLS_CLIENT_NAME` | `client` | Nombre de sus ficheros en la carpeta de clientes |
| `WIZARD_MTLS_CA_NAME` | `clients` | La CA de clientes. Nunca la de `tls`: lo que firma esa CA serviría para entrar como cliente |
| `WIZARD_MTLS_FINGERPRINT_SEPARATOR` | `;` | Un signo |

Ficheros en la PKI: `ca/<CA>.crt` y `.key` (la CA de clientes; se crea aunque mTLS esté desactivado, para que un truststore pueda confiar ya en ella), `ca/<CA>_extra.crt` (la CA adicional, si la hay), `clients/<nombre>.crt` y `.key`, y `clients/<nombre>.p12` con su contraseña en `clients/<nombre>.p12.pass`, todos 600.

**Flujo** (`sample-sensia/env.sh:457-526`).

- «¿Exigir certificado de cliente?», con lo actual por defecto. Si no: `MTLS_PORT` pasa a `127.0.0.1` y la lista de huellas no se toca.
- Si sí: el puerto y el certificado de cliente.
  - Si hay uno que firmó la CA de clientes de ahora y le quedan más de `WIZARD_PKI_RENEW_DAYS` días, «¿Reutilizarlo?» (sí, por defecto).
  - Si no se reutiliza, pide el nombre (CN) y, al guardar, emite otro con su `.p12` y una contraseña nueva (pasa a `openssl` por el entorno). La huella del sustituido sale de la lista y entra la nueva; las demás se conservan en su orden.
  - Si falta el `.p12` o su contraseña, se vuelven a generar con el certificado de ahora.
- CA adicional que emite certificados de cliente (la del organismo): un fichero PEM, que se copia a `ca/<CA>_extra.crt`. Vacío mantiene la que hubiera; para quitarla se borra el fichero.
- Aviso final: dónde están el `.p12` y su contraseña, y que se entreguen por canales distintos.

**Claves de respuesta propias:**

| Clave | Valores | Si falta |
|---|---|---|
| `MTLS_CLIENT_REUSE` | `s` o `n` | `s` |
| `MTLS_CLIENT_CN` | nombre del cliente | El CN del certificado de ahora |
| `MTLS_EXTRA_CA` | fichero PEM | Se mantiene la CA adicional que haya |

**`check`**, si está activado: existe la CA de clientes, el certificado de cliente lo firmó ella y su huella está en la lista (si está enlazada). Avisa si falta el `.p12`. Desactivado, avisa si el puerto se publica fuera del equipo.

```bash
# Con los nombres de sample-sensia:
# @role=MTLS_ENABLED
REQUIRE_MTLS=false
# @role=MTLS_PORT
PORT_WS_MTLS=8443
# @role=MTLS_CLIENT_FINGERPRINTS
AUTH_CERT_WHITELIST=
```

## `java-keystore`

Los almacenes PKCS12 de un servicio Java: el keystore con el certificado del dominio (con su cadena) y su clave, y el truststore con las CA de las que se aceptan certificados de cliente. No pregunta nada. Necesita `pki` y `tls`, va después de `tls`, `letsencrypt` y `mtls`, y los sigue (`wizard_follows tls letsencrypt mtls`): `./env.sh tls`, `./env.sh letsencrypt` y `./env.sh mtls` rehacen también los almacenes, si ha cambiado lo que llevan.

| Papel | Tipo | Notas |
|---|---|---|
| `KEYSTORE_PASSWORD` | secreto | **Obligatorio.** Propone `@generate=hex(16)` |
| `TRUSTSTORE_PASSWORD` | secreto | **Obligatorio.** Propone `@generate=hex(16)` |

| Ajuste | Por defecto | Qué es |
|---|---|---|
| `WIZARD_JAVA_KEYSTORE_DIR` | — | **Obligatorio.** Carpeta de la PKI de los almacenes (la del servicio) |
| `WIZARD_JAVA_KEYSTORE_FILE` | `keystore.p12` | |
| `WIZARD_JAVA_TRUSTSTORE_FILE` | `truststore.p12` | |
| `WIZARD_JAVA_KEYSTORE_ALIAS` | `server` | Alias del certificado en el keystore |
| `WIZARD_JAVA_TRUSTSTORE_CAS` | vacío | Nombres de las CA de la PKI en las que confiar, separados por blancos. Vacío: la CA de clientes de `mtls` y su CA adicional, si la hay |

- Las contraseñas tienen que tener valor (con `@generate` en el esquema, o escritas en el `.env`); si no, el asistente para en el resumen, antes de guardar nada.
- El truststore se hace con `openssl pkcs12 -jdktrust anyExtendedKeyUsage` (OpenSSL 3.2 o posterior) y, si no lo tiene, con `keytool`. Si no hay ninguno de los dos, `preflight` para.
- **Solo se reescriben si cambia su origen**: junto a cada almacén, `<almacén>.source` guarda el resumen SHA-256 de lo que lleva (certificado, clave y alias; o las CA). Se rehace si cambia ese resumen o si el almacén no se abre con su contraseña (al regenerarla, por ejemplo). Ese fichero no lleva nada derivado de la contraseña.
- Las contraseñas pasan a `openssl` y a `keytool` por el entorno, nunca por la línea de órdenes.
- Cuando reescribe un almacén marca `java-keystore` (`wizard_mark_changed`): un paso del proyecto puede reiniciar el servicio.
- **`renew`**: rehace el keystore si `tls-cert` está marcado (un certificado renovado).
- **`check`**: los dos almacenes existen, se abren con su contraseña y están al día con su origen; si no (un certificado cambiado a mano, por ejemplo), dice que se ejecute `./env.sh java-keystore`.

```bash
# En env.sh (sample-sensia guarda los almacenes de backend-ws en pki/ws):
WIZARD_JAVA_KEYSTORE_DIR="ws"
WIZARD_JAVA_KEYSTORE_ALIAS="jetty"
WIZARD_MTLS_CA_NAME="ca_clientes"
```

## `gpu`

La aceleración que recibe un contenedor (un modelo local, por ejemplo).

| Papel | Tipo | Notas |
|---|---|---|
| `GPU_ACCELERATION` | `enum(cpu, nvidia, rocm, vulkan)` | **Obligatorio** |
| `VIDEO_GID` | `number`, calculado | Grupo `video` del equipo; vacío si no existe |
| `RENDER_GID` | `number`, calculado | Grupo `render` del equipo; vacío si no existe |

| Ajuste | Por defecto | Qué es |
|---|---|---|
| `WIZARD_GPU_DEVICES_DIR` | `/dev` | Dónde se buscan `kfd` y `dri` |

- Propone lo elegido antes o, en una instalación nueva, lo detectado; `nvidia` solo si está disponible (`sample-plusvalias/env.sh:646-660`).
- Rechaza `nvidia` sin `nvidia-smi` o sin el NVIDIA Container Toolkit (el runtime `nvidia` de Docker), y `rocm` y `vulkan` sin los grupos `video` y `render`. Que falten `kfd` o `dri` solo es un aviso.
- Los grupos se leen con `getent` (`sample-minerva/env.sh:568-573`).
- **`check`**: lo mismo, y que los grupos guardados sean los del equipo.

| Función | Qué hace |
|---|---|
| `gpu_detect` | Imprime lo que tiene el equipo: `nvidia`, `rocm` (hay `kfd`), `vulkan` (hay `dri`) o `cpu` |
| `gpu_has_nvidia` | ¿`nvidia-smi` ve una GPU y Docker tiene el runtime `nvidia`? |

```bash
# Con los nombres de sample-plusvalias, y el compose de cada aceleración:
# @role=GPU_ACCELERATION
PLUSVALIA_ACELERACION=cpu
# @role=VIDEO_GID
PLUSVALIA_GID_VIDEO=
# @role=RENDER_GID
PLUSVALIA_GID_RENDER=
```

```bash
# setup/model.sh
wizard_requires gpu compose
wizard_after gpu

model_ask() {
  compose_files_set docker-compose.yml "backend-llm/local/$GPU_ACCELERATION.yml"
}
```

## Recarga tras renovar

Recargar el proxy o reiniciar un servicio cuando cambia un certificado es propio de cada proyecto. Se hace en un paso del proyecto que mira las marcas de los módulos: `tls-cert` (el certificado del dominio ha cambiado: lo marcan `tls` y `letsencrypt`) y `java-keystore` (se ha reescrito un almacén de Java). Va después de los pasos que marcan y los sigue (`wizard_follows`), y con `compose` en la lista.

```bash
# setup/reload.sh (como sample-sensia/certbot.sh:150-176)
wizard_step_title "Recarga de servicios"
wizard_requires compose
wizard_after tls letsencrypt java-keystore
wizard_follows tls letsencrypt java-keystore

_reload_services() {
  if wizard_is_changed tls-cert && compose_service_running proxy; then
    wizard_info "Recargando nginx con el certificado nuevo…"
    compose_run exec -T proxy nginx -s reload
  fi
  if wizard_is_changed java-keystore && compose_service_running backend-ws; then
    wizard_info "Reiniciando backend-ws para que cargue el keystore nuevo…"
    compose_run restart backend-ws
  fi
}

reload_apply() { _reload_services; }
reload_renew() { _reload_services; }
```

Con `reload` en `wizard_steps` (`… tls letsencrypt java-keystore reload compose`), `./env.sh renew` desde cron renueva, rehace el keystore y recarga solo lo que ha cambiado; y `./env.sh tls`, gracias a `wizard_follows`, pide el certificado, rehace el keystore y recarga lo mismo. La demo lleva una versión con solo el proxy (`examples/demo/setup/reload.sh`).

## Sustituir un módulo

Un fichero `setup/<módulo>.sh` tiene prioridad sobre el de wizard. Si no hay `setup/<módulo>.roles`, se siguen usando los papeles del módulo. Así un proyecto puede copiar un módulo y adaptarlo, a cambio de mantener esa copia.
