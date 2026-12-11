# Tasks — redis-clone

> Checklist ejecutable y trazable. Cada tarea referencia un `REQ-n` del spec y un criterio de fin.
> Marca `[P]` las tareas que pueden ejecutarse en paralelo.
>
> El orden de los bloques es el **orden de ataque del plan revisado** (Fase 2): el grafo de
> dependencias medido fija que REQ-4 va antes que REQ-3 y que REQ-10 va antes que REQ-14.
> Verificación de cada tarea contra la suite oficial: `SUITES=<suite> ./run_all_tests.sh <segundos>`.
>
> **Dos niveles de criterio (no confundir).** Una suite solo completa cuando *todos* los comandos que
> invoca existen, así que casi ninguna puede estar entera en verde en el momento de implementar su
> REQ. Por eso:
>
> - **Criterio por REQ** (el que cierra una tarea): sus casos informan `PASSED` **y** el punto de
>   aborto de la suite **avanza** más allá de ellos. Lo que quede detrás del aborto se verifica por
>   sonda (`redis-cli` o bytes crudos de RESP) **con constancia explícita de que no se ejecutó**.
> - **Criterio de puerta** (T45): `./run_all_tests.sh 900` → exit 0 con las 12 suites en 0 fallos.
>   Es el único momento en el que «verde» significa algo.
>
> Cuando una tarea sea solo verificable por sonda lo dice en su `Fin:` con **`(parcial)`**.

## Estado medido del código (medición de referencia)

