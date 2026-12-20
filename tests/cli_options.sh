#!/bin/sh
# Checks that relayfront-server names the argument problem it actually hit.
set -u
server=${1:-.build/relayfront-server}
failures=0

expect() {
    want_status=$1
    want_text=$2
    shift 2
    output=$("$server" "$@" 2>&1 >/dev/null)
    status=$?
    if [ "$status" -ne "$want_status" ] || [ "$output" != "$want_text" ]; then
        printf 'FAIL: %s -> status %s, stderr [%s]; expected status %s, [%s]\n' "$*" "$status" "$output" "$want_status" "$want_text"
        failures=$((failures + 1))
    fi
}

expect 1 "ERROR unknown option" --bogus
expect 1 "ERROR unknown option" -h
expect 1 "ERROR unknown option" --content client/content --validate --bogus
expect 1 "ERROR unknown option" --bogus 1
expect 1 "ERROR option value missing" --port
expect 1 "ERROR option value missing" --content client/content --map
expect 0 "" --help

if [ "$failures" -ne 0 ]; then
    exit 1
fi
echo "CLI_OPTIONS_OK"
