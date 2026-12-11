# Plan — homepage

> Cómo se implementa lo que pide `spec.md`. Un apartado por requisito.

## Enfoque

Una página estática autocontenida en `homepage/` (HTML + CSS + JS inline, sin build ni
dependencias) que renderiza un **snapshot** `progress.json`. Un generador
(`homepage/generate_snapshot.sh`) ejecuta las suites Tcl existentes, parsea su salida y
escribe `progress.json` **y** una copia `index.html` con el snapshot incrustado, para que
la página funcione tanto por `file://` (datos incrustados) como por HTTP (polling a
`progress.json`). El catálogo de comandos se calcula comparando una **lista de referencia
de Redis 2.2** (`homepage/redis22-commands.txt`) contra los comandos detectados en el
dispatch del servidor. No se toca `fake-redis-server.c` ni la suite.

**Decisiones transversales (resuelven las 2 `[NEEDS CLARIFICATION]` del spec — veto si no
cuadran):**

- **Cobertura de comandos (REQ-3):** se mide contra una **lista curada de comandos de
  Redis 2.2** en `homepage/redis22-commands.txt`, no solo contra lo que ya existe. Da un %
  real y atado al objetivo del proyecto ("pasar los tests de la 2.2"). *Alternativa
  descartada:* reflejar solo comandos presentes sin referencia externa (métrica arbitraria).
- **Refresco bajo `file://` (REQ-5 vs REQ-6):** auto-polling **solo** cuando el protocolo
  es `http(s):`; bajo `file://` se muestra el snapshot incrustado y hay un botón
  **"Recargar"** (`location.reload()`). *Alternativa descartada:* prometer "tiempo real"
  en `file://`, imposible porque el navegador bloquea leer archivos vecinos.

### REQ-1 — Resumen de progreso por suite

**Qué se hace:** `generate_snapshot.sh` recorre las 12 suites (misma lista que
`run_all_tests.sh`), ejecuta `tclsh run_tests.tcl <timeout> <suite>` capturando la salida
completa, extrae el resumen `N tests, X passed, Y failed` y el exit code, y emite por cada
una `{suite, pass:bool, total, passed, failed}` al JSON.

**Archivos a tocar**

- homepage/generate_snapshot.sh
- homepage/progress.json
- homepage/index.html

**Decisiones**

- Reutilizar `run_tests.tcl` como unidad de ejecución — ya trae timeout y limpieza de
  procesos huérfanos; evita reimplementar el runner.
- Parsear el resumen con `grep -E '^[0-9]+ tests,'` — mismo patrón que `run_all_tests.sh`,
  ya probado.

### REQ-2 — Detalle test-a-test

**Qué se hace:** además del resumen, el generador parsea las líneas `#NNN <nombre>
PASSED|ERROR|EXCEPTION` de cada suite y las guarda como array `tests:[{id,name,result}]`
dentro de cada suite en `progress.json`.

**Archivos a tocar**

- homepage/generate_snapshot.sh
- homepage/progress.json
- homepage/index.html

**Decisiones**

- Parsear con `sed`/`awk` sobre la salida cruda del runner — el formato `#%03d ... PASSED`
  está en `tests/support/test.tcl`; no se modifica el runner para emitir JSON (fuera de
  alcance tocar la suite).

### REQ-3 — Catálogo de comandos implementados vs pendientes

**Qué se hace:** `homepage/redis22-commands.txt` lista los comandos de referencia de Redis
2.2 (uno por línea). El generador detecta los implementados escaneando el dispatch de
`fake-redis-server.c` (`grep -oE 'ci_eq\(c0, "[A-Z]+"\)'`) y marca cada comando de la
referencia como implementado/pendiente, calculando el % de cobertura.

**Archivos a tocar**

- homepage/redis22-commands.txt
- homepage/generate_snapshot.sh
- homepage/progress.json
- homepage/index.html

**Decisiones**

- Detección de "implementado" por grep del dispatch `ci_eq(c0, "X")` — es la fuente real
  del servidor, no una lista mantenida a mano que se desincroniza.
- Referencia en archivo aparte, no hardcodeada en el script — editable sin tocar lógica.

### REQ-4 — El snapshot es la fuente única y se regenera aparte