> Referencia para reconciliar este checklist con la realidad del código. Todo medido con el binario
> actual (`cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0) y los comandos de
> `run_all_tests.sh` de siempre; evidencia en `verify-report.md`, sección «Medición de referencia».
> Ojo con la columna `EXIT` del lanzador: es el código de `tclsh` y una suite **abortada** puede
> salir 0; lo que manda es el estado `passed/failed/aborted` y el exit del lanzador (1 si alguna
> suite aborta o falla).

**Las 12 suites en verde** (gate final `./run_all_tests.sh 900` → **exit 0**, 280 casos, 0 fallos):

| Suite | Estado medido | Detalle |
| --- | --- | --- |
| `unit/basic` | ✅ exit 0 | 54/54 |
| `unit/expire` | ✅ exit 0 | 10/10 |
| `unit/protocol` | ✅ exit 0 | 6/6 |
| `unit/auth` | ✅ exit 0 | 3/3 |
| `unit/type/hash` | ✅ exit 0 | 35/35 |
| `unit/sort` | ✅ exit 0 | 20/20 |
| `unit/other` | ✅ exit 0 | 18/18 (verde entero tras REQ-10) |
| `unit/type/list` | ✅ exit 0 | 57/57 (verde entero tras REQ-10/T37) |
| `unit/type/set` | ✅ exit 0 | 24/24 (verde entero tras REQ-10 + fix SRANDMEMBER/SPOP) |
| `unit/type/zset` | ✅ exit 0 | 39/39 (verde entero tras REQ-10/T37) |
| `integration/aof` | ✅ exit 0 | 8/8 (verde entero tras REQ-11) |
| `integration/replication` | ✅ exit 0 | 6/6 (verde entero tras REQ-12) |

**Estado del código por familia** (tabla de despacho `g_cmd_table`: **95 comandos**):

- **Implementado y verificado por suite (las 12 completas y verdes):** cadenas y claves, expiración,
  listas (incluidas `BLPOP`/`BRPOP`), conjuntos y sus `*STORE`, hashes, conjuntos ordenados (los 15
  comandos `Z*`), `SORT`, transacciones, persistencia completa (`SAVE`/`BGSAVE`/`DEBUG RELOAD`/
  `DEBUG LOADAOF`/`DEBUG DIGEST`/`INFO`), log de append con `BGREWRITEAOF` y replicación
  (`SLAVEOF`/`SYNC`/propagación con `role`/`master_link_status`).
- **Stubs y parciales:** ninguno de los comandos del corpus queda en stub. `DEBUG OBJECT` sigue
  limitado a hash (es lo que el corpus ejercita).
- **Utilidad propia:** `redis-check-aof.c` existe (REQ-11) y `run_all_tests.sh` lo compila
  (`build_binary redis-check-aof.c redis-check-aof`).
- **`load_config`** reconoce `port`, `bind`, `requirepass`, `dir`, `dbfilename`, `appendfilename`,
  `appendonly` y `databases`; ignora el resto del config 2.2 (T33). El fallo de `bind` sale por
  `perror` (stderr) **y además por stdout** «Address already in use…» sin colgar (T34). Las líneas
  `[<pid>]` y «ready to accept connections» existen en ese orden.
- **Contrato de carga en último argumento (T32):** `is_bulk_command` del servidor tiene **23 nombres**
  y **coinciden comando a comando** con la lista `redis_bulk_cmd` del cliente
  (`tests/support/redis.tcl`): `set setnx rpush lpush lset lrem sadd srem sismember echo getset
  smove zadd zrem zscore zincrby append zrank zrevrank hget hdel hexists setex`. Comprobación
  estática + sonda final con valores que contienen espacios (T32 cerrada).

## REQ-1 — Las 12 suites terminan completas y verdes

- [x] T1 (REQ-1) Fijar la línea base de recuentos de casos por suite [P]
  Fin: entregable interino — el recuento **declarado** por conteo estático de las declaraciones de
  caso de cada fichero de `tests/`, registrado en `verify-report.md` **marcado como referencia, no
  como línea base**. El recuento **medido** solo existe con las 12 suites completas (en la medición
  de referencia 7 de 12 abortaban; ver «Estado medido del código»), así que se fija con la corrida de
  T45 y se anota entonces
  Cerrada: recuento declarado registrado en `verify-report.md` (marcado como referencia: 54/10/6/3/18/
  20/40/24/32/35/8/6 — varias declaraciones se repiten en bucle y dos se omiten según el entorno) y
  **línea base medida fijada con la corrida de T45**: 54/10/6/3/18/20/57/24/39/35/8/6 = 280 casos,
  0 fallos (tabla en la sección «Puerta final» de `verify-report.md`)

- [x] T2 (REQ-1) Corregir el cierre de conexión cuando una orden llega partida en varios fragments
  Fin: una sonda de 4 MB hace `SET`/`GET` íntegro y la conexión sigue viva; `SUITES=unit/basic` informa PASSED el caso #010 en vez de abortar
- [x] T3 (REQ-1) Enseñar a `run_all_tests.sh` a compilar los dos binarios si faltan o están viejos, y a negar la etiqueta `leaks` por defecto [P]
  Fin: borrando los binarios la corrida los recompila; la salida de cualquier suite no contiene ningún caso «Check for memory leaks»
- [x] T4 (REQ-1) Sustituir la cadena de despacho por tabla comando → aridad → manejador
  Fin: `SUITES="unit/protocol unit/auth"` sigue en 0 fallos y una orden con aridad incorrecta responde error que nombra al comando
- [x] T5 (REQ-1) Consumir el búfer de entrada por lotes: un único desplazamiento de memoria por lectura
  Fin: el caso «PIPELINING stresser» de `unit/other` completa dentro del tiempo de la suite

## REQ-4 — Listas

- [x] T9 (REQ-4) Valor de tipo lista y comandos `LPUSH`/`RPUSH`/`LRANGE`/`LLEN`/`LINDEX`
  Fin: `SUITES=unit/type/list timeout 200 ./run_all_tests.sh 90` informa PASSED «Basic LPUSH,
  RPUSH, LLENGTH, LINDEX» y «DEL a list», y la suite **deja de abortar en #001**. Es la REQ que
  desbloquea la verificación de REQ-3 (ver Notas)
- [x] T10 (REQ-4) `LSET`/`LREM`/`LTRIM`/`LPOP`/`RPOP`/`RPOPLPUSH` con índices negativos y desbordados
  Fin: **`(parcial)`** sonda `redis-cli`: `LSET` fuera de rango responde un error que casa con
  `ERR*range*`, sobre clave inexistente casa con `ERR*key*`; `LREM`/`LTRIM`/`LPOP`/`RPOP`/`RPOPLPUSH`
  dejan la lista esperada con índices negativos y desbordados, y la clave se elimina al vaciarse.
  **Sus casos de suite (#022–#040) están detrás del aborto en #003 (`BLPOP`): T12 los re-verifica**
  Estado del código: **implementados** (`LSET`/`LREM`/`LTRIM`/`LPOP`/`RPOP`/`RPOPLPUSH` en la tabla;
  semántica verificada por sonda 24/24 en la REQ-4). Medido: la suite llega hasta #021 y aborta en
  #022 («… after a DEBUG RELOAD»); el desbloqueo real es **T37**, no T12 (ver Notas)
  Cerrada: re-verificada contra la suite completa tras T37 — `unit/type/list` **57/57 exit 0**, que
  incluye los casos #022–#040 (los de `LSET`/`LREM`/`LTRIM`/`LPOP`/`RPOP`/`RPOPLPUSH` y los de error
  de tipo) que estaban detrás del aborto
- [x] T11 (REQ-4) Errores de tipo incorrecto y de aridad en los comandos de lista, con prefijo `ERR`
  Fin: **`(parcial)`** sonda `redis-cli`: `LLEN`/`LPUSH`/`LRANGE`/`LPOP` sobre una cadena responden un
  error que casa con `ERR*` (y `ERR*kind*` donde el corpus lo exige) y **la base de datos queda
  inalterada**. Los casos «LLEN against non-list value error» (#016) y «LPUSH against non-list value
  error» (#020) están detrás del aborto en #003: **T12 los re-verifica**
  Estado del código: **implementado** (errores `ERR*`/`ERR*kind*` en la familia de listas; patrones
  verificados por sonda 5/5). Sus casos quedan detrás del aborto en #022: desbloqueo **T37**
  Cerrada: re-verificada contra la suite completa tras T37 — `unit/type/list` **57/57 exit 0** incluye
  «LLEN against non-list value error» y «LPUSH against non-list value error»

## REQ-3 — Expiración con tiempo de vida observable

- [x] T6 (REQ-3) `TTL` distingue clave inexistente de clave sin caducidad
  Fin: `unit/expire` informa PASSED «EXPIRE - It should be still possible to read 'x'»
- [x] T47 (REQ-3) Política «delete on write»: un mutador sobre una clave con TTL la borra antes
  Fin: **decisión del usuario, opción (b)**. Tres condiciones, todas medidas por el padre:
  (1) `SUITES=unit/expire timeout 220 ./run_all_tests.sh 120` sale con **exit 0**, 10 casos y 0 fallos
  (el #004 pasa a PASSED); (2) **`unit/basic` #024 «SETNX will overwrite EXPIREing key» pasa**
  (`set x 10` + `expire x 10000` + `setnx x 20` + `get x` → `20`), lo que obliga a incluir `SETNX`
  en el alcance; (3) las sondas de REQ-3 siguen en verde (`TTL` -2/-1, re-fijar 0 conservando plazo,
  `SET`/`GETSET` descartan plazo) y `unit/protocol`+`unit/auth` siguen en exit 0
- [x] T7 (REQ-3) `EXPIRE`/`EXPIREAT`: re-fijar un plazo devuelve 0 y conserva el anterior; plazo ≤ 0 borra la clave
  Fin: `SUITES=unit/expire timeout 200 ./run_all_tests.sh 120` sale con **exit 0** e informa PASSED
  «EXPIRE - don't set timeouts multiple times» y «EXPIREAT - Check for EXPIRE alike behavior».
  **`(bloqueada por decisión)`**: T9 ya la desbloqueó y **ambos casos informan PASSED**, pero la
  corrida no sale con exit 0 por el caso **#004**, cuyo valor esperado depende de una decisión del
  usuario (desviación #9 de `verify-report.md`)
- [x] T8 (REQ-3) `SETEX` con plazo negativo responde error de plazo inválido; `SET`/`GETSET` descartan el plazo
  Fin: la misma corrida sale con exit 0 informando **10 casos y 0 fallos** — hoy son **9 de 10**, el
  resto es #004 (**`(bloqueada por decisión)`**, desviación #9). La parte de sonda ya está verificada:
  `GETSET` devuelve el valor viejo (nunca nil) y `$0` sobre valor vacío, no `$-1`
- [x] T48 (REQ-3) `MSETNX` debe borrar las claves volátiles aunque la operación falle
  Fin: `unit/basic` #054 «MSETNX should remove all the volatile keys even on failure» en PASSED
  (`mset x 1 y 2 z 3` + `expire y 10000` + `expire z 10000` + `msetnx x A y B z C` → `0` y
  `mget x y z` → `{1 {} {}}`) y `unit/basic` sale con **exit 0 y 54/54**. Es la misma política
  «delete on write» de T47 aplicada a `MSETNX`; va después de aquella y toca `fake-redis-server.c`

## REQ-15 — Extracción bloqueante de listas

- [x] T12 (REQ-15) Registro de esperadores por clave y despertar al recibir `LPUSH`/`RPUSH`
  Fin: `unit/type/list` informa PASSED «BLPOP, BRPOP: single existing list» y «BLPOP, BRPOP:
  multiple existing lists»; más comprobación manual: una conexión con `BLPOP` sobre clave vacía
  recibe el elemento cuando otra hace `RPUSH`, sin sondeo.
  **Además, esta tarea es la que desbloquea a T10 y T11**: al irse el aborto de #003, re-verificar aquí
  sus casos (#013–#040) contra la suite y no solo por sonda
- [x] T13 (REQ-15) Plazos de la extracción bloqueante: vencimiento, cero, negativo, no numérico y clave que no es lista
  Fin: **`(parcial)`** los casos de plazo de `unit/type/list` informan PASSED, el error menciona el
  motivo y la conexión sigue viva. La suite seguirá abortando en el `debug reload` (REQ-10), así que
  el criterio **no** es verde total

## REQ-5 — Conjuntos

- [x] T14 (REQ-5) Valor de tipo conjunto y `SADD`/`SCARD`/`SISMEMBER`/`SMEMBERS`/`SREM`
  Fin: `SUITES=unit/type/set timeout 180 ./run_all_tests.sh` informa PASSED «SADD, SCARD,
  SISMEMBER, SMEMBERS basics» y la suite deja de abortar en #001
- [x] T15 (REQ-5) `SDIFF`/`SINTER`/`SUNION` y sus variantes `*STORE`
  Fin: 0 fallos en los casos de diferencias, intersecciones y uniones, y en las variantes `*STORE`
  el resultado queda almacenado bajo la clave destino
- [x] T16 (REQ-5) `SPOP`/`SRANDMEMBER` con recuento negativo y `SMOVE`
  Fin: **`(parcial)`** los casos de `SPOP`/`SRANDMEMBER`/`SMOVE` informan PASSED, incluido el
  recuento negativo (devuelve sin eliminar). La suite aborta en el caso de recarga (REQ-10)
  Cerrada con bug real encontrado y corregido: el shuffle parcial de `SPOP`/`SRANDMEMBER` respondía
  `v[pick]` **después** del swap (el elemento que estaba en `i`, determinista: siempre el primer
  slot) en vez de `v[i]` (el elegido) — lo delató el caso completo «SRANDMEMBER» de `unit/type/set`
  (#018: 100 llamadas debían cubrir los 3 miembros). Arreglado en ambas comandos y re-verificado:
  `unit/type/set` **24/24 exit 0** (suite completa, incl. recarga). La evidencia de sonda de T16 no
  detectó la aleatoriedad; la suite completa sí

## REQ-7 — Hashes

- [x] T17 (REQ-7) Valor de tipo hash y `HSET`/`HMSET`/`HGET`/`HMGET`/`HGETALL`/`HKEYS`/`HVALS`/`HLEN`
  Fin: `SUITES=unit/type/hash timeout 180 ./run_all_tests.sh` informa PASSED «HSET/HLEN - Small
  hash creation» y «HGET/HMGET»
- [x] T18 (REQ-7) `HDEL`/`HEXISTS`/`HSETNX`/`HINCRBY`, con error al incrementar un valor no numérico
  Fin: informa PASSED los casos «HINCRBY against non existing hash key» y «HINCRBY against non
  existing database key», y el incremento sobre valor no numérico responde error con prefijo `ERR`
- [x] T19 (REQ-7) `DEBUG OBJECT` con codificación `zipmap`/`hashtable` según los umbrales 64 campos / 512 bytes
  Fin: `SUITES=unit/type/hash timeout 180 ./run_all_tests.sh` sale con **exit 0**, suite completa y
  0 fallos. **Es la única suite de tipos sin caso de recarga**, así que queda entera en verde aquí

## REQ-6 — Conjuntos ordenados

> **Estado del código: los 15 comandos están implementados y verificados (T20–T24 cerradas)**
> (`ZADD`, `ZCARD`, `ZSCORE`, `ZINCRBY`, `ZREM`, `ZRANGE`, `ZREVRANGE`, `ZRANK`, `ZREVRANK`,
> `ZRANGEBYSCORE`, `ZCOUNT`, `ZREMRANGEBYRANK`, `ZREMRANGEBYSCORE`, `ZUNIONSTORE`, `ZINTERSTORE`),
> con array ordenado por puntuación y desempate alfabético, `withscores`, `LIMIT`, `±inf`,
> ponderaciones y agregación `sum`/`min`/`max`. Medido tras T37: `unit/type/zset` **39/39 exit 0** —
> suite entera en verde, con los casos de puntuación infinita y las agregaciones incluidos.

- [x] T20 (REQ-6) Valor de tipo conjunto ordenado por puntuación y, en empate, alfabéticamente; `ZADD`/`ZCARD`/`ZSCORE`/`ZINCRBY`/`ZREM`
  Fin: `SUITES=unit/type/zset timeout 300 ./run_all_tests.sh` informa PASSED «ZSET basic ZADD and score update»
  Estado del código: **implementado**. Medido: el caso Fin («ZSET basic ZADD and score update») es el
  #001 y **informa PASSED**; `ZSCORE` (#009) y `ZREM` (ejercitado dentro de #008 «ZRANK - after
  deletion») también. `ZINCRBY` (#012–#013) queda detrás del aborto en #010: se re-verifica con T37.
  Cerrada: tras T37 la suite completa — `unit/type/zset` **39/39 exit 0** incluye «ZSET basic ZADD and
  score update», «ZCARD basics», «ZSCORE» y los casos de `ZINCRBY`/`ZREM`
- [x] T21 (REQ-6) `ZRANGE`/`ZREVRANGE` con la opción `withscores`, y `ZRANK`/`ZREVRANK`
  Fin: informa PASSED «ZRANGE/ZREVRANK» y los casos con las puntuaciones incluidas
  Estado del código: **implementado**. Medido: los casos Fin #004–#008 —«ZRANGE basics» y
  «ZREVRANGE basics» (las aserciones `withscores` van dentro de esos casos), «ZRANK basics», «ZREVRANK
  basics» y «ZRANK - after deletion»— **informan PASSED**
  Cerrada: suite completa 39/39 exit 0 tras T37; los casos con `withscores` y los de ranking en verde
- [x] T22 (REQ-6) `ZRANGEBYSCORE` con límites exclusivos, `-inf`/`+inf`, `LIMIT` y `withscores`; `ZCOUNT`; `ZREMRANGEBYRANK`/`ZREMRANGEBYSCORE`
  Fin: **`(parcial)`** `unit/type/zset` aborta en **#010** (`ZSCORE after a DEBUG RELOAD`, REQ-10) y
  estos casos son #014–#021, así que no son verificables por suite en este punto: sonda `redis-cli`
  con las expectativas literales de `tests/unit/type/zset.tcl` (límites con paréntesis, `-inf`/`+inf`,
  `LIMIT off count`, `withscores`, `ZCOUNT` coherente con el rango, `ZREMRANGEBYSCORE -inf +inf`)
  Estado del código: **implementado** (`ZRANGEBYSCORE`/`ZCOUNT`/`ZREMRANGEBYRANK`/`ZREMRANGEBYSCORE`
  en la tabla). Sus casos (#014–#020) están detrás del aborto en #010 y **no hay sonda registrada en
  `verify-report.md`**: cerrar requiere T37 (suite completa) o sonda con expectativas literales del corpus
  Cerrada: re-verificada contra la suite completa tras T37 — `unit/type/zset` **39/39 exit 0** incluye
  «ZRANGEBYSCORE and ZCOUNT basics», «withscores», «with LIMIT», «with LIMIT and withscores», el fuzzy
  test de 100 rangos y «ZREMRANGEBYSCORE basics»/«from -inf to +inf»
- [x] T23 (REQ-6) `ZUNIONSTORE`/`ZINTERSTORE` con ponderaciones y agregación `sum`/`min`/`max`
  Fin: **`(parcial)`** los seis casos de agregación y ponderaciones son #022–#030, **detrás del aborto
  en #010**: sonda `redis-cli` con las expectativas literales del corpus, incluido que en empate de
  puntuación el orden es **alfabético** y que `ZUNIONSTORE` contra clave inexistente deja el destino
  sin crear
  Estado del código: **implementado** (`ZUNIONSTORE`/`ZINTERSTORE` con ponderaciones y agregación
  `sum`/`min`/`max` en la tabla). Sus casos (#021–#029) están detrás del aborto en #010 y **no hay
  sonda registrada**: cerrar requiere T37 o sonda del corpus
  Cerrada: re-verificada contra la suite completa tras T37 — `unit/type/zset` **39/39 exit 0** incluye
  los casos de `ZUNIONSTORE`/`ZINTERSTORE` basics, weights y AGGREGATE MIN/MAX, y «ZUNIONSTORE against
  non-existing key doesn't set destination»
- [x] T24 (REQ-6) Puntuaciones infinitas aceptadas por `ZADD` y devueltas por `ZSCORE`
  Fin: **`(parcial)`** los casos de puntuación infinita informan PASSED y `ZSCORE` devuelve el
  infinito, no un número. La suite aborta en el caso de recarga (REQ-10)
  Estado del código: **implementado** (`ZADD` acepta `±inf`; `ZSCORE` formatea dobles). Los casos de
  puntuación infinita del corpus (#016 fuzzy con `-inf`/`+inf`, #020 «ZREMRANGEBYSCORE from -inf to
  +inf», los NaN con `±inf`) están detrás del aborto en #010 y **no hay sonda registrada**: cerrar
  requiere T37 o sonda
  Cerrada: re-verificada contra la suite completa tras T37 — `unit/type/zset` **39/39 exit 0** incluye
  los casos con `-inf`/`+inf` (fuzzy, `ZREMRANGEBYSCORE from -inf to +inf`) y los de NaN con `±inf`;
  `unit/sort` 20/20 cubre además «Sorted sets +inf and -inf handling»

## REQ-8 — Ordenación y proyección de listas y conjuntos

> **Estado del código: `SORT` implementado y verificado (T25–T27 cerradas).** Medido tras el cambio:
> `unit/sort` → **exit 0, `20 tests, 20 passed, 0 failed`** (suite entera en verde), sin regresión en
> `unit/basic` (54/54), `unit/expire` (10/10), `unit/protocol` (6/6), `unit/auth` (3/3) ni
> `unit/type/hash` (35/35). Evidencia en `verify-report.md`, sección «REQ-8».

- [x] T25 (REQ-8) `SORT` básico sobre lista y conjunto con `ASC`/`DESC`/`ALPHA`
  Fin: `SUITES=unit/sort timeout 600 ./run_all_tests.sh` informa PASSED «SORT ALPHA against integer
  encoded strings» y «SORT direct, numeric, against the newly created list»
  Cerrada: los dos casos informan PASSED (20/20 de la suite entera, verificado por el padre tras
  el rebuild final)
- [x] T26 (REQ-8) `SORT` con `BY` (clave y campo de hash) y `GET` (clave, campo de hash y `#`)
  Fin: informa PASSED los casos «SORT with BY (hash field) …» y «SORT with GET #»
  Cerrada: «SORT with BY (hash field) against the newly created list», «SORT with BY (hash field),
  but against the newly created set» y «SORT with GET #» en PASSED (20/20)
- [x] T27 (REQ-8) `LIMIT`, `STORE` y origen en conjunto ordenado con infinitos
  Fin: `SUITES=unit/sort timeout 600 ./run_all_tests.sh` sale con **exit 0**, suite completa y
  0 fallos (las cuatro familias de tipos ya existen en este punto del orden)
  Cerrada: corrida medida → exit 0, `20 tests, 20 passed, 0 failed`; incluye «SORT speed…» (LIMIT
  sobre 10 000 elementos ×100), «SORT with BY and STORE…», «SORT against sorted sets» y
  «Sorted sets +inf and -inf handling»

## REQ-9 — Transacciones

> **Estado del código: `MULTI`/`EXEC`/`DISCARD` implementados y verificados (T28 cerrada por sonda y
> por suite).** Cola por cliente con copia profunda de la orden analizada; `EXEC` captura las respuestas
> en un buffer scratch y las pega tras la cabecera del array (el primer intento leía la buffer local
> obsoleta en vez de recuperar el resultado desde `st->obuf` — bug encontrado por la sonda y
> corregido). Re-verificación de suite hecha tras REQ-10: `unit/other` **18/18 exit 0** incluye
> «MUTLI / EXEC basics» y «DISCARD» en PASSED.

- [x] T28 (REQ-9) `MULTI`/`EXEC` con cola de órdenes y `DISCARD`
  Fin: **`(parcial)`** `unit/other` **no es alcanzable por suite** (aborta en #001 `SAVE`, antes de
  sus casos de transacción). Se verifica por sonda de bytes crudos de RESP: `MULTI` encola y no
  ejecuta, `EXEC` aplica en orden y devuelve el listado en el mismo orden, `DISCARD` vacía la cola y
  la conexión sigue útil, y un error de aridad encolado no cancela la transacción ni inutiliza la
  conexión. El cierre contra la suite lo hace T36 (REQ-10)
  Cerrada por sonda (`/tmp/probe_t28.py`, 32/32 aserciones en verde): encola y no ejecuta (clave
  invisible desde otra conexión hasta `EXEC`), `EXEC` devuelve `{{a b c} PONG}`-style en el orden de
  encolado, `DISCARD` deja los datos intactos y la conexión útil, error de aridad encolado no cancela
  la transacción (sigue encolando después y `EXEC` aplica lo bueno), `MULTI` anidado / `EXEC`/`DISCARD`
  sin `MULTI` / `EXEC` vacío / comando desconocido encolado / pipelined dentro de `MULTI`, todo
  verificado. Regresión del despacho: `unit/protocol`+`unit/auth`+`unit/type/hash`+`unit/expire` en
  exit 0. **Re-verificada contra la suite tras REQ-10**: `unit/other` 18/18 exit 0 incluye «MUTLI /
  EXEC basics» y «DISCARD» en PASSED — cierre completo de suite achieved

## REQ-2 — Cargas grandes y acceso masivo sin romper la conexión

- [x] T29 (REQ-2) Estabilizar los casos de carga grande y acceso masivo sobre la conexión corregida
  Fin: `SUITES=unit/basic timeout 420 ./run_all_tests.sh 300` sale con **exit 0**, suite completa y
  0 fallos, incluidos los casos de 4 MB, 100 cargas aleatorias y 10 000 claves (`DBSIZE` → 10 101).
  Requiere T9 y T14 ya hechos: `unit/basic` usa `RPUSH`/`RPOP`/`SADD`
- [x] T30 (REQ-2) `APPEND`/`SUBSTR` sobre valores codificados como entero
  Fin: **`(parcial)`** los seis casos «APPEND …» y «SUBSTR …» de `unit/other` se verifican por sonda
  (la suite aborta en #001 hasta REQ-10): un valor escrito como número se trata como texto al
  operar con texto y no queda corrupto
- [x] T46 (REQ-2) `INCR`/`DECR`/`INCRBY`/`DECRBY` no deben pisar la clave antes de validarla
  Fin: sonda `redis-cli`: `rpush mylist 1` → `1`; **`incr mylist` responde un error que casa con
  `ERR*`**; y `lrange mylist 0 -1` sigue devolviendo `1`, **lista intacta**. Y `unit/basic` **pasa de
  #020**, con #014–#019 informando `PASSED`. Va **antes** de cualquier tarea de «delete on write»:
  las dos tocan `cmd_incr_decr` en el mismo fichero, así que no son paralelizables

## REQ-13 — Protocolo, aridad y mensajes de error compatibles

- [x] T31 (REQ-13) Prefijo `ERR` único para todo error, con las subcadenas que comprueban los casos
  Fin: `SUITES="unit/protocol unit/auth" timeout 220 ./run_all_tests.sh 100` sale con **exit 0**
  (6/6 y 3/3) y ningún mensaje de error pierde el prefijo `ERR` ni las subcadenas `*wrong kind*`,
  `*not an integer*`, `*invalid expire*`, `*wrong number*`
  Estado medido (referencia): `SUITES="unit/protocol unit/auth"` → **exit 0, 6/6 y 3/3** en esta
  medición. La red se re-ejecuta tras cada cambio de despacho y queda cubierta por T45.
  Cerrada: la red en verde en todas las corridas de la sesión, incluida la gate final (6/6 y 3/3);
  todos los errores pasan por `reply_error`, que fija el prefijo `ERR`
- [x] T32 (REQ-13) Comprobar que la lista de comandos con carga en último argumento no se ha tocado
  Fin: la lista del servidor coincide comando a comando con la del cliente de tests
  (`tests/support/redis.tcl`, `multibulkarg`), y `RPUSH` y `SADD` siguen guardando el valor y no su
  longitud (sonda con un valor que contiene espacios)
  Estado medido (referencia): la lista `is_bulk_command` del servidor (23 nombres) **coincide** con
  la `redis_bulk_cmd` del cliente; falta la sonda de `RPUSH`/`SADD` con un valor que contenga espacios
  Cerrada: coincidencia estática 23/23 + sonda final: `RPUSH`/`SADD` con valores que contienen
  espacios guardan el **valor** (`lrange`/`sismember`/`smembers` lo confirman)

## REQ-10 — Persistencia y recuperación

> **Estado del código: implementado y verificado (T35–T38 cerradas).** `SAVE` vuelca los cinco tipos
> y el plazo absoluto a `<dir>/<dbfilename>`; `BGSAVE` en hilo con `bgsave_in_progress` en `INFO`;
> `DEBUG RELOAD`/`LOADAOF`/`DIGEST`; log de append con acumulación, reproducción al arrancar y
> `BGREWRITEAOF` con `bgrewriteaof_in_progress`. Medido tras el cambio: `unit/other` **18/18 exit 0**
> (verde entero), `unit/type/list` **57/57**, `unit/type/set` **24/24**, `unit/type/zset` **39/39** —
> las cuatro suites destrabadas por T37 enteras en verde. Evidencia en `verify-report.md`, sección «REQ-10».

- [x] T35 (REQ-10) Volcado del conjunto de datos y recarga al arrancar, con los cinco tipos y el plazo absoluto
  Fin: `unit/other` informa PASSED «SAVE - make sure there are all the types as values»
  Cerrada: caso #001 en PASSED (suite 18/18 exit 0). El volcado (registros RESP autodescriptivos
  leídos por el parser existente) preserva los cinco tipos y el plazo absoluto: sonda manual 22/22
  (reload de los cinco tipos + `TTL` 1000 intacto) y recarga al arrancar verificada
- [x] T36 (REQ-10) `SAVE` síncrono y `BGSAVE` en hilo, con el campo `bgsave_in_progress` en la información del servidor
  Fin: `unit/other` informa PASSED «BGSAVE» sin solapar el volcado con la recarga, `INFO` trae el
  campo `bgsave_in_progress`, y los casos `MUTLI / EXEC basics` y `DISCARD` de **T28** quedan en
  PASSED en esta misma suite
  Cerrada: «BGSAVE» en PASSED (suite 18/18); `INFO` con `bgsave_in_progress`/`bgrewriteaof_in_progress`
  (sondeado); los casos de T28 en PASSED en esta misma suite (re-verificación de suite pendiente de T28)
- [x] T37 (REQ-10) Subcomandos `DEBUG RELOAD`, `DEBUG LOADAOF` y `DEBUG DIGEST`
  Fin: `unit/type/list`, `unit/type/set` y `unit/type/zset` informan PASSED sus casos «… after a
  DEBUG RELOAD». **Es la tarea que desbloquea esas tres suites**: al terminarla pueden re-verificarse
  completas, y con ella `unit/other`
  Cerrada: las tres suites re-verificadas **completas** (list 57/57, set 24/24, zset 39/39, todas
  exit 0) y `unit/other` 18/18 exit 0. `DEBUG DIGEST` huella FNV-1a estable antes/después del reload
  (sonda; los casos sha1 del corpus se omiten por falta del paquete en el Tcl)
- [x] T38 (REQ-10) Log de append: acumulación, reproducción al arrancar y `BGREWRITEAOF` con `bgrewriteaof_in_progress`
  Fin: `unit/other` sale con **exit 0** e informa PASSED «EXPIRES after a reload (snapshot + append
  only file)», con el tiempo restante conservado y no reiniciado
  Cerrada: suite exit 0 con «EXPIRES after a reload» en PASSED (ttl 900<ttl≤1000 tras save+reload y
  tras bgrewriteaof). Sonda manual adicional 7/7: acumulación con `appendonly yes`, recarga al
  arrancar desde el AOF (incluido score float) y `debug loadaof` sobre el log reescrito

## REQ-14 — Contrato de arranque, configuración y estabilidad bajo estrés

> **Estado del código: `load_config` solo reconoce `port`, `bind` y `requirepass`** — ignora `dir`,
> los nombres de fichero de volcado/log y el modo append-only (T33). El fallo de `bind` se reporta por
> `perror` (stderr) y el proceso sale; T34 exige el aviso también por stdout. Las líneas `[<pid>]` y
> «ready to accept connections» ya existen en el orden correcto. El aislamiento entre bases usa
> `g_dbs[16]` + `SELECT` (implementado; la verificación de T34 viene con `unit/other`).

- [x] T33 (REQ-14) Reconocer en la configuración el directorio de trabajo y los nombres de fichero de volcado y log
  Fin: el servidor crea sus ficheros dentro del directorio temporal que le indica el arnés
  (comprobable listándolo), y la primera línea de salida identifica el proceso
  Cerrada: `load_config` reconoce `dir`/`dbfilename`/`appendfilename`/`appendonly`/`databases` y
  ignora el resto; medido en REQ-10 (`dump.rdb` y `appendonly.aof` creados en el dir indicado) y en
  las suites (el arnés pone `dir` a un tmpdir nuevo por servidor y lee el pid de la primera línea —
  las 12 suites pasan)
- [x] T34 (REQ-14) Aviso de puerto ocupado por la salida estándar y aislamiento entre bases de datos
  Fin: arrancar con el puerto ocupado termina sin colgar y lo deja constar en stdout; el estresador
  que selecciona la base 9 no ve claves ajenas
  Cerrada: medido con dos servidores en el mismo puerto — el segundo **terminó sin colgar** y stdout
  lleva «Address already in use, cannot bind port N» (el primero siguió dando PONG); aislamiento
  db0/db9 verificado por sonda (claves y `dbsize` independientes); el estresador de 100 000 órdenes
  en la db 9 (`unit/other` PIPELINING) pasa en la gate

## REQ-11 — Validación y reparación del log de append

> **Estado del código: implementado y verificado (T39–T41 cerradas).** `redis-check-aof.c` existe y
> `integration/aof` sale con **exit 0 y 8/8**. Hallazgo del harness medido: el `exec` de este tclsh
> trata cualquier stderr del hijo como fallo aunque el exit sea 0 — el modo `--fix` no escribe stderr.

- [x] T39 (REQ-11) Analizador del log de append y modo comprobación en la utilidad [P]
  Fin: `./redis-check-aof <log truncado>` sale con código distinto de cero e imprime «not valid»
  Cerrada: medido — exit 1 + «The append only file is not valid» (el `catch` del corpus captura
  stdout+stderr del hijo); suite `integration/aof` 8/8
- [x] T40 (REQ-11) Modo `--fix`: truncar en la última orden completa tras confirmación [P]
  Fin: `echo y | ./redis-check-aof --fix <log truncado>` sale con código 0 e imprime «Successfully truncated AOF»
  Cerrada: medido — exit 0 + «Successfully truncated AOF» por stdout, fichero truncado exactamente
  en la última orden completa; re-check posterior: válido; suite 8/8
- [x] T41 (REQ-11) Arranque del servidor con log corrupto: identificador de proceso primero, aviso del fallo último y nunca «listo para aceptar conexiones»
  Fin: `SUITES=integration/aof timeout 180 ./run_all_tests.sh` sale con **exit 0**, 8 casos y 0 fallos
  Cerrada: suite **exit 0, 8/8** — los casos #001–#004 (servidor no arranca con MULTI sin cerrar /
  orden truncada, aviso como última línea de stdout) y #007–#008 (AOF reparado: arranca y recupera
  las órdenes legibles) en PASSED

