#!/usr/bin/env tclsh
# Inner test runner - sources the test and runs it.

set tcl_precision 17
source tests/support/redis.tcl
source tests/support/server.tcl
source tests/support/tmpfile.tcl
source tests/support/test.tcl
source tests/support/util.tcl

set ::host 127.0.0.1
set ::port 16379
set ::traceleaks 0
set ::valgrind 0
set ::denytags {}
set ::allowtags {}

# Setup a list to hold a stack of server configs.
set ::servers {}
proc srv {level property} {
    set srv [lindex $::servers end+$level]
    dict get $srv $property
}

proc r {args} {
    set level 0
    if {[string is integer [lindex $args 0]]} {
        set level [lindex $args 0]
        set args [lrange $args 1 end]
    }
    [srv $level "client"] {*}$args
}

proc redis_deferring_client {args} {
    set level 0
    if {[llength $args] > 0 && [string is integer [lindex $args 0]]} {
        set level [lindex $args 0]
        set args [lrange $args 1 end]
    }
    set client [redis [srv $level "host"] [srv $level "port"] 1]
    $client select 9
    $client read
    return $client
}

proc s {args} {
    set level 0
    if {[string is integer [lindex $args 0]]} {
        set level [lindex $args 0]
        set args [lrange $args 1 end]
    }
    status [srv $level "client"] [lindex $args 0]
}

# Cleanup on exit
proc cleanup_on_exit {} {
    catch {exec pkill -9 -f fake-redis-server}
    catch {exec rm -rf {*}[glob tests/tmp/redis.conf.*]}
    catch {exec rm -rf {*}[glob tests/tmp/server.*]}
}

set test_name [lindex $argv 0]
if {$test_name eq ""} {
    puts "Usage: tclsh run_tests_inner.tcl <test_name> \[denytags\]"
    exit 2
}

# Optional comma separated list of tags to skip (e.g. "slow").
set deny_tags [lindex $argv 1]
if {$deny_tags ne ""} { set ::denytags [split $deny_tags ","] }

if {[catch {source "tests/$test_name.tcl"} err opts]} {
    puts "SOURCE ERROR: $err"
    if {[info exists ::errorInfo]} { puts $::errorInfo }
    cleanup_on_exit
    puts "\n*** suite $test_name did not complete ***\n"
    exit 1
}

puts "\n[expr $::passed+$::failed] tests, $::passed passed, $::failed failed"
if {$::testnum == 0} {
    puts "\n*** WARNING!!! no tests were executed ***\n"
    cleanup_on_exit
    exit 1
}
if {$::failed > 0} {
    puts "\n*** WARNING!!! $::failed FAILED TESTS ***\n"
    cleanup_on_exit
    exit 1
}
cleanup_on_exit
exit 0
