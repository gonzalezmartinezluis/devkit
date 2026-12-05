# Decisiones

Decisiones tomadas durante la construcción que no estaban escritas en la especificación (`build-prompt.md`). Cada una: contexto, opciones y decisión. Las más recientes, al final.

## Iteración 1 · Esquema, `.env` y secretos

### D1. Comentarios libres en el esquema

- **Contexto.** A5 define cabecera, sección y variable, pero no dice qué pasa con un bloque de comentarios separado por una línea en blanco de cualquier variable (por ejemplo, una explicación bajo el título de una sección). @env-spec los permite.
- **Opciones.** (a) Permitirlos y copiarlos a `.env.example`. (b) Error siempre. (c) Permitirlos e ignorarlos.
- **Decisión.** (a), elegida por Luis. Se admiten en cualquier punto tras la cabecera y pasan al ejemplo en su sitio. Si llevan un decorador es un error: casi siempre es una línea en blanco puesta por descuido entre los decoradores y su variable, que de otro modo se perderían en silencio.

### D2. La cabecera es opcional y no lleva líneas en blanco

- **Contexto.** A5: «comentarios hasta el primer divisor `# ---`». En @env-spec la cabecera termina también con una línea en blanco.
- **Opciones.** (a) Obligatoria. (b) Opcional: es cabecera el primer bloque de comentarios si lo cierra `# ---`.
- **Decisión.** (b). Un bloque inicial sin divisor es un comentario libre. El divisor en cualquier otro sitio es un error. Los ficheros de papeles no tienen cabecera: en ellos el divisor siempre es un error.

### D3. `@generate` exige `@sensitive`

- **Contexto.** A3 define el secreto como «variable `@sensitive`; puede llevar `@generate`», y A11 solo prevé el texto «Secreto: lo genera ./env.sh». No dice si puede generarse algo que no sea secreto.
- **Opciones.** (a) `@generate` implica `@sensitive`. (b) Exigir los dos. (c) Admitir generadas no secretas.
- **Decisión.** (b): nada implícito, y el esquema sigue significando lo mismo para quien lo lea con otra herramienta de @env-spec. Si hace falta, se puede relajar sin romper ningún esquema. En una variable con `@role`, el papel tiene que ser secreto.
- **Confirmada por Luis** tras revisar el caso en contra: en Minerva, `REVERB_APP_ID` y `REVERB_APP_KEY` se generan y no son secretos (`sample-minerva/env.sh:426-427`). En `parity-minerva` llevarán `@sensitive` y el ejemplo dirá «Secreto: lo genera ./env.sh»: la etiqueta es inexacta, el comportamiento es el mismo. Pesa más que olvidar `@sensitive` en un secreto de verdad no pueda ocurrir.

### D4. Otras reglas de coherencia añadidas

- `@generate` y `@computed` son incompatibles: una la rellena el núcleo y la otra un paso.
- `@regenerate` solo vale `never` y solo junto a `@generate`.
- Un decorador repetido en la misma variable es un error.
- Los decoradores sin valor admiten `@x=true` (así los escribe @env-spec); cualquier otro valor es un error.
- Una línea de decoradores admite un comentario final (`# @ask  # nota`), como en @env-spec.
- El valor por defecto no puede llevar una comilla simple: no podría escribirse en el `.env`.

### D5. Una variable no puede llamarse como un papel que no es el suyo

- **Contexto.** A5 da por error «una variable propia que se llama igual que un papel de un módulo de la lista sin estar enlazada a él». Queda el caso de una variable enlazada al papel X que se llama como el papel Y.
- **Decisión.** También es un error. En el código, un nombre de papel significa siempre ese papel; permitirlo haría que `MAIL_HOST` fuera una cosa en el `.env` y otra en el código.

### D6. Detalle de los tipos

- `number`: hasta 15 cifras, con signo opcional; los ceros a la izquierda se leen en decimal.
- `publish`: `puerto` o `IPv4:puerto`. Sin IPv6 ni rangos: ningún sample los usa.
- `domain`: admite nombres de una sola etiqueta (`localhost`), como los samples.
- `email`: antes de la `@` vale cualquier carácter ASCII que no sea un blanco ni otra `@` (como en `sample-sensia/env.sh:574`: las direcciones reales llevan `+`, `'`, `!`…); después, un dominio con al menos dos etiquetas.
- `timezone`: `UTC` o `Región/Ciudad` (hasta tres niveles). Ver D15.
- `enum`: los valores son letras, cifras y `_ . : / @ + -`. Deja fuera espacios, comas y comillas para que la lista se pueda leer sin ambigüedad.
- `@generate`: tamaño entre 1 y 1024.
- Toda validación se hace con `LC_ALL=C`: los rangos como `[a-z]` dependen de la configuración regional y un correo «solo ASCII» no puede depender del servidor.

### D7. Los errores del esquema se acumulan

- **Contexto.** A11 pide que `check` falle «con la lista completa».
- **Decisión.** El analizador no se detiene en el primer error: los apunta todos y cualquier orden que necesite el esquema (`list`, `example`, `check`) los lista antes de terminar con código 1. Un error que no tiene línea (falta enlazar un papel obligatorio) se escribe `fichero: mensaje`.

### D8. Lectura del `.env`

- **Contexto.** A7 dice qué claves se cargan, no cómo se lee un fichero que alguien ha podido tocar a mano.
- **Decisión.** Se aceptan las tres formas de valor del esquema (sin comillas, simples, dobles). Si una clave está repetida vale la última, como en los samples. Las líneas que no son `CLAVE=valor` (comentarios, `export …`) se descartan. Las claves desconocidas se guardan como línea completa y se reescriben tal cual. Un valor con las comillas mal cerradas es un problema en `check`.
- Un valor guardado que `@values` no conoce se carga tal cual: así la validación señala la variable en lugar de perder el dato.
- Con `@values(a="", …)`, un valor vacío en el fichero significa `a`. Sin esa correspondencia, vacío es vacío.

### D9. Formato de `.env.example`

- Cada elemento (sección, comentario libre, variable) va precedido de una línea en blanco.
- Los valores van sin comillas si solo llevan `[A-Za-z0-9_.,:/@%+=-]`; si no, entre comillas simples. Así el ejemplo se lee como los de los samples y sigue siendo un fichero de respuestas válido.
- Además de los textos de A11, cada tipo abierto tiene el suyo (`# Puerto: de 1 a 65535`, `# Nombre de dominio`…) y `number` con un solo límite dice «mayor o igual que» o «menor o igual que».
- Con `@values`, la línea de valores enseña el guardado y el canónico: `# Valores: 1 (true), 0 (false)`.
- `@sensitive @computed` se describe como «Secreto: lo calcula ./env.sh».
- Si el fichero ya coincide, no se reescribe.

### D10. Papeles: dónde se buscan y qué admite su fichero

- El fichero `<paso>.roles` se busca en `setup/` del proyecto y después en `modules/` de wizard, igual que A6 hace con el `.sh`: quien sustituye un módulo copiándolo a `setup/` se lleva también sus papeles. Un paso sin fichero de papeles no declara ninguno.
- Un fichero de papeles admite `@type`, `@sensitive`, `@computed`, `@required`, `@generate` y `@example`. El resto de decoradores es un error.
- Un nombre de papel no puede repetirse entre los módulos de la lista.

