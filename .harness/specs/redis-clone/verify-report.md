# Verify report — redis-clone

> Evidencia. Sin esto, ninguna tarea se puede cerrar.
>
> **Estado: EN CURSO.** REQ-1 no está cerrada (faltan T1 y T45). REQ-3 implementada y verificada
> en su parte alcanzable (T6 cerrada; T7 y T8 bloqueadas por REQ-4). Todos los comandos de abajo los
> ejecutó el padre (orquestador) por su cuenta, con su exit code real.

## Comandos

El lanzador niega `leaks` por defecto desde T3, así que los comandos son los del plan tal cual, sin
`DENY`.

- cmd: `SUITES="unit/protocol unit/auth" timeout 220 ./run_all_tests.sh 100` → exit 0 (`unit/protocol` 6/6 · `unit/auth` 3/3)
- cmd: `rm -f fake-redis-server && SUITES=unit/protocol timeout 200 ./run_all_tests.sh 100` → exit 0 (recompila: `building fake-redis-server from fake-redis-server.c ...`)
- cmd: `SUITES=unit/type/list timeout 200 ./run_all_tests.sh 90` → exit 1 (aborto informado, no ocultado)
- cmd: `SUITES=unit/basic timeout 420 ./run_all_tests.sh 300` → exit 1 (aborted en `#020`, antes en `#011`)
- cmd: `SUITES=unit/expire timeout 200 ./run_all_tests.sh 120` → exit 1 (aborted en `#004 EXPIRE - Delete on write policy`)
- cmd: `timeout 150 python3 /tmp/padrefrag.py` (cargas 1 KB–4 MB, una escritura y fragmentadas en 2 y 3 partes) → exit 0, `TODO OK (0 fallos)`
- cmd: `timeout 180 python3 /tmp/padret5.py` (100 000 órdenes en tubería) → exit 0, `T5 RESULT: PASS`
- cmd: `timeout 30 tclsh /tmp/arity2.tcl` (sonda de aridad sobre RESP crudo) → exit 0
- cmd: `./run_all_tests.sh 900` (puerta final, T45) → pendiente

### REQ-3 (expiración) — verificados por el padre

- cmd: `SUITES=unit/expire timeout 200 ./run_all_tests.sh 120` → exit 1 (**aborto informado, no
  ocultado**): `#004 EXPIRE - Delete on write policy` con `ERR unknown command 'lpush'`. Los casos
  **#001, #002 y #003 informan PASSED** (log `/tmp/fake-redis-unit-expire.log`).
- cmd: `SUITES="unit/protocol unit/auth" timeout 220 ./run_all_tests.sh 100` → exit 0
  (`unit/protocol` 6/6 · `unit/auth` 3/3) — **sin regresión** tras tocar `cmd_getset`.
- cmd: sonda `redis-cli -p 7799` de los criterios de aceptación de REQ-3 (TTL -2/-1, EXPIRE fija y
  re-fijar 0 conservando plazo, plazo 0 y negativo borran, EXPIREAT futuro/pasado/re-fijar, SETEX
  negativo error y no crea, SET y GETSET descartan plazo, GETSET devuelve el valor viejo,
  expiración perezosa en DBSIZE/KEYS) → exit 0, **36/36 aserciones**
- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0 (compila limpio)

### REQ-3, re-verificación tras el arreglo del valor viejo vacío

El primer arreglo de `cmd_getset` dejó un residuo (valor viejo de longitud 0 respondido como nil).
Arreglado en seguimiento y **re-verificado íntegramente por el padre sobre el binario final**:

