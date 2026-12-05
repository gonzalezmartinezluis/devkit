# Contrato de un paso

Referencia de lo que wizard 0.5.1 ofrece a un paso: el fichero, sus funciones, la API y el ciclo en el que se le llama. Un módulo es un paso reutilizable que viene con wizard; lo propio de un proyecto se escribe con este mismo contrato.

## El fichero

Un paso es un fichero `<nombre>.sh`. El nombre lleva minúsculas, cifras y guiones. Se busca primero en `setup/` del proyecto y después en `vendor/wizard/modules/`, así que un proyecto puede sustituir un módulo copiándolo a `setup/`. La lista de `wizard_steps` en `env.sh` es el único sitio donde se dice qué pasos se usan y en qué orden. Todos los ficheros se cargan al arrancar, antes de ejecutar nada.

Funciones, todas opcionales. En su nombre, los guiones del paso pasan a guiones bajos (`four-eyes` → `four_eyes_ask`):

| Función | Cuándo se llama | Puede tocar disco |
|---|---|---|
| `<nombre>_preflight` | Al arrancar: requisitos del equipo. También en `check` | No |
| `<nombre>_ask` | Fase de preguntas | No |
| `<nombre>_summary` | Resumen | No |
| `<nombre>_apply` | Tras confirmar; idempotente | Sí |
| `<nombre>_check` | `./env.sh check` y al final de cada ejecución. Devuelve distinto de 0 si algo falla, después de explicarlo con `wizard_error` | No |
| `<nombre>_renew` | `./env.sh renew` | Sí |

Fuera de las funciones, el fichero solo declara:

| Declaración | Significado |
|---|---|
| `wizard_step_title "…"` | Título en las cabeceras y en la ayuda |
| `wizard_requires PASO…` | Esos pasos tienen que estar en la lista, en cualquier posición |
| `wizard_after PASO…` | Si alguno está en la lista, tiene que ir antes que este |
| `wizard_follows PASO…` | Si una ejecución parcial pide alguno, este se ejecuta también (ver abajo) |
| `wizard_needs_command ORDEN…` | Órdenes que deben estar instaladas; se comprueba al arrancar |

Un módulo puede además dar valor por defecto a sus ajustes (`: "${WIZARD_X:=valor}"`) y hacer depender una declaración de un ajuste (`observability` declara `wizard_requires compose` solo si usa un perfil).

### `wizard_follows`

Para un paso que tiene que rehacer algo cuando cambia lo que hace otro. `letsencrypt` declara `wizard_follows tls`: `./env.sh tls` ejecuta también `letsencrypt`, que pide el certificado si se ha elegido Let's Encrypt. `java-keystore` declara `wizard_follows tls letsencrypt mtls`: tras `./env.sh tls`, el keystore se rehace con el certificado nuevo.

- Solo cuenta en una ejecución parcial (`./env.sh <paso>…`). En una completa ya se ejecutan todos.
- El paso añadido se ejecuta entero (`preflight`, `ask`, `summary` y `apply`), en su sitio de `wizard_steps`, como si se hubiera pedido. `wizard_is_partial` sigue siendo verdad.
- Es transitiva: si `java-keystore` sigue a `letsencrypt` y `letsencrypt` a `tls`, `./env.sh tls` añade los dos.
- Va en un solo sentido: `./env.sh letsencrypt` no añade `tls`.
- Los pasos que no están en la lista se ignoran, como con `wizard_after`. No pide un orden: si el paso tiene que ir después, se declara también `wizard_after`.
- Al empezar, un aviso por cada paso añadido dice de cuáles depende: «Se añade el paso «java-keystore» (Almacenes de claves de Java) porque depende de «tls» y «letsencrypt».»

Nombres que ningún paso puede usar: `check`, `renew`, `example`, `list`, `scaffold`, `help`, `version`, `vars` y `wizard`.

Un módulo puede ofrecer funciones de ayuda a otros pasos, con su nombre como prefijo (`compose_profile_enable`). No pueden terminar en ninguno de los seis sufijos de la tabla. Las funciones y variables internas de un paso empiezan por `_` y su nombre (`_mail_modes`, `_DOMAIN_URL_KEPT`).

### Ejemplo completo

```bash
wizard_step_title "Aprobación: cuatro ojos"

four_eyes_ask() {
  wizard_ask FOUR_EYES
}

four_eyes_summary() {
  wizard_summary_line "Cuatro ojos" "$([[ $FOUR_EYES == true ]] && echo sí || echo no)"
}
```

## Las variables en el código

En el código, nombres de papel y valores canónicos; en los ficheros, los nombres y valores del proyecto.