### D11. Órdenes disponibles en 0.1.0

- **Contexto.** La iteración 1 pide `list`, `example`, `version`, `help` y parte de `check`, pero `cli` es núcleo de la iteración 2.
- **Decisión.** `core/cli.sh` nace ya con el despacho mínimo de esas órdenes y `--no-color`; la iteración 2 lo completa. Ejecutar `./env.sh` sin orden termina con código 2 y explica que el asistente llega en la 0.2.0. La ayuda solo lista lo que existe; los títulos de los pasos llegan con los pasos.
- `version` comprueba la copia si existe `MANIFEST.sha256` junto a `wizard.sh`. El formato está en D17.

### D12. Las tablas se alinean contando caracteres, no bytes

- **Contexto.** Los servidores suelen tener `LANG=C`, donde bash cuenta bytes y «SECCIÓN» descuadra la tabla de `list`.
- **Decisión.** El ancho se calcula quitando los bytes de continuación de UTF-8, con cualquier configuración regional.

### D13. Limitación conocida: variables exportadas en el entorno

- **Contexto.** A6 fija que cada variable es una global de bash con su nombre. Si quien ejecuta `env.sh` tiene exportada en su entorno una variable con el mismo nombre que una del esquema, bash la mantiene exportada con el valor del asistente, y los programas que wizard lance la verán.
- **Opciones.** (a) Rechazarlo al arrancar. (b) Avisar. (c) No hacer nada.
- **Decisión.** (b), elegida por Luis. `_wizard_schema_warn_exported` avisa de cada caso, con el nombre que la variable tiene en el código (el papel, si está enlazada) y la forma de evitarlo (`env -u NOMBRE ./env.sh …`). Nunca muestra valores. En 0.1.0 la llama `check`; en la iteración 2 la llamará también el ciclo, en el paso 4 de A7, antes de preguntar nada. Los valores por defecto del esquema sustituyen siempre a lo heredado del entorno (hay prueba).

### D14. Pruebas

- Sin bibliotecas auxiliares de bats: `tests/test_helper.bash` trae las pocas aserciones que hacen falta.
- Cada prueba crea un proyecto en un directorio temporal y lanza un `env.sh` real o un fragmento bajo `set -Eeuo pipefail` con la librería cargada, que es como se ejecuta en producción.
- Las excepciones de ShellCheck propias de las pruebas están en `tests/.shellcheckrc`, cada una con su motivo. En `lib/` hay dos, comentadas donde están.
- El directorio de zonas horarias se puede cambiar en las pruebas con la variable interna `_WIZARD_ZONEINFO_DIR`.

### D15. `UTC` es una zona horaria válida

- **Contexto.** A5 decía «`Región/Ciudad`», que deja fuera `UTC`, lo más habitual en un contenedor.
- **Opciones.** (a) Solo `Región/Ciudad` (`Etc/UTC`). (b) Añadir `UTC`. (c) Admitir cualquier nombre de la base de zonas del equipo (`CET`, `GMT`, `Japan`…).
- **Decisión.** (b), pedida por Luis («lo más lógico y genérico»). `UTC` vale siempre, haya o no base de zonas en el equipo, porque no necesita datos de zona. No se ha ido a (c): los nombres de una sola palabra son alias antiguos que no todos los lenguajes aceptan, y sin base de zonas no habría forma de distinguirlos de una errata, así que el mismo esquema sería válido en un equipo y no en otro. `UTC` y `Región/Ciudad` son los dos formatos que entienden por igual `TZ`, PHP, Python y Java.

### D16. El núcleo hace las acciones generales y nombra cada herramienta en un solo sitio

- **Contexto.** A2.3 decía que `lib/core/` «no sabe nada de […] OpenSSL», pero A8 pone `openssl rand` como fuente de los secretos y A4 coloca `secrets` en el núcleo. Las dos cosas no podían cumplirse a la vez.
- **Criterio de Luis.** El núcleo tiene las acciones generales; si para una de ellas usa OpenSSL u otra herramienta, ese uso se unifica.
- **Decisión.** Generar un secreto es una acción general y se queda en el núcleo. Lo que el núcleo no conoce son las tecnologías que se despliegan (Docker, Compose, nginx, certificados, Java). Para sus acciones usa solo las herramientas de A2.1, y cada herramienta externa que no sea de coreutils se nombra en **una** función:
  - `openssl` aparece una sola vez en todo `lib/core/`: `_wizard_secrets_random_hex`, que devuelve N bytes aleatorios. Los seis generadores derivan de ahí con bash (la codificación base64 también), así que cambiar la fuente es tocar una línea. Hay una prueba que falla si `openssl` aparece en un segundo sitio y otra que sustituye la fuente y comprueba que la salida de los seis generadores queda determinada.
  - Se ha quitado `cmp`, que es de diffutils y no está en A2.1; la comparación de ficheros se hace con `sha256sum`. `find` (findutils) tampoco se usa en la librería.
  - Una prueba ejecuta la librería con un `PATH` que solo tiene bash, coreutils, `flock`, `grep`, `sed` y `openssl`.

### D17. Formato de `MANIFEST.sha256`

- **Contexto.** A17 pide «un `MANIFEST.sha256` de todos los ficheros copiados» y que `version` avise si algo no coincide, pero no dice cómo es el fichero. Quien lo escribe (`install.sh`, iteración 2) y quien lo lee (`version`, ya hecho) tienen que acordarlo.
- **Decisión.** Es exactamente la salida de `sha256sum`:
  - una línea por fichero: 64 cifras hexadecimales, dos espacios y la ruta;
  - rutas relativas a `vendor/wizard/`, sin `./` delante (`core/ui.sh`, `wizard.sh`, `VERSION`, `LICENSE`);
  - todos los ficheros copiados, menos el propio manifiesto;
  - ordenado por ruta con `LC_ALL=C`, para que dos instalaciones de la misma versión den el mismo fichero byte a byte.
- **Por qué este formato.** Un auditor lo comprueba sin wizard, con una orden de coreutils: `cd vendor/wizard && sha256sum --check MANIFEST.sha256`. Y el manifiesto de dos proyectos con la misma versión es idéntico, así que basta comparar un fichero.
- `./env.sh version` avisa de tres cosas: ficheros modificados, ficheros ausentes y ficheros que están en `vendor/wizard/` pero no en el manifiesto. Lo tercero no lo detecta `sha256sum --check` y es lo que delataría un fichero añadido. Es un aviso, no un error: no impide trabajar con una copia parcheada a propósito.
- **Límite.** El manifiesto detecta cambios accidentales o parches locales. No protege de quien pueda escribir en el repositorio, que puede regenerarlo; para eso está el historial de git.

### D18. Los samples no se conservan tal cual

- **Decisión de Luis.** Al final de la construcción, `docs/research/` se borra o se adapta como ejemplos. Hasta entonces no se tocan: son la referencia de la paridad (parte C).


## Iteración 2 · Pasos, ciclo y línea de órdenes

### D19. El paso de la plantilla se llama `four-eyes`, no `example`

