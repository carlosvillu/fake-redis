# Plan — redis-clone

> Cómo se implementa lo que pide `spec.md`. Un apartado por requisito.
>
> Cada `### REQ-n` lleva su propio bloque `**Archivos a tocar**` con rutas exactas: el gate G6 lo
> usa para detectar deriva entre requisitos. El `## Archivos a tocar` global es la **suma** de esos
> bloques y es contra la que compara el gate G4.

## Enfoque

El servidor sigue siendo **un solo fichero C** (`fake-redis-server.c`, hilos por cliente, un
mutex global para las 16 bases de datos): se mantiene la línea de compilación actual y se evita
introducir un sistema de build que no aporta a pasar la suite. Se añade **un segundo ejecutable**,
`redis-check-aof.c`, porque `integration/aof` invoca una utilidad independiente del servidor. Los
tests están congelados; el único fichero de andamiaje que se toca es `run_all_tests.sh` (compilación
y exclusión de la etiqueta `leaks`).

Cuatro decisiones estructuran todo el trabajo:

1. **Arreglar primero el corte de conexión.** Ya está localizada la causa y verificada: en
   `handle_command`, cuando el analizador devuelve 0 ("necesito más datos") el bucle hace `break` y
   cae en `cleanup`, que cierra el socket. Cualquier orden que llegue partida en varios fragments de
   TCP mata la conexión. Sonda medida con 4 MB: con el servidor actual el cliente recibe
   `Broken pipe`; con esa única línea corregida, `SET`/`GET` de 4 000 000 de bytes van íntegros y la
   conexión sigue viva. Es el abort que hoy tumba `unit/basic` en el caso #010.
2. **Sustituir la cadena `if/else if` de despacho por una tabla `{nombre, aridad, manejador}`.** Con
   62 comandos nuevos la cadena no escala y los errores de aridad tienen que ser uniformes.
3. **Valores con tipo, no un único búfer.** `redis_obj` pasa a portador tipado: cadena (con marca de
   entero), lista, conjunto, conjunto ordenado y hash, con un destructor único por tipo. Las
   codificaciones que informa `DEBUG OBJECT` son un **atributo calculado**, no una estructura de
   almacenamiento distinta.
4. **El corpus exige 91 comandos, faltan 62**, y entre ellos las extracciones bloqueantes de listas
   (`BLPOP`/`BRPOP`), que son lo único que cambia el modelo de concurrencia: un cliente puede quedar
   retenido en el servidor. Para eso se libera el mutex global mientras se espera y se despierta con
   una condición-variable cuando llegue un elemento. Regla derivada: **nunca se escribe en el socket de un
   esclavo con el mutex global tomado**, porque un esclavo lento congelaría a todos los clientes.

Orden de ataque (**revisado**, ver el grafo medido más abajo): REQ-1 (puerta + corte de conexión +
tabla de despacho) → **REQ-4** → **REQ-3** → REQ-15 → REQ-5 → REQ-7 → REQ-6 → REQ-8 → REQ-9 →
REQ-2 → REQ-13 → **REQ-10** → **REQ-14** → REQ-11 → REQ-12. Cada paso se acepta cuando **los casos
que le pertenecen informan `PASSED` y el punto de aborto de su suite avanza más allá de ellos**; el
verde completo de una suite solo se puede exigir en la puerta final.

> **Corrección de orden (revisión de Fase 2).** El orden anterior era REQ-1 → REQ-3 → REQ-4 → …, y
> verificaba REQ-3 contra `unit/expire`. Medido, eso es imposible: el caso **#004 de `unit/expire`**
> («EXPIRE - Delete on write policy») ejecuta `r lpush x foo`, y las listas son **REQ-4**. La suite
> aborta con `ERR unknown command 'lpush'` antes de llegar a los casos `EXPIREAT`/`SETEX`, así que
> REQ-3 no podía demostrar ni el `Fin:` de T7 ni el de T8. **REQ-4 pasa delante de REQ-3.**
>
> Segunda corrección: **REQ-14 pasa después de REQ-10**. Su verificación declarada es «las 12 suites»
> más `unit/other`, y `unit/other` necesita `SAVE`/`BGSAVE`/`debug` (REQ-10). Verificar REQ-14 antes
> que REQ-10 exigía una puerta que aún no puede cerrarse.

