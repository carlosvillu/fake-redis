# Verify report — homepage

> Certificación de la fase verify (modo consolidación). Evidencia ejecutada por el
> orquestador con exit codes reales; incluye revisión adversarial (`reviewer`) y el
> bugfix del P1 que salió de ella.

## Comandos

- cmd: `bash homepage/generate_snapshot.sh` → exit 0
- cmd: `bash homepage/generate_snapshot.sh` (re-corrída, idempotencia) → exit 0
- cmd: `jq -e '.generatedAt and (.suites|length==12)' homepage/progress.json` → exit 0
- cmd: `jq '[.suites[].tests[]] | length' homepage/progress.json` → exit 0 (`40`)
- cmd: `jq '.commands.coveragePercent' homepage/progress.json` → exit 0 (`25.6`)
- cmd: `jq '.commands.implementedCommands|length'` / `.pendingCommands|length` → exit 0 (`31` / `90`)
- cmd: `grep -vcE '^[[:space:]]*(#|$)' homepage/redis22-commands.txt` → exit 0 (`121`)
- cmd: node (slice entre `SNAPSHOT_DATA_BEGIN/END` + `JSON.parse`) → exit 0 (`generatedAt: 1`, `JSON.parse OK`, 12 suites, cov 25.6)
- cmd: `node --check` sobre el `<script>` JS de `index.html` → exit 0 (sintaxis válida)
- cmd: `grep -c "Sin datos" homepage/index.html` → exit 0 (≥1)
- cmd: `grep -c "location.protocol" homepage/index.html` + `grep -c "setInterval"` → exit 0 (≥1 cada uno)
- cmd: `grep -c "location.reload" homepage/index.html` → exit 0 (≥1)
- cmd: **P1** — `env PATH=<sin jq> TIMEOUT=20 bash homepage/generate_snapshot.sh` → exit 0, **sin aviso de fallback**, `progress.json` conserva 12 suites (verificado con `jq` absoluto)
- cmd: **regresión del validador** (bloque extraído verbatim del script) → Caso A `jq`+JSON inválido: `uses_fallback=1`, AVISO, JSON vacío, tmp borrado; Caso B solo `python3`+JSON inválido: fallback se dispara; Caso C `jq`+JSON válido: sin fallback, sirve el JSON → exit 0
- cmd: `python3 -m http.server` (en `homepage/`) + `curl -s localhost:PORT/progress.json` → exit 0 (JSON con `generatedAt`)
- cmd: `pgrep -f fake-redis-server | wc -l` → exit 0 (`0`, sin procesos colgados)

## Cobertura de requisitos

- REQ-1 — OK — 12 suites hardcodeadas (= `run_all_tests.sh`). `pass` exige resumen presente y `failed==0` (ignora exit code no fiable del runner). `unit/protocol` 6/6 y `unit/auth` 3/3 con resumen; el resto `pass=false` (suite no completó, fiel al estado real).
- REQ-2 — OK — parseo `#NNN … PASSED|EXCEPTION|ERROR`; 40 casos `{id,name,result}` capturados con detalle expandible.
- REQ-3 — **OK (con lista oficial, opción b del usuario)** — referencia = **121 comandos oficiales de Redis 2.2** extraídos de `src/redis.c` (rama `2.2`), fuente citada en cabecera. Implementados 31 (grep del dispatch `ci_eq(c0,"X")`, 1:1 con el servidor), pendientes 90, **cobertura 31/121 = 25.6%**. Ya no es circular (el denominador es la tabla oficial, no la suite).
- REQ-4 — OK — `render()` muestra `#no-data` sin datos / `suites` vacío; el generador es el único que escribe `progress.json` y siempre termina exit 0.
- REQ-5 — OK — polling `setInterval` 15 s solo bajo `http(s):`, con cache-bust y comparación de `generatedAt`; `.catch` mantiene el último estado si el fetch falla.
- REQ-6 — OK — snapshot incrustado entre marcadores; `readEmbedded()` hace slice entre marcadores antes de `JSON.parse` (verificado con node: parsea, `generatedAt` único, idempotente). Botón Recargar; sin red bajo `file://`.

## Revisión adversarial (reviewer, read-only)

Veredicto del reviewer: **OK with notes** — los 6 REQ implementados y fieles, sin cambios fuera de alcance. Hallazgos y su resolución:

- [P1][**RESUELTO + RE-VERIFICADO**) `generate_snapshot.sh` descartaba el snapshot válido si faltaba `jq`. Fix: validar solo si hay `jq` (o `python3 -m json.tool` como alternativo); el fallback a JSON vacío solo cuando un validador existe Y el JSON falla. Reproducido con PATH sin `jq`: exit 0, 12 suites conservadas, sin aviso de fallback.
- [P2][**RESUELTO**) `mktemp -d || TMPDIR_SNAP=/tmp` + `trap rm -rf` podía borrar `/tmp`. Fix: `TMPDIR_SNAP=$(mktemp -d) || exit 0` (línea 36).
- [P2][**RESUELTO**) Caption de `index.html` decía "no es la lista oficial completa". Fix: ahora "conjunto oficial de comandos de Redis 2.2 (121 comandos, fuente src/redis.c rama 2.2)".
- [P2][**RESUELTO + RE-VERIFICADO**) Caption de `index.html` contradecía ("lista curada" + "conjunto oficial"). Fix: línea 65 ahora es una sola frase coherente — "Cobertura contra el conjunto oficial de comandos de Redis 2.2 (121 comandos, fuente src/redis.c rama 2.2; referencia en homepage/redis22-commands.txt)". Verificado: `grep curada` → vacío, caption intacto tras regenerar, embebido parsea.
- [P2][**ABIERTO — cosmético, solo consola**) El `echo` del generador (`generate_snapshot.sh:139`) aún imprime "contra la lista de referencia curada". Es salida de consola del script, **no** la página entregable; la HTML ya es coherente. Opcional: alinear ese texto. No bloquea.
- [P2][ABIERTO — no aplica hoy) Parseo asume id de 3 dígitos (se desalinearía con >999 tests por suite; la suite máxima tiene decenas) y el fallo de `assert_match`/`assert_equal` deja `!! ERROR` pegado al nombre (clasificación ERROR correcta; cosmético).
- [INFO][**RESUELTO**) Archivos sueltos preexistentes, **no** de esta feature: `&1` (raíz, vacío) y `tests/support/server.tcl.orig` (backup sin referencias). **Borrados a petición del usuario**; el `.orig` no era referenciado por ningún `.tcl`/`.sh`, así que la suite no se ve afectada.

## Estado de tareas

- T1 (REQ-4) done — generador escribe `progress.json` con `generatedAt`, exit 0.
- T2 (REQ-4) done — bloque "Sin datos" (rama verificada leyendo el JS).
- T3 (REQ-1) done — 12 suites.
- T4 (REQ-2) done — 40 tests con detalle.
- T5 (REQ-3) done — `redis22-commands.txt` = 121 comandos oficiales (fuente citada).
- T6 (REQ-3) done — cobertura 31/121 = 25.6%.
- T7 (REQ-5) done — polling condicional verificado por HTTP.
- T8 (REQ-6) done — snapshot embebido parsea (node), idempotente, JS `node --check` OK.

## Conclusión

**Listo para revisión humana (go/no-go del usuario).** Los 6 REQ y las 8 tareas verifican en verde con comandos reproducibles; el P1 detectado por el reviewer quedó corregido, re-verificado (corrida sin `jq`) **y** con regresión del validador (casos JSON inválido con jq / solo python3 / JSON válido). El caption contradictorio también quedó resuelto. Salvedades menores abiertas, no bloqueantes: (1) el `echo` de consola del generador aún dice "curada" (cosmético, fuera de la página). Los dos archivos preexistentes (`&1`, `server.tcl.orig`) ya fueron **limpiados** a petición del usuario. El estado real del repo (10/12 suites crashean por bugs del *servidor*) se refleja fielmente como FAIL/"incompleta"; arreglar el servidor está fuera de este spec.

---

## Actualización 2026-12-11 — regeneración del snapshot tras cerrar redis-clone

El snapshot anterior (`generatedAt 2026-12-10`) reflejaba el estado *previo* a la
implementación redis-clone (31/121 comandos, varias suites en FAIL). Como la página está
diseñada para mostrar «la foto del último snapshot disponible», se regeneró con
`homepage/generate_snapshot.sh` una vez verificado que el servidor pasa la gate completa.

Al regenerar salió a la luz un **bug de extracción** en el generador: el patrón
`ci_eq(c0, "NOMBRE")` que usaba para contar comandos implementados quedó obsoleto cuando la
tarea T4 de redis-clone sustituyó el despacho por la tabla `g_cmd_table`, así que la
cobertura se calculaba en **0/121**. Arreglo en `generate_snapshot.sh`: la extracción ahora
parsea las entradas de `g_cmd_table` (más cualquier `ci_eq(c0, "nombre")` en línea, por
blindaje) y normaliza a mayúsculas para casar con la referencia. Se alineó además el `echo`
de consola («curada» → «oficial»), cerrando la salvedad cosmética P2 que quedaba abierta.

Re-verificación (comandos reproducibles desde la raíz del repo):

- cmd: `bash homepage/generate_snapshot.sh` → exit 0
- cmd: `python3 -c "import json; d=json.load(open('homepage/progress.json')); print(d['commandsCoveragePercent'], len(d['commands']['implementedCommands']), len(d['commands']['pendingCommands']))"` → `78.5 95 26` (95+26=121)
- cmd: parseo del bloque embebido `/*SNAPSHOT_DATA_BEGIN*/…/*SNAPSHOT_DATA_END*/` en `index.html` → JSON válido (12 suites, 78.5%); `generatedAt 2026-12-11T18:01:18Z`

Cobertura real medida: **95/121 = 78.5%**. Los 95 comandos despachados por `g_cmd_table`
están todos dentro de la lista oficial de 121; los 26 pendientes (`ECHO`, `STRLEN`,
`PERSIST`, `WATCH`, `SUBSCRIBE`, `CONFIG`, …) no los ejercita el corpus vendorizado de las
12 suites. Las 12 suites quedaron en verde (280/280 tests) en la misma regeneración.