- **Contexto.** A4 ponía en la plantilla `setup/example.sh`, pero `example` es una orden y A9 la reserva: ningún paso puede llamarse así.
- **Decisión.** La plantilla trae `setup/four-eyes.sh`, el mismo ejemplo de A6. `wizard` también queda reservado como nombre de paso: sus funciones chocarían con la API (`wizard_ask`).

### D20. `wizard_requires` solo exige presencia

- **Contexto.** A6: «debe estar en la lista». No dice si además tiene que ir antes.
- **Decisión.** Solo presencia. En el `env.sh` de A4, `observability` necesita `compose` y `compose` va el último, porque su comprobación se hace al final. El orden se pide aparte, con `wizard_after`.

### D21. Las variables `@ask` exigen el paso `vars`

- **Decisión.** Si el esquema tiene alguna `@ask` y `vars` no está en `wizard_steps`, es un error de esquema: de otro modo nadie las preguntaría y no se notaría. Además, cada paso de la lista necesita su fichero `.sh` (aunque esté vacío), salvo `vars`.

### D22. Preguntas

- **Papel sin enlazar.** `wizard_ask` también lo pregunta (sirve a `letsencrypt`, que pregunta sin guardar); su clave de respuesta es el nombre del papel. El módulo que no quiera preguntarlo lo decide con `wizard_role_bound`.
- **En pantalla, valores canónicos.** El menú de un `enum` enseña los valores del tipo y un `boolean` se pregunta como s/n, también con `@values`. Los valores del proyecto solo están en los ficheros.
- **Sí y no.** Se entienden `s`, `si`, `sí`, `y`, `yes`, `true`, `1` y `n`, `no`, `false`, `0`, tecleados o en el fichero de respuestas.
- **Entrada agotada.** Si la entrada se termina a mitad de una pregunta, la ejecución falla con código 1 en vez de quedarse esperando.
- **Cabeceras.** Solo llevan cabecera numerada los pasos que preguntan; `vars` se salta si no le queda nada. Sin preguntas no hay cabeceras.
- **Pruebas.** Las preguntas se escriben con `printf` (bash solo enseña el texto de `read -p` en un terminal) y la variable interna `_WIZARD_ASSUME_TTY=1` hace que las pruebas se traten como un terminal. Una prueba usa un terminal de verdad, con `script`.

### D23. Secretos y `--regenerate`

- Los nombres de `--regenerate=A,B` son los del proyecto, como todo lo que se escribe en la línea de órdenes.
- `--regenerate=VAR` con una variable `@regenerate=never`, que no existe o que no es generada es un error de uso (código 2) y se comprueba antes de preguntar nada. Para cambiar una `never` hay que vaciarla a mano en el `.env`.
- `wizard_was_regenerated VAR` es cierto si la variable tenía valor y se ha sustituido en esta ejecución; no lo es en una instalación nueva.
- «N conservados» cuenta las variables generadas que mantienen su valor.

### D24. Validación en dos momentos

- **Contexto.** A7 valida todo en el paso 8, antes del resumen. Pero una variable `@computed` puede depender de algo que solo existe tras aplicar (el grupo de una carpeta que crea `apply`).
- **Decisión.** En el paso 8 no se exige que una `@computed @required` tenga valor. Se vuelve a validar todo después de los `apply` y antes de escribir; si entonces falla, el `.env` no se escribe y se dice.

### D25. Comprobaciones

- En `./env.sh check`, cada `preflight` y cada `check` se ejecuta en una subshell: uno que termine con `wizard_fail` no impide ver los demás, y no pueden cambiar el estado.
- Los `check` de los pasos solo se ejecutan si hay `.env`: antes de instalar no hay nada que comprobar.
- Al final de una ejecución, si un `check` falla, el `.env` ya está guardado: se dice así y el código de salida es 1.

### D26. Bloqueo, errores e interrupciones

- El bloqueo se pone sobre el **directorio** del `.env` (un descriptor abierto con `flock -n`): no deja ningún fichero de bloqueo. Se libera al terminar el proceso.
- La trampa `ERR` ignora los fallos dentro de `$(…)`: son asunto de quien llamó. Fuera, dice fichero, línea y código, y termina con ese código.
- El mensaje de error o de cancelación dice qué pasó con el disco: «No se ha cambiado nada», «Estaba en curso el paso «x»» o «el `.env` ya estaba guardado».

### D27. Migraciones

- Los avisos («X ha pasado a llamarse Y», «X ya no se usa») se enseñan al reescribir el `.env`, no al cargarlo: `check` y `renew` cargan lo mismo y no deben repetirlos.
- Si el fichero ya tiene la clave nueva, la antigua solo se retira.
- `check` falla mientras quede en el `.env` una clave renombrada o retirada.
- Las reglas solo valen en `setup/migrations.sh` y solo para claves que ya no están en el esquema.

### D28. Ficheros

- `wizard_install_file`: modo 600 si no se dice otro. Si el destino ya tiene ese contenido no se reescribe (solo se ajustan modo y grupo). `--backup` deja `DESTINO.bak.<fecha>` con permisos 600 y la rotación de `WIZARD_BACKUPS`, igual que el `.env`. Los módulos de PKI tendrán su propia carpeta de copias (A12).
- `wizard_path_in_repo`: «dentro del proyecto» es dentro del directorio de `env.sh`, como hace Minerva (`sample-minerva/env.sh:584`). No usa git, que no está entre las herramientas del servidor. Sigue los enlaces simbólicos.

### D29. Línea de órdenes

- En una ejecución parcial los pasos se ejecutan en el orden de `wizard_steps`, se tecleen como se tecleen.
- Las opciones del asistente (`--yes`, `--answers`, `--dry-run`, `--regenerate`) con otra orden son un error de uso.
- Sin terminal y sin `--yes` ni `--answers`: código 2.
- `scaffold` solo lee el fichero de papeles del módulo: funciona aunque el esquema todavía no sea válido (lo normal al añadir un módulo) y aunque el módulo no esté aún en la lista. No copia `@required`, que en un papel significa «hay que enlazarlo».
- `help` funciona aunque los pasos no se puedan cargar.

### D30. `install.sh` y plantilla

- La copia nueva se construye aparte y se cambia por la anterior al final: si algo falla, el proyecto se queda con la que tenía. Los ficheros que ya no existen en la versión nueva desaparecen.
- Solo se copia `lib/` (más `VERSION`, `LICENSE` y el manifiesto).
- Sin `LICENSE` junto a wizard no se instala.
- Los ficheros de `templates/project/` no llevan la línea SPDX: pasan a ser del proyecto, que tiene su propia licencia.

## Iteración 3 · Módulos sin PKI

### D31. Menús con opciones filtradas: `wizard_ask --options`

- **Contexto.** A13 pide que `mail` ofrezca un modo solo si el proyecto ha enlazado sus papeles, y la API de A6 no permitía limitar el menú de un `enum`. Era la pregunta abierta de la iteración 2.
- **Opciones.** (1) Añadir `--options` a `wizard_ask`. (2) No tocar la API: el módulo imprime su menú y usa `wizard_prompt` con un `enum` construido al vuelo y luego `wizard_set`.
- **Decisión.** (1), elegida por Luis. `--options "smtp relay none"`: valores separados por blancos, en el orden del menú. Solo vale para un `enum` y solo con valores de su tipo, sin repetir; si no, `wizard_fail`. Cualquier otro valor se rechaza al preguntar y sin preguntas (error acumulado, con el motivo «debe ser uno de: …»). Si el valor actual no está entre las opciones, el menú no propone ninguna y Enter no lo acepta.
- **Textos de cada opción.** No entran en la API: el módulo los imprime encima del menú, solo si `wizard_is_interactive`. `wizard_prompt` no necesita la opción: ya admite cualquier tipo, así que un `enum(…)` construido al vuelo basta (lo usa el proveedor de OAuth2).

