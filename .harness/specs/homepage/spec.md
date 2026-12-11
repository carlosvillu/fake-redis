# Spec — homepage

> Qué debe hacer el sistema y por qué. Sin stack técnico: eso vive en `plan.md`.

## Contexto

El proyecto es un servidor compatible con Redis 2.2 escrito en C, con una suite de
tests Tcl (12 suites, ~271 casos) y ~31 comandos implementados de los muchos de
Redis 2.2. Hoy no hay forma de ver de un vistazo **en qué punto está el proyecto**:
hay que lanzar la suite a mano y leer la salida. Se pide una **homepage estática**
que muestre el progreso del proyecto —suites, casos test-a-test y cobertura de
comandos— como **foto del último snapshot** disponible, actualizable sin recargar
la página.

## Requisitos

### REQ-1 — Resumen de progreso por suite

**Como** desarrollador del proyecto, **quiero** ver una fila por cada una de las 12
suites de test con su estado (PASS/FAIL) y el conteo de tests, **para** saber de
una mirada qué subsistemas pasan y cuáles no.

**Criterios de aceptación**

- Dado un snapshot cargado, cuando se muestra la página, entonces aparecen las 12
  suites (`unit/basic`, `unit/expire`, `unit/protocol`, `unit/auth`, `unit/other`,
  `unit/sort`, `unit/type/list`, `unit/type/set`, `unit/type/zset`, `unit/type/hash`,
  `integration/aof`, `integration/replication`).
- Dado un snapshot, cuando la página lista una suite, entonces muestra para ella su
  estado PASS/FAIL y el resumen "N tests, M failures" tal como lo produce la suite.
- Dado el snapshot actual del repo (con las suites de list/set/zset/hash/sort sin
  comandos implementados), cuando se renderiza, entonces esas suites se muestran
  como FAIL y las suites de strings/genéricos como PASS.

### REQ-2 — Detalle test-a-test

**Como** desarrollador, **quiero** desplegar el detalle de cada suite y ver cada
caso de test con su nombre y resultado, **para** localize qué caso concreto falla.

**Criterios de aceptación**

- Dado un snapshot, cuando se expande una suite, entonces se lista cada caso de test
  con su identificador (p. ej. `#001`), su nombre y su resultado (PASSED / ERROR /
  EXCEPTION).
- Dado un snapshot, cuando un caso falló, entonces el detalle indica que falló sin
  necesidad de abrir el log completo de la suite.

### REQ-3 — Catálogo de comandos implementados vs pendientes

**Como** desarrollador, **quiero** ver qué comandos de Redis 2.2 están implementados
en el servidor y cuáles faltan, **para** saber el alcance real frente a la versión 2.2.

**Criterios de aceptación**

- Dado un snapshot, cuando se muestra el catálogo de comandos, entonces distingue al
  menos entre "implementado" y "pendiente".
- Dado el snapshot actual del repo, cuando se renderiza, entonces los comandos de
  strings/genéricos/conexión presentes hoy (SET, GET, DEL, EXPIRE, TTL, PING, etc.)
  aparecen como "implementado" y las familias de listas, sets, sorted-sets y hashes
  (RPUSH, LPUSH, SADD, HSET, ZADD, …) aparecen como "pendiente".
- Resuelto en `plan.md` (decisión transversal): la cobertura se mide contra una **lista de
  referencia curada de Redis 2.2** (`homepage/redis22-commands.txt`), con fuente citada en la
  cabecera del archivo. El % es "contra lista curada", no contra la doc oficial completa.

### REQ-4 — El snapshot es la fuente única y se regenera aparte

**Como** desarrollador, **quiero** que la homepage se alimente de un snapshot de
progreso publicado, **para** que la página no dependa de ejecutar nada en vivo.

**Criterios de aceptación**

- Dado que no se ha publicado un snapshot, cuando se abre la página, entonces muestra
  un estado explícito "sin datos / snapshot no publicado" (no un error en blanco).
- Dado un snapshot publicado, cuando se abre la página, entonces todo lo que muestra
  (REQ-1, REQ-2, REQ-3) proviene de ese snapshot.

### REQ-5 — Actualización sin recargar (servida por HTTP)

**Como** desarrollador, **quiero** que, cuando se sirve la página por HTTP y alguien
regenera el snapshot, la página refleje el nuevo progreso **sin recargarla**, **para**
ver el progreso avanzar en tiempo real.

**Criterios de aceptación**

- Dado que la página está servida por HTTP y abierta en el navegador, cuando el
  snapshot se regenera, entonces la página actualiza su contenido en un intervalo
  razonable sin intervención del usuario.
- Dado el snapshot actual, cuando transcurre el intervalo de refresco, entonces la
  página vuelve a leer el snapshot publicado y no muestra datos obsoletos si cambió.

### REQ-6 — Funciona abriendo el archivo directamente (file://)

**Como** desarrollador, **quiero** que la página funcione abriendo el archivo local
con doble clic (sin servidor), **para** ver el progreso sin levantar nada.

**Criterios de aceptación**

- Dado que la página se abre desde el sistema de archivos local (no por HTTP), cuando
  se renderiza, entonces muestra el snapshot que lleva **incrustado** en el propio
  archivo y no depende de ninguna petición de red.
- Dado que la página se abre por `file://`, cuando no hay refresco automático posible, entonces
  al menos se puede actualizar el contenido de forma manual.

- Resuelto en `plan.md` (decisión transversal): el auto-refresco solo es viable bajo `http(s):`;
  bajo `file://` se muestra el snapshot incrustado y hay un botón "Recargar" (`location.reload()`).

## Fuera de alcance

- **No** se ejecuta la suite de tests desde el navegador ni desde la propia página: la
  página solo **muestra** un snapshot ya generado; quién y cuándo lo regenera es aparte.
- **No** hay histórico ni curva de progreso en el tiempo: es la foto del último
  snapshot (se eligió la opción "foto", no "evolución"). No se persisten series temporales.
- **No** se toca `fake-redis-server.c` ni se añade un endpoint HTTP al servidor: la
  homepage no cambia el comportamiento del servidor.
- **No** hay despliegue automatizado ni integración con CI/gh-pages en este cambio:
  se entrega la página y el mecanismo de snapshot, no el pipeline que la publica.
- **No** se implementan comandos de Redis para "mejorar" el número que muestra la
  página.

## Riesgos

- **Conflicto estático vs tiempo real.** Una página 100% estática no puede "ver" nada
  en vivo: el "tiempo real" solo existe si (a) alguien regenera el snapshot y (b) bajo
  HTTP la página lo re-lee. Bajo `file://` eso último no es posible. Impacto: hay que
  dejar explícito el modo de degradación (REQ-6) para no prometer algo imposible.
- **Snapshot desactualizado.** Si la página se sirve pero nadie regenera el snapshot,
  mostrará progreso viejo como si fuera actual. Impacto: información engañosa; se
  mitigó con REQ-4 (estado "sin datos"), pero la frescura depende del flujo externo.
- **Catálogo de comandos contra lista curada.** La referencia se mide contra una lista curada
  de Redis 2.2 (decisión en `plan.md`), no la oficial completa. Impacto: el "% de cobertura"
  es una métrica orientativa; se mitiga citando la fuente en `redis22-commands.txt`.

## Preguntas abiertas

- (Resueltas en `plan.md`, decisiones transversales — sujetas a veto del usuario):
  - Cobertura de comandos (REQ-3): contra lista curada de referencia Redis 2.2, no solo estado actual.
  - `file://` (REQ-5/REQ-6): botón "Recargar" como degradación; auto-refresco solo bajo HTTP.
