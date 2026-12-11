#!/usr/bin/env tclsh
# Run tests with a hard timeout. Always clean up orphan servers.
#
# Usage: tclsh run_tests.tcl <timeout_sec> <test_name> [denytags]
#   denytags: comma separated list of tags to skip (e.g. "slow")
#
# Exit status:
#   0   all tests passed
#   1   test failures, or the inner runner died abnormally
#   2   usage error
#   124 timeout

set TIMEOUT_SEC [lindex $argv 0]
if {$TIMEOUT_SEC eq ""} { set TIMEOUT_SEC 15 }
set TEST_NAME [lindex $argv 1]
if {$TEST_NAME eq ""} {
    puts "Usage: tclsh run_tests.tcl <timeout_sec> <test_name> \[denytags\]"
    exit 2
}
set DENY_TAGS [lindex $argv 2]

# Kill any leftover fake-redis-server processes
catch {exec pkill -9 -f fake-redis-server}
after 500

# Cleanup tmp files
catch {exec rm -rf {*}[glob tests/tmp/redis.conf.*]}
catch {exec rm -rf {*}[glob tests/tmp/server.*]}

set cmd [list tclsh run_tests_inner.tcl $TEST_NAME]
if {$DENY_TAGS ne ""} { lappend cmd $DENY_TAGS }

set fd [open "| $cmd 2>&1" r]
# Non blocking: a handler blocked in gets() would prevent the timeout below
# from ever firing when the child hangs without producing a full line.
fconfigure $fd -blocking 0

set ::pending ""
set ::finished 0

proc pump {fd} {
    if {$::finished} return
    append ::pending [read $fd]
    while {[set nl [string first "\n" $::pending]] >= 0} {
        puts [string range $::pending 0 $nl-1]
        set ::pending [string range $::pending $nl+1 end]
    }
    flush stdout
    if {![eof $fd]} return

    set ::finished 1
    if {$::pending ne ""} {
        puts $::pending
        set ::pending ""
        flush stdout
    }
    # close() on a pipeline throws when the child exited with a non-zero
    # status: that is how the inner runner's failures reach this script.
    set failed [catch {close $fd} res]
    puts "\n\[end of output\]"
    if {$failed} {
        puts "*** runner: inner test process exited abnormally ($res) ***"
        exit 1
    }
    exit 0
}

fileevent $fd readable [list pump $fd]

after [expr {$TIMEOUT_SEC * 1000}] {
    if {$::finished} return
    puts "\n!!! TIMEOUT: killing test process !!!"
    catch {exec pkill -9 -f fake-redis-server}
    catch {exec pkill -9 -f run_tests_inner}
    exit 124
}

vwait forever