- Una variable enlazada a un papel es una variable global con el nombre del papel: `[[ $MAIL_MODE == none ]]`, aunque en el `.env` se llame `SMTP_AUTH_METHOD`.
- Una variable propia es una global con su mismo nombre y su valor canónico: `[[ $FOUR_EYES == true ]]`, aunque en el `.env` guarde `1`.
- Un papel sin enlazar también existe como global, con el valor que propone el módulo; no se guarda. Un módulo decide con `wizard_role_bound` si lo pregunta.
- El núcleo traduce al leer y al escribir. Para enseñar un nombre a quien instala: `wizard_var_name MAIL_HOST`.
- El estado propio de un paso entre `ask` y `apply` va en variables globales con el nombre del paso como prefijo.
- En pantalla se enseñan los valores canónicos; los `boolean`, como sí o no.

## API

Todo lo público empieza por `wizard_`; lo interno, por `_wizard_`.

### Proyecto (en `env.sh`)

| Función | Qué hace |
|---|---|
| `wizard_project NOMBRE` | Nombre del proyecto |
| `wizard_steps PASO…` | Pasos y módulos, en orden |
| `wizard_next_step TEXTO` | Lo que el aviso final propone hacer después |
| `wizard_run "$@"` | Ejecuta la línea de órdenes |

### Preguntar

| Función | Qué hace |
|---|---|
| `wizard_ask VAR [--default V] [--required] [--validate FN] [--options LISTA]` | Pregunta una variable del esquema (o un papel sin enlazar). Texto, tipo y validación salen del esquema. `--default` solo se usa si está vacía. `FN` recibe el valor y devuelve 0, o imprime el motivo y devuelve 1. `--options`, solo en un `enum`: los valores que se ofrecen, separados por blancos y en el orden del menú; cualquier otro se rechaza, también sin preguntas |
| `wizard_prompt VAR TEXTO [--type T] [--default V] [--required] [--secret] [--validate FN]` | Pregunta algo que no va al `.env` y lo deja en la global `VAR`. Admite los tipos del esquema y `file` (fichero existente y legible) |
| `wizard_confirm PREGUNTA [s\|n] [CLAVE]` | Devuelve 0 si la respuesta es sí. `s` o `n` es lo que vale Enter (por defecto, `n`) |

Al preguntar:

- Enter acepta lo que va entre corchetes. En una variable opcional con valor, `-` la deja vacía.
- Una secreta con valor muestra «[Enter para mantener el actual]» y nunca enseña el valor.
- Un `boolean` se pregunta como s/n; un `enum`, con un menú numerado (vale el número o el valor). Con `--options`, el menú solo lleva esos valores; si el actual no está entre ellos, Enter no lo acepta. Si cada opción necesita una explicación, el paso la imprime antes de preguntar, solo cuando `wizard_is_interactive`.
- Un valor no válido muestra el motivo y repite la pregunta.
- La ayuda de la variable se enseña encima de la pregunta; `@example`, entre paréntesis si no hay valor.

Sin preguntas (`--yes` o `--answers`):

- `wizard_ask` toma el valor del fichero de respuestas, con el **nombre del proyecto** (el del papel, si no está enlazado); si falta, el actual o el valor por defecto. Un `boolean` se escribe `true` o `false` (o los valores de `@values`), como en el `.env`.
- `wizard_prompt` lee la clave `VAR`. `wizard_confirm` lee `CLAVE` si viene en el fichero (`s`, `n`, `true`, `false`…); si no, su valor por defecto.
- Los errores no detienen el paso: se acumulan y se enseñan todos antes de terminar con código 1.

### Estado

| Función | Qué hace |
|---|---|
| `wizard_set VAR VALOR` | Da un valor, comprobando el tipo |
| `wizard_clear VAR…` | Vacía variables |
| `wizard_previous VAR` | Imprime el valor que tenía en el `.env` al empezar |
| `wizard_is_new_install` | ¿No había `.env`? |
| `wizard_is_partial` | ¿Se han pedido solo algunos pasos? |
| `wizard_is_interactive` | ¿Hay alguien a quien preguntar? |
| `wizard_has_step PASO` | ¿Está en la lista? |
| `wizard_role_bound PAPEL` | ¿Lo ha enlazado el proyecto? |
| `wizard_var_name NOMBRE` | Imprime el nombre de la variable en el proyecto |
| `wizard_generate KIND N` | Imprime un secreto nuevo |
| `wizard_was_regenerated VAR` | ¿Tenía valor y se ha sustituido en esta ejecución? |
| `wizard_mark_changed ETIQUETA` / `wizard_is_changed ETIQUETA` | Para encadenar pasos (`tls-cert`) |

### Ficheros (solo en `apply` y `renew`)

| Función | Qué hace |
|---|---|
| `wizard_install_file ORIGEN DESTINO [--mode M] [--group G] [--backup]` | Instala con un temporal en el mismo directorio y un `mv`. Modo 600 por defecto. Si el destino ya tiene ese contenido no lo reescribe. `--backup` deja una copia fechada de lo sustituido, con la misma rotación que el `.env` |
| `wizard_path_in_repo RUTA` | ¿Cae dentro del proyecto (el directorio de `env.sh`)? Sigue los enlaces simbólicos |

