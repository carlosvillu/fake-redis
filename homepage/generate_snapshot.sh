#!/bin/sh
# generate_snapshot.sh — ejecuta las 12 suites Tcl del repo y genera el
# snapshot de progreso de la homepage:
#
#   homepage/progress.json          (snapshot con suites, tests y comandos)
#   homepage/index.html             (se reescribe el bloque de snapshot
#                                    incrustado entre los marcadores
#                                    SNAPSHOT_DATA_BEGIN/END)
#
# Uso: bash homepage/generate_snapshot.sh   [TIMEOUT=segundos por suite]
#
# Nunca aborta si una suite falla (list/set/zset/hash/sort fallan hoy por no
# estar implementados): captura la salida de cada suite por separado, la marca
# como fallida y continúa. Siempre termina con exit 0 y deja un
# progress.json válido (si algo falla a mitad, escribe al menos el JSON base).

# C locale: el % de cobertura se emite en JSON y debe llevar punto decimal,
# no coma (algunos entornos tienen LC_NUMERIC con coma).
LC_ALL=C
export LC_ALL

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 0
cd "$ROOT" || exit 0

TIMEOUT=${TIMEOUT:-180}
HOMEPAGE="$ROOT/homepage"
JSON_OUT="$HOMEPAGE/progress.json"
HTML_OUT="$HOMEPAGE/index.html"
REF_FILE="$HOMEPAGE/redis22-commands.txt"
SERVER_SRC="$ROOT/fake-redis-server.c"

SUITES="unit/basic unit/expire unit/protocol unit/auth unit/other unit/sort unit/type/list unit/type/set unit/type/zset unit/type/hash integration/aof integration/replication"

# Si mktemp -d falla, salir limpiamente: NUNCA usar /tmp como fallback porque
# el trap haría rm -rf /tmp.
TMPDIR_SNAP=$(mktemp -d) || exit 0
trap 'rm -rf "$TMPDIR_SNAP"' EXIT

GENERATED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# --- T3/T4: ejecutar cada suite y parsear resumen + detalle test-a-test ----
# Formato de resumen (run_tests_inner.tcl): "N tests, X passed, Y failed"
# Formato por test (tests/support/test.tcl): "#NNN <nombre> PASSED|EXCEPTION"
# o "#NNN <nombre> !! ERROR expected" en caso de fallo.
SUITES_JSON="$TMPDIR_SNAP/suites.json"
: >"$SUITES_JSON"
first=1