### Grafo de dependencias medido

Una suite solo completa cuando **todos** los comandos que invoca existen. Se midió comparando los
comandos que pide cada `.tcl` contra los 31 de la tabla de despacho actual, y contrastándolo con el
punto de aborto observado en cada corrida (`channel` y `foobaredcommand` no son comandos: son el
socket crudo del cliente y un comando desconocido deliberado).

| Suite | Comandos que hoy no existen | REQ que los aportan | Aborta hoy en |
| --- | --- | --- | --- |
| `unit/protocol` | — | — | **verde** |
| `unit/auth` | — | — | **verde** |
| `unit/expire` | `lpush`, `lrange` | REQ-4 | #004 |
| `unit/basic` | `rpush`, `rpop`, `sadd` | REQ-4, REQ-5 | #020 |
| `unit/type/list` | 12 de lista, `blpop`, `brpop`, `debug` | REQ-4, REQ-15, REQ-10 | #001 |
| `unit/type/set` | 15 de conjunto, `lpush`, `debug` | REQ-5, REQ-4, REQ-10 | #001 |
| `unit/type/zset` | 15 de conjunto ordenado, `debug` | REQ-6, REQ-10 | #001 |
| `unit/type/hash` | 12 de hash, `debug` | REQ-7 | #001 |
| `unit/sort` | `sort`, las cuatro familias, `hset` | REQ-8, REQ-4, REQ-5, REQ-6, REQ-7 | #001 |
| `unit/other` | `multi`, `exec`, `discard`, `bgsave`, `bgrewriteaof`, `debug`, listas, `zadd` | REQ-9, REQ-10, REQ-4, REQ-6 | #001 |
| `integration/aof` | la utilidad `./redis-check-aof` (hoy no existe) | REQ-11 | #006 |
| `integration/replication` | `slaveof`, `role`, `master_link_status` | REQ-12 | #001 |

Tres consecuencias que gobiernan el orden:

1. **`debug` es la llave de tres suites y media.** Los subcomandos `debug reload` / `debug loadaof`
   (REQ-10) se invocan en `unit/other`, `unit/type/list`, `unit/type/set` y `unit/type/zset`. Ninguna
de las cuatro puede estar entera en verde hasta REQ-10, aunque su familia de comandos esté hecha.
   `unit/type/hash` **no** tiene caso de recarga: es la única suite de tipos que queda verde en cuanto
   termina REQ-7.
2. **REQ-10 no puede ir antes que las familias de tipos**: volcar «los cinco tipos» exige que los
   cinco existan. De ahí que ocupe el puesto 12 y no el tercero.
3. **REQ-4 es la de mayor rendimiento por esfuerzo**: dos comandos (`lpush`, `lrange`) son todo lo
   que le falta a `unit/expire`, y `rpush`/`rpop`/`lpush` aparecen además como prerrequisito en
   `unit/basic`, `unit/type/set`, `unit/type/list`, `unit/sort` y `unit/other`.

**Inversiones inherentes, aceptadas y no corregibles.** Comprobado sobre el grafo: cinco REQ quedan
verificadas **parcialmente** porque su suite también exige `debug` (REQ-10), y REQ-10 **no puede ir
antes** que las familias de tipos (volcar «los cinco tipos» exige que existan). No es un error de
orden, es una propiedad del corpus:

| REQ | Suite que la verifica | Por qué solo es parcial |
| --- | --- | --- |
| REQ-4 | `unit/type/list` | aborta en el primer `debug reload` |
| REQ-15 | `unit/type/list` | ídem |
| REQ-5 | `unit/type/set` | ídem |
| REQ-6 | `unit/type/zset` | ídem |
| REQ-9 | `unit/other` | aborta en #001 `SAVE`, antes de sus casos `MULTI`/`EXEC` |

Las cinco se aceptan con el criterio por REQ (sus casos en `PASSED` + el punto de aborto avanza) y
se re-verifican contra la suite entera cuando REQ-10 aterrice. Las que sí quedan **enteras en verde**
en su momento: `unit/protocol` y `unit/auth` (hoy), `unit/expire` (con REQ-4), `unit/type/hash`
(con REQ-7), `unit/sort` (con REQ-8), `unit/basic` (con REQ-2), y las cuatro gated por `debug` más
`integration/aof` e `integration/replication` al final.

