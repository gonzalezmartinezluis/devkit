# El esquema: `.env.schema`

Referencia de lo que wizard 0.1.0 entiende. El esquema es la única fuente de las variables del `.env`: cuáles hay, en qué orden, de qué tipo y con qué documentación. Es un fichero de datos, no un programa: sin condiciones, funciones ni expresiones.

La sintaxis es un subconjunto estricto de [@env-spec](https://varlock.dev/env-spec/reference/). Se adopta la sintaxis, no la herramienta. Se lee línea a línea con bash, y cualquier cosa fuera de lo que sigue es un error con `fichero:línea`. Los errores se listan todos, no solo el primero.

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

## Estructura

| Elemento | Cómo se escribe |
|---|---|
| Cabecera | Opcional. El primer bloque de comentarios del fichero, sin líneas en blanco, cerrado por el divisor `# ---`. Solo admite los decoradores `@defaultRequired=false` y `@defaultSensitive=false`, que dejan escrito lo que wizard hace siempre: nada es obligatorio ni secreto si no se dice. Su texto pasa a `.env.example`. |
| Sección | Una línea `# --- Título ---`. Ordena el esquema, el `.env` y el ejemplo. Las variables anteriores a la primera sección no tienen título. |
| Variable | `CLAVE=valor`, con sus comentarios pegados encima, sin línea en blanco entre medias. |
| Comentario libre | Un bloque de comentarios separado por una línea en blanco de cualquier variable. Se admite en cualquier punto tras la cabecera y se copia a `.env.example` en su sitio. No puede llevar decoradores: delatan una línea en blanco puesta por descuido. |

El divisor `# ---` solo puede aparecer una vez, cerrando la cabecera. No se admiten líneas con sangría, `export`, ni valores de varias líneas. Los finales de línea de Windows se toleran.

### Comentarios de una variable

- La primera línea de texto es la **etiqueta** (y la pregunta); las siguientes, la **ayuda**.
- Las líneas que empiezan por `# @` llevan **decoradores**; puede haber varios por línea y un comentario al final (`# @ask @type=port  # nota`).
- Una variable sin comentarios no tiene etiqueta (una variable enlazada a un papel usa la del papel).

### Nombres

`[A-Z_][A-Z0-9_]*`. Se rechazan los que empiezan por `WIZARD_` y los que son variables de bash o del entorno (`PATH`, `HOME`, `IFS`, `USER`, `PWD`, `SHELL`, `LANG`, `LC_*`, `BASH*`, `UID`, `HOSTNAME`, `RANDOM`, `MAIL`…): en el código cada variable es una variable global de bash con ese nombre. `ENV` sí vale (D66): bash solo la lee al arrancar una shell interactiva en modo POSIX. Una clave no se define dos veces.

### Valores

| Forma | Ejemplo | Notas |
|---|---|---|
| Sin comillas | `LOG_LEVEL=INFO` | Se recortan los blancos. ` #` (blanco y almohadilla) inicia un comentario. |
| Comillas simples | `NAME='a # b'` | Literal. |
| Comillas dobles | `NAME="a b"` | Literal: sin escapes. |
| Vacío | `KEY=` | Válido para cualquier tipo, salvo en una variable `@required` al guardar. |

Una sola línea y sin expansión: `$HOME` es texto. Ningún valor puede llevar una comilla simple, porque el `.env` se escribe siempre como `KEY='valor'`.

## Tipos

Lista cerrada. Sin `@type`, la variable es `string`.

| `@type=` | Valida |
|---|---|
| `string` | Cualquier texto de una línea |
| `number`, `number(min=N)`, `number(max=M)`, `number(min=N, max=M)` | Entero (hasta 15 cifras, con signo opcional). Los ceros a la izquierda no son octal |
| `boolean` | `true` o `false` |
| `port` | 1 a 65535 |
| `publish` | `puerto` o `IPv4:puerto`, como lo entiende Compose |
| `domain` | Nombre de dominio (etiquetas de hasta 63 caracteres, 253 en total); se pasa a minúsculas |
| `url` | `http://` o `https://`, con host |
| `email` | Dirección solo ASCII: `algo@dominio.con.punto` |
| `timezone` | `UTC` o `Región/Ciudad`; si existe `/usr/share/zoneinfo`, la zona debe estar ahí (`UTC` vale siempre) |
| `enum(a, b, c)` | Uno de los valores (letras, cifras y `_ . : / @ + -`), sin repetir |

## Decoradores

Lista cerrada. Un decorador desconocido, repetido o mal escrito es un error.

| Decorador | Significado |
|---|---|
| `@required` / `@optional` | Vacío no admitido / admitido (lo normal). Juntos son un error |
| `@sensitive` | Secreto: se pide sin eco y nunca se muestra; vacío en el esquema y en el ejemplo |
| `@example=valor` | Se enseña como ejemplo, no como valor por defecto. Con espacios, entre comillas |
| `@ask` | El paso `vars` la pregunta siempre, en el orden del fichero |
| `@generate=KIND(n)` | Se genera si está vacía. Exige `@sensitive` |
| `@regenerate=never` | Excluida de la regeneración. Solo junto a `@generate` |
| `@computed` | La rellena un paso; ni se pregunta ni se toma del ejemplo |
| `@role=NAME` | Enlaza la variable con el papel `NAME` de un módulo |
| `@values(a=X, b=Y)` | En una variable propia `boolean` o `enum`: qué se guarda en el `.env` por cada valor |

Los que no llevan valor admiten también la forma larga `@required=true`.

Generadores (`openssl rand`; `n` entre 1 y 1024):

| `KIND(n)` | Resultado |
|---|---|
| `hex(n)` | n bytes aleatorios en hexadecimal (2n caracteres) |
| `base64(n)` | n bytes en base64 estándar |
| `urlsafe(n)` | n bytes en base64 para URL, sin relleno |
| `password(n)` | n caracteres de `[A-Za-z0-9]` |
| `digits(n)` | n dígitos; el primero no es 0 |
| `readable(n)` | n caracteres de `abcdefghjkmnpqrstuvwxyz23456789`, en grupos de 5 separados por guion |

### Coherencia

Se comprueba al cargar el esquema y en `./env.sh check`:

- El valor por defecto cumple su tipo.
- `@sensitive`, `@generate` y `@computed` exigen valor vacío en el esquema.
- `@generate` exige `@sensitive` y es incompatible con `@ask` y con `@computed`.
- `@computed` es incompatible con `@ask`.
- `@regenerate` solo vale `never` y solo junto a `@generate`.
- `@required` y `@optional` no van juntos.

## Papeles: `@role`

Un módulo no añade variables al `.env`: declara **papeles**, datos que necesita o produce. El proyecto enlaza a cada papel la variable que quiera, con su nombre, su posición, su valor por defecto y su texto.

```bash
# --- Correo saliente ---
# Método de envío
# @role=MAIL_MODE
SMTP_AUTH_METHOD=none

# @role=MAIL_PASSWORD
SMTP_PASS=
```

- El tipo, los valores, si es secreta y si es calculada los pone el papel. Junto a `@role` solo se admiten `@generate`, `@regenerate`, `@required`, `@optional` y `@example`.
- En el `.env` se guarda el valor estándar del módulo (`none`, `smtp`…), igual en todos los proyectos.
- Si la variable no tiene comentarios, la etiqueta y la ayuda son las del papel.
- En el código, la variable es una global con el **nombre del papel** (`$MAIL_MODE`), aunque en el `.env` se llame `SMTP_AUTH_METHOD`.
- **Un papel sin enlazar no existe en ningún fichero.** En el código existe como global con el valor que propone el módulo, y no se guarda.

Errores: el papel no existe en ningún módulo de la lista de pasos; dos variables con el mismo papel; una variable que se llama como un papel sin estar enlazada a ese papel; un papel obligatorio sin enlazar; `@type`, `@sensitive`, `@ask`, `@computed` o `@values` junto a `@role`; `@generate` sobre un papel que no es secreto.

### Fichero de papeles de un módulo

`<nombre>.roles`, en la misma gramática y sin cabecera. Se busca en `setup/` del proyecto y después en `modules/` de wizard, para cada paso de `wizard_steps`. Cada entrada es un papel:

```bash
# Método de envío
# @required @type=enum(none, smtp, relay, oauth2)
MAIL_MODE=none

# Contraseña del servidor de correo
# @sensitive
MAIL_PASSWORD=
```

| En un papel | Significado |
|---|---|
| `@type`, `@sensitive`, `@computed` | Lo que el dato es; el proyecto no lo cambia |
| `@required` | El proyecto tiene que enlazarlo |
| Etiqueta, ayuda, valor, `@generate`, `@example` | Propuestas: el proyecto las adopta o pone las suyas |

No admite `@ask`, `@role`, `@values`, `@regenerate` ni `@optional`. Un nombre de papel no puede repetirse entre los módulos de la lista.

## Valores guardados: `@values`

Para una variable propia cuya aplicación espera en el `.env` algo distinto de lo que usa el código:

```bash
# Cuatro ojos: quien revisa un expediente no puede aprobarlo
# @ask @type=boolean @values(true=1, false=0)
FOUR_EYES=0
```

- Solo en variables `boolean` o `enum`, nunca junto a `@role`.
- Lista todos los valores del tipo y la correspondencia es uno a uno. Un valor guardado vacío se escribe `""`.
- El valor por defecto del esquema se escribe con el valor guardado (`FOUR_EYES=0`).
- La traducción ocurre solo al leer y escribir ficheros: en el código, `$FOUR_EYES` vale `true` o `false`.

## `.env.example`

Lo genera `./env.sh example` y se versiona. Es determinista (no lleva fechas), tiene permisos 644 y no se edita a mano: `./env.sh check` falla si no coincide con el esquema.

Mantiene la cabecera, las secciones, los comentarios libres, y la etiqueta y la ayuda de cada variable. Quita los decoradores y los traduce:

| En el esquema | En el ejemplo |
|---|---|
| `enum(A, B, C)`, `boolean` | `# Valores: A, B, C` (con `@values`: `# Valores: 1 (true), 0 (false)`) |
| `number(min=5, max=480)` | `# Número entre 5 y 480` |
| Otros tipos | `# Puerto: de 1 a 65535`, `# Nombre de dominio`, `# Zona horaria: Región/Ciudad o UTC`… |
| `@required` | `# Obligatorio` |
| `@sensitive @generate=…` | `# Secreto: lo genera ./env.sh` |
| `@sensitive` | `# Secreto: se pregunta` |
| `@computed` | `# Lo calcula ./env.sh` (`# Secreto: lo calcula ./env.sh` si además es `@sensitive`) |
| `@example=valor` | `# Ejemplo: valor` |

Los valores son los del proyecto (los guardados). Las variables sensibles, generadas y calculadas van vacías.

## El `.env`

Lo escribe wizard; el formato completo está en el apartado A10 de la especificación. En resumen: secciones y variables en el orden del esquema, `KEY='valor'` siempre entre comillas simples y, al final, las claves que el esquema no conoce, tal cual estaban. Al leerlo, una clave presente y vacía cuenta como vacía y una clave ausente conserva el valor por defecto del esquema.