**Qué se hace:** la página lee siempre `progress.json`. Si no existe o está vacío, el JS
muestra un bloque visible "Sin datos: snapshot no publicado" en lugar de una página en
blanco. El generador es el único que escribe `progress.json`.

**Archivos a tocar**

- homepage/index.html
- homepage/generate_snapshot.sh

**Decisiones**

- Página sin datos ≠ error: estado explícito para no confundir "snapshot ausente" con
  "todo OK".

### REQ-5 — Actualización sin recargar (servida por HTTP)

**Qué se hace:** el JS detecta `location.protocol`. Si es `http:`/`https:`, arranca un
`setInterval` que re-fetch de `progress.json` cada N segundos y re-renderiza si cambió
(comparando una marca de tiempo `generatedAt` del JSON). Bajo `file://` no se activa.

**Archivos a tocar**

- homepage/index.html

**Decisiones**

- Polling con `setInterval` + fetch condicional — simple, sin dependencias; el campo
  `generatedAt` evita re-render inútil. *Alternativa descartada:* SSE/WebSocket — exige
  backend, fuera de alcance (no se toca el servidor).

### REQ-6 — Funciona abriendo el archivo directamente (file://)

**Qué se hace:** el generador emite una `index.html` **con `progress.json` incrustado**
(como bloque `<script>` con el objeto JSON), de modo que al abrir por `file://` se renderiza
sin ninguna petición de red. Además incluye el botón "Recargar" para re-cargar el archivo
tras regenerar el snapshot.

**Archivos a tocar**

- homepage/index.html
- homepage/generate_snapshot.sh

**Decisiones**

- Doble vía en un solo HTML: datos incrustados por defecto; si hay HTTP, el fetch a
  `progress.json` los sobrescribe. Cubre ambos modos sin dos archivos.

## Archivos a tocar

- homepage/index.html
- homepage/generate_snapshot.sh
- homepage/progress.json
- homepage/redis22-commands.txt

## Verificación

- **REQ-1** → `bash homepage/generate_snapshot.sh && grep -c '"suite"' homepage/progress.json`
  debe dar `12` (exit 0).
- **REQ-2** → `grep -q '"tests"' homepage/progress.json` (exit 0: al menos una suite con
  detalle test-a-test).
- **REQ-3** → `grep -oE 'ci_eq\(c0, "[A-Z]+"\)' fake-redis-server.c | wc -l` y comparar con
  `"implemented":true` en `progress.json`; el generador imprime el % y sale 0.
- **REQ-4** → borrar `homepage/progress.json`, abrir `index.html` y comprobar el bloque
  "Sin datos"; comando: test con `node`/`grep` del texto de estado ausente en el HTML
  generado (exit 0).
- **REQ-5** → servir `homepage/` con `python3 -m http.server` y comprobar en consola del
  navegador el fetch periódico; verificación automatizable: `curl -s localhost:PORT/progress.json`
  devuelve JSON con `generatedAt` (exit 0).
- **REQ-6** → `grep -q 'generatedAt' homepage/index.html` confirma el snapshot incrustado
  presente en el archivo (exit 0); abrir por `file://` y ver render sin red.

> Gate G5: `bash homepage/generate_snapshot.sh` debe terminar con exit code 0 y dejar
> `homepage/progress.json` válido como comando de evidencia.

## Riesgos

| Riesgo | Impacto | Mitigación |
| --- | --- | --- |
| Ejecutar la suite desde el generador es lento y levanta servidores (puerto 16379); si queda un proceso colgado, `progress.json` sale mal. | medio | El generador reutiliza `run_tests.tcl`, que ya hace `pkill -f fake-redis-server` y timeout; captura por suite y no aborta el JSON si una suite falla. |
| La lista de referencia `redis22-commands.txt` es una selección nuestra, no la lista oficial completa. | medio | Dejar claro en la página que el % es contra la lista de referencia curada; el archivo es editable para afinarlo. |
| Parsear la salida de Tcl es frágil si cambia el formato de `test.tcl`. | bajo | Se ancla al formato estable `#NNN ... PASSED` y `N tests, X passed, Y failed`; si el grep no encuentra resumen, la suite se marca como error en vez de romper la página. |