### REQ-1 — Las 12 suites terminan completas y verdes

**Qué se hace:** corregir el bucle de lectura de `handle_command` para que, cuando falten datos,
lea otro fragmento y **continúe** en vez de cerrar la conexión; convertir el despacho en tabla con
aridad declarada por comando; y enseñar a `run_all_tests.sh` a compilar los dos binarios si
faltan o están viejos, a negar por defecto la etiqueta `leaks` (que sigue admitiendo
anulación por entorno) y a extraer del registro el número y nombre del caso que interrumpió una suite.

**Archivos a tocar**

- fake-redis-server.c
- run_all_tests.sh

**Decisiones**

- Compilar dentro de `run_all_tests.sh` en vez de añadir un `Makefile` — un solo punto de entrada
  para el ciclo TDD; un `Makefile` obligaría a tocar también la línea de compilación documentada.
- Batching de comandos por lectura: procesar todas las órdenes completas del búfer y hacer un único
  `memmove` al final, en vez de consumir orden a orden — el estresador de 100 000 órdenes por
  tubería es cuadrático con el consumo actual.
- El comportamiento de "una excepción aborta la suite" vive en el arnés oficial (`tests/support`),
  congelado: no se cambia, se reporta.

### REQ-2 — Cargas grandes y acceso masivo sin romper la conexión

**Qué se hace:** la corrección del punto 1 del enfoque más crecimiento del búfer de entrada sin
tope artificial por debajo de lo que pide el corpus; y separar de forma explícita la **marca de
entero** de la cadena: `INCR`/`DECR`/`INCRBY`/`DECRBY` la usan y la (re)marcan, mientras
`APPEND`/`SUBSTR`/`SET`/`GETSET`/`SETEX` la limpian y operan siempre sobre texto.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- Mantener la representación de entero dentro del objeto de cadena en vez de normalizar todo a
  texto — los casos `APPEND/SUBSTR against integer encoded values` exigen que un valor escrito
  como número se trate como texto cuando se opera con texto, y quede corrupto si se mezclan las dos
  vías.
- Probar el camino con la sonda de 4 MB antes de dar la suite por verde: es el caso que revela el
  fallo y el que aborta la suite entera.

### REQ-3 — Expiración con tiempo de vida observable

**Qué se hace:** `TTL` distingue "no existe" de "existe sin caducidad"; `SET`/`GETSET`/`SETEX`
gestionan el plazo; `EXPIRE`/`EXPIREAT` con plazo ≤ 0 borran la clave; **re-fijar un plazo ya
existente devuelve 0 y no toca el plazo viejo**; `SETEX` con plazo negativo responde el error de
plazo inválido; y la expiración es perezosa en lectura y escritura más un barrido para que la clave
deje de contarse en `DBSIZE` y en `KEYS`.

**Archivos a tocar**

- fake-redis-server.c

**Dependencia de verificación**

La suite que verifica este REQ (`unit/expire`) **no puede completar antes que REQ-4**: su caso #004
ejecuta `LPUSH`. REQ-3 se implementa y se verifica por sonda, pero sus criterios de suite se cierran
inmediatamente después de REQ-4. No se implementa `LPUSH` dentro de REQ-3: sería mezclar dos REQ en
un mismo worker y difuminar la verificación.

**Decisiones**

- Guardar el plazo como **instante absoluto** en milisegundos y no como segundos restantes —
  `EXPIRES after a reload` exige que el tiempo restante sobreviva a un guardado y a una recarga.
- `GETSET` tiene que **copiar** el valor viejo antes de cualquier escritura: `db_create()` libera
  `o->value` y lo deja a `NULL` (y pone `expire_at_ms = 0`, que es justo lo que hace que `SET`/`GETSET`
  descarten el plazo). Usar el puntero almacenado después es uso tras liberación. La copia debe
  distinguir «cadena de longitud 0» de «sin valor»: un valor viejo vacío se responde `$0`, no nil.

### REQ-4 — Listas

**Qué se hace:** valor de tipo lista como array dinámico de cadenas, con `LPUSH`, `RPUSH`, `LRANGE`,
`LLEN`, `LINDEX`, `LSET`, `LREM`, `LTRIM`, `LPOP`, `RPOP` y `RPOPLPUSH`; índices negativos y
desbordados recortados según Redis; cuando la lista queda vacía la clave se elimina.