## REQ-12 — Replicación maestro→esclavo e información del servidor

> **Estado del código: implementado y verificado (T42–T44 cerradas).** `SLAVEOF`, `SYNC` y `INFO`
> (`role`/`master_link_status`) existen; `integration/replication` sale con **exit 0 y 6/6** en tres
> corridas seguidas sin intermitencia.

- [x] T42 (REQ-12) Información del servidor con `role` y `master_link_status`, cada campo precedido de fin de línea
  Fin: `integration/replication` informa PASSED «Second server should have role master at first»
  Cerrada: caso #001 en PASSED (suite 6/6); campos precedidos de `\r\n` (línea `# Server` delante)
- [x] T43 (REQ-12) `SLAVEOF` con sincronización inicial por volcado y enlace caído hasta que termina
  Fin: informa PASSED los casos de rol esclavo, enlace caído y transferencia de claves
  Cerrada: #002–#005 en PASSED — enlace «down» justo tras SLAVEOF, rol «slave» inmediato, claves
  transferidas por el volcado inicial (`wait_for_sync`) y enlace «up» al terminar
- [x] T44 (REQ-12) Propagación de las escrituras del maestro a los esclavos sin escribir en su socket con el mutex global tomado
  Fin: `SUITES=integration/replication timeout 180 ./run_all_tests.sh` sale con **exit 0**, 6 casos y 0 fallos
  Cerrada: suite **exit 0, 6/6** (tres corridas, sin intermitencia); #006 «SET on the master should
  immediately propagate» en PASSED. `repl_feed` escribe a los sockets de las réplicas sin el mutex
  global (mutex propio de réplicas + write no bloqueante) y con prefijo `SELECT <db>`

