# Wizard: especificación y plan de construcción

Este documento es la especificación completa de `wizard` y su plan por iteraciones. Cada iteración se hace en una conversación nueva. Vive en `wizard/docs/build-prompt.md` y se borra al terminar la última.

**Cómo usarlo en cada conversación:** lee este documento entero y `wizard/docs/progress.md`; ejecuta solo la iteración que se te pida; al terminar, actualiza `progress.md`.

Háblame en español de España, corto y al grano. Código, nombres de ficheros, identificadores, comentarios y mensajes de commit, en inglés y con las convenciones habituales de GitHub. Los textos que ve quien instala, en español de España.

---

# Parte A · Especificación

## A1. Contexto y objetivo

- Trabajas en el monorepo `devkit` (raíz de este repositorio; antes se llamaba `utilidades`). Cada utilidad va en su carpeta; esta es `wizard/`. No toques otras carpetas de la raíz.
- Los proyectos se despliegan con Docker Compose en servidores Linux de organismos públicos, a veces sin salida a Internet. Cada uno lleva hoy un `env.sh` de 860 a 940 líneas copiado de otro.
- Wizard es una librería en bash con la que un proyecto nuevo monta su asistente de instalación (`./env.sh`) escribiendo un esquema de variables, una lista de pasos y solo el código de lo que le es propio.
- **Los samples**: `sample-minerva/`, `sample-sensia/` y `sample-plusvalias/` son copias de los ficheros de instalación de tres proyectos reales (`env.sh`, `.env.example`, `docker-compose.yml`, `certbot.sh` y scripts auxiliares). Son la referencia de lo que wizard debe saber hacer. No se migran ni se modifican. Están en la raíz y pasan a `wizard/docs/research/` en la iteración 1; las citas `sample-…:línea` de este documento son relativas a esa carpeta.
- **Objetivo final**: al acabar la última iteración, wizard cubre todo lo que hacen hoy los tres `env.sh` y sus `certbot.sh`, y se demuestra con tres proyectos de ejemplo equivalentes (parte C).
- Lo mantiene una sola persona: ante la duda, la opción más sencilla.

## A2. Restricciones no negociables

1. En el servidor solo hay `bash` (mínimo 4.4), coreutils, util-linux (`flock`), `grep`, `sed`, `openssl` y `docker`. Nada de Python, Node, `jq` ni `yq` en la librería.
2. Auditable (ENS): todo lo que se ejecuta está en el repositorio del proyecto, en texto legible. Wizard se copia dentro del proyecto (`vendor/wizard/`); nada se descarga al instalar, salvo la imagen de certbot si se elige Let's Encrypt.
3. `lib/core/` contiene las acciones generales (leer el esquema, validar, preguntar, generar secretos, escribir ficheros) y no sabe nada de ningún proyecto ni de las tecnologías que se despliegan: Docker, Compose, nginx, certificados, Java. Eso vive en `lib/modules/`. `core/` nunca carga nada de `modules/`. Para sus acciones generales el núcleo usa solo las herramientas del punto 1, y cada herramienta externa que no sea de coreutils se nombra en una única función (hoy, `openssl rand` en `_wizard_secrets_random_hex`), de modo que cambiarla sea tocar un sitio.
4. Nada cambia en disco hasta que el usuario confirma el resumen.
5. Nunca se muestra el valor de una variable sensible: ni en preguntas, ni en el resumen, ni en errores, ni en `list`, `check` o trazas. Las contraseñas pasan a `openssl` por el entorno (`-passout env:`), nunca por la línea de órdenes.
6. El esquema no es un lenguaje de programación: sin condiciones, funciones ni expresiones fuera de las listadas en A5. La lógica condicional va en el código de los pasos.
7. Todo es idempotente: repetir una ejecución sin cambiar respuestas no regenera secretos, certificados ni almacenes.
8. Se ejecuta sin `root` ni `sudo`.
9. **Wizard ejecuta; el proyecto decide.** Wizard no fija ningún nombre de variable del `.env`, ni su orden, ni qué variables existen, ni los nombres de perfiles, carpetas o ficheros. Todo eso lo declara el proyecto en su `.env.schema` y en su `env.sh`. En sus variables propias, el proyecto decide también los valores.
10. **Un módulo es una acción concreta** (configurar el correo, obtener el certificado del dominio) y fija lo que es propio de esa acción: qué opciones tiene, qué significa cada una, cómo se pregunta, el tipo de cada dato, si es secreto y **qué valor se guarda por cada opción**. Esos valores son estándar, en inglés y en minúsculas (`none`, `smtp`, `relay`, `oauth2`; `selfsigned`, `custom`, `letsencrypt`; `true`, `false`), iguales en todos los proyectos. El proyecto elige en qué variable se guardan, no cuáles son.

## A3. Conceptos

| Concepto | Qué es |
|---|---|
| Variable | Una clave del `.env`, declarada una sola vez en un esquema |
| Sección | Grupo de variables con título; ordena el esquema, el `.env` y el ejemplo |
| Secreto | Variable `@sensitive`; puede llevar `@generate` |
| Valor calculado | Variable `@computed`: la rellena un paso, no se pregunta |
| Paso | Fichero `<name>.sh` con funciones opcionales que el núcleo llama en cada fase |
| Módulo | Paso reutilizable que viene con wizard, con la lista de sus papeles |
| Papel | Un dato que un módulo necesita o produce (`MAIL_HOST`). No es una variable del `.env` hasta que el proyecto le enlaza una suya con `@role` |
| Valor canónico | El valor con el que trabaja el código (`true`, `false`). En una variable propia, el proyecto puede guardar otro en el `.env` con `@values` (`1`, `0`). En un papel, lo que se guarda es siempre el valor estándar del módulo |
| Ajuste | Configuración de un módulo que no va al `.env`: variable `WIZARD_…` que el proyecto fija en su `env.sh` |
| Recurso | Fichero con estado fuera del `.env` (CA, certificado, almacén, clave importada); se crea, se reutiliza, se regenera a petición y se renueva |
| Perfil | Elemento de `COMPOSE_PROFILES` |
| Migración | Regla que adapta un `.env` de una versión anterior del proyecto |

## A4. Estructura

```
devkit/
├── README.md  LICENSE  .gitignore  .editorconfig
└── wizard/
    ├── README.md  CHANGELOG.md  VERSION
    ├── install.sh                      # copia lib/ a <proyecto>/vendor/wizard y prepara el proyecto
    ├── lib/                            # lo único que se copia a los proyectos
    │   ├── wizard.sh                   # punto de entrada y API pública
    │   ├── core/                       # ui, types, schema, envfile, secrets, files, steps, runner, check, cli
    │   └── modules/                    # <name>.sh + <name>.roles
    ├── templates/project/              # env.sh, .env.schema, setup/four-eyes.sh, README.snippet.md
    ├── examples/
    │   ├── demo/                       # proyecto inventado mínimo; pruebas de extremo a extremo
    │   └── parity-minerva/  parity-sensia/  parity-plusvalia/     # parte C
    ├── tests/                          # bats + tests/run.sh
    └── docs/
        ├── build-prompt.md  progress.md  decisions.md
        ├── schema.md  step-contract.md  modules.md  parity.md
        └── research/                   # los tres sample-*
```

Proyecto que usa wizard:

```
my-project/
├── env.sh                # corto: nombre, ajustes, lista de pasos y wizard_run
├── .env.schema           # única fuente: TODAS las variables del .env, su orden, tipos, valores y documentación
├── .env.example          # GENERADO desde el esquema; se versiona
├── setup/                # opcional: pasos propios y migrations.sh
├── vendor/wizard/        # copia de lib/ con VERSION, LICENSE y MANIFEST.sha256
└── docker-compose.yml
```

`env.sh` de un proyecto, completo:

```bash
#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"
source vendor/wizard/wizard.sh

wizard_project "Acme Portal"
WIZARD_PKI_DIR="../pki"
wizard_steps domain pki tls vars mail observability four-eyes compose
wizard_next_step "docker compose up -d"
wizard_run "$@"
```

La lista de `wizard_steps` es el único sitio donde se dice qué pasos y módulos usa el proyecto y en qué orden.

## A5. El esquema: `.env.schema`

