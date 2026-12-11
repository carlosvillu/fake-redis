# Tasks — homepage

> Checklist ejecutable y trazable. Cada tarea referencia un `REQ-n` del spec y un criterio de fin.
> Marca `[P]` las tareas que pueden ejecutarse en paralelo.

## REQ-4 — El snapshot es la fuente única y se regenera aparte

- [x] T1 (REQ-4) Crear `homepage/generate_snapshot.sh` que escriba `homepage/progress.json`
  con el campo `generatedAt` y un array `suites` vacío (contrato base del snapshot).
  Fin: `bash homepage/generate_snapshot.sh` sale 0 y `progress.json` parsea como JSON con
  la clave `generatedAt`.
- [x] T2 (REQ-4) Crear `homepage/index.html` que cargue el snapshot incrustado y, si no hay
  datos, muestre un bloque visible "Sin datos: snapshot no publicado" (no página en blanco).
  Fin: `grep -q "Sin datos" homepage/index.html` sale 0 y abrir el HTML sin snapshot muestra
  ese bloque.

## REQ-1 — Resumen de progreso por suite

- [x] T3 (REQ-1) En `generate_snapshot.sh`, iterar las 12 suites, ejecutar
  `tclsh run_tests.tcl <timeout> <suite>` capturando salida, y volcar por suite
  `{suite, pass, total, passed, failed}` parseando `N tests, X passed, Y failed`.
  Fin: `grep -c '"suite"' homepage/progress.json` devuelve `12`.

## REQ-2 — Detalle test-a-test

- [x] T4 (REQ-2) En `generate_snapshot.sh`, parsear las líneas `#NNN <nombre>
  PASSED|ERROR|EXCEPTION` de cada suite y volcarlas como array `tests:[{id,name,result}]`
  dentro de cada suite.
  Fin: `grep -q '"tests"' homepage/progress.json` sale 0 y al menos una suite trae `tests`
  no vacío.

## REQ-3 — Catálogo de comandos implementados vs pendientes

- [x] T5 (REQ-3) [P] Crear `homepage/redis22-commands.txt` con la lista de referencia de
  comandos Redis 2.2 (uno por línea).
  Fin: el archivo existe, no está vacío y cada línea es un comando en mayúsculas.
- [x] T6 (REQ-3) En `generate_snapshot.sh`, detectar los implementados con
  `grep -oE 'ci_eq\(c0, "[A-Z]+"\)' fake-redis-server.c`, cruzar con la referencia y volcar
  cobertura (`implemented`/`pending` + %) en `progress.json`.
  Fin: `progress.json` trae la sección de comandos con `%` de cobertura y el script lo
  imprime en stdout saliendo 0.

## REQ-5 — Actualización sin recargar (servida por HTTP)

- [x] T7 (REQ-5) En `index.html`, añadir JS que, solo si `location.protocol` es `http(s):`,
  haga `setInterval` de fetch a `progress.json` y re-renderice cuando cambia `generatedAt`.
  Fin: sirviendo `homepage/` con `python3 -m http.server`, `curl -s localhost:PORT/progress.json`
  devuelve JSON con `generatedAt` y el HTML contiene el `setInterval` condicional.

## REQ-6 — Funciona abriendo el archivo directamente (file://)

- [x] T8 (REQ-6) En `generate_snapshot.sh`, incrustar el contenido de `progress.json` dentro
  de `index.html` (bloque `<script>`), y añadir en `index.html` un botón "Recargar" con
  `location.reload()` para el modo `file://`.
  Fin: el snapshot incrustado **parsea** — extrayendo el contenido entre `SNAPSHOT_DATA_BEGIN/END`
  y haciendo `JSON.parse` da OK con un solo `generatedAt`, tras DOS ejecuciones del generador
  (idempotente). El botón "Recargar" está en el HTML. (Reabierta: el grep inicial no probaba parseo.)

## Notas

- Orden = dependencias: T1 y T2 son la base (contrato del snapshot + shell de página); T3–T8
  se apoyan en ellas. No poner T3/T4/T6/T8 antes que T1: todos editan `generate_snapshot.sh`.
- Casi todas las tareas comparten `generate_snapshot.sh` y/o `index.html` → **un solo escritor**;
  por eso solo T5 (archivo de datos independiente `redis22-commands.txt`) está marcada `[P]`.
- T6 depende de T5 (necesita la lista de referencia). T8 depende de T1 (usa el `progress.json`
  ya generado para incrustarlo).
- Gate G5 de evidencia: `bash homepage/generate_snapshot.sh` → exit 0 con `progress.json`
  válido es el comando de verificación transversal.