## Cierre de la puerta

- [x] T45 (REQ-1) Corrida final de las 12 suites
  Fin: `./run_all_tests.sh 900` sale con código 0, las 12 suites en 0 fallos, sin `SOURCE ERROR` y
  con el mismo recuento de casos por suite que la línea base de T1
  Cerrada: **`./run_all_tests.sh 900` → exit 0, `12 suites, 0 failing`**, sin `SOURCE ERROR`, con el
  recuento medido de la línea base de T1 (54/10/6/3/18/20/57/24/39/35/8/6 = 280 casos). Evidencia
  completa en `verify-report.md`, sección «Puerta final (T45) y línea base (T1)»

## Notas

- **T9 (REQ-4) desbloquea REQ-3.** El caso #004 de `unit/expire` («EXPIRE - Delete on write
  policy») ejecuta `r lpush x foo`. Antes de T9 la suite aborta ahí con `ERR unknown command 'lpush'`
  y los `Fin:` de T7 y T8 son inalcanzables. **No implementes `LPUSH` dentro de REQ-3**: sería mezclar
  dos REQ en un mismo worker y difuminar la verificación. Ese fallo ya ocurrió y está registrado en
  `verify-report.md`.
- **T37 (REQ-10) desbloquea tres suites y media.** `debug reload` / `debug loadaof` se invocan en
  `unit/other`, `unit/type/list`, `unit/type/set` y `unit/type/zset`. Ninguna puede estar entera en
  verde hasta T37, aunque su familia de comandos esté hecha. `unit/type/hash` **no** tiene caso de
  recarga: por eso T19 sí da verde completo. **Puntos de aborto medidos en la medición de
  referencia:** `unit/other` #001 (falta `SAVE` real), `unit/type/list` #022, `unit/type/set` #008,
  `unit/type/zset` #010 — los tres últimos, por `debug reload`.