### Salida

| Función | Qué hace |
|---|---|
| `wizard_info`, `wizard_ok`, `wizard_warn`, `wizard_error` | Mensajes |
| `wizard_fail` | Error y fin, con código 1 |
| `wizard_summary_line ETIQUETA VALOR` | Una línea del resumen |
| `wizard_note TEXTO` | Se enseña en el aviso final |

Nunca se enseña el valor de una variable secreta.

### Migraciones (`setup/migrations.sh`)

| Función | Qué hace |
|---|---|
| `wizard_renamed ANTIGUA NUEVA` | El valor de `ANTIGUA` pasa a `NUEVA`, salvo que el fichero ya tenga `NUEVA` |
| `wizard_retired VAR…` | Claves que ya no se usan: no se vuelven a escribir |

Hablan de claves del fichero, así que usan los nombres del proyecto. El fichero puede llevar además código que adapte valores con `wizard_set` y `wizard_previous`. Se avisa de cada cambio al reescribir el `.env`; mientras quede una clave antigua en el fichero, `check` falla.

## El paso `vars`

Viene con wizard. Pregunta, por secciones y en el orden del esquema, las variables `@ask` que ningún paso anterior haya preguntado en esa ejecución, y las resume con su etiqueta y su valor (las secretas, como «definida» o «vacía»). Si el esquema tiene variables `@ask`, `vars` tiene que estar en `wizard_steps`.

## Ciclo de una ejecución

1. Línea de órdenes. Carga de los ficheros de paso; `wizard_requires`, `wizard_after` y `wizard_needs_command`. En una ejecución parcial, los pasos que añade `wizard_follows`, con su aviso.
2. Esquema y papeles. Los errores se listan todos.
3. `preflight` de cada paso pedido.
4. Valores por defecto y `.env`. Aviso de las variables exportadas en el entorno.
5. `setup/migrations.sh`.
6. `ask` de cada paso pedido, con cabecera numerada.
7. Secretos: en una ejecución completa con preguntas, «¿Regenerar?» (no, por defecto) si ya los hay; después se generan en memoria los vacíos.
8. Validación de todo. Dice qué variable falla, nunca su valor.
9. Resumen (`summary` de cada paso) y «¿Guardar?». Con un no: «No se ha cambiado nada» y código 0.
10. Bajo un bloqueo: `apply` de cada paso pedido, nueva validación, escritura del `.env` y `check` de todos los pasos.
11. Aviso final: nombres de los secretos generados, notas y siguiente paso.

Nada cambia en disco antes del paso 10. Un error inesperado dice el fichero y la línea, y si había o no cambios; una interrupción termina con código 130.

Una variable `@computed` puede rellenarse en `apply`: por eso, que una `@computed @required` esté vacía solo es un error después de aplicar, y entonces el `.env` no se escribe.

## Línea de órdenes

```
./env.sh                    asistente completo
./env.sh <paso> [<paso>…]   solo esos pasos y los que los siguen, en el orden de wizard_steps; el .env se reescribe entero
./env.sh check              valida sin cambiar nada; código 1 si algo falla
./env.sh renew              ejecuta el renew de cada paso; no pregunta ni reescribe el .env
./env.sh example            regenera .env.example
./env.sh list               tabla de variables y papeles sin enlazar
./env.sh scaffold <módulo>… bloque de papeles de un módulo, listo para pegar en .env.schema
./env.sh help | version

  --answers FICHERO         sin preguntas: respuestas en formato CLAVE=valor (puede ser otro .env)
  --yes                     sin preguntas: valores actuales o por defecto
  --dry-run                 llega hasta el resumen y no aplica
  --regenerate[=VAR,…]      regenera los secretos: todos los permitidos o los indicados
  --no-color
```

- En una ejecución parcial se ejecutan `ask`, `summary` y `apply` solo de los pasos pedidos y de los que los siguen (`wizard_follows`), y los `check` de todos. No se pregunta por los secretos; los que falten se generan.
- `--regenerate=VAR` con una variable `@regenerate=never` es un error: se comprueba antes de preguntar nada.
- Si la entrada no es un terminal y no hay `--yes` ni `--answers`, termina con código 2 y lo explica.
- Códigos de salida: 0 correcto, 1 fallo, 2 uso incorrecto, 130 interrupción.
- Ajustes, antes de `wizard_run`: `WIZARD_ENV_FILE` (`.env`), `WIZARD_SCHEMA` (`.env.schema`), `WIZARD_EXAMPLE` (`.env.example`), `WIZARD_SETUP_DIR` (`setup`), `WIZARD_BACKUPS` (3), `WIZARD_ENV_MODE` (600).