### D32. Lo que un módulo puede tener fuera de sus funciones

- **Contexto.** A6: fuera de las funciones, un paso solo declara título, requisitos, orden y órdenes. Pero A13 exige ajustes con valor por defecto, y `observability` necesita `compose` solo si usa un perfil.
- **Decisión.** Además de las cuatro declaraciones, un fichero de paso puede dar valor por defecto a sus ajustes (`: "${WIZARD_X:=valor}"`; `=` sin `:` cuando vacío es un valor válido, como `WIZARD_OBSERVABILITY_PROFILE`) y condicionar una declaración a un ajuste. El fichero se carga dentro de `wizard_run`, después de que `env.sh` haya fijado los ajustes. Nada más: ni estado ni constantes. Las funciones y variables internas de un paso empiezan por `_` y su nombre.

### D33. `compose` lee del núcleo la lista de claves del esquema

- **Contexto.** El `check` de `compose` tiene que saber si una variable del compose está en el esquema y cuáles del esquema no usa. La API de A6 no da esa lista.
- **Opciones.** (a) Una función pública nueva (`wizard_schema_keys`). (b) Leer, sin modificarlas, las internas `_WIZARD_VARS` y `_WIZARD_CODE`.
- **Decisión.** (b): los módulos de `lib/modules/` viajan con el núcleo, en la misma versión y con las mismas pruebas; los pasos de un proyecto no deben hacerlo. Está en un solo sitio, comentado. Si otro módulo lo necesita, se convierte en API pública. **Confirmada por Luis.**

### D34. Detalles de `domain`

- `PUBLIC_URL` se considera cambiada a mano si no está vacía y no coincide con la que saldría del dominio y el puerto que había en el `.env` al empezar. Una dirección local (`http://localhost…`, `http://127.0.0.1…`) no cuenta como elección: se sustituye, como en `sample-plusvalias/env.sh:447-453`.
- `PORT_HTTPS` no puede tener el mismo puerto que `PORT_HTTP` (se compara el puerto, sin la IP).
- Los puertos se preguntan como obligatorios: vacíos no tendrían sentido en un `publish` de Compose.
- `check` falla si el dominio está vacío.
- Sin dominio en modo sin preguntas no se calcula nada: el error ya está anotado y se enseña con los demás.

### D35. Detalles de `mail`

- Orden del menú: `smtp`, `relay`, `oauth2`, `none`, como en `sample-plusvalias/env.sh:218-221`.
- `MAIL_HOST` es de tipo `domain`, que admite también una IPv4 escrita como `10.0.0.5`.
- **Proveedor de OAuth2.** No se guarda: se deduce de la URL del testigo, como en Plusvalía. Con preguntas, en una instalación nueva se propone Microsoft 365. Sin preguntas y sin URL, `other`, que toma cada valor del fichero de respuestas: así un fichero de respuestas que sea otro `.env` funciona sin claves añadidas. Google solo se ofrece si `MAIL_OAUTH_REFRESH_TOKEN` está enlazado, porque necesita un testigo de refresco.
- **Concesión.** Si `MAIL_OAUTH_GRANT` está enlazado, Microsoft 365 guarda `client_credentials`, Google `refresh_token` y «otro» la pregunta (sin `refresh_token` si el testigo no está enlazado). Si no está enlazado, la deduce A13; con Microsoft 365 y `refresh_token` (el caso de SensIA) el ámbito se pregunta en lugar de fijar `.default`.
- **Claves de respuesta** de lo que no es papel: `MAIL_OAUTH_PROVIDER`, `MAIL_OAUTH_TENANT` y `MAIL_RELAY_STARTTLS` (`s` o `n`; si falta, lo que diga `MAIL_TLS` ahora).
- **Puerto al cambiar de modo.** Un puerto estándar (25, 465, 587) se vuelve a proponer según el modo nuevo; uno propio se mantiene. Los samples mantenían cualquiera, y pasar de SMTP a relay proponía 587.
- **Remitente.** Por defecto, el usuario si es una dirección; si no hay (relay), `noreply@` del dominio, si el proyecto usa `domain` (`sample-sensia/env.sh:677`). El nombre del remitente es obligatorio si está enlazado.
- Los consejos («el relay debe aceptar la IP…», los de Microsoft 365 y Google) y la explicación de cada opción solo se enseñan con preguntas.
- `check` falla si el modo guardado necesita papeles que ya no están enlazados o si falta algo que el modo necesita.

### D36. Detalles de `compose`

- `COMPOSE_PROFILES` y `COMPOSE_FILE` no son `@computed`: así el proyecto puede dar un `COMPOSE_FILE` por defecto en su esquema, como hace Plusvalía.
- Se pasan a `docker compose` por el entorno solo si están enlazados (`COMPOSE_FILE`, además, solo si no está vacío), junto con `--env-file` si el `.env` existe. Toda llamada pasa por una sola función, `_compose_run`.
- El paso declara `wizard_needs_command docker`: sin `docker`, ni `check` ni el asistente arrancan. Una CI que llame a `./env.sh check` necesita Docker.
- Los perfiles se normalizan al reescribirlos: sin blancos ni elementos vacíos.
- Las variables usadas salen de `docker compose config --variables` si existe; si falla, de buscar `$VAR` y `${VAR…}` con `grep -o` en los ficheros de `WIZARD_COMPOSE_SCAN_FILES`, de `COMPOSE_FILE` o los nombres por defecto de Compose (incluidos los `override`).
- La lista de variables que el compose no usa deja fuera las enlazadas a `COMPOSE_PROFILES` y `COMPOSE_FILE`, que Compose lee del entorno y no interpola.
- **Límite.** Si Compose rechaza la configuración, su mensaje se enseña tal cual, como en `sample-minerva/env.sh:864-867`. Los mensajes de Compose nombran claves, no valores, pero wizard no puede garantizarlo.

### D37. Detalles de `observability`

- `GRAFANA_PASSWORD` no se pregunta nunca: el módulo no puede saber si la variable enlazada lleva `@generate` (lo normal) o se escribe a mano. `check` falla si está activada y la contraseña está vacía.
- El socket se comprueba con `-e`, no con `-S`: vale también un enlace, y las pruebas usan un fichero.
- `DOCKER_GID` se calcula siempre (activada o no) con `stat -L`, como hace Minerva (`sample-minerva/env.sh:745-751`).
- Con perfil, `wizard_requires compose` se declara al cargar; que `COMPOSE_PROFILES` esté enlazado lo comprueba `preflight`, que también corre en `check`.
- En un fichero de respuestas, un `boolean` se escribe como en el `.env` (`true` o `false`, o los valores de `@values`); `s` y `n` son para `wizard_confirm`.

### D38. Pruebas de los módulos