- cmd: `SUITES=unit/expire timeout 200 ./run_all_tests.sh 120` → exit 1 (mismo aborto informado en
  `#004`; **#001, #002 y #003 siguen en PASSED** en el log post-arreglo)
- cmd: `SUITES="unit/protocol unit/auth" timeout 220 ./run_all_tests.sh 100` → exit 0
  (`unit/protocol` 6/6 · `unit/auth` 3/3) — regresión re-ejecutada tras el cambio final
- cmd: sonda de bytes crudos de RESP sobre `cmd_getset` → exit 0, 7/7: `GETSET` sobre valor vacío →
  `$0\r\n\r
`; sobre clave inexistente → `$-1` (nil intacto); valor con contenido → el viejo;
  el valor nuevo queda escrito; el plazo se descarta (`TTL` → `-1`); `GET` sigue dando cadena vacía;
  valor viejo de 500 000 bytes íntegro (`+OK` 5 + `$500000\r\n` 9 + 500000 + `\r\n` 2 + `+PONG\r\n`
  7 = 500 023 bytes, exacto)

### Sondas del worker (contexto, no evidencia del padre)

- `probe-t2` → exit 0, `ALL PASS` (4 MB fragmentado, 1000 GETs aleatorios, 200 SETs fragmentados).
  **Coincide con lo que yo medí de forma independiente.**
- `probe_t5.py` → exit 124 en 4 corridas. **Sonda defectuosa, no servidor**: mi sonda independiente
  sobre el mismo binario da las 100 000 respuestas. Descartada como evidencia.
- `sample` del servidor colgado por esa sonda: hilo principal en `__accept`, 0,0% de CPU.

### REQ-7 (hashes) — verificado por el padre

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0
- cmd: `SUITES=unit/type/hash timeout 200 ./run_all_tests.sh 60` → **exit 0, `35 tests, 35 passed,
  0 failed`**. **Es la única suite de tipos sin caso de recarga, así que queda ENTERA en verde.**
- cmd: `SUITES=unit/basic timeout 460 ./run_all_tests.sh 300` → **exit 0, 54/54**
- cmd: `SUITES=unit/expire timeout 460 ./run_all_tests.sh 300` → **exit 0, 10/10**
- cmd: `SUITES="unit/protocol unit/auth" timeout 240 ./run_all_tests.sh 100` → **exit 0** (6/6, 3/3)
- cmd: `SUITES=unit/type/set timeout 210 ./run_all_tests.sh 60` → 7 PASSED, aborto #008
- cmd: `SUITES=unit/type/list timeout 230 ./run_all_tests.sh 90` → 21 PASSED, aborto #022
- cmd: sonda del guard nuevo: `SUNION` con **1100 claves** → `ERR wrong number of arguments` y servidor vivo;
  con **1024 claves** → respuesta normal; `HMSET` con **1024 pares** → `+OK` y `HLEN` → `1024`

**Codificación (`DEBUG OBJECT`, T19):** calculada al consultar sobre el mismo array de campos, sin
segunda representación. `hashtable` si hay **>64 campos** o algún campo/valor **>512 bytes**; `zipmap`
en el resto. Formato `… encoding:zipmap …` con `encoding:` rodeado de espacios (decisión del plan).
El corpus lo cubre con sus tres casos (8 campos, 1024 campos, valor de 1024 bytes) y **pasan**.

### Dos cambios fuera del alcance estricto de REQ-7, revisados y aceptados

1. **Techo de multi-bulk del parser: 1024 → 1024·1024.** El caso `HMSET - big hash` envía 1024 pares
   = un comando de **2050 elementos** y con el techo viejo mataba la conexión. El nuevo valor es
   **el de Redis real** (`PROTO_MAX_MULTIBULK_LEN`). **Riesgo de memoria comprobado:** el buffer de
   entrada tiene tope propio de **64 MB** (`inbuf_append`), así que 1M elementos queda acotado a
   ~16 MB de punteros + los 64 MB de entrada. No abre una bomba de memoria.
2. **Guard `SET_MAX_KEYS` en la familia de conjuntos.** Subir el techo del parser hacía **desbordable
   por pila** los arrays `redis_obj *sets[1024]` de `SINTER`/`SUNION`/`SDIFF`/sus `*STORE`, que ahora
   pueden recibir comandos más largos. `set_lookup_all` devuelve `-2` y se responde
   `ERR wrong number of arguments`. **Era un desbordamiento de pila latente** que el cambio del parser
   habría vuelto alcanzable; el worker lo detectó y lo cerró sin que se lo pidiera.

**Limitación conocida, fuera del oracle y no arreglada:** `MOVE`/`RENAME`/`RENAMENX` de un valor que
no sea cadena **pierden el payload** (copian solo el campo de cadena). Es compartida con listas y
conjuntos. Comprobado: **todas** las llamadas del corpus a `rename`/`move` son sobre `mykey`, una
cadena (`unit/basic.tcl:192-271`), así que ningún caso lo ejercita. Se constata en vez de ampliar
el alcance.

### T48 (`MSETNX` volátiles) y T29/T30 (REQ-2) — verificado por el padre

- cmd: `SUITES=unit/basic timeout 460 ./run_all_tests.sh 300` → **exit 0, `54 tests, 54 passed,
  0 failed`**. **Primera vez que `unit/basic` está entera en verde**, y cierra **T29** (incluye los
  casos #010 payload 4 MB, #011 100 cargas aleatorias y #013 10 000 claves con `DBSIZE` 10101).
  El último caso que fallaba era el #054 de `MSETNX`, arreglado en T48.
- cmd: sonda `redis-cli` de `APPEND`/`SUBSTR` con las **expectativas copiadas literalmente de
  `tests/unit/other.tcl`** → **13/13**. Cierra **T30**.
- cmd: `SUITES=unit/expire timeout 240 ./run_all_tests.sh 120` → **exit 0**, 10/10
- cmd: `SUITES="unit/protocol unit/auth" timeout 240 ./run_all_tests.sh 100` → **exit 0** (6/6, 3/3)
- cmd: `SUITES=unit/type/set timeout 210 ./run_all_tests.sh 60` → 7 PASSED, aborto #008
- cmd: `SUITES=unit/type/list timeout 230 ./run_all_tests.sh 90` → 21 PASSED, aborto #022

**Bug real de `APPEND`, encontrado al destaparse `unit/basic`:** `APPEND` **sobrescribía** en vez de
concatenar (`append foo bar` → 3, `append foo 100` → 3 y valor `100` en vez de 6 y `bar100`). Causa:
`cmd_append` llamaba a `db_create` antes de leer el valor viejo, y `db_create` es destructivo.

**Hallazgo sistémico para las REQ que quedan: `db_create` es DESTRUCTIVO.** Libera el payload previo
(`obj_free_payload`) y deja `vallen = 0`. Usarlo como "dame la clave" borra el contenido. Se auditó
los **17 sitios** que lo llaman: `SET`/`MSET`/`SETEX`/`RENAME`/`MOVE` lo usan correctamente
(sobrescriben a propósito), las familias de listas y conjuntos ya hacen `db_find_valid` antes, y
`GETSET`/`INCR`/`APPEND` estaban mal y **ya están arreguados** (REQ-3, T46, T30). **Es el mismo error
que ya costo 4 iteraciones**: REQ-7 (hashes), REQ-8 (`SORT`), REQ-10 (volcado) y REQ-12
(replicación) van a usar `db_create` — **hay que avisarles del patrón**.

**Quinta expectativa mal escrita por el padre, registrada como lección:** `substr foo 5 5000` sobre
`"Hello World"` devuelve `" World"` **con espacio**, y el corpus lo espera así (`{ World}`). Llegué a
reportarlo como bug off-by-one. **`SUBSTR` siempre estuvo bien.** Desde T47 las expectativas de sonda
se copian literalmente del corpus en vez de calcularse a mano.

### REQ-5 (conjuntos) — verificado por el padre

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0
- cmd: `SUITES=unit/type/set timeout 210 ./run_all_tests.sh 60` → exit 1; **#001–#007 PASSED** y el
  aborto pasa de **#001 a #008** «SINTERSTORE with two sets, after a DEBUG RELOAD» (REQ-10)
- cmd: `SUITES=unit/basic timeout 460 ./run_all_tests.sh 300` → exit 1; **#044 PASSED y el aborto pasa
  de #044 a #054**, con **53 de 54 casos PASSED**. El único fallo es #054 «MSETNX should remove all the
  volatile keys even on failure»
- cmd: `SUITES="unit/protocol unit/auth" timeout 240 ./run_all_tests.sh 100` → **exit 0** (6/6, 3/3)
- cmd: `SUITES=unit/expire timeout 240 ./run_all_tests.sh 120` → **exit 0**, 10/10
- cmd: `SUITES=unit/type/list timeout 230 ./run_all_tests.sh 90` → exit 1, **21 PASSED**, aborto en
  #022 — sin regresión
- cmd: sonda `redis-cli` de lo que quedó detrás de #008 → **25/26** (el único «fallo» era otra
  expectativa mal escrita por el padre: omitir `WRONGTYPE` de una cadena que sí casa con el patrón
  `ERR*kind*` que exige el corpus). Cubiertos `SDIFF`/`SINTER`/`SUNION` y sus tres `*STORE`, `SPOP`,
  `SRANDMEMBER` con recuento **negativo sin eliminar**, `SMOVE` con origen/destino/elemento
  inexistentes, `TYPE` → `set`, duplicados sin incrementar, y error de tipo sin modificar la clave

**Incidente:** el worker murió con un **502 de Cloudflare** (fallo de infraestructura, no suyo) a
mitad de verificación. Dejó la implementación completa y compilando: 482 líneas, los 14 comandos y la
rama `OBJ_SET` en `obj_free_payload`. **El padre hizo toda la verificación.**

### REQ-15 (`BLPOP`/`BRPOP`) — verificado por el padre

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0
- cmd: `SUITES=unit/type/list timeout 230 ./run_all_tests.sh 90` → exit 1; **#001–#021 PASSED (21/21)**
  y el aborto pasa de **#003 a #022** «Check if the list is still ok after a DEBUG RELOAD»
  (`ERR unknown command 'debug'`, REQ-10). **Antes la suite se COLGABA en #009** (mi `timeout`
  externo tuvo que matarla, exit 137).
- cmd: comprobación manual que exige el plan → `BLPOP q 0` esperando + `RPUSH q hello` desde otra
  conexión: respondió en **0,02 s** (despertar, no vencimiento), `EXISTS q` → `0`, y la conexión
  siguió útil (`SET`/`GET` después). Con el cliente bloqueado el servidor siguió dando `PONG`
- cmd: `SUITES="unit/protocol unit/auth" timeout 240 ./run_all_tests.sh 100` → **exit 0** (6/6, 3/3)
- cmd: `SUITES=unit/expire timeout 220 ./run_all_tests.sh 120` → **exit 0**, 10/10
- cmd: `SUITES=unit/basic timeout 460 ./run_all_tests.sh 300` → exit 1; 43 PASSED, aborto en #044
  (`SADD`, REQ-5) — **sin regresión** tras un cambio de concurrencia

