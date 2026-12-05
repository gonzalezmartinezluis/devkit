# Changelog

Todos los cambios relevantes de wizard. El formato sigue [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y las versiones, [Semantic Versioning](https://semver.org/lang/es/).

## [0.6.0] - 2026-12-05

Paridad con SensIA.

### Añadido

- `examples/parity-sensia/`: el asistente de SensIA montado con wizard, con las 37 variables del original, sus nombres y su orden, las carpetas y nombres de su PKI, cuatro pasos propios (certificados internos del gRPC, administrador inicial, variables de trazas y recarga de servicios) y dos ficheros de respuestas.
- `tests/parity-sensia.bats`: pruebas de extremo a extremo que comparan el `.env` con el `env.sh` original.
- `docs/parity.md`: correspondencia variable a variable y paso a paso con SensIA, con cada diferencia.

### Cambiado

- `ENV` es un nombre de variable válido en el esquema (D66).

## [0.5.1] - 2026-12-04

Pasos que dependen de otro en las ejecuciones parciales.

### Añadido

- Declaración de paso `wizard_follows PASO…`: si una ejecución parcial pide alguno de esos pasos, este se ejecuta también, en el orden de `wizard_steps`. Es transitiva; los pasos que no están en la lista se ignoran; en una ejecución completa no cambia nada. Al empezar, un aviso dice qué pasos se han añadido y por qué.

### Cambiado

- `letsencrypt` sigue a `tls`: `./env.sh tls` pide el certificado de Let's Encrypt si se elige en el menú.
- `java-keystore` sigue a `tls`, `letsencrypt` y `mtls`: `./env.sh tls` rehace el keystore con el certificado nuevo, y `./env.sh mtls` el truststore si cambian las CA de clientes.
- `tls_check` propone `./env.sh tls` también cuando el modo guardado es Let's Encrypt, y la nota del certificado de pruebas, `./env.sh letsencrypt`.
- La ayuda dice que `./env.sh <paso>…` ejecuta también los pasos que dependen de los pedidos.
- El paso `reload` de la demo sigue a `tls` y `letsencrypt`: `./env.sh tls` recarga el proxy si cambia el certificado.

## [0.5.0] - 2026-12-04

Let's Encrypt, mTLS, almacenes de Java y GPU.

### Añadido

- Módulo `letsencrypt`: pide el certificado del dominio a Let's Encrypt con certbot en un contenedor efímero (imagen fijada por resumen), por el proxy (webroot) si está en marcha o por el puerto de `PORT_HTTP` si no. Descarta el certificado de pruebas al pedir el real, lee el par del volumen con un contenedor sin red ni capacidades y lo instala solo si ha cambiado. `renew` lo renueva y marca `tls-cert`. Correo y entorno de pruebas, como papeles que se preguntan cada vez si no se enlazan.
- Módulo `mtls`: CA de clientes (creada aunque mTLS esté desactivado), primer certificado de cliente con su `.p12` y la contraseña en un fichero aparte, reutilización tras preguntar, lista de huellas que se actualiza al sustituirlo, CA adicional del organismo y puerto en `127.0.0.1` cuando se desactiva.
- Módulo `java-keystore`: keystore con el certificado del dominio y truststore con las CA de clientes, con `openssl pkcs12 -jdktrust` o, sin él, con `keytool`. Solo se reescriben si cambia su origen o no se abren con su contraseña; `renew` rehace el keystore si cambió el certificado. Marca `java-keystore`.
- Módulo `gpu`: `cpu`, `nvidia`, `rocm` o `vulkan`, con lo detectado o lo elegido antes como propuesta; rechaza NVIDIA sin el NVIDIA Container Toolkit y ROCm o Vulkan sin los grupos `video` y `render`, que guarda. Funciones `gpu_detect` y `gpu_has_nvidia`.
- `compose_run`: ejecuta `docker compose` con el `.env`, los perfiles y los ficheros del proyecto, para los pasos propios (recargar el proxy, reiniciar un servicio).
- `docs/modules.md`: los cuatro módulos y el ejemplo de recarga tras renovar.
- La demo usa `letsencrypt` y un paso propio que recarga el proxy cuando cambia el certificado.

### Cambiado

- `tls_check` falla si `TLS_MODE` (enlazado) no coincide con el origen del certificado instalado, y dice qué ejecutar.

## [0.4.0] - 2026-12-04

PKI y certificado HTTPS: autofirmado y propio.

### Añadido

- Módulo `pki`: la carpeta de los certificados (`WIZARD_PKI_DIR`, por defecto `../pki`) con sus carpetas `ca/`, `public/` y `clients/`, sus permisos y su grupo, que se guarda en `CERTS_GID` y nunca puede ser el de root. Si cae dentro del proyecto, git tiene que ignorarla. Lo sustituido se copia a `.backup/<fecha>/`, con la rotación de `WIZARD_BACKUPS`. Funciones de ayuda: `pki_path`, `pki_dir_ensure`, `pki_ca_ensure`, `pki_issue`, `pki_is_current`, `pki_install_files`, `pki_publish_ca`, `pki_validate_pair`, `pki_fingerprint` y `pki_days_left`. Su comprobación vigila permisos, grupo y la caducidad de todos los certificados de la carpeta.
- Módulo `tls`: el certificado HTTPS del dominio, autofirmado por una CA interna o propio del organismo, con el modo actual propuesto por defecto. Un certificado autofirmado que sigue valiendo se mantiene; uno propio se valida antes de copiarlo y, si no vale, se vuelve al menú. Fichero de origen junto al certificado. `renew` reemite el autofirmado cuando caduca pronto y marca `tls-cert`. Función de ayuda `tls_install`.
- La demo usa `pki` y `tls`, con la PKI dentro de la demo e ignorada por git.
- `README.snippet.md`: preparación del grupo y de la carpeta de los certificados, certificado HTTPS, importar la CA interna y renovación con cron.

## [0.3.0] - 2026-12-04

Los primeros módulos, sin PKI.

### Añadido

- Módulo `domain`: dominio, puertos HTTP y HTTPS publicados y dirección pública calculada, que se respeta si se cambió a mano. Función de ayuda `domain_url`.
- Módulo `mail`: modos `none`, `smtp`, `relay` y `oauth2`; OAuth2 con Microsoft 365, Google Workspace u otro proveedor. Solo se ofrecen los modos cuyos papeles ha enlazado el proyecto. Al cambiar de modo se vacía lo que ya no aplica.
- Módulo `compose`: requisitos de Docker y Compose, versión mínima (`WIZARD_COMPOSE_MIN_DOCKER`), `compose_profile_enable`, `compose_profile_disable`, `compose_profile_has`, `compose_files_set` y `compose_service_running`. Su comprobación valida el compose con el `.env` y falla con variables sin definir o que no están en el esquema.
- Módulo `observability`: la decisión en un papel, en un perfil de Compose o en ambos; grupo del socket de Docker; puerto y contraseña de Grafana.
- `wizard_ask --options LISTA`: limita el menú de un `enum` a esos valores, en ese orden.
- `docs/modules.md`.
- La demo usa los cuatro módulos, con nombres propios en sus variables, y trae un `docker-compose.yml` de pega.

## [0.2.0] - 2026-12-04

El asistente: pasos, ciclo de una ejecución y línea de órdenes completa. Todavía sin módulos.

### Añadido

- Pasos: ficheros `<nombre>.sh` en `setup/` o entre los módulos, con las funciones `_preflight`, `_ask`, `_summary`, `_apply`, `_check` y `_renew`, y las declaraciones `wizard_step_title`, `wizard_requires`, `wizard_after` y `wizard_needs_command`.
- El asistente en dos fases: preguntas, secretos, validación y resumen en memoria; tras confirmar, aplicación bajo bloqueo, escritura del `.env` y comprobaciones. Aviso final con los secretos generados, las notas y el siguiente paso.
- API de los pasos: `wizard_ask`, `wizard_prompt`, `wizard_confirm`, `wizard_set`, `wizard_clear`, `wizard_previous`, `wizard_is_new_install`, `wizard_is_partial`, `wizard_is_interactive`, `wizard_has_step`, `wizard_role_bound`, `wizard_var_name`, `wizard_was_regenerated`, `wizard_mark_changed`, `wizard_is_changed`, `wizard_install_file`, `wizard_path_in_repo`, `wizard_summary_line`, `wizard_note` y `wizard_next_step`.
- El paso `vars`, que pregunta las variables `@ask` por secciones.
- Sin preguntas: `--yes` y `--answers FICHERO`, con los errores acumulados. `--dry-run`. `--regenerate[=VAR,…]`.
- Ejecución parcial: `./env.sh <paso>…`.
- `./env.sh renew` y `./env.sh scaffold <módulo>…`.
- Migraciones en `setup/migrations.sh`: `wizard_renamed` y `wizard_retired`.
- `check` completo: requisitos y comprobaciones de cada paso, y claves retiradas que quedan en el `.env`.
- `install.sh`, `templates/project/` y `examples/demo/`.
- Errores inesperados con fichero y línea; interrupción con código 130; temporales borrados al salir.

### Cambiado

- `./env.sh` sin orden ejecuta el asistente (en 0.1.0 terminaba con código 2).
- La ayuda lista los pasos con su título, todas las órdenes y todas las opciones.
- Un esquema con variables `@ask` exige el paso `vars` en `wizard_steps`.
- Cada paso de `wizard_steps` necesita su fichero `.sh`.

## [0.1.0] - 2026-12-04

Primera pieza: esquema, `.env` y secretos. Todavía sin asistente interactivo, pasos ni módulos.

### Añadido

- `.env.schema`: subconjunto estricto de @env-spec leído línea a línea con bash; cabecera, secciones, comentarios libres, diez tipos (`string`, `number`, `boolean`, `port`, `publish`, `domain`, `url`, `email`, `timezone`, `enum`) y los decoradores `@required`, `@optional`, `@sensitive`, `@example`, `@ask`, `@generate`, `@regenerate`, `@computed`, `@role` y `@values`. Todos los errores se listan con `fichero:línea`.
- Papeles: ficheros `<módulo>.roles` (en `setup/` del proyecto o en `modules/` de wizard), enlace con `@role` y sus comprobaciones. En el código, las variables enlazadas se llaman como el papel; en los ficheros, como diga el proyecto.
- `@values`: una variable propia `boolean` o `enum` guarda en el `.env` un valor distinto del que usa el código.
- Lectura y escritura del `.env`: orden y secciones del esquema, `KEY='valor'`, vacíos respetados, claves desconocidas conservadas al final, escritura atómica, permisos `WIZARD_ENV_MODE`, copia `.env.bak.<fecha>` con rotación (`WIZARD_BACKUPS`) y rechazo de comillas simples y saltos de línea.
- Generadores de secretos: `hex`, `base64`, `urlsafe`, `password`, `digits` y `readable`; `wizard_generate KIND N`. Una sola fuente de aleatoriedad (`openssl rand`), nombrada en una única función del núcleo.
- Órdenes `check` (esquema, `.env.example` y `.env`), `example` (determinista, 644), `list`, `version` y `help`; opción `--no-color`.
- `version` comprueba la copia contra `MANIFEST.sha256` si existe: ficheros modificados, ausentes o que no están en el manifiesto.
- `check` avisa de las variables del esquema que además están exportadas en el entorno de quien lo ejecuta.
- El tipo `timezone` admite `UTC` además de `Región/Ciudad`.
- La librería solo usa bash, coreutils, `grep`, `sed` y `openssl`.
- Ajustes `WIZARD_ENV_FILE`, `WIZARD_SCHEMA`, `WIZARD_EXAMPLE`, `WIZARD_SETUP_DIR`, `WIZARD_BACKUPS` y `WIZARD_ENV_MODE`.
- Pruebas con bats-core y `tests/run.sh` (ShellCheck y bats).
