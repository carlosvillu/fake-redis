# fake-redis

**[📊 Dashboard en vivo](https://carlosvillu.github.io/fake-redis/)** (GitHub Pages)

Un clon de **Redis 2.2** escrito íntegramente en C: un único fichero de
servidor (`fake-redis-server.c`, ~4.800 líneas) más una utilidad de
comprobación y reparación del log de append (`redis-check-aof.c`).

Implementa **95 de los 121 comandos** del Redis 2.2 oficial y está verificado
contra la **suite de tests oficial vendorizada** en `tests/`: 12 suites, 280
casos, **0 fallos** (`./run_all_tests.sh 900` → exit 0, también en CI sobre
Ubuntu). La semántica de referencia es la que exige ese corpus —Redis 2.2—,
no la de un Redis moderno.

> **Naturaleza del proyecto:** fue desarrollado **íntegramente en local** con
> el modelo **Qwen4-35B-A3B** (a través del agente de coding `pi`), siguiendo
> una metodología SDD: cada cambio quedó trazado en `.harness/specs/`
> (`spec.md` → `plan.md` → `tasks.md` → `verify-report.md`), con la suite
> oficial como definición de «hecho». Los tests no se escribieron ni se
> tocaron: ya existían (son los del repositorio oficial de Redis 2.2,
> vendorizados y recortados) y son el contrato.

## Qué incluye

- **Cadenas y claves:** `SET`/`GET`/`SETEX`/`GETSET`/`APPEND`/`INCR`/`DECR`…,
  `KEYS`, `DEL`, `EXISTS`, `TYPE`, `RENAME`, expiración (`EXPIRE`/`TTL`),
  múltiples bases de datos (`SELECT`) y `SORT`.
- **Listas:** `LPUSH`/`RPUSH`/`LRANGE`/`LSET`/`LREM`/`LTRIM`, `LPOP`/`RPOP`/
  `RPOPLPUSH`, índices negativos y desbordados, y variantes **bloqueantes**
  (`BLPOP`/`BRPOP`).
- **Conjuntos y hashes:** `SADD`/`SMEMBERS`/`SPOP`/`SRANDMEMBER` y sus
  `*STORE`, `HSET`/`HMSET`/`HGET`/`HGETALL`/`HDEL`….
- **Conjuntos ordenados:** los 15 comandos `Z*` (`ZADD`, `ZRANGE`,
  `ZRANGEBYSCORE`, `ZINCRBY`, …).
- **Transacciones:** `MULTI`/`EXEC`/`DISCARD` con cola, errores encolados y
  sin anulación de la transacción.
- **Persistencia:** `SAVE`/`BGSAVE` (RDB), `DEBUG RELOAD`, `DEBUG DIGEST`,
  AOF (`appendonly`, `BGREWRITEAOF`) y la utilidad `redis-check-aof`
  (validación y `--fix` de un AOF truncado/corrupto).
- **Replicación:** `SLAVEOF`/`SYNC` con volcado completo y propagación de
  escrituras; `INFO` con `role`/`master_link_status`.
- **Arranque y auth:** `requirepass`, configuración por fichero (`port`,
  `bind`, `dir`, `dbfilename`, `appendfilename`, `appendonly`, `databases`);
  contrato de arranque `[<pid>]` + «ready to accept connections».

Los 26 comandos no implementados (`ECHO`, `STRLEN`, `PERSIST`, `WATCH`,
pub/sub, `CONFIG`, `MONITOR`, …) no los ejercita la suite oficial; quedan
fuera del alcance definido en el spec.

## Requisitos

- Un compilador C (`cc`, `gcc` o `clang`) con pthreads.
- `tclsh` 8.6 — la suite oficial de tests está en Tcl.
- macOS y Linux (la CI corre sobre `ubuntu-latest`).

## Compilar y ejecutar

```sh
cc -O2 -o fake-redis-server fake-redis-server.c -lpthread
cc -O2 -o redis-check-aof redis-check-aof.c

mkdir -p /tmp/redis-data
printf 'port 6379\ndir /tmp/redis-data\n' > redis.conf
./fake-redis-server redis.conf
# [<pid>]
# ready to accept connections on port 6379
```

Sesión de ejemplo:

```console
$ redis-cli -p 6379
127.0.0.1:6379> PING
PONG
127.0.0.1:6379> SET foo bar
OK
127.0.0.1:6379> RPUSH lista a b c
(integer) 3
127.0.0.1:6379> LRANGE lista 0 -1
1) "a"
2) "b"
3) "c"
127.0.0.1:6379> ZADD ranking 100 ana 50 luis
(integer) 2
127.0.0.1:6379> ZRANGE ranking 0 -1 WITHSCORES
1) "luis"
2) "50"
3) "ana"
4) "100"
```

## Ejecutar los tests

```sh
./run_all_tests.sh                                     # las 12 suites (180 s/suite por defecto)
./run_all_tests.sh 900                                 # con más margen de timeout
SUITES="unit/basic unit/expire" ./run_all_tests.sh 90 # subconjunto de suites
tclsh run_tests.tcl 180 unit/type/list                 # una suite suelta
```

- El lanzador recompila los binarios si faltan o están más viejos que su fuente.
- Los casos «Check for memory leaks» se deniegan por defecto (`DENY=leaks`).
- **Exit 0 solo si las 12 suites completan con 0 fallos**; una suite abortada
  antes de su final se reporta y cuenta como fallo (nunca «pasa» por abortarse).

## CI

GitHub Actions (`.github/workflows/ci.yml`) ejecuta la suite completa en cada
push a `master` y en cada pull request contra `master`:

[![CI](https://github.com/carlosvillu/fake-redis/actions/workflows/ci.yml/badge.svg)](https://github.com/carlosvillu/fake-redis/actions/workflows/ci.yml)

## Dashboard web

**En vivo (GitHub Pages): <https://carlosvillu.github.io/fake-redis/>** — se
publica automáticamente en cada push a `master` vía
`.github/workflows/pages.yml`.

`homepage/index.html` es una página estática que muestra la foto del último
snapshot de la suite (estado por suite, detalle test-a-test y cobertura de
comandos). Se regenera con:

```sh
bash homepage/generate_snapshot.sh
```

## Estructura

```text
fake-redis-server.c         el servidor (fichero único)
redis-check-aof.c           utilidad de validación/reparación del AOF
run_all_tests.sh            lanzador de las 12 suites (exit 0 = todo verde)
run_tests.tcl               runner de una suite con timeout duro
run_tests_inner.tcl         runner interno usado por run_tests.tcl
tests/                      suite oficial de Redis 2.2 (vendorizada; no tocar)
homepage/                   dashboard de progreso (snapshot + generador)
.harness/specs/             documentación SDD: spec, plan, tareas y verify-report
.github/workflows/ci.yml    CI (tests en push/PR a master)
.github/workflows/pages.yml publica el dashboard en GitHub Pages
LICENSE                    MIT del código propio (tests/ es BSD: tests/COPYING)
```

## Licencia

- **Código del proyecto** (servidor, utilidad, homepage, scripts): MIT — ver
  [`LICENSE`](LICENSE).
- **`tests/`**: corpus vendorizado de la suite oficial de tests de Redis 2.2,
  bajo **BSD License**, Copyright (c) Salvatore Sanfilippo — ver
  [`tests/COPYING`](tests/COPYING).

## Notas de semántica (Redis 2.2)

- `HSET` acepta **un solo** par campo-valor; para varios campos, `HMSET`.
- `SRANDMEMBER`/`SPOP` con cuenta negativa devuelven elementos sin eliminar
  (2.2), igual que el corpus exige.
- Un comando con aridad incorrecta responde `ERR wrong number of arguments for
  '<cmd>' command`; uno inexistente, `ERR unknown command '<cmd>'`.