**El bug del plazo 0 lo encontró el padre y no el worker.** El worker murió a media verificación con
la suite colgada en #009. Medición decisiva del padre: `BLPOP w 10` + `RPUSH` a los 2 s → respondió
en **2,0 s**, lo que prueba que **el `broadcast` sí funcionaba** y descartaba la pérdida de
señalización. El fallo real estaba en el bucle de plazo 0, que despertaba pero **nunca re-escaneaba**
la lista, así que `r` seguía valiendo `BLPOP_MISS` y volvía a dormirse. El camino de plazo positivo
**sí** re-escaneaba — de ahí que los casos de plazo 1 (#006) pasaran y el de plazo 0 (#009) se colgara:
**#006 pasaba por sondeo, no por despertar**.

**Incidente de proceso registrado:** la prueba manual de `BLPOP` con plazo 0 colgó 9 minutos la
herramienta del worker, porque el plazo 0 bloquea indefinidamente **por diseño**. El padre mató solo
el proceso `redis-cli` colgado (no el script ni el servidor) para devolverle el control. Regla
adoptada desde entonces: **toda prueba manual de `BLPOP` de plazo 0 va envuelta en `timeout`**.

### T47 («delete on write») — verificado por el padre

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0
- cmd: `SUITES=unit/expire timeout 240 ./run_all_tests.sh 120` → **exit 0**, `10 tests, 10 passed,
  0 failed`. **Era 9/10 y abortaba antes de REQ-4.**
- cmd: `SUITES=unit/basic timeout 460 ./run_all_tests.sh 300` → exit 1; **#024 «SETNX will overwrite
  EXPIREing key» → PASSED**, 43 casos PASSED, 0 failed; aborta en **#044** por falta de `SADD`
  (REQ-5, preexistente)
- cmd: `SUITES="unit/protocol unit/auth" timeout 240 ./run_all_tests.sh 100` → **exit 0** (6/6 y 3/3)
- cmd: `SUITES=unit/type/list timeout 200 ./run_all_tests.sh 90` → exit 1; #001 y #002 siguen en
  PASSED y el aborto sigue en #003 (`BLPOP`, REQ-15) — **sin regresión**
- cmd: sonda `redis-cli` / bytes crudos de RESP → **20/22** (los 2 «fallos» eran expectativas mal
  escritas por el padre, no el servidor: una llevaba fuera el `+OK` del `SET` pipelined y la otra
  omitía el `WRONGTYPE` del mensaje). Incluidos: `lpush x foo`+`expire`+`lpush x bar` → `bar`;
  `setnx` sobre clave con TTL → `1` y `get` → `20`; `SETEX` y `EXPIRE` **sin efecto** del cambio;
  T46 intacto (`incr` sobre lista → error y lista ilesa, `incrby 0` no-op)

Diff: **un solo helper** `drop_if_volatile(db, key, keylen)` y sus 10 llamadas, todas al principio de
la sección bajo mutex del mutador. Sin cambios en `db_create`, `obj_free_payload`, `db_delete`,
`cmd_setex`, `cmd_expire`, `cmd_expireat`, `cmd_getset` ni ninguna lectura.

**Riesgo semántico que el worker señaló por su cuenta y que el padre confirmó midiendo:** un
`LPUSH` sobre una clave con TTL que **no** es lista ahora **crea la lista** en vez de responder
`WRONGTYPE` (porque la clave se borra antes). Medido: con TTL → `1` y `type` pasa a `list`; sin TTL
→ sigue dando `WRONGTYPE`. **Ningún caso del corpus cubre esa combinación.** Queda constatado.

**Gap preexistente que el worker NO tocó (correctamente):** «MSETNX should remove all the volatile
keys even on failure» devuelve `{1 2 3}` donde el corpus quiere `{1 {} {}}`. `cmd_msetnx` nunca tuvo
lógica de borrado de volátiles y el sonda no ejecuta ningún mutadormodificado. Está **detrás** del
aborto en #044, así que hoy ni se ejecuta. **Necesita tarea propia.**

### T46 (bug de `INCR`) — verificado por el padre

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0
- cmd: sonda `redis-cli` de los siete casos del corpus + las condiciones del supervisor → **17/18**
  (el único «fallo» era un error de aritmética del padre: `decrby k 10` sobre 6 da `-4`, no `-6`)
- cmd: `SUITES=unit/basic timeout 460 ./run_all_tests.sh 300` → exit 1, pero el **punto de aborto
  avanza de #020 a #044** y **#014–#023 informan PASSED** (antes: #014–#019 fallaban y #020 abortaba)
- cmd: `SUITES="unit/protocol unit/auth" timeout 240 ./run_all_tests.sh 100` → **exit 0** (6/6 y 3/3)
- cmd: `SUITES=unit/expire timeout 220 ./run_all_tests.sh 120` → exit 1, **10 tests, 9 passed,
  1 failed**: el fallo restante es #004, que es **T47** y no se tocó

Diff mínimo en `fake-redis-server.c`, dos puntos: (a) `cmd_incr_decr` pasa a `db_find_valid` →
comprobar tipo → parsear → `db_create` **solo si la clave no existe**; (b) `cmd_incr`/`cmd_decr`
pasan delta `1` en vez de `0` (opción **B** aprobada por el supervisor). Ningún otro fichero
cambiado. **No** se introdujo «delete on write».

**Evidencia clave del bug arreglado** (medida por el padre): `rpush mylist 1` → `1`; `incr mylist`
→ error `ERR*`; **`type mylist` sigue `list`**, `lrange mylist 0 -1` → `1` y `rpop mylist` → `1`:
la lista sobrevive intacta. Y `incrby k 0` / `decrby k 0` siguen siendo **no-op**, que es lo que
distingue la opción B de la C.

### REQ-4 (listas) — verificados por el padre

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0
- cmd: `SUITES=unit/type/list timeout 220 ./run_all_tests.sh 90` → exit 1 (**aborto informado**):
  **#001 y #002 PASSED**, y el punto de aborto **avanza de #001 a #003** «BLPOP, BRPOP: single
  existing list» (REQ-15, no implementado). Antes abortaba en #001.
- cmd: `SUITES=unit/expire timeout 220 ./run_all_tests.sh 120` → exit 1, pero **la suite ya no
  aborta**: completa los **10 casos** con `10 tests, 9 passed, 1 failed`. Antes abortaba en #004.
  **Esta es la prueba de que el reordenamiento del plan funcionó.** El 1 fallo es #004, por la
  desviación #9 de abajo.
- cmd: `SUITES="unit/protocol unit/auth" timeout 240 ./run_all_tests.sh 100` → exit 0
  (`unit/protocol` 6/6 · `unit/auth` 3/3) — **sin regresión** tras 353 líneas cambiadas.
- cmd: `SUITES=unit/basic timeout 440 ./run_all_tests.sh 300` → exit 1 (aborto en #020; ver
  desviación #10)
- cmd: sonda `redis-cli` de la semántica de listas → **24/24** aserciones reales en verde (orden de
  inserción, índices negativos y desbordados, `LSET`/`LREM`/`LTRIM`/`LPOP`/`RPOP`/`RPOPLPUSH`,
  clave eliminada al vaciarse, base de datos inalterada tras el error de tipo)
- cmd: sonda de los **patrones de error que exige el corpus** → 5/5: `ERR*range*`, `ERR*key*`,
  `ERR*value*`, `ERR*kind*` y `ERR*` casan todos

## Cobertura de requisitos

- REQ-3 — OK (parcial por bloqueante externo) — T6 verificada y cerrada. El bug de `GETSET` está
  arreglado y verificado por el padre con `redis-cli`. Los `Fin:` de T7 (caso «EXPIREAT - Check for
  EXPIRE alike behavior») y de T8 (`unit/expire` completo, 10 casos) **no son alcanzables** hasta
  REQ-4: la suite aborta en #004 porque ese caso usa `LPUSH`. El comportamiento EXPIREAT sí está
  verificado por sonda.
- REQ-1 — FALLA (parcial) — T2, T3, T4 y T5 verificadas en verde por el padre. T1 (línea base) no es
  medible todavía: 10 de las 12 suites abortan, así que solo `unit/protocol` y `unit/auth` Informan
  total de casos. T45 queda como la puerta real de REQ-1.

## Evidencia concreta de las tareas cerradas

- **T2** — `unit/basic` progresó del aborto en `#010` al aborto en `#020` (los casos #011–#019 ya
  pasan). Sonda independiente: 4 000 000 de bytes idênticos por `SET`/`GET`, en una sola escritura y
  fragmentados en 2 y en 3 partes, con la conexión viva después. Escalera probada: 1 000 B, 64 KiB,
  256 KiB, 1 MiB y 4 MB, todas OK.
- **T3** — borrar el binario hace que la corrida lo recompile; 0 apariciones de «memory leaks»; una
  suite abortada sale con exit ≠ 0 (antes salía 0 con `SOURCE ERROR`: verde falso corregido).
- **T4** — `unit/protocol` y `unit/auth` en 0 fallos; error de aridad nombra al comando
  (`-ERR wrong number of arguments for 'select' command`) y la conexión sobrevive.
- **T5** — 100 000 órdenes `SET` escritas de golpe (3,0 MB) → 100 000/100 000 respuestas `+OK` en
  0,01 s, `PING` respondido después, **RSS pico 10,3 MB**. Sin deadlock.

- REQ-2 — **OK** — **T46, T29 y T30 cerradas**. `unit/basic` sale con **exit 0 y 54/54** (incluye los
  casos de 4 MB, 100 cargas aleatorias y 10 000 claves) y `APPEND`/`SUBSTR` verificados por sonda
  13/13 con las expectativas literales del corpus.
- REQ-7 — **OK** — T17, T18 y T19 cerradas. `unit/type/hash` sale con **exit 0 y 35/35**: la primera
  suite de tipos que queda **entera en verde** (no tiene caso de recarga).
- REQ-5 — **OK (parcial por dependencia)** — T14, T15 y T16 cerradas. #001–#007 de `unit/type/set`
  PASSED y el aborto se movió a #008 (`debug`, REQ-10). `SDIFF`/`SPOP`/`SRANDMEMBER`/`SMOVE` y las
  `*STORE` verificados por sonda (están detrás del aborto).
- REQ-2 — el aborto de `unit/basic` se movió a **#054**, con **53/54 PASSED**.
- REQ-15 — **OK** — T12 y T13 cerradas. Los 17 casos de `BLPOP`/`BRPOP` (#003–#019) en PASSED y la
  comprobación manual del plan en verde (despertar en 0,02 s, mutex global no retenido).
- REQ-4 — PARCIAL — T9 verificada y cerrada. **T10 y T11 no son cerrables todavía**: sus casos están
  **detrás** del aborto en #003 (ver desviación #8). La semántica de todos esos comandos sí está
  verificada por sonda (24/24) y los patrones de error del corpus casan (5/5).
- REQ-3 — **OK** — T6, **T7 y T8 cerradas** y **T47 cerrada**. `unit/expire` sale con **exit 0** y
  **10 casos, 0 fallos**: la política «delete on write» (opción b del usuario) resolvió el #004 y de
  paso el #024 de `unit/basic`. Sin regresión en `unit/protocol`, `unit/auth` ni `unit/type/list`.

## Evidencia concreta de REQ-3

- **Bug de `GETSET` (arreglado, dos pasadas).** Reproducido y medido por el padre con `redis-cli`
  **antes** del arreglo: `SET k v` → `OK`, `GET k` → `v`, `GETSET k w` → `(nil)` (debía ser `v`). Causa raíz en
  `fake-redis-server.c`: `cmd_getset` llamaba a `db_create()` **antes** de leer el valor viejo, y
  `db_create()` hace `free(o->value); o->value = NULL`. Incumplía el criterio de aceptación de REQ-3
  «se devuelve el valor viejo correcto». Tras el arreglo, medido por el padre: `GETSET k w` → `v`,
  `GET k` → `w`, `PING` → `PONG` (conexión viva). Diff acotado a `cmd_getset`: ningún otro fichero
  cambiado (`run_all_tests.sh`, `run_tests.tcl`, `run_tests_inner.tcl` y todo `tests/` intactos,
  verificado contra snapshot `/tmp/fake-redis-pre-req3-1796911625`).
- **T6** — `TTL` clave inexistente → `-2`; `TTL` clave sin caducidad → `-1`. Caso **#002 «EXPIRE - It
  should be still possible to read 'x'» → PASSED** en `unit/expire` (Fin de T6 cumplido).
- **T7 (parcial)** — #001 «EXPIRE - don't set timeouts multiple times» → PASSED. `EXPIRE` re-fijar
  devuelve `0` y **conserva** el plazo viejo (100 → 99 tras 1,2 s, no ~300: el re-fijar no lo toca).
  Plazo `0` y negativo borran la clave y devuelven `1`. `EXPIREAT` futuro fija, pasado borra, y
  re-fijar devuelve `0` conservando el plazo. El caso de suite «EXPIREAT - Check for EXPIRE alike
  behavior» no llega a ejecutarse (aborto en #004).
- **T8 (parcial)** — `SETEX` con plazo `0` o negativo → `ERR invalid expire time in setex` y **no
  crea** la clave; `SETEX` válido fija valor y plazo. `SET` y `GETSET` sobre clave con plazo dejan
  `TTL` → `-1`. `GETSET` devuelve el valor viejo con y sin plazo. El `Fin:` de suite (10 casos, 0
  fallos) no es alcanzable hasta REQ-4.

## Estado de tareas

- T1 (REQ-1) abierto — la línea base de recuentos no es medible con 10 de 12 suites abortando
- T2 (REQ-1) done
- T3 (REQ-1) done
- T4 (REQ-1) done
- T5 (REQ-1) done
- T6 (REQ-3) done — TTL distingue `-2` de `-1`; caso #002 PASSED
- T7 (REQ-3) **abierto, bloqueado por REQ-4** — implementado y verificado por sonda; falta el caso de
  suite «EXPIREAT - Check for EXPIRE alike behavior», inalcanzable tras el aborto en #004
- T8 (REQ-3) **abierto, bloqueado por REQ-4** — `SETEX`/`SET`/`GETSET` verificados por sonda; el Fin
  de suite (`unit/expire` completo, 10 casos) requiere `LPUSH`
- T9–T45 pendientes

## Hallazgos que hay que carried hacia las REQ siguientes

1. **`unit/basic` #019 «INCR fails against key with spaces (no integer encoded)»** → `!! ERROR
   expected 'ERR*' but got '0'`. `INCR` sobre una cadena no numérica devuelve 0 en vez de error.
   Es de **REQ-2** (marca de entero vs cadena).
2. **`unit/basic` #020 «INCR fails against a key holding a list»** aborta la suite con
   `ERR unknown command 'rpush'`: el caso crea una lista y las listas no existen todavía. **No es
   una regresión**; `unit/basic` no puede completarse hasta **REQ-4**.
3. **`unit/other` aborta en `#001 SAVE`** → el estresador de tubería (#6) no es alcanzable por el
   corpus hasta **REQ-10**. El Fin de T5 solo es verificable por sonda directa, no por la suite.
4. **`unit/expire` aborta en `#004`** → **corrección de este informe:** no era trabajo de REQ-3. El
   caso #004 «EXPIRE - Delete on write policy» usa `r lpush x foo`, así que el aborto lo causa la
   ausencia de **listas (REQ-4 / T9)**, no la expiración. REQ-3 no puede cerrar los `Fin:` de T7 y
   T8 hasta que REQ-4 exista. Ver «Desviaciones registradas» #6.

## Desviaciones registradas

1. **Sin repositorio git.** `git rev-parse` falla en este directorio; ninguna REQ cierra con commit.
   No se inicializó un repo por decisión explícita.
2. **`DENY=leaks` innecesario.** Tras T3 el lanzador niega `leaks` por defecto; los comandos de este
   informe son los del plan sin `DENY`.
3. **Fix del verde falso en `run_all_tests.sh`.** `run_tests.tcl` sale 0 aunque la suite aborte
   (medido). Ese fichero no está en `## Archivos a tocar`, así que la detección se hizo en
   `run_all_tests.sh`, que sí está y que REQ-1 exige.
4. **Cambio de modelo de I/O aprobado como excepción (T5).** El plan culpaba al consumo cuadrático del
   búfer; la causa real era un deadlock de socket. Arreglo: buffer de salida por conexión + fd no
   bloqueante + `select(R|W)`, contenido en `fake-redis-server.c`. Implementado y verificado.
5. **T1 y el Fin de T5 no son alcanzables por el corpus todavía.** Las suites que los miden abortan
   antes por REQ-4 y REQ-10. Queda constancia explícita para que nadie dé por good un total que no
   se ejecutó.
6. **Defecto de orden en el plan (REQ-3).** El comando de verificación de REQ-3 en el plan
   (`SUITES=unit/expire ./run_all_tests.sh 120`) **no puede pasar** hasta REQ-4, porque el caso #004
   de `unit/expire` necesita `LPUSH`. Es la misma clase de dependencia cruzada que el plan ya
   documenta para T37 (`DEBUG RELOAD`), pero con las listas y **no registrada**. Consecuencia: T7 y
   T8 quedan con `Fin:` inalcanzable y no se cierran. Decisión pendiente del usuario: cerrar REQ-3
   con excepción registrada, o volver a `/skill:sdd-plan redis-clone` para corregir el orden de
   ataque.
7. **Residuo de `GETSET` con valor viejo vacío — detectado, diagnosticado y ARREGLADO.** Medido en
   bytes crudos: `SET emp ""` + `GETSET emp nuevo` respondía `$-1` (nil) donde Redis real responde
   `$0`. El diagnóstico descartó la representación compartida de valores: `GET emp` sobre la misma
   clave sí devolvía `$0`, así que el fallo era **local a `cmd_getset`** (la guarda
   `prev->vallen > 0` confundía «longitud 0» con «sin valor»). Arreglado quitando la veracidad de la
   longitud y usando la longitud almacenada. Re-verificado por el padre en bytes crudos: valor vacío
   → `$0`, clave inexistente → `$-1` (nil intacto), y valor viejo de 500 000 bytes íntegro.
   **No quedó como desviación abierta.**
8. **TERCER defecto de orden, y es de la Fase 3 (mis culpa).** Los casos de `LSET`/`LREM`/`LTRIM`/
   `LPOP`/`RPOP`/`RPOPLPUSH` (desde #022) y los de error de tipo (`LLEN against non-list value error`
   #016, `LPUSH against non-list value error` #020) están **detrás** de los 10 casos de `BLPOP`/`BRPOP`
   (#003–#012), que son **REQ-15**. Medido: la suite aborta en #003, así que **T10 y T11 no pueden
   verificarse por suite hasta que REQ-15 aterrice**. En la Fase 3 marqué `(parcial)` en T13, T16,
   T24, T28 y T30, pero **me dejé T10 y T11**: sus `Fin:` están escritos como aserciones de suite
   inalcanzables. Corresponde regenerar con `/skill:sdd-tasks` o marcarlas `(parcial)`.
9. **`unit/expire` #004 espera la política antigua «delete on write». Decisión pendiente del usuario.**
   El corpus pide: `del x` + `lpush x foo` + **`expire x 1000`** + `lpush x bar` + `lrange x 0 -1`
   → **`{bar}`**. Redis moderno devuelve `bar foo`.

   **Corrección de una afirmación falsa de esta versión del informe.** Se escribió aquí que «el propio
   corpus se contradice» con `unit/type/list` #001. **Es falso y se retira.** El test se llama
   literalmente *«EXPIRE - **Delete on write policy**»* y hay un `EXPIRE` **entre** los dos `LPUSH`:
   bajo la política pre-2010 (escribir sobre una clave volátil la borra antes), `lrange` = `bar` es
   coherente. `unit/type/list` #001 no fija ningún TTL, así que **no hay conflicto**.

   Se comprobó el corpus entero: los únicos casos que escriben sobre una clave con TTL son
   `unit/basic:151` («SETNX will overwrite EXPIREing key» → `20`), `unit/basic:365` («MSETNX should
   remove all the volatile keys even on failure» → `{0 {1 {} {}}}`) y `unit/other:69` («EXPIRES after
   a reload», que no escribe tras el `expire`). **Ninguno exige preservar un valor escrito sobre una
   clave volátil**, así que una implementación estrecha de la política antigua no los rompería.

   Contexto externo: upstream cambió este test en el commit `2c572622` (*«no longer passing tests due
   to the new write-on-volatile semantics»*) y en ramas posteriores figura renombrado a «EXPIRE -
   write on expire should work» con `{bar foo}`. Nuestro corpus conserva el valor previo, con el
   nombre original del test.

   **Opciones y su coste:**
   - **(a)** editar el corpus → **prohibido** por el spec («ningún fichero de `tests/` se edita»).
   - **(b)** implementar la política antigua de forma estrecha (borrar la clave si tiene TTL al
     empezar los mutadores in-place: familia `PUSH` e `INCR`/`DECR`) → haría que `unit/expire` saliera
     con exit 0 y T8 sería cerrable. El spec fija como oracle «**la semántica que exige el corpus**»,
     así que es defendible. **Coste: pérdida silenciosa de datos** — un `LPUSH` sobre una clave con TTL
     descartaría la lista entera.
   - **(c)** aceptar #004 como fallo conocido y ajustar la puerta de REQ-1 a «12 suites en 0 fallos
     salvo `unit/expire` #004» → exige enmendar spec y plan.

   **Recomendación: (b), estrecha y acotada a lo que el corpus ejerce**, porque el spec subordinó la
   semántica a la del corpus y es la única que no prohíbe ni enmienda artefactos. **No se implementa
   sin un «sí» explícito del usuario**, por ser una semántica destructiva. Si se elige, va **después**
   del arreglo de `INCR` (desviación #10): ambos tocan `cmd_incr_decr`.
10. **Bug real de una línea de causa raíz, que explicaba 7 casos de DOS suites (es de REQ-2).**
    **ARREGLADO en T46 y verificado por el padre**: `unit/basic` pasó de abortar en #020 a **#044**,
    con #014–#023 en PASSED. Queda un hallazgo nuevo que salió a la luz al destaparse la suite:

    **`unit/basic` #024 «SETNX will overwrite EXPIREing key» falla: espera `20` y obtiene `10`.**
    **No es una regresión de T46** — antes la suite abortaba en #020 y ese caso nunca llegó a
    ejecutarse; T46 lo **reveló**. Es otro caso de la política *«delete on write»*: `setnx x 20`
    sobre una clave volátil debe borrarla primero y entonces succeeder (medido: `setnx` → `0` y
    `get x` → `10`). **Consecuencia directa sobre T47: su alcance debe incluir `SETNX`**, no solo la
    familia `PUSH` e `INCR`/`DECR`. Sin eso, T47 dejaría #024 roto.

    (Descripción original del hallazgo:)
    `cmd_incr_decr` llama a `db_create(..., OBJ_STRING)` **antes** de validar el valor existente, y
    `db_create` libera el payload viejo y deja `vallen = 0`. Efecto medido sobre una lista:
    `rpush mylist 1` → `1`; **`incr mylist` → `0`** (debería ser error) y la lista **desaparece**
    (`type mylist` → `string`); después `rpop mylist` → `ERR WRONGTYPE`, y como el corpus no lo
    envuelve en `catch`, **aborta `unit/basic` en #020**. La misma causa explica #014–#019
    («INCR fails against key with spaces»: espera `ERR*` y recibe `0`), porque el valor se pisa antes
    del chequeo. **Es la misma clase de bug que el `GETSET` de REQ-3**: usar `db_create` antes de
    leer/validar. El destructor nuevo (`obj_free_payload`) está **correcto** y libera los items de la
    lista: no hay fuga, el fallo es semántico. Corresponde a **REQ-2**.

11. **Las sondas Python del padre se descartaron como evidencia.** Dos reescrituras por bugs de
   parsing (multi-bulk no consumido, expectativas sin normalizar) produjeron falsos FAIL, entre ellos
   un `EXPIREAT re-fijar` que parecía perder el plazo y era el TTL bajando con el reloj (100 → 99 en
   1,2 s; si re-fijara a +300 estaría en ~300). Toda la evidencia de REQ-3 de este informe es de
   `run_all_tests.sh`, `redis-cli` o bytes crudos de RESP, nunca de esos scripts.

## Conclusión

REQ-1 parcial: T2–T5 verificadas y cerradas. Falta T1 (no medible aún) y T45.

REQ-3: T6 cerrada; `GETSET` arreglado. REQ-4: T9 cerrada; las listas funcionan (24/24 por sonda) y
**desbloquearon `unit/expire`**, que pasó de abortar en #004 a **completar sus 10 casos**.

**Cerradas desde el último informe:** T46 (bug de `INCR`) y **T47** («delete on write», opción b del
usuario). Con T47, **`unit/expire` sale con exit 0 y 10 casos en 0 fallos**, lo que cierra **T7 y T8**
que estaban bloqueadas por el #004. Total: **9 tareas cerradas de 47**.

**Bloqueadores abiertos:**

1. **T10 y T11** — REQ-15 se llevó el aborto de #003 y la suite llegó hasta #021, pero los casos de
   `LSET`/`LREM`/`LTRIM`/`LPOP`/`RPOP`/`RPOPLPUSH` y los de error de tipo quedaron **detrás de #022**
   («… after a DEBUG RELOAD»). **El bloqueante se movió de REQ-15 a REQ-10**: los desbloquea T37.
   Su semántica sí está verificada por sonda (24/24 en la REQ-4).
2. **T7 y T8** — `unit/expire` ya completa pero #004 trae un valor esperado **obsoleto** que el propio
   corpus contradice. Desviación #9. **Requiere decisión del usuario.**
3. **Bug de `INCR` sobre valores no enteros** (REQ-2) — pisa el valor antes de validar y destruye
   listas; explica #014–#019 de `unit/basic` y su aborto en #020. Desviación #10.

Siguiente paso recomendado, en este orden:

1. **T46 (bug de `INCR`)** — una línea de causa raíz, arregla #014–#019 de `unit/basic` y su aborto
   en #020. Es lo más barato y ya tiene diagnóstico.
2. **REQ-15 (extracción bloqueante)** — desbloquea los 10 casos intermedios de `unit/type/list`
   (#003–#012 son `BLPOP`/`BRPOP`) y con ello T10 y T11.
3. **Decisión #004** → si se elige (b), la tarea de «delete on write» va detrás de T46.

## Medición de referencia — estado de las 12 suites y del código

> Corridas de reconciliación del checklist (`tasks.md`, sección «Estado medido del código») contra
> el binario actual. Ejecutadas por el asistente en la sesión de actualización de tasks.md, con los
> resúmenes reales del lanzador. Recordatorio: la columna `EXIT` del lanzador es el código de
> `tclsh`; una suite abortada puede salir 0 y el lanzador entero sale 1 si alguna aborta o falla.

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0
- cmd: `SUITES=unit/basic timeout 460 ./run_all_tests.sh 300` → **exit 0, `54 tests, 54 passed, 0 failed`** — sin regresión por el código de conjuntos ordenados
- cmd: `SUITES=unit/expire timeout 240 ./run_all_tests.sh 120` → **exit 0, `10 tests, 10 passed, 0 failed`**
- cmd: `SUITES=unit/type/hash timeout 200 ./run_all_tests.sh 90` → **exit 0, `35 tests, 35 passed, 0 failed`**
- cmd: `SUITES="unit/protocol unit/auth" timeout 220 ./run_all_tests.sh 100` → **exit 0** (6/6 y 3/3) — red de regresión REQ-13 verde (cierra el criterio de T31 por esta corrida)
- cmd: `SUITES=unit/other timeout 240 ./run_all_tests.sh 90` → lanzador exit 1; aborto **#001 «SAVE - make sure there are all the types as values»** (REQ-10; `SAVE` es stub)
- cmd: `SUITES=unit/sort timeout 240 ./run_all_tests.sh 90` → lanzador exit 1; aborto **#001 «SORT ALPHA against integer encoded strings»** (REQ-8; `SORT` no existe)
- cmd: `SUITES=unit/type/list timeout 240 ./run_all_tests.sh 90` → lanzador exit 1; #001–#021 PASSED, aborto **#022 «Check if the list is still ok after a DEBUG RELOAD»** (T37)
- cmd: `SUITES=unit/type/set timeout 240 ./run_all_tests.sh 90` → lanzador exit 1; #001–#007 PASSED, aborto **#008 «SINTERSTORE with two sets, after a DEBUG RELOAD»** (T37)
- cmd: `SUITES=unit/type/zset timeout 300 ./run_all_tests.sh 120` → lanzador exit 1; **#001–#009 PASSED** (incluye el caso Fin de T20 «ZSET basic ZADD and score update» y los de T21 con `withscores`), aborto **#010 «ZSCORE after a DEBUG RELOAD»** (T37)
- cmd: `SUITES=integration/aof timeout 200 ./run_all_tests.sh 90` → lanzador exit 1; #001–#005 PASSED, aborto **#006 «Short read: Utility should be able to fix the AOF»** (REQ-11; `redis-check-aof` no existe)
- cmd: `SUITES=integration/replication timeout 200 ./run_all_tests.sh 90` → lanzador exit 1; aborto **#001 «Second server should have role master at first»** (REQ-12; sin `INFO`/`SLAVEOF`)

Comprobaciones estáticas de la misma medición (lectura del código, sin corrida):

- Tabla `g_cmd_table`: **86 comandos**; los 15 de conjuntos ordenados (`ZADD`…`ZINTERSTORE`) están
  implementados con array ordenado por puntuación/desempate alfabético, `withscores`, `LIMIT`, `±inf`,
  ponderaciones y agregación `sum`/`min`/`max`.
- `is_bulk_command` (servidor) tiene 23 nombres y **coincide comando a comando** con la lista
  `redis_bulk_cmd` del cliente (`tests/support/redis.tcl`): contrato T32 intacto en su parte estática.
- `load_config` solo reconoce `port`, `bind` y `requirepass` (T33 abierto: sin `dir`, ni nombres de
  fichero de volcado/log, ni append-only).
- `cmd_save` es stub (`+OK` sin volcado); `cmd_debug` solo soporta `object` sobre hash; no hay
  `BGSAVE`/`BGREWRITEAOF`/`DEBUG RELOAD`/`DEBUG LOADAOF`/`DEBUG DIGEST`/`INFO`/`SLAVEOF`/`SORT`/`MULTI`.

**Nota de consistencia:** la sección «Estado de tareas» de este informe es una foto anterior (decía
«9 tareas cerradas de 47» y T7/T8 abiertas). El estado manda: `tasks.md` (con T7, T8, T47, T48,
T12–T19, T29, T30, T46 cerradas) y esta sección de medición de referencia.

### REQ-8 (`SORT`) — verificada por el padre tras el cambio

Implementación: `cmd_sort` en `fake-redis-server.c` (tabla `g_cmd_table`, aridad `-2`), con `BY`
(clave o campo de hash `clave->campo`, peso = el elemento cuando la clave falta), `GET` (clave,
campo de hash y `#`, ausente = bulk vacío), `LIMIT` (desplazamiento negativo → 0, cuenta negativa →
el resto, cuenta 0 → vacío), `ASC`/`DESC`, `ALPHA` y `STORE` (lista; destino borrado si el resultado
queda vacío). Comparación numérica con `strtod` precomputado (regresión issue #19: flotantes) y
fallback de bytes; orden por puntuación/miembro para orígenes `OBJ_ZSET`; todo bajo `g_dbs_mutex`,
con los valores de salida copiados antes de tocar el destino de `STORE` (protege `STORE` sobre la
misma clave). Diff: solo `fake-redis-server.c`.

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0 (build limpio, sin warnings)
- cmd: `SUITES=unit/sort timeout 600 ./run_all_tests.sh 500` → **exit 0, `20 tests, 20 passed, 0 failed`** — `unit/sort` **entera en verde** (los 4 casos «SORT speed…» de 10 000 elementos ×100 entran en el tiempo)
- cmd: re-verificación post-rebuild (cambio solo de comentario): `SUITES=unit/sort timeout 600 ./run_all_tests.sh 500` → **exit 0, 20/20**
- cmd: `SUITES="unit/protocol unit/auth unit/type/hash" timeout 300 ./run_all_tests.sh 90` → **exit 0** (6/6, 3/3, 35/35) — red de regresión del despacho
- cmd: `SUITES=unit/expire timeout 240 ./run_all_tests.sh 120` → **exit 0, 10/10**
- cmd: `SUITES=unit/basic timeout 460 ./run_all_tests.sh 300` → **exit 0, 54/54**

**Cierra T25, T26 y T27.** Estado de suites tras REQ-8: **6 de 12 en verde** (basic, expire,
protocol, auth, type/hash, sort); quedan 6 abortadas: `unit/other` (#001 SAVE, REQ-10),
`unit/type/list` (#022, T37), `unit/type/set` (#008, T37), `unit/type/zset` (#010, T37),
`integration/aof` (#006, REQ-11) e `integration/replication` (#001, REQ-12).

### REQ-9 (`MULTI`/`EXEC`/`DISCARD`) — verificada por sonda (T28)

Implementación: estado por cliente (`in_multi`, cola `parsed_cmd` con copia profunda del argv —
`handle_command` libera el original tras el despacho), intercepción en `dispatch_command` antes que
auth/arity: dentro de `MULTI` todo salvo `EXEC`/`DISCARD` se encola con `+QUEUED`; errores de encolado
(comando desconocido, aridad) responden error y **dejan la transacción abierta**. `EXEC` ejecuta la
cola en orden capturando las respuestas en un buffer scratch y las pega tras la cabecera `*N`; `DISCARD`
vacía la cola. Tabla: `multi`/`exec`/`discard` (aridad 1). Diff: solo `fake-redis-server.c`.

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0
- cmd: `timeout 60 python3 /tmp/probe_t28.py` (sonda de bytes crudos de RESP, servidor en 7799) →
  exit 0, **32/32 aserciones**: `MULTI` encola y no ejecuta (clave invisible desde otra conexión hasta
  `EXEC`), `EXEC` aplica en orden y devuelve el listado en el mismo orden (`{QUEUED QUEUED {{a b c}
  PONG}}` del corpus reproducido), `DISCARD` deja los datos intactos y la conexión útil, error de
  aridad encolado no cancela la transacción ni inutiliza la conexión, `MULTI` anidado da error y no
  rompe, `EXEC`/`DISCARD` sin `MULTI` dan error, `EXEC` con cola vacía → `*0`, comando desconocido
  encolado no cancela, y pipelined dentro de `MULTI` responde en orden
- cmd: `SUITES="unit/protocol unit/auth unit/type/hash unit/expire" timeout 400 ./run_all_tests.sh 100`
  → **exit 0** (6/6, 3/3, 35/35, 10/10) — red de regresión del cambio de despacho

**Bug real encontrado por la sonda y corregido:** el primer `cmd_exec` guardaba `outbuf_t real =
st->obuf`, apuntaba `st->obuf` a un scratch local y, tras ejecutar la cola, leía el resultado de la
**local** `scratch` — pero los handlers escriben a través de `&st->obuf` y lo reallocan, así que la
local quedaba obsoleta (`scratch.len == 0`) y el resultado de `EXEC` se perdía tras la cabecera `*N`
(síntoma medido: el cliente recibía `+OK\r\n+QUEUED\r\n*1\r\n` y nada más; diagnosticado con
`fprintf` de depuración que mostró `obuf.len=7` tras el handler contra `scratch.len=0`). Arreglo:
recuperar `outbuf_t result = st->obuf` después del bucle, antes de restaurar `real`. Re-verificado
con la sonda completa (32/32).

**Cierra T28** (criterio `(parcial)`: sonda + constancia). Los casos de suite «MUTLI / EXEC basics»
y «DISCARD» de `unit/other` quedan **detrás del aborto en #001** (SAVE, REQ-10): se re-verifican
contra la suite cuando T36 (REQ-10) complete `unit/other`.

### REQ-10 (persistencia) — verificada por el padre; cierra T35–T38 y re-verifica T10/T11/T16/T22–T24/T28

Implementación: sección «Persistence (REQ-10)» en `fake-redis-server.c`. Volcado RDB como flujo de
registros RESP autodescriptivos (`*[4+n] tipo db clave plazo_ms items…`, todo bulk) leído por el
parser existente; los cinco tipos + marca de entero + plazo absoluto; escritura atómica (tmp+rename).
`SAVE` síncrono, `BGSAVE` en hilo (copia bajo mutex, escribe fuera) con `bgsave_in_progress`. `INFO`
con `bgsave_in_progress`/`bgrewriteaof_in_progress` precedidos de `# Server\r\n` (el regexp del
arnés exige `\r\n` delante del primer campo). `DEBUG RELOAD` = volcado + recarga (las suites de tipos
no guardan antes de recargar), `DEBUG LOADAOF` = recarga estricta del AOF, `DEBUG DIGEST` = FNV-1a
sobre claves ordenadas (estable antes/después de reload; los casos sha1 del corpus se omiten: el Tcl
de esta máquina no tiene el paquete — medido). AOF: acumulación de toda orden no de lectura (incluido
`SELECT`) re-encodeada como multibulk, reproducción al arrancar con errores estrictos («Unexpected end
of file…» con MULTI abierto, «Bad file format…» con orden truncada — contrato de arranque de REQ-11),
`BGREWRITEAOF` en hilo con `bgrewriteaof_in_progress` y `EXPIREAT` para conservar el plazo. Diff:
solo `fake-redis-server.c` (+ `load_config` ampliado a `dir`/`dbfilename`/`appendfilename`/
`appendonly`/`databases`, ignorando el resto de directivas del config 2.2).

- cmd: `cc -O2 -o fake-redis-server fake-redis-server.c -lpthread` → exit 0
- cmd: sonda manual de primitivos (servidor en 7801, dir propio) → **22/22**: save crea dump.rdb,
  `debug reload` recupera los cinco tipos + `TTL` 1000, digest estable (16 hex antes/después),
  `bgsave`/`bgrewriteaof` conmutan sus campos en `INFO`, `debug loadaof` sobre el log reescrito
  recupera datos y plazo (999)
- cmd: sonda manual de recargas al arrancar → **7/7**: reinicio con el mismo dir carga dump.rdb;
  con `appendonly yes` el AOF acumula (no vacío) y la recarga al arrancar recupera cadena, lista y
  score float (1.5)
- cmd: `SUITES=unit/other timeout 620 ./run_all_tests.sh 540` → **exit 0, `18 tests, 18 passed, 0 failed`** — `unit/other` **entera en verde** por primera vez (incluye «SAVE - make sure there are
  all the types as values», «BGSAVE», «EXPIRES after a reload», «MUTLI / EXEC basics» y «DISCARD»)
- cmd: `SUITES=unit/type/list timeout 300 ./run_all_tests.sh 240` → **exit 0, 57/57** (verde entero;
  re-verifica T10/T11: casos #022–#040)
- cmd: `SUITES=unit/type/zset timeout 300 ./run_all_tests.sh 240` → **exit 0, 39/39** (verde entero;
  re-verifica T22/T23/T24: ZRANGEBYSCORE/ZCOUNT/LIMIT/ZREMRANGEBY*/ZUNIONSTORE/ZINTERSTORE/±inf/NaN)
- cmd: `SUITES=unit/type/set timeout 300 ./run_all_tests.sh 240` → primera pasada **23/24** (fallo
  #018 SRANDMEMBER, abajo); tras el fix → **exit 0, 24/24** (verde entero; re-verifica T16)
- cmd: `timeout 2600 ./run_all_tests.sh 900` (corrida completa de las 12) → **10 suites en verde,
  2 abortan**: `integration/aof` en #006 (falta `redis-check-aof`, REQ-11; #001–#005 ya pasan — el
  arranque con AOF corrupto ya funciona) e `integration/replication` en #002 (falta `slaveof`; #001
  falla por falta de `role` en `INFO`, REQ-12)

**Bug real de aleatoriedad encontrado por la suite completa (T16):** `SPOP`/`SRANDMEMBER` con recuento
positivo hacían el swap parcial de Fisher-Yates pero respondían `v[pick]` **después** del swap — eso es
el elemento que estaba en `i` (con count=1, siempre el primer slot), no el elegido. Síntoma medido:
30 llamadas a `SRANDMEMBER` sobre {a,b,c} devolvieron 30 veces `c`, aunque `rand()` variaba (16807,
282475249, … → picks 1,1,2,…). Arreglo: responder `v[i]` tras el swap (y remover `v[i]` en `SPOP`).
La evidencia de sonda de T16 no cubría la distribución; el caso #018 de la suite completa sí. Lección
registrada: las sondas de «devuelve un miembro» no prueban aleatoriedad.

**Cierre:** T35, T36, T37, T38 cerradas. Re-verificadas contra suite completa: T10, T11 (list 57/57),
T16 (set 24/24 + fix), T22, T23, T24 (zset 39/39) y T28 (other 18/18). Estado tras REQ-10:
**10 de 12 suites verdes**; quedan REQ-11 (`integration/aof`) y REQ-12 (`integration/replication`).

### REQ-11 (`redis-check-aof` + arranque con AOF corrupto) — verificada por el padre; cierra T39, T40, T41

Implementación: `redis-check-aof.c` (nuevo ejecutable; `run_all_tests.sh` ya lo compilaba): parsea el
AOF como secuencia de comandos RESP (multibulk/bulk/inline); inválido = cola truncada o mal encuadrada.
Sin opciones: «not valid» por stderr + exit 1. Con `--fix`: confirmación por stdin, trunca en la
última orden completa (`ftruncate`) e imprime «Successfully truncated AOF» por stdout + exit 0.
**Hallazgo del harness medido:** el `exec` de este tclsh trata cualquier salida de stderr del hijo
como fallo aunque el exit sea 0 (medido con experimento controlado: `exit0 con stderr → rc=1`) —
por eso el modo `--fix` no escribe nada por stderr. El lado servidor del arranque estricto (pid
primero, aviso del fallo último, nunca «ready») ya estaba verificado en REQ-10 (#001–#004).

- cmd: `cc -O2 -o redis-check-aof redis-check-aof.c` → exit 0
- cmd: sonda manual → AOF truncado: exit 1 + «not valid»; `echo y | --fix`: exit 0 + «Successfully
  truncated AOF» + fichero truncado exactamente en el comando completo; re-check posterior: válido
- cmd: `SUITES=integration/aof timeout 200 ./run_all_tests.sh 90` → **exit 0, `8 tests, 8 passed, 0 failed`** — suite entera en verde

### REQ-12 (replicación) — verificada por el padre; cierra T42, T43, T44

Implementación: `SLAVEOF` (rol slave inmediato + enlace «down»; hilo que tras 100 ms —para que el
estado «down» sea observable, el corpus lo comprueba justo después de SLAVEOF— conecta, `SYNC`,
aplica el volcado completo con `rdb_apply_records` y queda consumiendo el stream de escrituras),
`SYNC` en el maestro (serializa bajo el mutex de datos y escribe `$len+dump` directo al socket del
enlace —su propio hilo ejecuta el comando, sin escritor concurrente—; la réplica se registra después
de que el volcado está en el cable), `repl_feed` (cada orden no de lectura se reenvía a las réplicas
**con prefijo `SELECT <db>`** —los clientes de test trabajan en la db 9— dentro del comando y antes
de responder al cliente, sin el mutex global; write no bloqueante con reintento), `INFO` con
`role`/`master_link_status`. Limpieza: `repl_unregister` antes de cerrar el fd del enlace (un puntero
obsoleto escribiría en un fd reutilizado).

- cmd: `SUITES=integration/replication timeout 200 ./run_all_tests.sh 90` → **exit 0, `6 tests, 6 passed, 0 failed`** — **tres corridas seguidas sin intermitencia** (la carrera de propagación que anticipaba el plan no se manifestó)

### REQ-13 (cierre) y REQ-14 (contrato de arranque) — verificados por el padre; cierran T31–T34

- **T31**: la red de regresión `unit/protocol`+`unit/auth` en verde en todas las corridas de la sesión
  (gate final: 6/6 y 3/3); ningún mensaje de error perdió el prefijo `ERR` (todos pasan por `reply_error`)
- **T32**: lista `is_bulk_command` del servidor (23 nombres) **idéntica** comando a comando a la
  `redis_bulk_cmd` del cliente (`tests/support/redis.tcl`) — comprobación estática — y sonda: `RPUSH`/`SADD`
  con valores que contienen espacios guardan el **valor**, no su longitud (`lrange`/`sismember` lo confirman)
- **T33**: `load_config` reconoce `dir`/`dbfilename`/`appendfilename`/`appendonly`/`databases` y
  ignora el resto del config 2.2 (medido en REQ-10: `dump.rdb` y `appendonly.aof` creados en el
directorio indicado); primera línea de salida `[<pid>]` — el arnés la lee para el pid y las 12 suites pasan
- **T34**: puerto ocupado → el proceso **termina sin colgar** y stdout lleva «Address already in use,
cannot bind port N» (medido con dos servidores en el 7806: B salió con exit 1, A siguió dando PONG);
aislamiento entre bases verificado por sonda (db0 y db9 con claves y `dbsize` independientes); el
estresador de 100 000 órdenes en la db 9 (`unit/other` PIPELINING) pasa en la gate

### Puerta final (T45) y línea base (T1) — `./run_all_tests.sh 900` → **exit 0**

Corrida completa de las 12 suites con el binario final (tras REQ-11 y REQ-12):

| Suite | Ejecutados (línea base) | Declarados estáticamente (referencia) |
| --- | --- | --- |
| unit/basic | 54 | 54 |
| unit/expire | 10 | 10 |
| unit/protocol | 6 | 6 |
| unit/auth | 3 | 3 |
| unit/other | 18 | 18 (`test {`×17 + `test "`×1 del foreach; los 2 casos sha1 se omiten por el entorno y la declaración fuzz vale 3) |
| unit/sort | 20 | 20 |
| unit/type/list | 57 | 40 (bucles del corpus) |
| unit/type/set | 24 | 24 |
| unit/type/zset | 39 | 32 (bucles del corpus) |
| unit/type/hash | 35 | 35 |
| integration/aof | 8 | 8 |
| integration/replication | 6 | 6 |
| **Total** | **280** | — |

**12 suites, 0 fallos, exit 0, sin `SOURCE ERROR`.** El recuento medido de esta corrida es la línea
base de T1; el declarado es referencia (algunas declaraciones se repiten en bucle y dos se omiten
según el entorno — por eso el spec manda medir, no deducir). **T45 y T1 cerradas.**

**Estado final: las 12 suites vendorizadas completas y verdes — el objetivo del spec (REQ-1) está
cumplido.** Tareas abiertas: ninguna (48/48).

**Re-verificación 2026-12-11 (sin cambios en el código del servidor):** `./run_all_tests.sh 900`
→ **exit 0**, 12 suites, 0 fallos, 280/280 casos — tabla idéntica a la «Puerta final» de arriba.
El snapshot de la homepage (`homepage/progress.json`) se regeneró el mismo día y refleja este
estado: 12/12 suites en verde y cobertura de comandos 95/121 = 78.5% (ver
`.harness/specs/homepage/verify-report.md`, sección «Actualización 2026-12-11»).