for suite in $SUITES; do
    out="$TMPDIR_SNAP/suite.out"
    tclsh run_tests.tcl "$TIMEOUT" "$suite" >"$out" 2>&1
    rc=$?

    summary=$(grep -E '^[0-9]+ tests,' "$out" | tail -1)
    total=0
    passed=0
    failed=0
    if [ -n "$summary" ]; then
        total=$(printf '%s\n' "$summary" | sed -E 's/^([0-9]+) tests?, .*/\1/')
        passed=$(printf '%s\n' "$summary" | sed -E 's/^[0-9]+ tests?, ([0-9]+) passed.*/\1/')
        failed=$(printf '%s\n' "$summary" | sed -E 's/^[0-9]+ tests?, [0-9]+ passed, ([0-9]+) failed.*/\1/')
    fi
    # La suite pasa solo si hubo resumen y 0 fallos (el exit code del runner
    # no es fiable en todos los entornos: un crash interno puede salir 0).
    if [ -n "$summary" ] && [ "$failed" -eq 0 ]; then pass=true; else pass=false; fi

    tests_json=$(awk '
        /^#[0-9][0-9][0-9] / {
            id = substr($0, 2, 3)
            line = substr($0, 6)
            if (line ~ / PASSED$/)          { res = "PASSED";    sub(/ PASSED$/, "", line) }
            else if (line ~ / EXCEPTION$/)  { res = "EXCEPTION"; sub(/ EXCEPTION$/, "", line) }
            else                            { res = "ERROR";     sub(/ !! ERROR expected.*/, "", line) }
            sub(/ +$/, "", line)
            gsub(/\\/, "\\\\", line); gsub(/"/, "\\\"", line)
            printf "{\"id\":\"%s\",\"name\":\"%s\",\"result\":\"%s\"},", id, line, res
        }' "$out")
    tests_json="[${tests_json%,}]"

    summary_esc=$(printf '%s' "$summary" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')
    [ -n "$first" ] || printf ',\n' >>"$SUITES_JSON"
    first=
    printf '{"suite":"%s","pass":%s,"exitCode":%s,"summary":"%s","total":%s,"passed":%s,"failed":%s,"tests":%s}' \
        "$suite" "$pass" "$rc" "$summary_esc" "$total" "$passed" "$failed" "$tests_json" >>"$SUITES_JSON"

    printf '%-28s %-5s %s\n' "$suite" "$rc" "${summary:-<sin resumen>}"
done

# --- T6: cobertura de comandos contra la lista de referencia ---------------
# "Implementado" = comando presente en el dispatch de fake-redis-server.c (tabla
# g_cmd_table + despacho en línea). La referencia vive en redis22-commands.txt.
CMDS_JSON="$TMPDIR_SNAP/commands.json"
impl_list="$TMPDIR_SNAP/impl.txt"
pend_list="$TMPDIR_SNAP/pend.txt"
: >"$impl_list"
: >"$pend_list"

if [ -f "$SERVER_SRC" ]; then
    # El despacho es una tabla de comandos (g_cmd_table): entradas {"nombre", aridad, flags, handler}.
    # Se captura la tabla y, además, cualquier despacho en línea ci_eq(c0, "nombre") (hoy sólo los
    # casos especiales de MULTI, pero esto blinda cualquier comando que se despache fuera de la tabla).
    # Los nombres se normalizan a mayúsculas para casar con la lista de referencia.
    {
        awk '/static const cmd_table_entry g_cmd_table\[\] = \{/,/^[[:space:]]*\};/' "$SERVER_SRC" |
            grep -oE '\{"[a-zA-Z]+"' | sed -E 's/.*"([a-zA-Z]+)".*/\1/'
        grep -oE 'ci_eq\(c0, "[a-zA-Z]+"\)' "$SERVER_SRC" |
            sed -E 's/.*"([a-zA-Z]+)".*/\1/'
    } | tr '[:lower:]' '[:upper:]' | sort -u >"$impl_list"
fi

# lista de referencia normalizada (sin comentarios ni vacías, en mayúsculas)
ref_list="$TMPDIR_SNAP/ref.txt"
: >"$ref_list"
if [ -f "$REF_FILE" ]; then
    grep -vE '^[[:space:]]*(#|$)' "$REF_FILE" | tr '[:lower:]' '[:upper:]' >"$ref_list"
fi
total_ref=$(wc -l <"$ref_list" | tr -d ' ')

# implementados = intersección de la referencia con el dispatch del servidor
ref_impl=$(awk 'NR==FNR{a[$0];next} ($0 in a)' "$impl_list" "$ref_list" | wc -l | tr -d ' ')
# pendientes = comandos de la referencia ausentes del servidor
awk 'NR==FNR{a[$0];next} !($0 in a)' "$impl_list" "$ref_list" >"$pend_list"
cov_pct=$(awk -v i="$ref_impl" -v t="$total_ref" 'BEGIN{ if (t>0) printf "%.1f", i*100/t; else printf "0.0" }')

{
    printf '{"reference":"homepage/redis22-commands.txt","implementedCommands":['
    first=1
    while IFS= read -r cmd; do
        [ -n "$cmd" ] || continue
        if grep -qx "$cmd" "$impl_list"; then
            [ -n "$first" ] || printf ','
            printf '"%s"' "$cmd"
            first=
        fi
    done <"$ref_list"
    printf '],"pendingCommands":['
    first=1
    while IFS= read -r cmd; do
        [ -n "$cmd" ] || continue
        [ -n "$first" ] || printf ','
        printf '"%s"' "$cmd"
        first=
    done <"$pend_list"
    printf '],"coveragePercent":%s}' "$cov_pct"
} >"$CMDS_JSON"

echo "cobertura de comandos: $ref_impl/$total_ref ($cov_pct%) contra la lista oficial de comandos de Redis 2.2"

# --- escribir progress.json (siempre, aunque algo haya fallar arriba) ------
{
    printf '{\n'
    printf '  "generatedAt": "%s",\n' "$GENERATED_AT"
    printf '  "suites": [\n%s\n  ],\n' "$(cat "$SUITES_JSON")"
    printf '  "commands": %s,\n' "$(cat "$CMDS_JSON")"
    printf '  "commandsCoveragePercent": %s,\n' "$cov_pct"
    printf '  "suitesTotal": 12\n'
    printf '}\n'
} >"$JSON_OUT.tmp"

# Validar el JSON antes de reemplazarlo. La validación solo se aplica si hay
# un validador disponible (jq, o python3 -m json.tool como alternativa); el
# fallback a JSON mínimo vacío se usa ÚNICAMENTE cuando un validador existe Y
# el JSON falla la validación. Si no hay ningún validador, el JSON generado
# pasa tal cual: nunca se descarta solo por no tener jq instalado.
uses_fallback=
if command -v jq >/dev/null 2>&1; then
    jq empty "$JSON_OUT.tmp" >/dev/null 2>&1 || uses_fallback=1
elif command -v python3 >/dev/null 2>&1; then
    python3 -m json.tool "$JSON_OUT.tmp" >/dev/null 2>&1 || uses_fallback=1
fi
if [ -z "$uses_fallback" ]; then
    mv "$JSON_OUT.tmp" "$JSON_OUT"
else
    printf '{"generatedAt":"%s","suites":[],"commands":{},"commandsCoveragePercent":0,"suitesTotal":12}\n' \
        "$GENERATED_AT" >"$JSON_OUT"
    rm -f "$JSON_OUT.tmp"
    echo "AVISO: progress.json generado no válido; escrito JSON base mínimo" >&2
fi

# --- T8: incrustar el snapshot en index.html --------------------------------
# Se reescribe únicamente el bloque entre los marcadores
# /*SNAPSHOT_DATA_BEGIN*/ ... /*SNAPSHOT_DATA_END*/ del propio index.html.
# "</" se escapa como "<\/" (escape JSON válido) para no cerrar el <script>.
if [ -f "$HTML_OUT" ]; then
    sed 's|</|<\\/|g' "$JSON_OUT" >"$TMPDIR_SNAP/embed.json"
    # Máquina de estados idempotente: SOLO la primera línea con
    # SNAPSHOT_DATA_BEGIN (la del <script type="application/json">) se
    # sustituye por BEGIN + datos + END, y todo lo que quede después (basura de
    # ejecuciones previas: JSON huérfano o marcadores sueltos) se descarta
    # hasta la línea que cierra ese <script>, que se conserva. Tras la
    # inyección (injected=1) el resto del archivo se copia tal cual: los
    # literales con los nombres de los marcadores que aparecen en el JS de la
    # página NO se tocan. Así tras cada ejecución queda exactamente UN bloque
    # BEGIN/json/END y ningún resto de snapshot fuera de los marcadores.
    awk -v df="$TMPDIR_SNAP/embed.json" '
        !injected && !inblock && index($0, "/*SNAPSHOT_DATA_BEGIN*/") {
            printf "/*SNAPSHOT_DATA_BEGIN*/\n"
            while ((getline l < df) > 0) printf "%s\n", l
            printf "/*SNAPSHOT_DATA_END*/\n"
            inblock = 1
            next
        }
        inblock {
            if (index($0, "</script>")) { print "</script>"; inblock = 0; injected = 1 }
            next
        }
        { print }
    ' "$HTML_OUT" >"$HTML_OUT.tmp" && mv "$HTML_OUT.tmp" "$HTML_OUT"
fi

exit 0