**Archivos a tocar**

- fake-redis-server.c

**Posición en el orden:** va **delante de REQ-3**, no detrás. Es la prerrequisito de `unit/expire`
(caso #004) y la que desbloquea `unit/basic` junto con REQ-5.

**Decisiones**

- Array dinámico y no lista enlazada — `LRANGE`, `LSET` e `LTRIM` son accesos por posición y el
  corpus ordena listas de 10 000 elementos; el `memmove` de `LPOP` es irrelevante a esa escala.

### REQ-5 — Conjuntos

**Qué se hace:** valor de tipo conjunto como tabla de dispersión de cadenas, con `SADD`, `SCARD`,
`SISMEMBER`, `SMEMBERS`, `SREM`, `SPOP`, `SRANDMEMBER`, `SMOVE`, `SDIFF`, `SINTER`, `SUNION` y sus
tres variantes `*STORE`.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- Tabla de dispersión con sondeo lineal — las operaciones son de pertenencia y las de conjunto se
  resuelven iterando el conjunto más pequeño.
- `SPOP`/`SRANDMEMBER` con recuento negativo devuelven varios elementos sin eliminarlos: es el
  comportamiento que comprueban los casos del corpus.

### REQ-6 — Conjuntos ordenados

**Qué se hace:** valor de tipo conjunto ordenado como array de pares (miembro, puntuación doble)
**ordenado por puntuación y, en empate, alfabéticamente**, con `ZADD`, `ZCARD`, `ZSCORE`, `ZINCRBY`,
`ZRANGE`, `ZREVRANGE`, `ZRANGEBYSCORE`, `ZRANK`, `ZREVRANK`, `ZCOUNT`, `ZREM`,
`ZREMRANGEBYRANK`, `ZREMRANGEBYSCORE`, `ZUNIONSTORE` e `ZINTERSTORE`, con ponderaciones y con
agregación `sum`/`min`/`max`. Además: la opción `withscores` en los listados de rango, `LIMIT`
dentro de `ZRANGEBYSCORE`, y puntuaciones `+inf`/`-inf` aceptadas por `ZADD` y devueltas por
`ZSCORE`.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- Array ordenado y no skip list — el corpus no inspecciona la codificación de los conjuntos
  ordenados y las puntuaciones son dobles: búsqueda binaria más inserción con `memmove` basta para
  las escalas probadas.
- Aceptar los límites con paréntesis (exclusivo) y `-inf`/`+inf` en los rangos por puntuación,
  porque `SORT against sorted sets` y `+inf and -inf handling` los exigen.

### REQ-7 — Hashes

**Qué se hace:** valor de tipo hash como mapa campo→cadena, con `HSET`, `HMSET`, `HGET`, `HMGET`,
`HGETALL`, `HKEYS`, `HVALS`, `HLEN`, `HDEL`, `HEXISTS`, `HSETNX` e `HINCRBY`; e informe de
codificación en `DEBUG OBJECT`.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- **Almacenar canónico e informar la codificación como atributo calculado**: `encoding:zipmap` si el
  hash tiene ≤ 64 campos y ningún valor pasa de 512 bytes, `encoding:hashtable` en caso contrario.
  Son los dos umbrales que fija la configuración por defecto del propio corpus. Alternativa
  descartada: implementar de verdad un zipmap — triplicaría el código de los hashes sin que ningún
  caso lo observe.
- Formato de `DEBUG OBJECT` con `encoding:` rodeado de espacios, como el del Redis real.

### REQ-8 — Ordenación y proyección de listas y conjuntos

**Qué se hace:** `SORT` sobre lista, conjunto y conjunto ordenado, con `BY` (clave o campo de hash
`clave->campo`), `GET` (clave, campo de hash o `#`), `LIMIT`, `ALPHA`, `ASC`/`DESC` y `STORE`; los campos inexistentes se ignoran y un conjunto
ordenado se ordena por puntuación.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- Cargar las claves de peso y de proyección en memoria y ordenar con comparador dedicado, en vez de
  iterar la base de datos por elemento — cuatro de los 20 casos ordenan 10 000 elementos 100 veces.
- Comparación numérica con tolerancia a flotantes: `SORT regression for issue #19` compara decimales.

### REQ-9 — Transacciones

**Qué se hace:** estado por cliente con bandera de transacción abierta y cola de órdenes
pre-analizadas: `MULTI` y cada orden siguiente responden `+QUEUED` sin ejecutarse, `EXEC` las
ejecuta en orden y devuelve un array con los resultados, `DISCARD` las descarta y responde `+OK`.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- Encolar la orden **ya analizada** y no su texto — evita volver a parsear y mantiene los errores de
  aridad en el momento del encolado, que es lo que esperan los casos.
- Un error de aridad al encolar responde el error y **no** cancela la transacción.

### REQ-10 — Persistencia y recuperación

**Qué se hace:** volcado del conjunto de datos a `<dir>/<dbfilename>` y recarga al arrancar;
`SAVE` síncrono y `BGSAVE` en un hilo con el indicador de progreso visible en `INFO`; log de append
RESP que se va acumulando con cada orden de escritura cuando el modo está activado, se reproduce al
arrancar y se reescribe con `BGREWRITEAOF`; y los subcomandos `DEBUG RELOAD`, `DEBUG LOADAOF` y
`DEBUG DIGEST`.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- **Volcado como flujo de registros autodescriptivos** (tipo, clave, plazo absoluto, contenido)
  escrito y leído con el mismo analizador RESP que ya tiene el servidor: la interoperabilidad con un
  Redis oficial está fuera de alcance, y reutilizar el analizador elimina un formato y su parser.
- **Hilo y no `fork`** para el guardado en segundo plano — `fork` con hilos y mutex globales es
  terreno de deadlock; el hilo copia el volcado con el mutex tomado y escribe a disco fuera de él.
- La huella determinista se calcula sobre las claves ordenadas: el caso que la compara solo exige
  estabilidad antes y después de una recarga.
- Los campos de `INFO` se llaman **exactamente** `bgsave_in_progress` y `bgrewriteaof_in_progress`
  (no el nombre de Redis moderno): el arnés sondea esos dos nombres y, si faltan, la espera se sale
  al instante y el volcado de fondo se solapa con la recarga — un fallo intermitente, no
determinista.

### REQ-11 — Validación y reparación del log de append

**Qué se hace:** dos cosas con las mismas reglas de análisis. En el servidor: al arrancar con el log
activado, si hay una transacción sin cerrar escribe como **última línea de la salida** el aviso de
fin de fichero inesperado y si la última orden está truncada el de formato incorrecto, y en ambos
casos sale **sin escuchar**. Y la utilidad `redis-check-aof`: sin opciones informa de que el fichero
no es válido por la salida de error y sale con código distinto de cero; con `--fix` lee la
confirmación por la entrada estándar, truncada en la última orden completa e informa de que la
truncación se realizó.

**Archivos a tocar**

- redis-check-aof.c
- fake-redis-server.c

**Decisiones**

- Dos binarios separados y no una opción del servidor — el corpus invoca `./redis-check-aof` como
  programa distinto, y la ruta es exacta.
- El aviso de error del servidor va a la **salida estándar** y como última línea: el caso comprueba
  la última línea de esa salida, no la de errores.
- Regla única compartida: EOF con transacción abierta → fin de fichero inesperado; EOF a mitad de
  orden → formato incorrecto.
- **Orden de arranque obligatorio:** imprimir `[<pid>]` **antes** de cargar el log, luego el aviso
  de error como última línea y **nunca** el aviso de listo. Si el número de proceso no aparece en la
  primera línea, el arnés agota sus reintentos y **aborta la corrida entera**, no solo la suite.

### REQ-12 — Replicación maestro→esclavo e información del servidor

**Qué se hace:** `SLAVEOF` arranca un hilo que conecta con el maestro, pide la sincronización
completa con el formato de volcado del REQ-10, la carga y queda con el enlace activo; a partir de
ahí el maestro reenvía a cada esclavo los bytes originales de cada orden de escritura. `INFO` expone
`role` y `master_link_status` en líneas `campo:valor` separadas por fin de línea.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- Conservar en la orden analizada **sus bytes originales** para poder reenviarlos tal cual —
  reconstruir la orden desde los argumentos perdería casos con cargas binarias.
- `INFO` con formato `campo:valor\r\n` y **con algo delante del primer campo**: el arnés busca el
  campo con una expresión anclada a un fin de línea previo, así que un `INFO` que empiece por
  `role:master\r\n` no casaría y la comprobación del rol fallaría.
- El enlace se anuncia caído justo después de `SLAVEOF` y activo cuando termina la carga inicial: el
  caso comprueba los dos estados.
- La propagación a esclavos es asíncrona y el caso lee del esclavo inmediatamente después de escribir
  en el maestro: se avisa al esclavo **dentro** del comando y antes de responder al cliente, y si
  aun así la corrida falla de forma intermitente se reintenta antes de darla por rota.

### REQ-13 — Protocolo, aridad y mensajes de error compatibles

**Qué se hace:** mantener el emisor de errores con prefijo `ERR` **fijo para todos los mensajes** y
cuidar las subcadenas que ya comprueban los casos (`invalid bulk`, `invalid bulk count`,
`protocol error`, `invalid password`, `wrong kind`, `is negative`, `not an integer`,
`invalid expire`, `operation not permitted`, `wrong number`); añadir los errores de aridad con el
nombre del comando, el de índice de base de datos fuera de rango y el de comando desconocido;
verificar que ninguna de esas situaciones cierra la conexión; y **dejar intacta la lista de
comandos que viajan con la carga en último argumento**.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- **Todos los errores llevan el prefijo `ERR`, sin excepciones.** Los casos emparejan el prefijo
  literal (`ERR*wrong kind*`, `ERR*is negative*`, `ERR*not an integer*`), de modo que introducid
  prefijos nuevos —`WRONGTYPE` incluido— se tachan suites enteras. El tipo incorrecto se informa
  como `ERR` con la redacción que ya usan los casos.
- **La lista de comandos con carga en último argumento es un contrato congelado con el cliente de
  tests y se mantiene exactamente como está** (los mismos 23 nombres que declara el cliente en
  `tests/support/redis.tcl`). Ese cliente envía esos comandos en línea con la longitud del último
  argumento; cambiar la lista del servidor haría que `RPUSH`, `SADD`, `ZADD`, `HGET`, `APPEND`,
  `SETEX`… guardaran la longitud en lugar del valor. La premisa de reducirla a `SET` es falsa:
  nadie envía esas órdenes en línea "peladas".
- La lista `multibulkarg` del cliente (`MSET`, `MSETNX`, `HSET`, `HSETNX`, `HMSET`, `HMGET`) ya viaja
  en formato multibulk completo: no entra en esa lista del servidor.

### REQ-14 — Contrato de arranque, configuración y estabilidad bajo estrés

**Qué se hace:** ampliar la lectura del fichero de configuración más allá de puerto, dirección y
contraseña, para reconocer directorio de trabajo, nombres de fichero de volcado y log, número de
bases de datos, e ignorar el resto; hacer visible el fallo de puerto ocupado también por la salida
estándar; y sostener el estresador de 100 000 órdenes en línea con aislamiento entre bases de datos.

**Archivos a tocar**

- fake-redis-server.c
- run_all_tests.sh

**Decisiones**

- Ignorar explícitamente las directivas que el corpus escribe pero no se comportan (volcados
  programados, registro, memoria virtual) en vez de fallar al no reconocerlas — el fichero de
  configuración lo genera el arnés con el ejemplo completo de Redis 2.2.
- El aviso de "ya en uso" va a la salida estándar porque el arnés mira la **primera línea de esa
  salida**, no la de errores.

### REQ-15 — Extracción bloqueante de listas

**Qué se hace:** `BLPOP` y `BRPOP` sobre una o varias listas con plazo en segundos. Si ninguna lista
tiene elementos, el hilo del cliente se retira del mutex global y queda en espera con una
condición-variable hasta que `LPUSH`/`RPUSH` despierten a los clientes en espera de esas claves o
venza el plazo. Los plazos negativo y no numérico, y la clave que no es una lista, responden los
errores que comprueban los casos.

**Archivos a tocar**

- fake-redis-server.c

**Decisiones**

- **Registro de esperadores por clave + condición-variable global**, y no un hilo por cliente
  bloqueado sondeando — el mutex global es único y un sondeo retendría la base de datos completa.
- El plazo se cuenta con el mismo reloj de milisegundos que ya usa la expiración: no introduce una
  segunda fuente de tiempo.
- Al despertar, se revalida que la clave sigue siendo una lista y con elementos: otra orden pudo
  agotarla entre medias.

## Archivos a tocar

- fake-redis-server.c
- redis-check-aof.c
- run_all_tests.sh

## Verificación

Toda verificación pasa por la suite oficial; no se escriben tests nuevos. El ciclo es
`SUITES=<suite> ./run_all_tests.sh <segundos>` (la exclusión de fugas ya viene por defecto del
lanzado del REQ-1).

### Dos niveles de criterio, y no se confunden

El grafo de dependencias de arriba implica que **casi ninguna suite puede estar entera en verde en
el momento en que se implementa su REQ**. Por eso el criterio se separa en dos:

1. **Criterio por REQ** (el que cierra una tarea de `tasks.md`): los casos que pertenecen a esa REQ
   informan `PASSED` **y** el punto de aborto de la suite **avanza** más allá de ellos. Una suite que
   aborta *más tarde* no está verde, pero su REQ sí puede estar verificada. Lo que **nunca** vale es
   dar por buena una suite que aborta en el mismo sitio que antes.
2. **Criterio de puerta** (REQ-1 / T45): `./run_all_tests.sh 900` → exit 0 con las 12 suites en
   `0 failed`. Es el único momento en el que «verde» significa algo.

Además, todo lo que quede **detrás** del punto de aborto no es verificable por suite en ese punto: se
verifica por **sonda directa** (`redis-cli` o bytes crudos de RESP) y se deja constancia de que no se
ejecutó. Nunca al revés.

### Comando por REQ, y qué puede informar de verdad en su punto del orden

- REQ-1 → **primero una corrida base** (`./run_all_tests.sh 600`) que fija el total de casos de cada
  suite como línea base; al final, la misma corrida → **exit 0** con las 12 suites en `0 failed` sin
  `SOURCE ERROR` y con el mismo total de casos por suite. Es la única verificación de verde total.
- REQ-4 → `SUITES=unit/type/list ./run_all_tests.sh 300`: los casos no bloqueantes pasan y la suite
  **deja de abortar en #001**. Seguirá abortando más adelante, en el primer `debug reload` (REQ-10).
  **Esta REQ es la que desbloquea la verificación de REQ-3.**
- REQ-3 → `SUITES=unit/expire ./run_all_tests.sh 120` → **exit 0, 10 casos, 0 fallos**.
  Alcanzable **solo después de REQ-4**. Antes de REQ-4 solo caben las sondas y los casos #001–#003.
- REQ-15 → los casos bloqueantes de `SUITES=unit/type/list ./run_all_tests.sh 300`, más comprobación
  manual: una conexión lanza `BLPOP` sobre una clave vacía y otra conexión hace `RPUSH`; la primera
  debe recibir el elemento sin sondeo. **Parcial por diseño**: la suite seguirá abortando en el
  `debug reload` (REQ-10), así que el criterio es «los casos bloqueantes en `PASSED`», no verde.
- REQ-5 → `SUITES=unit/type/set ./run_all_tests.sh 180`: los casos de conjuntos pasan; la suite sigue
  abortando en el `debug reload` (REQ-10).
- REQ-7 → `SUITES=unit/type/hash ./run_all_tests.sh 180` → **exit 0**: es la única suite de tipos sin
  caso de recarga, así que queda **entera en verde** al terminar REQ-7 (`debug object` es de esta
  REQ, T19).
- REQ-6 → `SUITES=unit/type/zset ./run_all_tests.sh 300`: los casos de conjunto ordenado pasan; sigue
  el aborto por `debug reload` (REQ-10).
- REQ-8 → `SUITES=unit/sort ./run_all_tests.sh 600` → **exit 0**: `SORT` es lo último que le faltaba
  (necesita las cuatro familias, ya hechas para entonces).
- REQ-9 → `SUITES=unit/other ./run_all_tests.sh 600`: los casos `MUTLI / EXEC basics` y `DISCARD`
  **no son alcanzables todavía**, porque la suite aborta en #001 `SAVE`. Se verifican por sonda y se
  cierran con REQ-10.
- REQ-2 → `SUITES=unit/basic ./run_all_tests.sh 300` (casos #010–#013) y los casos `APPEND`/`SUBSTR`
  de `unit/other`. Ojo: `unit/basic` solo completa con REQ-4 **y** REQ-5 hechos.
- REQ-13 → `SUITES="unit/protocol unit/auth" ./run_all_tests.sh 120` (hoy en verde: son la red de
  regresión) más las aserciones de tipo incorrecto de las suites de tipos, por sonda mientras unas
  suites aborten.
- REQ-10 → `SUITES=unit/other ./run_all_tests.sh 600` (casos `SAVE`, `BGSAVE`, recargas y
  `EXPIRES after a reload`) → **esta REQ es la que pone en verde `unit/other`, `unit/type/list`,
  `unit/type/set` y `unit/type/zset`**, más comprobación manual de que `<dir>/dump.rdb` y
  `<dir>/appendonly.aof` se crean y se releen.
- REQ-14 → las 12 suites (contrato de arranque) y `SUITES=unit/other` (estresador de tubería y
  aislamiento de la base 9). **Después de REQ-10**, porque `unit/other` es su verificación.
- REQ-11 → `SUITES=integration/aof ./run_all_tests.sh 180`, más comprobación manual de la utilidad:
  `./redis-check-aof <aof-truncado>` sale distinto de cero con "not valid" y
  `echo y | ./redis-check-aof --fix <aof-truncado>` sale 0 con "Successfully truncated AOF".
- REQ-12 → `SUITES=integration/replication ./run_all_tests.sh 180`.
- Puerta final: `./run_all_tests.sh 900` → exit 0 con las 12 suites en verde.

## Riesgos

| Riesgo | Impacto | Mitigación |
| --- | --- | --- |
| Regresión de `unit/protocol` y `unit/auth`, que **hoy pasan**, al reescribir el despacho y los errores | alto | Son las dos suites de referencia: se ejecutan antes y después de cada cambio de despacho, y las cadenas de error que ya comprueban se tratan como contrato |
| El estresador de 100 000 órdenes en línea y los 300 casos de ordenación de 10 000 elementos no caben en el tiempo por suite | alto | Batching de consumo del búfer (REQ-1) y comparadores sin re-análisis; si una suite sigue en timeout, se sube el tiempo de esa suite en vez de relajar el caso |
| Colisión de puertos o procesos residuales entre corridas, sobre todo en las dos de integración | medio | El lanzado ya mata procesos huérfanos; cada corrida empieza limpiando la carpeta temporal |
| Fuga de memoria al liberar los nuevos tipos de valor: `DBSIZE`, `FLUSHDB` y las recargas liberan objetos | medio | Un único destructor por tipo llamado desde todos los caminos de liberación; las suites de tipos son largas y lo ejercitan mucho |
| Deadlocks al meter hilos de guardado, reescritura y replicación sobre el mutex global | medio | Copia del volcado con el mutex tomado y escritura a disco fuera; ningún hilo vuelve a llamar a un comando |
| La huella determinista no se comprueba en este entorno (falta el paquete opcional de suma) y por tanto no se verifica | bajo | Se implementa y se comprueba a mano comparando dos huellas antes y después de una recarga |
| Que "verde" signifique "no se ejecutó": casos omitidos por el entorno o suites abortadas antes del final | alto | El criterio de REQ-1 exige el recuento de casos por suite **medido con una corrida base**, y el lanzado muestra el resumen de cada una |
| Los clientes bloqueados de `BLPOP`/`BRPOP` retengan el mutex global y congeelen el servidor | alto | Espera fuera del mutex con condición-variable y revalidación al despertar; la suite de listas es la que lo ejercita |
| Que se cuele un cambio en la lista de comandos con carga en último argumento, o un prefijo de error que no sea `ERR` | alto | Son contratos del cliente y de los casos de test: `unit/protocol`, `unit/auth` y las cuatro suites de tipos se ejecutan después de tocar el despacho o los errores |
| **Verificar una REQ contra una suite que aún no puede completar** (el fallo ya ocurrido con REQ-3 vs `unit/expire` #004, que necesita `LPUSH`) | alto | El grafo de dependencias medido fija el orden; el criterio por REQ exige que el **punto de aborto avance**, y lo que quede detrás del aborto se verifica por sonda con constancia explícita |
| Que «la suite aborta más tarde» se lea como «la REQ está verde» | alto | El lanzador distingue `passed`/`failed`/`aborted` y escribe el caso que interrumpió; el `verify-report.md` anota el punto de aborto antes y después de cada REQ |
