#!/bin/sh
# Run every suite in the vendored Redis 2.2 test suite and print a summary.
#
# Usage: ./run_all_tests.sh [timeout_sec]
# Env:   SUITES="unit/basic unit/expire"  to run a subset
#        DENY=slow                        to skip tagged tests (default: leaks)
#
# A suite only counts as passed when its own summary line
# "N tests, N passed, 0 failed" is present and reports 0 failures: a suite
# that aborts before the end (SOURCE ERROR / EXCEPTION / TIMEOUT / no summary
# line) is reported and counted as failing, and the last case line before the
# abort is shown so the interrupting case stays visible.
#
# Exit status: 0 only if every suite ran to completion with 0 failed tests.

TIMEOUT=${1:-180}
SUITES=${SUITES:-"unit/basic unit/expire unit/protocol unit/auth unit/other unit/sort unit/type/list unit/type/set unit/type/zset unit/type/hash integration/aof integration/replication"}
# `leaks` needs elevated privileges on this machine, so deny it by default;
# override the whole set with DENY=... (e.g. DENY="" to deny nothing).
DENY=${DENY-leaks}

# Build a binary from its source when missing or older than the source.
# Sources without a matching .c file (e.g. redis-check-aof.c) are skipped.
build_binary() {
    src=$1
    bin=$2
    [ -f "$src" ] || return 0
    if [ ! -x "$bin" ] || [ "$src" -nt "$bin" ]; then
        echo "building $bin from $src ..."
        cc -O2 -o "$bin" "$src" -lpthread || {
            echo "build failed: $src" >&2
            exit 2
        }
    fi
}
build_binary fake-redis-server.c fake-redis-server
build_binary redis-check-aof.c redis-check-aof

if [ ! -x ./fake-redis-server ]; then
    echo "fake-redis-server not built (run: cc -O2 -o fake-redis-server fake-redis-server.c -lpthread)" >&2
    exit 2
fi

fails=0
total=0
printf '%-28s %-6s %s\n' SUITE EXIT RESULT
printf '%s\n' '------------------------------------------------------------'

for suite in $SUITES; do
    out=$(tclsh run_tests.tcl "$TIMEOUT" "$suite" $DENY 2>&1)
    code=$?
    total=$((total + 1))

    summary=$(printf '%s\n' "$out" | grep -E '^[0-9]+ tests, [0-9]+ passed, [0-9]+ failed' | tail -1)
    aborted=$(printf '%s\n' "$out" | grep -E 'SOURCE ERROR|EXCEPTION|TIMEOUT|did not complete|no tests were executed' | head -1)
    # Last "#NNN <case name>" line: the case that was running when the suite died.
    lastcase=$(printf '%s\n' "$out" | grep -E '^#[0-9]{3} ' | tail -1)

    status=passed
    if [ -z "$summary" ] || [ -n "$aborted" ]; then
        status=aborted
    else
        nfailed=$(printf '%s\n' "$summary" | sed -E 's/^[0-9]+ tests, [0-9]+ passed, ([0-9]+) failed.*/\1/')
        [ "$nfailed" -gt 0 ] && status=failed
    fi

    case "$status" in
    passed)
        printf '%-28s %-6s %s\n' "$suite" "$code" "$summary"
        ;;
    *)
        fails=$((fails + 1))
        printf '%-28s %-6s %s\n' "$suite" "$code" "$status: ${summary:-${aborted:-no summary line}}"
        [ -n "$lastcase" ] && echo "    interrupted at: $lastcase"
        # keep the log of failing suites for inspection
        log="/tmp/fake-redis-$(printf '%s' "$suite" | tr '/' '-').log"
        printf '%s\n' "$out" >"$log" 2>/dev/null
        echo "    log: $log"
        ;;
    esac
done

printf '%s\n' '------------------------------------------------------------'
echo "$total suites, $fails failing"
[ "$fails" -eq 0 ] || exit 1
exit 0