- `docker` falso en `tests/fixtures/fake-docker.bash`: apunta cada llamada con las variables de Compose que recibe por el entorno y responde según variables `FAKE_DOCKER_*`. Su `config --quiet` avisa de verdad de las variables que el `--env-file` no tiene, y sin `config --variables` se lee el compose real del proyecto de prueba.
- Las pruebas de `mail` se ejecutan sobre tres proyectos: el bloque de `scaffold` tal cual, los nombres de `sample-sensia/.env.example:45-62` y uno que no enlaza los papeles de OAuth2.
- Una prueba ejecuta los cuatro módulos con un `PATH` que solo tiene las herramientas de A2.1 y el `docker` falso.

## Iteración 4 · PKI y TLS

### D39. `pki_issue`: los ficheros con BASENAME o con `--cert` y `--key`, y `REPLY`

- **Contexto.** A13 da `pki_issue CA BASENAME …`, que escribe `BASENAME.crt` y `BASENAME.key`. Pero `tls` instala con los nombres de sus ajustes, que no comparten base (`cert.pem` y `key.pem`; en Plusvalía, `certificado.pem` y `clave.pem`). Y quien llama necesita saber si el certificado ha cambiado, para marcar `tls-cert`.
- **Opciones.** (a) `tls` emite con BASENAME y copia a sus nombres: la clave queda dos veces. (b) Añadir `--cert FICHERO --key FICHERO` como alternativa a BASENAME. (c) Cambiar BASENAME por la ruta del certificado.
- **Decisión.** (b): la forma de A13 sigue valiendo tal cual. `pki_issue` deja en `REPLY` `issued` o `kept`. Las rutas son absolutas o relativas a `PKI_DIR`, siempre dentro de ella y nunca en `.backup/`; la carpeta tiene que existir (`pki_dir_ensure`). `--days` solo cuenta al emitir: cambiarlo no reemite un certificado vigente.
- **Confirmada por Luis.**

### D40. Funciones de `pki` que A13 no lista