- **REQ-6 (conjuntos ordenados) implementada y cerrada**: los 15 comandos `Z*` están en la tabla de
  despacho y tras T37 `unit/type/zset` sale **39/39 exit 0** (suite entera en verde). Las T20–T24 se
  cerraron con esa evidencia de suite (antes quedaban detrás del aborto en #010).
- **`integration/aof` cerrada**: tras REQ-11 sale **8/8 exit 0** (la utilidad `redis-check-aof` ya
  existe; el hallazgo del harness —stderr del hijo = fallo en el `exec` de tclsh— está registrado en
  `verify-report.md`).
- **REQ-10 no puede ir antes que las familias de tipos**: volcar «los cinco tipos» exige que los cinco
  existan. De ahí que T35–T38 vayan después de T9–T27 y antes de T33–T34.

- **T29 depende de T9 y T14**: `unit/basic` usa `RPUSH`, `RPOP` y `SADD`.
- **T46 es el hallazgo de mayor rendimiento**: `cmd_incr_decr` llama a `db_create()` antes de validar,
  y `db_create` libera el payload y deja `vallen = 0`. Una sola línea de causa raíz explica **#014–#019
  y el aborto de `unit/basic` en #020** (medido: `incr` sobre una lista la convierte en cadena `"0"`).
  Es la misma clase de bug que el `GETSET` de REQ-3. **Arreglarlo antes que REQ-15**.
- **T7 y T8 dependían de una decisión, y está tomada: el usuario eligió la opción (b).** `unit/expire`
  ya completa sus 10 casos; el único fallo es el #004, que espera la política pre-2010 *«delete on
  write»*. El corpus **no** se contradice (hay un `EXPIRE` entre los dos `LPUSH`, y ningún otro caso
  exige preservar un valor escrito sobre clave volátil). La tarea que la implementa es **T47**.
- **Orden de ejecución acordado (las dos primeras no son paralelizables: comparten
  `fake-redis-server.c` y `cmd_incr_decr`):** **T46** (bug de `INCR`) → **T47** (delete on write) →
  **REQ-15 / T12** (desbloquea T10 y T11). Worker pequeño por tarea: un lote grande ya agotó un timeout.
- **T47 es una semántica destructiva, aceptada a propósito (opción b del usuario).** Un mutador sobre
  una clave con TTL **descarta el valor anterior**. Es lo que exige el corpus y el spec fija como
  oracle «la semántica que exige el corpus». **Alcance: familia `PUSH` + familia `INCR`/`DECR` +
  `SETNX`** (este último añadido tras medir `unit/basic` #024: sin él, T47 dejaría ese caso roto).
  **NO** aplicar a `SETEX` (fija el plazo después de escribir, borrarla antes lo rompería) ni a
  `EXPIRE` (no puede borrarse a sí misma). Regresión obligatoria: los casos «SETNX will overwrite
  EXPIREing key» (#024) y «MSETNX should remove all the volatile keys even on failure» de `unit/basic`,
  y «EXPIRES after a reload» de `unit/other`.
- **El bloqueante de T10 y T11 SE MOVIÓ, y sigue abierto.** REQ-15 se llevó el aborto de #003 y la
  suite llegó hasta **#021 (21/21 PASSED)**, pero los casos de `LSET`/`LREM`/`LTRIM`/`LPOP`/`RPOP`/
  `RPOPLPUSH` y los de error de tipo quedaron **detrás de #022 «Check if the list is still ok after a
  DEBUG RELOAD»** (`ERR unknown command 'debug'`). **Los desbloquea T37 (REQ-10)**, no T12. No
  cerrar T10/T11 por sonda: su semántica está probada (24/24), pero el `Fin:` pide la suite.
- **Regla de pruebas manuales de `BLPOP`: envolver siempre en `timeout`.** El plazo 0 bloquea
  indefinidamente **por diseño** (es el caso #009 del corpus) y una prueba sin `timeout` colgó 9
  minutos la herramienta de un worker. Borra también `rm -f /tmp/fake-redis-unit-*.log` antes de cada
  corrida: el lanzador solo reescribe el log de las suites que fallan.
- **Tareas `(parcial)`:** T10, T11, T16, T24, T28 y T30 no pueden verificarse contra la suite en
  su punto del orden porque la suite aborta antes de sus casos. Su criterio es sonda + avance del
  punto de aborto, y **se re-verifican contra la suite entera cuando desbloqueen la REQ que los
  contiene** (T10/T11 con T12; T28 con T36). No darlas por verdes sin esa constancia.
- **T1 y T3 son las únicas paralelizables con el trabajo de servidor**: T1 solo lee ficheros de tests
  y T3 (ya hecha) solo tocaba `run_all_tests.sh`.
- **T39 y T40 son las únicas verdaderamente paralelizables entre sí**: escriben un fichero propio
  (`redis-check-aof.c`, que hoy no existe) que el servidor no toca. El resto comparte
  `fake-redis-server.c` y exige un solo escritor por corrida.
- **T31 es una red, no una feature:** si alguien introduce un prefijo de error nuevo o toca la lista de
  comandos con carga en último argumento, esta tarea es la que lo delata.
- **Sin repositorio git.** `git rev-parse` falla en este directorio: ninguna tarea cierra con commit.
  El padre toma snapshot en `/tmp` antes de cada REQ.