Subconjunto estricto de la sintaxis @env-spec (https://varlock.dev/env-spec/reference/). Se adopta la sintaxis, no la herramienta. Se lee línea a línea con bash; cualquier cosa fuera de este subconjunto es un error con `fichero:línea`.

```bash
# Acme Portal · configuración de producción
# @defaultRequired=false @defaultSensitive=false
# ---

# --- Aplicación ---
# Nivel de registro
# @type=enum(DEBUG, INFO, WARNING, ERROR)
LOG_LEVEL=INFO

# Minutos de inactividad antes de cerrar la sesión
# Texto de ayuda adicional, opcional, en una o más líneas.
# @ask @type=number(min=5, max=480)
SESSION_MINUTES=60

# Clave de firma de las sesiones. Regenerarla cierra todas las sesiones.
# @sensitive @generate=hex(32)
JWT_SECRET=
```

Reglas:

- **Cabecera**: comentarios hasta el primer divisor `# ---`. Solo admite `@defaultRequired=false` y `@defaultSensitive=false`.
- **Sección**: una línea `# --- Título ---`.
- **Comentario libre**: un bloque de comentarios separado por una línea en blanco de cualquier variable. Se admite en cualquier punto tras la cabecera y se copia a `.env.example` en su sitio. Si lleva un decorador es un error.
- **Variable**: comentarios pegados encima de `KEY=valor`, sin línea en blanco entre medias. La primera línea de texto es la etiqueta (y la pregunta); las siguientes, la ayuda que se muestra al preguntar. Las líneas que empiezan por `# @` llevan decoradores; puede haber varios por línea.
- **Valor**: sin comillas, entre comillas simples o entre dobles. Una sola línea. Sin expansión de variables. Sin comillas, ` #` inicia un comentario. `KEY=` es vacío.
- **Nombres**: `[A-Z_][A-Z0-9_]*`. Se rechazan los que chocan con variables de bash o del entorno (`PATH`, `HOME`, `IFS`, `USER`, `PWD`, `SHELL`, `LANG`, `LC_*`, `BASH*`…) y los que empiezan por `WIZARD_`. `ENV` sí vale: bash solo la lee al arrancar una shell interactiva en modo POSIX (D66).
- Un valor vacío es válido para cualquier tipo salvo que la variable sea `@required`.

Tipos (lista cerrada):

| `@type=` | Valida |
|---|---|
| `string` | Por defecto |
| `number`, `number(min=N, max=M)` | Entero, con límites opcionales (cada uno por separado) |
| `boolean` | `true` o `false`; se pregunta como s/n |
| `port` | 1 a 65535 |
| `publish` | `[IP:]puerto`, como lo entiende Compose. Propio de wizard |
| `domain` | Nombre de dominio; se pasa a minúsculas |
| `url` | `http://` o `https://`, con host |
| `email` | Dirección solo ASCII |
| `timezone` | `UTC` o `Región/Ciudad`; si existe `/usr/share/zoneinfo`, la zona debe estar ahí (`UTC` vale siempre) |
| `enum(a, b, c)` | Uno de los valores; al preguntar, menú numerado |

Decoradores (lista cerrada):

| Decorador | Significado |
|---|---|
| `@required` / `@optional` | Vacío no admitido / admitido |
| `@sensitive` | Se pide sin eco; nunca se muestra; vacío en el esquema y en el ejemplo |
| `@example=valor` | Se enseña como ejemplo, no como valor por defecto |
| `@ask` | El paso `vars` la pregunta siempre, en el orden del fichero. No se admite junto a `@role` |
| `@generate=KIND(n)` | Se genera si está vacía (ver A8) |
| `@regenerate=never` | Excluida de la regeneración |
| `@computed` | La rellena un paso; ni se pregunta ni se toma del ejemplo |
| `@role=NAME` | Enlaza esta variable con el papel `NAME` de un módulo |
| `@values(a=X, b=Y)` | En una variable propia `boolean` o `enum`: qué se guarda en el `.env` por cada valor. No se admite junto a `@role` |

Coherencia que se comprueba al cargar y en `check`: el valor por defecto cumple su tipo; `@sensitive`, `@generate` y `@computed` exigen valor vacío en el esquema; `@generate` exige `@sensitive`; `@generate` y `@computed` son incompatibles con `@ask`; una clave no se define dos veces; un decorador o tipo desconocido es un error.

### Papeles: cómo usa un módulo las variables del proyecto

El `.env.schema` del proyecto declara todas las variables del `.env`. Un módulo no añade ninguna: declara papeles, y el proyecto enlaza a cada papel la variable que quiera, con el nombre, la posición, el valor por defecto y el texto que quiera.

```bash
# --- Correo saliente ---
# Método de envío
# @role=MAIL_MODE
SMTP_AUTH_METHOD=none

# Servidor de correo
# @role=MAIL_HOST
SMTP_HOST=

# @role=MAIL_PASSWORD
SMTP_PASS=

# --- Revisión ---
# Cuatro ojos: quien revisa un expediente no puede aprobarlo
# @ask @type=boolean @values(true=1, false=0)
FOUR_EYES=0

# Conversor de documentos
# @ask @type=enum(pymupdf, tesseract)
CONVERTER=pymupdf
```

**`@role=NAME`**

- El tipo, los valores, si es sensible y si es calculada los pone el papel. Junto a `@role` solo se admiten `@generate`, `@regenerate`, `@required`, `@optional` y `@example`.
- Lo que se guarda en el `.env` es el valor estándar del módulo (A2, punto 10): `SMTP_AUTH_METHOD` guardará `none`, `smtp`, `relay` u `oauth2`. Si la aplicación del proyecto necesita otro texto, el proyecto añade una variable `@computed` y la rellena en un paso propio.
- Los comentarios son la etiqueta y la ayuda; si no hay, se usan los del papel.
- El módulo es quien pregunta: `@ask` no se admite.
- Errores: el papel no existe en ningún módulo de la lista de pasos; dos variables con el mismo papel; una variable propia que se llama igual que un papel de un módulo de la lista sin estar enlazada a él; falta por enlazar un papel obligatorio.
- **Un papel sin enlazar no existe en el `.env`.** Si es un dato de entrada opcional, el módulo no lo pregunta y se comporta como diga su documentación; si es calculado, no se guarda. Así el proyecto decide también qué variables hay.

**`@values(...)`**

- Solo para variables propias del proyecto, nunca junto a `@role`.
- Una lista cerrada de valores se declara con `@type=enum(A, B, C)`: esos son los valores, tal cual. `@values` sirve para el caso restante: guardar en el `.env` algo distinto de lo que usa el código, sobre todo en un `boolean` (`1` y `0`, `si` y `no`). Un valor guardado vacío se escribe `""`.
- Tiene que listar todos los valores y la correspondencia tiene que ser uno a uno; si no, es un error de esquema.
- La traducción ocurre solo al leer y escribir ficheros: `.env`, `.env.example` y ficheros de respuestas llevan los valores del proyecto.

**Fichero de papeles de un módulo**: `lib/modules/<name>.roles`, en esta misma gramática y sin cabecera. Cada entrada es un papel: su nombre, tipo, `@sensitive`, `@computed`, `@required` (el proyecto tiene que enlazarlo), y una etiqueta, un valor y un `@generate` que son solo propuestas.

**`./env.sh scaffold <module>…`** imprime el bloque de un módulo listo para pegar en `.env.schema`: una variable por papel, con el nombre del papel, sus propuestas y `@role`. A partir de ahí es del proyecto, que lo edita o borra lo que no use.

Validaciones que no caben en los tipos (listas de URL, expresiones regulares, rangos de red) se hacen en un paso con `wizard_ask VAR --validate FN`.

## A6. Contrato de un paso

Un paso es un fichero `<name>.sh`. Se busca primero en `setup/` del proyecto y después en `vendor/wizard/modules/`, así que un proyecto puede sustituir un módulo copiándolo a `setup/` y adaptándolo. Todos los ficheros de paso se cargan al arrancar, antes de ejecutar nada.

Funciones del paso (todas opcionales; en el nombre de función, los guiones del paso pasan a guiones bajos):

| Función | Cuándo la llama el núcleo | Puede tocar disco |
|---|---|---|
| `<name>_preflight` | Al arrancar: requisitos del equipo | No |
| `<name>_ask` | Fase de preguntas | No |
| `<name>_summary` | Resumen | No |
| `<name>_apply` | Tras confirmar; idempotente | Sí |
| `<name>_check` | `./env.sh check` y al final de cada ejecución | No |
| `<name>_renew` | `./env.sh renew` | Sí |

Fuera de las funciones, el fichero solo puede declarar: `wizard_step_title "…"`, `wizard_requires STEP…` (debe estar en la lista), `wizard_after STEP…` (si está en la lista, debe ir antes), `wizard_follows STEP…` (ver abajo) y `wizard_needs_command CMD…`. Un módulo puede además dar valor por defecto a sus ajustes (`: "${WIZARD_X:=valor}"`) y condicionar una declaración a un ajuste.

**`wizard_follows STEP…`**: si una ejecución parcial pide alguno de esos pasos, este se ejecuta también (`preflight`, `ask`, `summary` y `apply`), en el orden de `wizard_steps`. Es transitiva: lo que sigue a un paso añadido también se añade. Los pasos que no están en la lista se ignoran, como con `wizard_after`. No pide un orden (eso es `wizard_after`) ni que el otro paso esté en la lista (eso es `wizard_requires`). En una ejecución completa no cambia nada. Ejemplo: `letsencrypt` declara `wizard_follows tls`, así que `./env.sh tls` pide también el certificado de Let's Encrypt si se elige.

**Variables en el código.** Regla única: en el código, nombres de papel y valores canónicos; en los ficheros, los nombres del proyecto.

- Una variable enlazada a un papel es, en bash, una variable global con el nombre del papel: `[[ $MAIL_MODE == none ]]`, aunque en el `.env` se llame `SMTP_AUTH_METHOD`.
- Una variable propia es una global con su mismo nombre y su valor canónico: `[[ $FOUR_EYES == true ]]`, aunque en el `.env` guarde `1`.
- Un papel sin enlazar también existe como global, con el valor propuesto por el módulo, para que su código no falle; no se guarda.
- El núcleo traduce los nombres al cargar y al escribir (y los valores de las variables propias con `@values`). Ningún módulo conoce los nombres del proyecto. Para mostrar un nombre al usuario se usa `wizard_var_name MAIL_HOST`, que devuelve `SMTP_HOST`.
- El estado propio de un paso entre `ask` y `apply` va en variables globales con el nombre del paso como prefijo.

**API pública** (prefijo `wizard_`; todo lo interno, `_wizard_`):

- **Proyecto**: `wizard_project NAME`, `wizard_steps STEP…`, `wizard_next_step TEXT`, `wizard_run "$@"`.
- **Preguntar una variable del esquema**: `wizard_ask VAR [--default V] [--required] [--validate FN] [--options LIST]`. Texto, tipo y validación salen del esquema. `--default` solo se usa si la variable está vacía. `FN` recibe el valor y devuelve 0, o imprime el motivo y devuelve 1. `--options`, solo en un `enum`, limita el menú a esos valores (separados por blancos, en ese orden) y rechaza cualquier otro, también sin preguntas.
- **Preguntar algo que no va al `.env`**: `wizard_prompt VAR LABEL [--type T] [--default V] [--required] [--secret] [--validate FN]`. Admite los tipos de A5 y además `file` (fichero existente y legible). En modo sin preguntas lee la clave `VAR` del fichero de respuestas.
- **Confirmar**: `wizard_confirm QUESTION [s|n] [ANSWER_KEY]`; devuelve 0 si la respuesta es sí.
- **Estado**: `wizard_set VAR VALUE` (valida el tipo), `wizard_clear VAR…`, `wizard_previous VAR` (valor que tenía en el `.env` al empezar), `wizard_is_new_install`, `wizard_is_partial`, `wizard_is_interactive`, `wizard_has_step STEP`.
- **Papeles**: `wizard_role_bound NAME` (¿el proyecto lo ha enlazado?), `wizard_var_name NAME` (nombre de la variable en el proyecto).
- **Secretos**: `wizard_generate KIND N` (imprime un valor nuevo), `wizard_was_regenerated VAR`.
- **Ficheros** (solo en `apply` y `renew`): `wizard_install_file SRC DEST [--mode M] [--group G] [--backup]` (temporal en el mismo directorio y `mv`), `wizard_path_in_repo PATH`.
- **Cambios** (para encadenar pasos): `wizard_mark_changed TAG`, `wizard_is_changed TAG`.
- **Salida**: `wizard_info`, `wizard_ok`, `wizard_warn`, `wizard_error`, `wizard_fail` (termina), `wizard_summary_line LABEL VALUE`, `wizard_note TEXT` (se muestra en el aviso final).
- **Migraciones** (`setup/migrations.sh`): `wizard_renamed OLD NEW`, `wizard_retired VAR…`.

Los módulos pueden ofrecer funciones de ayuda a otros pasos, con el nombre del módulo como prefijo (`compose_profile_enable`, `pki_issue`…). No pueden terminar en ninguno de los seis sufijos de la tabla.

Convenciones al preguntar:

- Enter acepta el valor entre corchetes. En una variable opcional con valor, `-` la deja vacía.
- Una sensible con valor muestra «[Enter para mantener el actual]».
- Un valor no válido muestra el motivo y repite la pregunta.
- El estilo visual es el de los samples (`sample-minerva/env.sh:22-28`, `:119-190`). Sin colores si la salida no es un terminal, con `--no-color` o con `NO_COLOR`.

Ejemplo de paso propio completo:

```bash
wizard_step_title "Aprobación: cuatro ojos"

four_eyes_ask() {
  wizard_ask FOUR_EYES
}

four_eyes_summary() {
  wizard_summary_line "Cuatro ojos" "$([[ $FOUR_EYES == true ]] && echo sí || echo no)"
}
```

## A7. Ciclo de una ejecución

1. Analiza la línea de órdenes. Comprueba la versión de bash. Carga los ficheros de los pasos y comprueba `wizard_requires`, `wizard_after` y `wizard_needs_command`.
2. Carga el esquema del proyecto y los ficheros de papeles de los módulos listados. Comprueba los enlaces: papeles inexistentes, repetidos u obligatorios sin enlazar.
3. `<step>_preflight` de cada paso (en una ejecución parcial, solo de los pedidos y de los que añade `wizard_follows`).
4. Asigna los valores por defecto. Si hay `.env`: carga las claves conocidas (presente y vacía cuenta como vacía; ausente conserva el valor por defecto), guarda los valores previos y aparta las claves desconocidas. Avisa de cada variable del esquema que además esté exportada en el entorno de quien ejecuta: los programas que lance el asistente verán el valor del asistente.
5. Carga `setup/migrations.sh` si existe: aplica `wizard_renamed` y `wizard_retired`, y ejecuta el resto de su código, que puede usar `wizard_set`.
6. Preguntas: `<step>_ask` de cada paso, en orden, con cabecera numerada. El paso reservado `vars` pregunta, por secciones, las variables `@ask` del proyecto que ningún paso haya preguntado ya en esta ejecución.
7. Secretos: en una ejecución completa e interactiva, si ya hay valores generados, una sola pregunta «¿Regenerar?» (por defecto, no) que lista nombres y etiquetas, sin los `@regenerate=never`. Después genera en memoria los vacíos. En una ejecución parcial no pregunta; solo genera los que falten.
8. Valida todo: tipos, obligatorias, y que ningún valor lleve `'` ni saltos de línea. Dice qué variable falla, nunca su valor.
9. Resumen: `<step>_summary` de cada paso y una línea de secretos («N conservados, M nuevos»). Pregunta «¿Guardar?» (por defecto, sí). Si la respuesta es no: «No se ha cambiado nada» y código 0.
10. Aplica, con un bloqueo `flock` si está disponible: `<step>_apply` en orden, escribe el `.env`, ejecuta los `<step>_check`.
11. Aviso final: nombres de los secretos generados y dónde consultarlos, las notas de `wizard_note` y el texto de `wizard_next_step`.

Trampas: `ERR` con la línea; `INT` con «Cancelado». Antes del paso 10 el mensaje afirma que no se ha cambiado nada; durante el paso 10, dice qué paso estaba en curso. Los temporales se borran en `EXIT`. `umask 077` desde el principio.

## A8. Secretos

- Generadores (lista cerrada), con `openssl rand` como fuente:

| `KIND(n)` | Resultado |
|---|---|
| `hex(n)` | n bytes aleatorios en hexadecimal (2n caracteres) |
| `base64(n)` | n bytes en base64 estándar |
| `urlsafe(n)` | n bytes en base64 para URL, sin relleno |
| `password(n)` | n caracteres de `[A-Za-z0-9]` |
| `digits(n)` | n dígitos; el primero no es 0 |
| `readable(n)` | n caracteres de `abcdefghjkmnpqrstuvwxyz23456789`, en grupos de 5 separados por guion |

- Se guardan solo en el `.env`. Nunca se toman del ejemplo.
- Se conservan si ya tienen valor; se generan si faltan, también en ejecuciones parciales y aunque la función a la que sirven esté desactivada.
- Un secreto con formato propio (por ejemplo, un prefijo) se declara `@sensitive @computed` y lo rellena un paso con `wizard_generate`.

## A9. Línea de órdenes

```
./env.sh                    asistente completo
./env.sh <step> [<step>…]   solo esos pasos y los que dependen de ellos; se reescribe el .env entero
./env.sh check              valida sin cambiar nada; código 1 si algo falla
./env.sh renew              renueva lo que caduca (certificados) y lo que depende de ello
./env.sh example            regenera .env.example
./env.sh list               tabla de variables: nombre, papel, sección, tipo, marcas; y papeles sin enlazar
./env.sh scaffold <module>… bloque de papeles de un módulo, listo para pegar en .env.schema
./env.sh help | -h | --help
./env.sh version

Opciones:
  --answers FILE            sin preguntas: respuestas en formato KEY=valor
  --yes                     sin preguntas: acepta los valores actuales o por defecto
  --dry-run                 llega hasta el resumen y no aplica
  --regenerate[=VAR,…]      regenera los secretos (todos los permitidos o los indicados)
  --no-color
```

- Nombres reservados, que ningún paso puede usar: `check`, `renew`, `example`, `list`, `scaffold`, `help`, `version`, `vars`, `wizard`.
- **Ayuda**: la genera la librería. Muestra el nombre del proyecto, la versión de wizard, el uso, las órdenes, los pasos del proyecto con su título, las opciones y los ficheros que usa. En español.
- **Sin preguntas** (`--answers` o `--yes`): `wizard_ask` y `wizard_prompt` toman el valor del fichero de respuestas; si falta, el actual o el valor por defecto. `wizard_confirm` usa `ANSWER_KEY` si viene en el fichero; si no, su valor por defecto. El fichero de respuestas lleva los nombres y valores del proyecto, así que puede ser otro `.env`. Los errores de validación se acumulan y se muestran todos antes de salir con código 1. La confirmación final se da por aceptada.
- Si la entrada no es un terminal y no hay `--answers` ni `--yes`, termina con un error que lo explica.
- En una ejecución parcial se ejecutan `ask`, `summary` y `apply` solo de los pasos pedidos y de los que los siguen (`wizard_follows`, A6), en el orden de `wizard_steps`, y los `check` de todos. Al empezar, un aviso dice qué pasos se han añadido y por qué: «Se añade el paso «letsencrypt» (Let's Encrypt) porque depende de «tls».»
- `renew` no pregunta nada: carga el `.env`, ejecuta `<step>_renew` en orden bajo el mismo bloqueo y no reescribe el `.env`. Pensado para cron.
- Códigos de salida: 0 correcto, 1 fallo, 2 uso incorrecto, 130 interrupción.
- Ajustes del núcleo, que sirven también para las pruebas: `WIZARD_ENV_FILE` (`.env`), `WIZARD_SCHEMA` (`.env.schema`), `WIZARD_EXAMPLE` (`.env.example`), `WIZARD_SETUP_DIR` (`setup`), `WIZARD_BACKUPS` (3), `WIZARD_ENV_MODE` (600).

## A10. Escritura del `.env`

- Cabecera con fecha y versión de wizard. Secciones y variables en el mismo orden que el `.env.schema` del proyecto, y al final «Otras variables (añadidas a mano; el asistente las conserva)» con las claves desconocidas tal cual.
- Con los nombres del proyecto. Los papeles guardan el valor estándar del módulo; las variables propias con `@values`, el valor del proyecto.
- Formato `KEY='valor'`, siempre entre comillas simples.
- Las claves retiradas no se escriben y se avisa de cada una.
- Temporal en el mismo directorio, permisos `WIZARD_ENV_MODE`, comprobación de que cada clave del esquema aparece una vez, y `mv`.
- Antes de sustituir: copia `.env.bak.YYYYmmdd-HHMMSS` con permisos 600; se conservan las `WIZARD_BACKUPS` más recientes.

## A11. `.env.example` generado y `check`

`./env.sh example` escribe un fichero determinista (sin fechas), con permisos 644 y cabecera «Generado desde .env.schema. No editar». Mantiene secciones y comentarios, quita los decoradores y los traduce a texto: `# Valores: A, B, C`, `# Número entre 5 y 480`, `# Obligatorio`, `# Secreto: lo genera ./env.sh`, `# Secreto: se pregunta`, `# Lo calcula ./env.sh`, `# Ejemplo: …`. Los valores que muestra son los del proyecto. Sensibles, generadas y calculadas van vacías.

`./env.sh check` no cambia nada y falla (código 1, con la lista completa) si:

1. El esquema no cumple A5, incluidos los enlaces de papeles y lo que exige cada módulo en su `preflight`.
2. `.env.example` no coincide con el que se generaría.
3. Existe `.env` y: falta una clave del esquema, un valor no cumple su tipo, una obligatoria o generada está vacía, o queda una clave retirada. Permisos distintos de `WIZARD_ENV_MODE`: solo aviso.
4. Algún `<step>_check` falla.

`check` avisa también, sin fallar, de las variables del esquema que estén exportadas en el entorno (A7, paso 4).

## A12. Recursos con estado

Reglas comunes a todo módulo que crea ficheros fuera del `.env`:

- **Decidir en `ask`, hacer en `apply`.** `ask` mira lo que hay y anota qué se hará; `apply` lo hace.
- **Reutilizar por defecto.** Un recurso existente y válido se mantiene sin preguntar o proponiéndolo como opción por defecto.
- **Sustituir de forma atómica.** Se escribe en un temporal del mismo directorio y se mueve. Un par certificado y clave se instala entero o no se instala (`sample-minerva/certbot.sh:37-50`).
- **Copia de lo sustituido.** Lo que se reemplaza pasa a `$PKI_DIR/.backup/<fecha>/` (700), con su ruta dentro de la PKI; se conservan las `WIZARD_BACKUPS` copias más recientes (3), como las del `.env` (D44).
- **Permisos al escribir.** Cada función deja modo y grupo correctos en lo que crea; no hay un barrido final.
- **Caducidad.** `check` avisa de lo que caduca en menos de `WIZARD_PKI_RENEW_DAYS` (30) y falla con lo caducado. `renew` renueva lo que el propio wizard emitió.

## A13. Módulos

Cada módulo documenta en la cabecera de su `.sh` sus papeles, sus ajustes y sus funciones de ayuda.

- **Papeles**: lo que sigue son nombres de papel, no variables del `.env`. Los marcados «obligatorio» tienen que estar enlazados; los demás, solo si el proyecto quiere esa variable (A5).
- **Valores**: los de cada `enum` que sigue son los que se guardan en el `.env`, sin traducción. Son los de Plusvalía (`sample-plusvalias/.env.example`) pasados a inglés. Los `boolean` guardan `true` o `false`.
- **Ajustes**: nombres de perfiles, carpetas y ficheros, plazos y tamaños. Todos tienen un valor por defecto y el proyecto los cambia en su `env.sh` antes de `wizard_run`. Ningún nombre de este tipo va escrito a fuego en el código.
- Todo módulo que pregunta algo aporta su línea al resumen; el paso `vars` resume cada variable que pregunta con su etiqueta y su valor (las sensibles, como «definida» o «vacía»).

### `domain`
- Papeles: `DOMAIN_NAME` (domain, obligatorio), `PORT_HTTP` y `PORT_HTTPS` (publish; sin enlazar no se preguntan y valen 80 y 443), `PUBLIC_URL` (calculado).
- `PUBLIC_URL` es `https://dominio`, con el puerto si no es 443. Si alguien la cambió a mano en el `.env`, se mantiene con un aviso (`sample-plusvalias/env.sh:188-192`, `:447-453`).

### `mail`
- Papeles: `MAIL_MODE` (`enum(none, smtp, relay, oauth2)`, obligatorio), `MAIL_HOST`, `MAIL_PORT` (port), `MAIL_TLS` (`enum(starttls, tls, none)`, calculado), `MAIL_USERNAME`, `MAIL_PASSWORD` (sensible), `MAIL_FROM_ADDRESS` (email), `MAIL_FROM_NAME`, `MAIL_OAUTH_GRANT` (`enum(client_credentials, refresh_token)`), `MAIL_OAUTH_TOKEN_URL` (url), `MAIL_OAUTH_CLIENT_ID`, `MAIL_OAUTH_CLIENT_SECRET` y `MAIL_OAUTH_REFRESH_TOKEN` (sensibles), `MAIL_OAUTH_SCOPE`.
- Un modo solo se ofrece si el proyecto ha enlazado todos los papeles que necesita: `smtp`, servidor, puerto, usuario y contraseña; `relay`, servidor y puerto; `oauth2`, servidor, puerto, usuario, URL del token, cliente y secreto. `none` se ofrece siempre. Así, un proyecto cuya aplicación no admite OAuth2 simplemente no enlaza esos papeles.
- Los demás papeles sin enlazar ni se preguntan ni se guardan. Sin `MAIL_OAUTH_GRANT`, la concesión es `refresh_token` si `MAIL_OAUTH_REFRESH_TOKEN` está enlazado y `client_credentials` si no. Sin `MAIL_TLS`, no se pregunta por STARTTLS.
- Flujo y avisos como `sample-plusvalias/env.sh:216-324`: menú con el modo actual por defecto; puertos por defecto 587 y 25; `MAIL_TLS` es `tls` con el 465 y, en relay, se pregunta si admite STARTTLS; OAuth2 con Microsoft 365 (pide el tenant), Google Workspace u otro; el remitente por defecto es el usuario. Al cambiar de modo se limpian las variables que ya no aplican.

### `compose`
- Papeles: `COMPOSE_PROFILES`, `COMPOSE_FILE`. No pregunta nada. Una función que necesite un papel sin enlazar falla y lo explica.
- El proyecto puede guardarlos con otro nombre: el módulo se los pasa a `docker compose` por el entorno con los nombres que Compose espera. Que el arranque del proyecto los lea es cosa del proyecto.
- Funciones: `compose_profile_enable NAME`, `compose_profile_disable NAME`, `compose_profile_has NAME` (comparación por elemento exacto, sin tocar los demás: `sample-plusvalias/env.sh:338-348`), `compose_files_set FILE…` (une con `:` y comprueba que existen), `compose_service_running SERVICE`, `compose_run ARGS…` (`docker compose` con el `.env`, los perfiles y los ficheros del proyecto; D58).
- Ajustes: `WIZARD_COMPOSE_MIN_DOCKER` (vacío), `WIZARD_COMPOSE_SCAN_FILES` (ficheros de compose en los que buscar variables; por defecto, los de `COMPOSE_FILE`).
- `preflight`: `docker`, `docker compose` v2, acceso a Docker y versión mínima (`sample-plusvalias/env.sh:412-430`).
- `check`: `docker compose --env-file "$WIZARD_ENV_FILE" config --quiet`; falla si Compose avisa de variables sin definir (`sample-minerva/env.sh:869-874`); falla si el compose usa una variable que no está en el esquema; informa, sin fallar, de las variables del esquema que el compose no usa. Lista de variables con `docker compose config --variables` si la versión lo admite; si no, con `grep` sobre los ficheros.

### `observability`
- Papeles: `OBSERVABILITY_ENABLED` (boolean), `GRAFANA_PORT` (port), `GRAFANA_PASSWORD` (sensible; propone `@generate=password(24)`), `DOCKER_GID` (calculado).
- Ajustes: `WIZARD_OBSERVABILITY_PROFILE` (`obs`; vacío para no tocar perfiles), `WIZARD_DOCKER_SOCKET` (`/var/run/docker.sock`).
- El proyecto elige cómo se guarda la decisión: en la variable enlazada a `OBSERVABILITY_ENABLED`, en el perfil de Compose o en ambos. Si no hay ni papel ni perfil, `preflight` falla. Al releer manda el papel si está enlazado; si no, el perfil.
- Pregunta «¿Activar la observabilidad?» con lo actual como valor por defecto; sin papel, la clave de respuesta es `OBSERVABILITY_ENABLED`. Sin el socket de Docker la deja desactivada y lo explica. `DOCKER_GID` es el grupo del socket, o 65534 si no existe (`sample-plusvalias/env.sh:350-369`, `sample-minerva/env.sh:745-751`). Con perfil, requiere `compose`.

### `pki`
- Papeles: `PKI_DIR` (ruta absoluta) y `CERTS_GID`, ambos calculados.
- Ajustes: `WIZARD_PKI_DIR` (`../pki`), `WIZARD_PKI_CA_SUBDIR` (`ca`), `WIZARD_PKI_PUBLIC_SUBDIR` (`public`), `WIZARD_PKI_CLIENTS_SUBDIR` (`clients`), `WIZARD_PKI_ORGANIZATION` (nombre del proyecto), `WIZARD_PKI_CA_DAYS` (3650), `WIZARD_PKI_CERT_DAYS` (825), `WIZARD_PKI_CA_BITS` (4096), `WIZARD_PKI_KEY_BITS` (2048), `WIZARD_PKI_RENEW_DAYS` (30).
- Estructura: la carpeta de las CA (700, ficheros 600; nunca se monta en un contenedor), la pública (750, ficheros 640; certificado del dominio), la de clientes (700/600) y los directorios por servicio que el proyecto cree con `pki_dir_ensure`.
- `CERTS_GID` es el grupo de `PKI_DIR`. Si ese grupo es el de root, falla con la instrucción para corregirlo (`sample-minerva/env.sh:302-304`). Si `PKI_DIR` cae dentro del repositorio y git no lo ignora, falla.
- Funciones (las rutas, absolutas o relativas a `PKI_DIR` y siempre dentro; las que escriben, solo en `apply` y `renew`):
  - `pki_path [NAME]`: ruta de `PKI_DIR` o de `NAME` dentro, en cualquier fase (D40).
  - `pki_dir_ensure NAME [--private]`.
  - `pki_ca_ensure NAME CN`: crea la CA si falta, con extensiones explícitas que no dependen del `openssl.cnf` del sistema (`sample-sensia/env.sh:318-334`).
  - `pki_issue CA (BASENAME | --cert FILE --key FILE) --cn CN (--server|--client) [--san LIST] [--days N] [--force]`: clave y certificado firmados por la CA (`sample-sensia/env.sh:305-314`), en `BASENAME.crt` y `BASENAME.key` o en los ficheros que se digan (D39). Mantiene el existente si lo firmó esa CA, coincide en clave, CN, SAN y uso, y le quedan más de `WIZARD_PKI_RENEW_DAYS`. Deja en `REPLY` `issued` o `kept`.
  - `pki_is_current CA (BASENAME | --cert FILE --key FILE) --cn CN (--server|--client) [--san LIST]`: ¿lo mantendría `pki_issue`? No escribe (D40).
  - `pki_install_files SRC DEST [SRC DEST]…`: instala ficheros de fuera con las reglas de A12; `REPLY`, cuántos ha sustituido (D40).
  - `pki_publish_ca CA DEST`: copia el certificado público de la CA.
  - `pki_validate_pair CERT KEY [DOMAIN]`: errores si no es PEM, la clave no corresponde, está protegida con contraseña o ha caducado; avisos si caduca pronto, no incluye el dominio o no trae cadena (`sample-plusvalias/env.sh:195-209`).
  - `pki_fingerprint CERT`: SHA-256 en minúsculas y sin separadores.
  - `pki_days_left CERT`.

### `tls`
- Papeles: `TLS_MODE` (`enum(selfsigned, custom, letsencrypt)`), `TLS_CERT_FILE` y `TLS_KEY_FILE` (calculados: nombres de los ficheros instalados).
- Ajustes: `WIZARD_TLS_CERT_NAME` (`cert.pem`, con la cadena), `WIZARD_TLS_KEY_NAME` (`key.pem`), `WIZARD_TLS_CA_NAME` (`internal`). Los ficheros van en la carpeta pública de la PKI.
- Junto al certificado se guarda un fichero de marca con su origen (autofirmado, propio o Let's Encrypt): `<WIZARD_TLS_CERT_NAME>.origin` (D48). Es lo que usan `renew` y, si `TLS_MODE` no está enlazado, la pregunta para proponer el modo actual; en ese caso la clave de respuesta es `TLS_MODE`.
- Va después de `domain` y `pki`, y requiere los dos. Let's Encrypt solo se ofrece si `letsencrypt` está en la lista de pasos.
- `ask`: menú con el modo actual por defecto, para no sustituir por error un certificado real (`sample-plusvalias/env.sh:465-512`). Autofirmado: mantiene el actual si sigue siendo válido para el dominio (`:458-463`); si no, lo genera al aplicar con la CA de `WIZARD_TLS_CA_NAME`. Propio: pide certificado y clave, los valida con `pki_validate_pair` y, si no valen, vuelve al menú.
- `apply`: genera, copia o pide el certificado. `summary` y nota final: con autofirmado, recuerda importar el certificado de la CA en los equipos.
- `check`: existe, corresponde a la clave e incluye el dominio; si `TLS_MODE` está enlazado, coincide con el origen del certificado instalado; si no, propone `./env.sh tls` (D59, D64). La caducidad la vigila `pki_check` para todos los certificados de la PKI (D47).
- `renew`: reemite el autofirmado si le quedan menos de `WIZARD_PKI_RENEW_DAYS`; con certificado propio solo avisa. Si el certificado cambia, marca `tls-cert` con `wizard_mark_changed`.
- Función de ayuda: `tls_install CERT KEY ORIGIN`, que instala un par como certificado del dominio (para `letsencrypt`; D40).

### `letsencrypt`
- Papeles: `LETSENCRYPT_EMAIL` (email), `LETSENCRYPT_STAGING` (boolean). Sin enlazar se preguntan en cada ejecución y no se guardan, como hacen los samples.
- Ajustes: `WIZARD_LETSENCRYPT_IMAGE` (imagen de certbot fijada por resumen sha256, como `sample-plusvalias/scripts/certbot.sh:25`), `WIZARD_LETSENCRYPT_VOLUME` (volumen de datos de certbot; `certbot-data`), `WIZARD_LETSENCRYPT_WEBROOT_VOLUME` (nombre del volumen de Compose que el proxy sirve en `/.well-known/acme-challenge/`; `acme-webroot`), `WIZARD_LETSENCRYPT_PROXY_SERVICE` (`proxy`) (D54).
- Requiere `tls` y `compose`; va después de `tls` y lo sigue (`wizard_follows tls`): `./env.sh tls` pide también el certificado si se elige Let's Encrypt. Necesita `docker` y `flock`.
- Comportamiento, tomado de `sample-sensia/certbot.sh` y `sample-plusvalias/scripts/certbot.sh`:
  - Validación por webroot si el proxy está en marcha; si no, certbot atiende él mismo el puerto de `PORT_HTTP`.
  - Si había un certificado de pruebas y se pide el real, se descarta el de pruebas.
  - Pide con `--keep-until-expiring`.
  - Extrae el par del volumen sin montar carpetas del equipo, con el contenedor sin red ni capacidades (`sample-plusvalias/scripts/certbot.sh:77-81`).
  - Instala solo si ha cambiado, par entero, con los permisos y el grupo de la carpeta pública.
  - Un bloqueo impide dos ejecuciones a la vez: el de la ejecución, que con `flock` siempre se toma (D56).
- `ask`: avisos de DNS y puerto 80, correo de contacto y entorno de pruebas. `renew`: no hace nada si el certificado instalado no es de Let's Encrypt; si certbot renueva y el certificado cambia, marca `tls-cert`.

### `mtls`
- Papeles: `MTLS_ENABLED` (boolean, obligatorio), `MTLS_PORT` (publish), `MTLS_CLIENT_FINGERPRINTS` (calculado: lista de huellas).
- Ajustes: `WIZARD_MTLS_CLIENT_DAYS` (365), `WIZARD_MTLS_CLIENT_NAME` (`client`), `WIZARD_MTLS_CA_NAME` (`clients`), `WIZARD_MTLS_FINGERPRINT_SEPARATOR` (`;`).
- Comportamiento de `sample-sensia/env.sh:457-526`: CA de clientes propia, distinta de la de `tls`, que se crea aunque mTLS esté desactivado; primer certificado de cliente con su `.p12` y la contraseña en un fichero `.p12.pass` (600); reutiliza el certificado, tras preguntar, si lo firmó la CA de clientes actual y no caduca pronto; mantiene la lista de huellas (quita la del certificado sustituido y añade la nueva); admite una CA adicional del organismo (`<CA>_extra.crt`). Desactivado, `MTLS_PORT` queda ligado a `127.0.0.1`. Claves de respuesta: `MTLS_CLIENT_REUSE`, `MTLS_CLIENT_CN`, `MTLS_EXTRA_CA` (D60).
- Nota final: dónde están el `.p12` y su contraseña, y que se entreguen por canales distintos.

### `java-keystore`
- Papeles: `KEYSTORE_PASSWORD` y `TRUSTSTORE_PASSWORD` (sensibles, obligatorios; proponen `@generate=hex(16)`).
- Ajustes: `WIZARD_JAVA_KEYSTORE_DIR` (directorio bajo `PKI_DIR`; sin valor por defecto, obligatorio), `WIZARD_JAVA_KEYSTORE_FILE` (`keystore.p12`), `WIZARD_JAVA_TRUSTSTORE_FILE` (`truststore.p12`), `WIZARD_JAVA_KEYSTORE_ALIAS` (`server`), `WIZARD_JAVA_TRUSTSTORE_CAS` (nombres de las CA de confianza de la PKI; por defecto, las de clientes de `mtls`).
- `apply` (`sample-sensia/env.sh:532-566`): el keystore con el certificado del dominio; el truststore con `openssl pkcs12 -jdktrust` si la versión lo admite y, si no, con `keytool`; si no hay ninguno, falla y lo explica. Solo se reescriben si cambia su contenido de origen (resumen en `<almacén>.source`) o no se abren con su contraseña. Marca `java-keystore` al reescribir (D61).
- Va después de `tls`, `letsencrypt` y `mtls`, y los sigue (`wizard_follows tls letsencrypt mtls`): una ejecución parcial que puede cambiar el certificado o la CA de clientes rehace también los almacenes que hagan falta.
- `renew`: reconstruye el keystore si `tls-cert` está marcado (`sample-sensia/certbot.sh:150-164`).

### `gpu`
- Papeles: `GPU_ACCELERATION` (`enum(cpu, nvidia, rocm, vulkan)`, obligatorio), `VIDEO_GID` y `RENDER_GID` (calculados).
- Ajuste: `WIZARD_GPU_DEVICES_DIR` (`/dev`).
- Funciones: `gpu_detect`, `gpu_has_nvidia` (`sample-plusvalias/env.sh:590-600`).
- `ask`: propone lo detectado o lo que había; rechaza `nvidia` sin el NVIDIA Container Toolkit; avisa si faltan `/dev/kfd` o `/dev/dri`; con `rocm` o `vulkan` exige los grupos `video` y `render`, que se leen con `getent` (`sample-plusvalias/env.sh:646-667`, `sample-minerva/env.sh:568-573`; D62).

### Recarga tras renovar
Recargar el proxy o reiniciar un servicio es propio de cada proyecto. Se hace en un paso del proyecto con una función `<name>_renew` (y `<name>_apply`) que comprueba `wizard_is_changed tls-cert` (o `java-keystore`) y `compose_service_running`, y usa `compose_run`. Con `wizard_follows tls letsencrypt java-keystore`, también recarga tras `./env.sh tls`. `docs/modules.md` lleva un ejemplo.

## A14. Lo que queda fuera

- **CI y despliegue**: wizard no crea flujos de CI, no arranca ni para servicios y no toca Makefiles. El README solo da instrucciones.
- Traducción de mensajes.
- Cambiar desde el esquema las opciones de un módulo, sus textos o los valores que guarda: son parte de la acción (A2, punto 10).
- Secretos en ficheros `*_FILE` o secretos de Docker: ningún sample los usa.
- Certificados de cliente adicionales para mTLS más allá del primero.
- Validación del bastionado del compose (`sample-minerva/ci/compose.mjs`) y parada de servicios desactivados (`sample-plusvalias/scripts/parar_desactivados.sh`): son política y operación de cada proyecto.

## A15. Calidad

- `set -Eeuo pipefail` en el punto de entrada; la librería funciona bajo ese modo. Nada de `eval` sobre datos. Acceso indirecto con `printf -v` y `${!var}`.
- Guía de estilo de shell de Google: dos espacios, `local` en todas las variables de función, funciones en `snake_case`.
- Cada fichero fuente empieza con `# SPDX-License-Identifier: EUPL-1.2`.
- ShellCheck sin avisos; cada excepción, con su comentario.
- Pruebas con bats-core (1.10 o posterior; solo en desarrollo, nunca en el servidor). `tests/run.sh` lanza ShellCheck y bats. Si no están instalados en tu entorno, dímelo; no los sustituyas por otra cosa.
- Las pruebas usan directorios temporales y los ajustes `WIZARD_*`. Para `docker`, un ejecutable falso en el `PATH` que apunta las órdenes y falla donde se le pide (`sample-minerva/ci/prueba-certbot.sh:15-37`). Para `openssl`, el real, con claves de 2048 bits.
- Toda pieza se entrega con sus pruebas. Cada fallo de validación tiene una prueba. Ninguna prueba deja ver el valor de un secreto en la salida.

## A16. Documentación y licencia

- **`wizard/README.md`**: qué es y para quién; requisitos; inicio rápido con `install.sh`; ficheros que escribe el proyecto; referencia breve del esquema; cómo escribir un paso propio; módulos disponibles; órdenes y opciones; modo sin preguntas; renovación con cron; actualización de la copia en `vendor/`; y un apartado «CI y despliegue» que solo da instrucciones: llamar a `./env.sh check` desde la CI o un gancho pre-push, y antes de arrancar los servicios.
- **`templates/project/README.snippet.md`**: apartado listo para pegar en el README de cada proyecto, dirigido a quien instala en el servidor: preparación del grupo y de la carpeta de la PKI, primera instalación, reconfiguración por partes, dónde consultar las claves, copias del `.env`, importar la CA interna en los equipos y renovación.
- **`docs/schema.md`**, **`docs/step-contract.md`**, **`docs/modules.md`**: referencia completa de A5, A6 y A13.
- **`docs/decisions.md`**: una entrada por decisión que tomes sin estar en este documento (contexto, opciones, decisión).
- **`CHANGELOG.md`** con el formato de Keep a Changelog y versiones semánticas.
- **Licencia**: EUPL 1.2. `LICENSE` en la raíz del monorepo con el texto oficial en español, tomado de https://joinup.ec.europa.eu/collection/eupl/eupl-text-eupl-12. No lo escribas de memoria: si no puedes descargarlo, déjalo pendiente y dímelo. `install.sh` copia `LICENSE` a `vendor/wizard/`.

## A17. `install.sh`

`wizard/install.sh <ruta-del-proyecto>`:

1. Copia `lib/` a `<proyecto>/vendor/wizard/`, con `VERSION`, `LICENSE` y un `MANIFEST.sha256` de todos los ficheros copiados (formato, abajo).
2. Si no existen, crea `env.sh`, `.env.schema` y `setup/` desde `templates/project/`. Nunca sobrescribe ficheros del proyecto.
3. Si ya había una copia, muestra la versión anterior y la nueva, y los cambios del `CHANGELOG.md` entre ambas.

**`MANIFEST.sha256`** es exactamente la salida de `sha256sum`: una línea por fichero (64 cifras hexadecimales, dos espacios y la ruta), con rutas relativas a `vendor/wizard/` sin `./` delante, ordenadas con `LC_ALL=C`. Lista todos los ficheros copiados, incluidos `VERSION` y `LICENSE`, y no se lista a sí mismo. Así se comprueba sin wizard: `cd vendor/wizard && sha256sum --check MANIFEST.sha256`.

`./env.sh version` muestra la versión y avisa de cada fichero de `vendor/wizard/` modificado, ausente o que no esté en el manifiesto.

---

# Parte B · Plan por iteraciones

Reglas para todas:

1. Una iteración por conversación. No adelantes trabajo de las siguientes; no cierres la puerta a nada de la parte A.
2. Rama `feat/wizard-<n>-<slug>` desde `main`. Commits pequeños con Conventional Commits en inglés. No hagas `push` ni fusiones: me lo dices y lo reviso.
3. Antes de cada commit: `tests/run.sh` sin fallos.
4. Si algo de este documento es ambiguo y afecta a la API pública, al formato del esquema o al del `.env`, pregúntame antes. En lo demás, decide, anótalo en `docs/decisions.md` y sigue.
5. Si al implementar ves que este documento se contradice o se queda corto, dímelo y propón el cambio; no lo corrijas en silencio.
6. Al terminar: actualiza `docs/progress.md` (hecho, pendiente, decisiones, cómo probarlo), `CHANGELOG.md` y `VERSION`; y dime qué criterios se cumplen, con la salida de `tests/run.sh`.

### Iteración 1 · Esquema, `.env` y secretos (0.1.0)

- Preparación: mueve los tres `sample-*` a `wizard/docs/research/` sin modificarlos; crea la estructura de A4, `LICENSE`, el `README.md` de la raíz (una línea por utilidad), `.gitignore`, `.editorconfig`, `tests/run.sh` y `docs/progress.md`. Primer commit en `main` con esto; después, la rama.
- Núcleo: `ui`, `types`, `schema`, `envfile`, `secrets`.
- Órdenes: `list`, `example`, `version`, `help`, y la parte de `check` que no depende de pasos (puntos 1 a 3 de A11).
- **Hecho cuando**: cada tipo, decorador y regla de coherencia de A5 tiene pruebas, también de error con `fichero:línea`; cargar y escribir un `.env` cumple A10 (vacíos respetados, desconocidas conservadas, rotación, permisos, comillas rechazadas, escritura atómica); los seis generadores tienen prueba de formato; `example` es determinista; con un fichero de papeles de prueba, un esquema con `@role` produce `list`, `example` y `.env` solo con los nombres del proyecto y los valores estándar del papel; un papel sin enlazar no aparece en ningún fichero; una variable propia con `@values` guarda el valor del proyecto y, al releer, el código ve el canónico; cada error de `@role` y de `@values` de A5 tiene su prueba, incluidos `@values` junto a `@role` y la correspondencia que no es uno a uno.

### Iteración 2 · Pasos, ciclo y línea de órdenes (0.2.0)

- Núcleo: `steps`, `runner`, `cli`, `files`, migraciones, el paso `vars`, y el resto de `check`.
- Toda la API de A6 y todas las opciones de A9, incluido `renew` (sin módulos que lo usen todavía).
- `install.sh`, `templates/project/` y `examples/demo/` con el paso `vars` y un paso propio.
- **Hecho cuando**: nada se escribe antes de confirmar; «no» en «¿Guardar?» no cambia nada; `--dry-run`, `--yes`, `--answers` (con errores acumulados) y la entrada sin terminal se comportan como dice A9; una ejecución parcial reescribe el `.env` conservando lo demás; `--regenerate` y `@regenerate=never` funcionan; `wizard_renamed` y `wizard_retired` funcionan; una variable nueva `@ask @type=enum(A, B, C)` se pregunta con menú y un valor `D` se rechaza al preguntar, en `--answers` y en `check`, sin escribir código; `./env.sh help` lista órdenes, opciones y pasos con su título; un módulo de prueba funciona sin cambios en su código con sus papeles enlazados a nombres distintos, también con `--answers` y en `check`, y con un papel opcional sin enlazar; `scaffold` imprime un bloque que, pegado tal cual, pasa `check`; el `env.sh` de `examples/demo/` tiene menos de 15 líneas; ningún fichero de `lib/core/` menciona `docker`, `compose`, `nginx`, `openssl x509` ni variables de módulos.

### Iteración 3 · Módulos sin PKI (0.3.0)

- `domain`, `mail`, `compose`, `observability`.
- `examples/demo/` los usa; `README.md` y `docs/modules.md` los documentan.
- **Hecho cuando**: cada rama del flujo de correo tiene prueba (cuatro modos, tres proveedores de OAuth2, cambio de modo que limpia variables); los perfiles se añaden y quitan sin tocar los demás; `compose_check` falla con una variable del compose ausente del esquema y con una sin definir, usando el `docker` falso; `./env.sh mail` solo pregunta el correo; para demostrar que `mail` no depende de cómo llame cada proyecto a sus variables, sus pruebas se ejecutan sobre tres proyectos de prueba: uno con el bloque de `scaffold` sin tocar, uno con los nombres de variable de `sample-sensia/.env.example:45-62`, y uno que no enlaza los papeles de OAuth2, al que no se le ofrece ese modo; en los tres, el `.env` guarda los mismos valores estándar; `examples/demo/` usa nombres propios en al menos tres papeles.

### Iteración 4 · PKI y TLS (0.4.0)

- `pki` y `tls` (autofirmado y certificado propio), las reglas de A12 y `renew` para el autofirmado.
- **Hecho cuando**: la CA se crea una vez y se reutiliza; `pki_issue` mantiene un certificado válido y lo reemite si cambia el SAN, la CA o le queda poco; un certificado propio caducado, con clave ajena o con contraseña se rechaza y vuelve al menú; los permisos y el grupo son los de A13; lo sustituido queda en `.backup/`; cancelar en el resumen no crea ni la carpeta de la PKI; `check` avisa de la caducidad próxima.

### Iteración 5 · Let's Encrypt, mTLS, almacenes de Java y GPU (0.5.0)

- `letsencrypt`, `mtls`, `java-keystore`, `gpu`, y el ejemplo de recarga tras renovar.
- **Hecho cuando**: con el `docker` falso se prueban, como mínimo, los casos de `sample-minerva/ci/prueba-certbot.sh:83-89` adaptados (emisión por webroot y por puerto, fallo de Let's Encrypt, renovación con y sin certificado nuevo, par incompleto que deja el anterior); el paso de pruebas a real descarta el de pruebas; mTLS genera el `.p12`, su contraseña y la huella, y la reutilización y la sustitución actualizan la lista; los almacenes se generan con `openssl` y, simulando su ausencia, con un `keytool` falso; `renew` reconstruye el keystore solo si cambió el certificado; `gpu_detect` devuelve cada caso con un directorio de dispositivos de prueba.

### Iteración 5.1 · `wizard_follows` (0.5.1)

- Declaración nueva de paso, fuera de las funciones: `wizard_follows STEP…` (A6). Si una ejecución parcial pide alguno de esos pasos, este se ejecuta también (`ask`, `summary` y `apply`), en el orden de `wizard_steps`. Transitiva. Los pasos que no están en la lista se ignoran. En una ejecución completa no cambia nada. Al empezar, un aviso dice qué pasos se han añadido y por qué.
- `letsencrypt` declara `wizard_follows tls`; `java-keystore`, `wizard_follows tls letsencrypt mtls`.
- **Hecho cuando**: la declaración tiene pruebas (transitiva, ignorada si el paso no está en la lista, sin efecto en la ejecución completa, el aviso); `./env.sh tls` con Let's Encrypt pide el certificado; `./env.sh tls` rehace el keystore.

### Iteración 6 · Paridad con SensIA y Plusvalía

Dividida en dos a petición de Luis (D70). En las dos: corrige en wizard lo que la paridad destape.

#### 6a · SensIA (0.6.0)

- `examples/parity-sensia/` según la parte C, con sus pruebas de extremo a extremo y su sección de `docs/parity.md`.

#### 6b · Plusvalía (0.6.1)

- `examples/parity-plusvalia/` según la parte C, con sus pruebas de extremo a extremo y su sección de `docs/parity.md`.

### Iteración 7 · Paridad con Minerva y cierre (1.0.0-rc.1)

- `examples/parity-minerva/` según la parte C.
- Revisión final: `README.md` completo, `docs/` al día, `CHANGELOG.md`, y `docs/parity.md` sin filas pendientes.
- Borra `docs/build-prompt.md` y `docs/progress.md`; lo que deba conservarse pasa a `docs/decisions.md`.
- Los samples de `docs/research/` no se conservan tal cual: se borran o se adaptan como ejemplos. Pregúntame cuál antes de cerrar.

---

# Parte C · Paridad con los samples

**Qué significa paridad**: cada ejemplo `parity-*` es un proyecto montado con wizard que hace lo mismo que el `env.sh` original: las mismas preguntas y decisiones, los mismos ficheros en disco y un `.env` con las mismas variables y los mismos nombres que el original.

- Los nombres originales se consiguen con `@role`; las carpetas, ficheros y perfiles originales, con los ajustes de cada módulo.
- Las variables que el original no tiene no se enlazan.
- **Diferencia admitida y esperada**: las variables enlazadas a un papel guardan los valores estándar de wizard, no los del original. Ejemplo: en SensIA, `SMTP_AUTH_METHOD` guardará `smtp` donde hoy guarda `PLAIN`. No se añaden variables para reproducir los valores antiguos.
- Las variables propias de cada proyecto conservan sus valores originales, con `enum` o `@values`.
- `docs/parity.md` recoge la correspondencia variable a variable y función a función, con cada diferencia de valor.

Cada ejemplo lleva: `env.sh`, `.env.schema`, `.env.example` generado, `setup/` con sus pasos propios, un `docker-compose.yml` mínimo de pega que referencia todas las variables, y dos ficheros de respuestas (instalación típica y la variante más distinta) con sus pruebas.

Si una capacidad no cabe sin cambiar la parte A, para y pregúntame.

### Minerva (`sample-minerva/env.sh`)

| Original | En wizard |
|---|---|
| `comprobar_dependencias` `:229` | `preflight` de `compose` y `pki` |
| `preparar_directorios` `:298` | `pki` |
| `paso_dominio` `:250` | `domain`; paso propio para el proxy delante (`:259-271`); zona horaria y días de conservación, en el esquema |
| `paso_ca` `:308`, `paso_ssl` `:384` | `pki`, `tls`, `letsencrypt` |
| `paso_secretos` `:408` | `@generate` en el esquema; paso propio para el correo del administrador por defecto, la clave con prefijo (`:423`) y la contraseña inicial que solo se crea en una instalación nueva y se puede borrar después (`:428-433`) |
| `paso_widget` `:442` | paso propio con `--validate` |
| `paso_llm` `:458`, `paso_gpu_ollama` `:541` | paso propio; `gpu`; `compose_files_set` |
| `paso_clave_gcp` `:576` | paso propio con `wizard_prompt --type file`, `wizard_path_in_repo` y `wizard_install_file` |
| `paso_observabilidad` `:596` | `observability`; paso propio para el generador y los perfiles `llm` y `ollama` |
| `paso_correo` `:630` | `mail`; paso propio para el segundo factor |
| `paso_permisos` `:742` | `pki` y `observability` |
| `paso_resumen` `:765`, `escribir_env` `:817`, `verificar_compose` `:861`, `aviso_final` `:877` | núcleo, `compose` y `wizard_note` |
| `certbot.sh` | `letsencrypt` y `./env.sh renew` |

### SensIA (`sample-sensia/env.sh`)

| Original | En wizard |
|---|---|
| `paso_dominio` `:282` | `domain` |
| `paso_ca` `:338` (dos CA y su certificado público en cada servicio) | `pki`, `mtls` y paso propio con `pki_publish_ca` |
| `paso_ssl` `:409` | `tls`, `letsencrypt` |
| `paso_certificados_internos` `:435` | paso propio con `pki_dir_ensure` y `pki_issue` |
| `paso_mtls` `:457` | `mtls` |
| `paso_almacenes_java` `:532` | `java-keystore` |
| `paso_secretos` `:572` | esquema; paso propio para el administrador por defecto |
| `paso_smtp` `:607` | `mail`, con los nombres originales mediante `@role` y los valores estándar |
| `paso_observabilidad` `:688` | `observability`; paso propio para las variables de trazas |
| `paso_permisos` `:709` | `pki` |
| `certbot.sh:150-176` (keystore y recarga tras renovar) | `java-keystore_renew` y paso propio de recarga |

### Plusvalía (`sample-plusvalias/env.sh`)

| Original | En wizard |
|---|---|
| `./env.sh correo` y `obs` `:812`, `:825-845` | ejecución parcial |
| `cargar_anteriores` `:380-402` | `setup/migrations.sh` |
| `paso_dominio` `:432` | `domain`; el puerto local, en el esquema |
| `paso_certificado` `:465`, `aplicar_certificado` `:515` | `tls`, `letsencrypt` |
| `paso_modelo` `:602` | paso propio; `gpu`; importación de la clave de la nube; `compose_files_set` |
| `paso_claves` `:570`, `scripts/clave_nueva.sh` | `@generate` (`urlsafe` y `readable`) |
| `paso_correo` `:216` | `mail`; paso propio que activa el perfil del correo |
| `paso_obs` `:350` | `observability` |
| `paso_cuatro_ojos` `:328` | `vars` |
| `scripts/comprobar_claves.sh` | `./env.sh check` |
| `scripts/env_desarrollo.sh` | `./env.sh --yes --answers ../.env` con `WIZARD_ENV_FILE` y `WIZARD_SCHEMA` de cada subproyecto |
| `scripts/certbot.sh` | `letsencrypt` y `./env.sh renew` |