- `pki_path [NOMBRE]`: los pasos necesitan las rutas en `ask` y en ejecuciones parciales, cuando `PKI_DIR` puede no estar enlazado o no estar calculado todavía. Se calcula del ajuste.
- `pki_is_current`: la decisión de `pki_issue` sin escribir nada. La usa `tls` en `ask` para decir en el resumen si el autofirmado se mantiene.
- `pki_install_files ORIGEN DESTINO…`: lo que llega de fuera (un certificado propio; en la 0.5.0, el de Let's Encrypt y los almacenes) se instala con las reglas de A12: de una vez, con copia de lo sustituido y el modo y el grupo de su carpeta. Lo que ya es igual no se reescribe.
- `tls_install CERT CLAVE ORIGEN`, en `tls`, para que `letsencrypt` instale sin conocer los nombres ni el fichero de origen.
- **Confirmada por Luis.**

### D41. `pki` no pregunta: calcula al aplicar y en cada función que escribe

- **Contexto.** Un paso con función `_ask` tiene cabecera numerada aunque no pregunte nada (D22). `CERTS_GID` es el grupo de una carpeta que puede no existir hasta aplicar.
- **Decisión.** `pki` no tiene `ask`: el resumen enseña la ruta y si se creará; `PKI_DIR` y `CERTS_GID` se fijan al aplicar (D24). Toda función que escribe crea antes la estructura (la carpeta, `ca/`, `public/`, `clients/`) con sus permisos y fija los dos papeles, una vez por ejecución. Así `./env.sh tls` funciona aunque `pki` no esté entre los pasos pedidos.
- Las funciones que escriben fallan fuera de `apply` y `renew`, como `wizard_install_file`: cancelar en el resumen no crea ni la carpeta.

### D42. El grupo de la carpeta

- El de root, se para (A13). Además se para si quien instala no pertenece al grupo: sin root, `chgrp` lo exige y fallaría a medias. Las dos cosas se comprueban en `preflight` si la carpeta existe; si no existe, que se pueda crear (que se pueda escribir en la primera carpeta que exista por encima). Al aplicar se vuelven a comprobar.
- Ejecutado como root no se mira la pertenencia (root puede dar cualquier grupo).
- Los modos se comparan sin setuid, setgid ni sticky: una carpeta con setgid que haya preparado el administrador vale (`chmod 750` lo conserva).

### D43. Una PKI dentro del proyecto: git

- **Contexto.** A13: «Si `PKI_DIR` cae dentro del repositorio y git no lo ignora, falla». git no está entre las herramientas de A2.1.
- **Decisión.** «Dentro» es lo de `wizard_path_in_repo` (D28). Si hay git y el proyecto está en un repositorio, `git check-ignore --no-index` sobre una ruta de dentro de la carpeta; si no la ignora, se para, en `preflight` (también en `check`). Sin git, si hay un `.git` en el proyecto o por encima, solo avisa. Fuera del proyecto no se mira.

### D44. Copias de lo sustituido

- Una carpeta `.backup/<fecha>/` (700) por ejecución, con la ruta de cada fichero dentro de la PKI. Si ya existe una con esa fecha (dos ejecuciones en el mismo segundo), `-2`, `-3`…
- Se conservan las `WIZARD_BACKUPS` más recientes, las mismas que del `.env` (3; con 0, ninguna), en lugar de tres fijas: un solo ajuste para «cuántas copias».
- Las funciones no escriben en `.backup/` y `check` no mira dentro: allí hay certificados caducados a propósito.
- **Confirmada por Luis.**

### D45. Cómo se emite y cuándo se mantiene

- Claves RSA sin contraseña, como en los samples. CA con extensiones explícitas; también el CSR usa una configuración mínima, sin el `openssl.cnf` del equipo.
- Sujeto `/O=<WIZARD_PKI_ORGANIZATION>/CN=<CN>`, en UTF-8; `/` y `\` se escapan.
- Número de serie aleatorio de 128 bits (`wizard_generate`): no deja un fichero `.srl` junto a la CA y vale con OpenSSL 1.1.1 (RHEL 8), que sin él lo exige.
- `--server`: `digitalSignature`, `keyEncipherment` y `serverAuth`. `--client`: `digitalSignature` y `clientAuth`. `--san` admite comas o blancos y `DNS:` o `IP:` opcionales (IPv4, como D6); sin `--san`, un certificado de servidor lleva su CN si es un nombre o una IP.
- Se mantiene si: lo firmó esa CA (`openssl verify`), la clave es la suya, coinciden el CN, los nombres alternativos (ordenados y en minúsculas) y el uso, y le quedan más de `WIZARD_PKI_RENEW_DAYS` días.
- Una CA a la que le falta un fichero, o cuya clave no es la de su certificado, no se sustituye: se para y lo explica. Otra CA dejaría sin validez todo lo que firmó.

### D46. Días que quedan: redondeados

`pki_days_left` redondea al día más cercano: un certificado emitido para 10 días tiene 10 nada más emitirse, no 9. Negativo si ha caducado.

### D47. Qué mira `check`

- `pki_check` revisa la caducidad de todos los certificados de la carpeta (cualquier fichero con `BEGIN CERTIFICATE`, salvo las copias): aviso con menos de `WIZARD_PKI_RENEW_DAYS` días, error si ha caducado. `tls_check` no la repite para el suyo.
- Permisos: nadie más que el dueño y el grupo sobre nada de la carpeta; `ca/` y `clients/` privadas (700, ficheros 600); `public/` del grupo de la PKI. Que `PKI_DIR` y `CERTS_GID` sean los de la carpeta.
- **Confirmada por Luis.**

### D48. El fichero de origen del certificado

- `<WIZARD_TLS_CERT_NAME>.origin` (`cert.pem.origin`), una palabra, 640, junto al certificado. Se copia a `.backup/` con él, así cada copia dice de dónde venía.
- Sin él (un certificado puesto a mano o de una instalación anterior), lo que firmó la CA interna se toma por autofirmado y lo demás, por propio, como `sample-minerva/env.sh:390-396`.

### D49. Preguntas de `tls`

- Por defecto, el modo de ahora: `TLS_MODE` si está enlazado y tiene valor; si no, el fichero de origen o lo deducido; si no hay certificado, `selfsigned`.
- Propio: dos `wizard_prompt --type file` (`TLS_CERT_SOURCE` y `TLS_KEY_SOURCE`); si el actual es propio, proponen los instalados. Con una persona, `pki_validate_pair` y, si no vale, al menú con el modo inicial propuesto otra vez. Sin preguntas, la validación va como `--validate` de la clave: el error se acumula con los demás (A9) y los avisos salen por la salida de errores.
- Los avisos del par (caduca pronto, sin cadena, otro dominio) no impiden instalarlo.
- El autofirmado lleva solo el certificado del servidor, como en los samples; «con la cadena» de A13 se refiere al propio y al de Let's Encrypt.
- `tls` necesita `domain` además de `pki` (`wizard_requires domain pki`): usa `DOMAIN_NAME`.
- Mientras no exista el módulo `letsencrypt`, elegir Let's Encrypt solo guarda el modo.

### D50. Internas compartidas entre módulos

Como en D33: `pki` lee del núcleo `_WIZARD_PHASE` (como `wizard_install_file`), `_WIZARD_PROJECT_NAME` (organización por defecto) y añade sus temporales a `_WIZARD_TMP_FILES`, para que se borren al salir; `tls` usa funciones internas de `pki` (`_pki_tmp`, `_pki_pair_matches`, `_pki_has_host`, `_pki_expires_within`). Viajan juntos, en la misma versión y con las mismas pruebas.

### D51. `renew` de `tls`

Autofirmado: `pki_issue`, que lo mantiene o lo emite de nuevo. Si falta la CA, se para: crear otra desde cron cambiaría la confianza sin que nadie se enterara. Propio: aviso si caduca pronto. Let's Encrypt: nada, lo hará su módulo.

### D52. Pruebas de la PKI

- `openssl` real con claves de 2048 bits, también para las CA (`WIZARD_PKI_CA_BITS=2048`).
- La batería se puede pasar como root: la carpeta temporal y el proyecto de prueba toman otro grupo, con setgid, para que la PKI no herede el de root (`pki_test_group`). La prueba del grupo de root usa una carpeta de ese grupo (`/`, `/etc` o `/usr`), que vale como root y sin serlo; si no hay ninguna, se salta. Pasa en la máquina virtual que trabaja sobre la carpeta de Luis, donde `/` es de `nogroup` (un espacio de nombres de usuario).
- Los certificados caducados se hacen con `-days -1`: OpenSSL no admite menos.
- La demo lleva su PKI dentro (`pki/`, con su `.gitignore`): todo queda en un sitio y enseña la regla de D43.

## Iteración 5 · Let's Encrypt, mTLS, almacenes de Java y GPU

### D53. Las preguntas de Let's Encrypt van en su propio paso

- **Contexto.** A13 da a `letsencrypt` un `ask` (avisos, correo, entorno de pruebas), pero solo tiene sentido si en `tls` se ha elegido Let's Encrypt. Un paso con `_ask` lleva cabecera numerada aunque no pregunte nada (D22).
- **Opciones.** (a) `letsencrypt_ask`, que no pregunta nada si el modo no es `letsencrypt`. (b) Que `tls_ask` llame a las preguntas de `letsencrypt` al elegirlo. (c) Cambiar el núcleo para que la cabecera salga solo si el paso pregunta.
- **Decisión.** (a): es lo que dice A13 y no toca el contrato. Si el modo no es Let's Encrypt, el paso dice «No hace falta» bajo su cabecera. El modo de esta ejecución lo da `_tls_mode` (interna de `tls`): el elegido si `tls` ha preguntado en esta ejecución; si no (una ejecución parcial sin `tls`), el del `.env` o el del fichero de origen.

### D54. Let's Encrypt: método, volúmenes y valores por defecto

- Webroot si `compose_service_running "$WIZARD_LETSENCRYPT_PROXY_SERVICE"`; si no, `-p PORT_HTTP:80` (también con `IP:puerto`). Si HTTP no se publica en el 80, se avisa (`sample-sensia/env.sh:389`).
- El volumen del webroot es un volumen del compose: el real se busca con `docker volume ls` por las etiquetas `com.docker.compose.project` (el `name:` de `docker compose config`) y `com.docker.compose.volume` (el ajuste). Si no hay ninguno o hay más de uno, para. Es lo de `sample-plusvalias/scripts/certbot.sh:60-67`, sin fijar el nombre del proyecto.
- Valores por defecto: la imagen de los samples (`certbot/certbot:v5.8.0@sha256:f70ad0ad…`, la etiqueta v5.8.0 el 30/11/2026), `certbot-data`, `acme-webroot` y `proxy`. Con una imagen sin `@sha256:`, `preflight` avisa.
- El correo propone `admin@<dominio>` (`sample-sensia/env.sh:394`).

### D55. Let's Encrypt: el certificado de pruebas se descarta sin `sh -c`

- **Contexto.** Los samples miran `renewal/<dominio>.conf` y borran el de pruebas con un guion de shell dentro del contenedor (`sample-plusvalias/scripts/certbot.sh:120-126`).
- **Decisión.** El fichero se lee con el mismo contenedor sin red ni capacidades que lee el par (`--entrypoint cat`, volumen de solo lectura); si dice `acme-staging`, `certbot delete --cert-name <dominio>` con `--network none`. Todo lo que se ejecuta está en el módulo, sin código dentro de una cadena.

### D56. Let's Encrypt: sin bloqueo propio

- **Contexto.** A13: «Un bloqueo impide dos ejecuciones a la vez». Los samples usan un fichero `.certbot.lock`.
- **Decisión.** Let's Encrypt solo corre en `apply` y en `renew`, y los dos van bajo el bloqueo de la ejecución (D26). El paso declara `wizard_needs_command flock`, así que ese bloqueo siempre se toma. No deja ningún fichero de bloqueo. Hay prueba de que `renew` no arranca mientras otro proceso tiene el bloqueo.

### D57. Let's Encrypt: el par se comprueba antes de instalarlo

- El certificado y la clave se leen del volumen a temporales de la carpeta pública; si alguno no se puede leer, está vacío o la clave no es la del certificado, el asistente para y se queda el que había (el caso «par incompleto» de `sample-minerva/ci/prueba-certbot.sh:89`). Se instala con `tls_install`, que solo reescribe lo que cambia y marca `tls-cert`.
- Si certbot falla, el asistente para con su mensaje a la vista; el `.env` no se escribe.

### D58. `compose_run`, pública

- **Contexto.** El ejemplo de «Recarga tras renovar» (A13) necesita `docker compose exec` y `restart` con el `.env`, los perfiles y los ficheros del proyecto, que pueden llamarse de otra forma. `_compose_run` ya lo hace, pero es interna.
- **Decisión.** `compose_run ARGUMENTOS…`, función de ayuda de `compose` que llama a `_compose_run`. Pendiente de confirmar por Luis, como las de D40.

### D59. `tls_check` compara el modo guardado con el certificado instalado

- **Contexto.** En una ejecución parcial `./env.sh tls` se puede elegir Let's Encrypt sin que se ejecute el paso `letsencrypt`: se guardaría `TLS_MODE=letsencrypt` con otro certificado instalado.
- **Decisión.** Si `TLS_MODE` está enlazado y no coincide con el origen del certificado, `tls_check` falla y dice qué ejecutar (`./env.sh tls letsencrypt`). Ver la pregunta abierta de la iteración 5 en `progress.md`.
- **Desde 0.5.1** propone `./env.sh tls` en todos los casos: `letsencrypt` sigue a `tls` (D64).

### D60. Detalles de `mtls`

- **La CA de clientes se crea siempre**, también con mTLS desactivado, como `sample-sensia/env.sh:338-347`: el truststore de `java-keystore` confía en ella por defecto y así no depende de que mTLS esté activado.
- **Nunca la CA de `tls`**: si `WIZARD_MTLS_CA_NAME` es `WIZARD_TLS_CA_NAME` y `tls` está en la lista, para. Lo que firma la CA interna (certificados de servicios, también de cliente) serviría para entrar.
- **Reutilizar** es lo que diría `pki_is_current` con el CN del certificado de ahora y `--client`: lo firmó la CA de clientes de ahora, la clave es la suya y le quedan más de `WIZARD_PKI_RENEW_DAYS` días. Entonces se pregunta (sí por defecto, clave `MTLS_CLIENT_REUSE`); si no, se avisa y se pide el nombre (clave `MTLS_CLIENT_CN`; propone el CN de ahora).
- **Puerto.** Desactivado, `127.0.0.1:<puerto>`, como el sample. Al activarlo solo se quita ese prefijo: una IP de interfaz que se hubiera escrito a mano se pierde al desactivar, como en el sample.
- **Huellas.** Minúsculas y sin `:`, como `pki_fingerprint`. La del certificado sustituido sale; la nueva entra al final si no estaba; las demás se quedan en su orden, sin blancos ni repetidas. Así una ejecución que no cambia nada no cambia el texto.
- **`.p12`.** Contraseña de `wizard_generate password 24`, por el entorno a `openssl` (`-passout env:`), en `<nombre>.p12.pass` (600). Si falta el `.p12` o su contraseña, se generan de nuevo con el certificado de ahora.
- **CA adicional.** `ca/<CA>_extra.crt` (con los nombres de SensIA, `ca_clientes_extra.crt`). Tiene que ser un PEM que no haya caducado. Vacío mantiene la que haya; para quitarla, se borra el fichero.

### D61. Detalles de `java-keystore`

- **Cuándo se reescribe un almacén.** Un PKCS12 cambia en cada exportación (sal aleatoria), así que no se puede comparar con el anterior. Junto a cada uno, `<almacén>.source` guarda el resumen SHA-256 de su origen: el alias, y nombre y contenido del certificado y la clave; o de cada CA. Se rehace si cambia el resumen o si el almacén no se abre con su contraseña (se ha regenerado, o se cambió a mano en el `.env`). `.source` no lleva nada derivado de la contraseña. Para ver si se abre: `openssl pkcs12 -noout`; si no puede (el PKCS12 de un Java antiguo), `keytool -list`.
- **El truststore.** `openssl pkcs12 -export -nokeys -jdktrust anyExtendedKeyUsage` si `openssl pkcs12 -help` lo lista (3.2 o posterior); si no, `keytool -importcert` con el nombre de cada CA como alias. Sin ninguno de los dos, `preflight` para antes de cambiar nada. En los servidores de hoy (OpenSSL 1.1.1 en RHEL 8, 3.0 en Ubuntu 22.04) el camino será `keytool`.
- **Las contraseñas** pasan por la variable de entorno `_JAVA_KEYSTORE_PASS`, solo para esa orden. Si alguna está vacía (el proyecto no le puso `@generate`), el asistente para en el resumen, antes de guardar nada, y `check` falla.
- **Ajustes.** `WIZARD_JAVA_KEYSTORE_DIR` es el nombre de una carpeta de la PKI (se crea con `pki_dir_ensure`), nunca `ca/` ni `clients/`. `WIZARD_JAVA_TRUSTSTORE_CAS` lista nombres de CA de la PKI; vacío, la CA de clientes de `mtls` y su CA adicional, y entonces `mtls` tiene que estar en la lista.
- **Marca `java-keystore`** cuando reescribe un almacén, para que un paso del proyecto reinicie el servicio Java (`sample-sensia/certbot.sh:171-175`).

### D62. Detalles de `gpu`

- **Grupos con `getent`**, como los samples (`sample-minerva/env.sh:569-570`, `sample-plusvalias/env.sh:666-667`). `getent` es de la biblioteca de C (glibc), no de A2.1, pero está en todo servidor Linux; sin él, los grupos salen vacíos y `rocm` y `vulkan` se rechazan.
- **Los grupos se guardan siempre** que existan, con cualquier aceleración (como `sample-plusvalias/env.sh:404-405`): un valor vacío o desfasado no rompería un compose que los use.
- **Propuesta.** Lo que había en el `.env` al empezar; si no había nada (instalación nueva o variable nueva), lo detectado; `nvidia` solo si sigue disponible.
- **`gpu_has_nvidia`**: `nvidia-smi -L` funciona y `docker info --format '{{json .Runtimes}}'` nombra `nvidia` (`sample-plusvalias/env.sh:590-593`). Sin `docker`, no hay NVIDIA. El aviso de CPU lenta de Plusvalía es propio de su modelo y no está en el módulo.

### D63. Pruebas de la iteración 5

- El `docker` falso sabe ahora `run` (certbot y la lectura del volumen, que es una carpeta de la prueba), `volume ls`, `compose config` e `info --format`.
- `tests/fixtures/wrap-openssl.bash` envuelve el `openssl` real, apunta sus argumentos (las contraseñas van por el entorno, así que se comprueba que no aparecen) y puede decir que tiene o no `-jdktrust`, tenga lo que tenga el real. Así se prueban los dos caminos del truststore en cualquier versión de OpenSSL.
- `tests/fixtures/fake-keytool.bash`: un `keytool` falso que guarda un «almacén» de texto con el resumen de su contraseña. Si hay un `keytool` de verdad, una prueba más lo usa; si no, se salta.
- `tools_path` (en `test_helper.bash`) arma un `PATH` con solo las herramientas de A2 y las que se pidan.

## Iteración 5.1 · `wizard_follows`

### D64. `wizard_follows`: los pasos que dependen del pedido

- **Contexto.** Una ejecución parcial solo ejecutaba los pasos pedidos: `./env.sh tls` podía cambiar el certificado sin pedir el de Let's Encrypt ni rehacer el keystore, y `check` lo decía al final, con el `.env` ya guardado. Pregunta abierta de la iteración 5, con tres opciones: dejarlo así, una declaración nueva o arrastrar los pasos que van después y requieren el pedido.
- **Decisión de Luis.** La declaración nueva, `wizard_follows PASO…`, con la definición de la iteración 5.1 (`build-prompt.md`, A6).
- **Detalles.**
  - **Sin orden.** `wizard_follows` no exige que el paso vaya después del seguido, como `wizard_requires` no lo exige (D20): el orden se pide con `wizard_after`. Si un paso sigue a otro que va detrás, en una ejecución parcial se ejecuta antes, en su sitio de `wizard_steps`. Los dos módulos que la usan ya declaraban `wizard_after` con los mismos pasos.
  - **El paso añadido es uno más.** Se ejecuta entero, también su `preflight` (A7, paso 3): `./env.sh tls` comprueba lo que necesita `java-keystore` antes de preguntar nada. Numera su cabecera, aporta su línea al resumen y `wizard_is_partial` sigue siendo verdad. Por eso, con un certificado autofirmado, `./env.sh tls` enseña también «Let's Encrypt · No hace falta» (D53).
  - **Cálculo.** Se repite una pasada por `wizard_steps` añadiendo cada paso que sigue a alguno de la ejecución, hasta que no se añade ninguno. Va en un solo sentido: `./env.sh letsencrypt` no añade `tls`.
  - **Aviso.** Uno por paso añadido, después de la cabecera de la ejecución y antes de cualquier pregunta: «Se añade el paso «java-keystore» (Almacenes de claves de Java) porque depende de «tls» y «letsencrypt».» Nombra, en el orden de `wizard_steps`, todos los pasos de la ejecución a los que sigue, pedidos o añadidos. El título va entre paréntesis si el paso tiene uno distinto de su nombre. Es un `wizard_info`: sale también sin preguntas, para que quede en el registro.
  - **Sin validación.** Un nombre que no es un paso de la lista se ignora, también el del propio paso, como en `wizard_after`.
- **Confirmada por Luis.**

### D65. Lo que cambia con `wizard_follows` fuera del núcleo

- `tls_check` propone siempre `./env.sh tls` cuando el modo guardado no es el del certificado (antes, `./env.sh tls letsencrypt` con Let's Encrypt), y la nota del certificado de pruebas, `./env.sh letsencrypt` para pedir el real (solo pregunta lo de Let's Encrypt; `java-keystore`, si está, lo sigue).
- El paso `reload` de la demo, y el ejemplo de «Recarga tras renovar» de `docs/modules.md`, declaran `wizard_follows`: si no, `./env.sh tls` cambiaba el certificado sin recargar el proxy, el mismo problema de la iteración. No lo pedía la definición de la 5.1; es una línea en cada uno.
- La prueba de `java-keystore` que comprobaba que `./env.sh domain tls` dejaba el keystore atrasado comprueba ahora lo mismo con un certificado cambiado a mano: con `wizard_follows`, aquella ejecución lo rehace.
- **Confirmada por Luis.**

## Iteración 6a · Paridad con SensIA

### D66. `ENV` es un nombre de variable válido

- **Contexto.** SensIA guarda `ENV` (`sample-sensia/.env.example:31`, `production` o `development`), y A5 rechazaba ese nombre con los de bash y del entorno. Sin él no hay paridad de nombres.
- **Opciones.** (a) Quitar `ENV` de la lista. (b) Renombrarla en el ejemplo y apuntarlo como diferencia. (c) Que el núcleo guarde los nombres reservados en una global interna, como hace con los papeles.
- **Decisión de Luis.** (a). Bash solo lee `ENV` al arrancar una shell interactiva en modo POSIX; wizard no es interactivo y no exporta sus variables. Si ya venía exportada, el aviso de D13 lo cubre, como con cualquier otra. Cambia A5 y `docs/schema.md`; hay una prueba de que se guarda, se lee de un fichero de respuestas y pasa `check`.

### D67. La PKI de los ejemplos de paridad va dentro del ejemplo

- **Contexto.** Los originales usan `../pki`, el valor por defecto de `WIZARD_PKI_DIR`. Dentro del repositorio de wizard, `examples/pki` quedaría fuera del ejemplo y sin ignorar por git, y `pki` se pararía (A13).
- **Decisión.** Como la demo: `WIZARD_PKI_DIR="pki"` y un `.gitignore` con `/pki/`, con un comentario que dice que en el proyecto es `../pki`. Es la única diferencia de ubicación y está en `docs/parity.md`.
- **Confirmada por Luis**, que dejó la decisión en el estándar de la industria.

### D68. Nombres fijos para el certificado del dominio

- **Contexto.** SensIA guarda en `CERT_FILE` y `KEY_FILE` `<dominio>.crt` y `.key` con el autofirmado, el nombre del fichero aportado con uno propio, y `fullchain.pem` y `privkey.pem` con Let's Encrypt (`sample-sensia/env.sh:360-402`). En wizard el nombre es un ajuste (`WIZARD_TLS_CERT_NAME`) que no puede depender del dominio ni del modo, y A2.9 no deja fijarlo en el código.
- **Opciones.** (a) `fullchain.pem` y `privkey.pem` siempre. (b) Los valores por defecto (`cert.pem`, `key.pem`). (c) Un ajuste que admita el dominio en el nombre.
- **Decisión.** (a): coincide con el original en Let's Encrypt, que es el caso que renueva `certbot.sh`, y el compose solo lee las variables, así que le da igual el nombre. (c) añadiría una plantilla a un ajuste por un caso que no cambia nada en el despliegue. La diferencia de valor está en `docs/parity.md`.
- **Confirmada por Luis**, que dejó la decisión en el estándar de la industria.

### D69. `SMTP_SECURE` se enlaza al papel `MAIL_TLS`

- **Contexto.** SensIA guarda `SMTP_SECURE=true` con el 465 y `false` con los demás puertos. Cabían dos caminos: enlazarla a `MAIL_TLS` (`tls`, `starttls`, `none`) o dejar `MAIL_TLS` sin enlazar y rellenar `SMTP_SECURE` como variable propia calculada.
- **Decisión.** Enlazarla, como ya hacía la prueba de `mail` con los nombres de SensIA (iteración 3) y como dice la parte C: un papel guarda el valor estándar. La contrapartida, también apuntada: con `MAIL_TLS` enlazado, en relay se pregunta si admite STARTTLS, que el original no preguntaba.
- **Confirmada por Luis**, que dejó la decisión en el estándar de la industria.

### D70. La iteración 6 se divide en dos

- **Contexto.** La 6 pedía dos ejemplos de paridad con sus pruebas. Luis pidió dividirla si era grande.
- **Decisión.** 6a, SensIA (0.6.0), y 6b, Plusvalía (0.6.1), cada una en su rama (`feat/wizard-6a-parity-sensia`, `feat/wizard-6b-parity-plusvalia`). `build-prompt.md`, parte B, lo recoge.
- **Confirmada por Luis**, que dejó la decisión en el estándar de la industria.
