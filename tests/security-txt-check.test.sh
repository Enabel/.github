#!/usr/bin/env bash
# Tests for scripts/security-txt-check.sh. Run through `make test`.
# curl is tests/fixtures/security-txt/curl-stub.sh, first in PATH: no network.
set -u

cd "$(dirname "$0")/.." || exit 1

SCRIPT=scripts/security-txt-check.sh
FIXTURES=tests/fixtures/security-txt
SIGNED=$FIXTURES/security.txt
KEY=$FIXTURES/enabel-security-pgp.asc
failures=0
CASE=""
out=""
status=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir "$tmp/bin"
ln -s "$PWD/$FIXTURES/curl-stub.sh" "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH"
export STUB_REFERENCE=$SIGNED
# The fixture expires on 2027-11-19: pin "now" so the tests do not expire with it.
export SECURITY_TXT_NOW=2026-12-01

fail() { echo "FAIL $1"; failures=$((failures + 1)); }
expect_status() { [ "$status" -eq "$1" ] || fail "$CASE: status $status, expected $1"; }
expect_line() { grep -qxF -- "$1" <<<"$out" || fail "$CASE: missing line: $1"; }
expect_match() { grep -qF -- "$1" <<<"$out" || fail "$CASE: no output containing: $1"; }
expect_no_match() { ! grep -qF -- "$1" <<<"$out" || fail "$CASE: unexpected output containing: $1"; }

# run_case <name> [env...] -- <args...>: sets $out (stdout+stderr) and $status
run_case() {
    CASE=$1
    shift
    local envs=()
    while [ "$1" != -- ]; do envs+=("$1"); shift; done
    shift
    out=$(env "${envs[@]}" bash "$SCRIPT" "$@" 2>&1)
    status=$?
}

# --- All good -----------------------------------------------------------------

run_case all-ok -- "$SIGNED" "$KEY" https://ok.test https://ok.test/
expect_status 0
expect_line "expires in 353 days (2027-11-19T23:00:00Z)"
expect_line "ok https://ok.test/.well-known/security.txt"
expect_no_match "::error::"

# --- Sites --------------------------------------------------------------------

run_case sites -- "$SIGNED" "$KEY" https://ok.test https://nocharset.test https://diff.test https://missing.test https://down.test
expect_status 1
expect_line "ok https://ok.test/.well-known/security.txt"
expect_line "::error::https://nocharset.test/.well-known/security.txt: Content-Type 'text/plain', expected text/plain; charset=utf-8"
expect_line "::error::https://diff.test/.well-known/security.txt: differs from the reference security.txt"
expect_line "::error::https://missing.test/.well-known/security.txt: HTTP 404"
expect_match "::error::https://down.test/.well-known/security.txt: unreachable"

# --- Reference ----------------------------------------------------------------

run_case expires-soon SECURITY_TXT_NOW=2027-10-01 -- "$SIGNED" "$KEY" https://ok.test
expect_status 1
expect_line "::error::security.txt expires in 49 days (2027-11-19T23:00:00Z): ask Information Security to re-sign it"

run_case expires-soon-custom SECURITY_TXT_NOW=2027-10-01 SECURITY_TXT_WARN_DAYS=30 -- "$SIGNED" "$KEY" https://ok.test
expect_status 0
expect_line "expires in 49 days (2027-11-19T23:00:00Z)"

run_case expired SECURITY_TXT_NOW=2027-11-20 -- "$SIGNED" "$KEY" https://ok.test
expect_status 1
expect_line "::error::security.txt expired on 2027-11-19T23:00:00Z: ask Information Security to re-sign it"

sed 's/^Preferred-Languages: .*/Preferred-Languages: en/' "$SIGNED" >"$tmp/tampered.txt"
run_case tampered STUB_REFERENCE="$tmp/tampered.txt" -- "$tmp/tampered.txt" "$KEY" https://ok.test
expect_status 1
expect_line "::error::Bad signature on the reference $tmp/tampered.txt"

# --- Usage --------------------------------------------------------------------

run_case no-site -- "$SIGNED" "$KEY"
expect_status 2
expect_match "No site to check"

run_case no-reference -- "$tmp/nope.txt" "$KEY" https://ok.test
expect_status 2
expect_match "Reference security.txt not found"

# ------------------------------------------------------------------------------

if [ "$failures" -gt 0 ]; then
    echo "$failures failure(s)"
    exit 1
fi
echo "security-txt-check: all tests passed"
