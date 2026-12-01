#!/usr/bin/env bash
# Tests for scripts/security-txt-sync.sh. Run through `make test`.
# gh is tests/fixtures/security-txt/gh-stub.sh, first in PATH: nothing reaches GitHub.
set -u

cd "$(dirname "$0")/.." || exit 1

SCRIPT=scripts/security-txt-sync.sh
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
ln -s "$PWD/$FIXTURES/gh-stub.sh" "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
export STUB_LOG=$tmp/gh.log
STUB_BLOB=$(git hash-object --no-filters "$SIGNED")
export STUB_BLOB
# The fixture expires on 2027-11-19: pin "now" so the tests do not expire with it.
export SECURITY_TXT_NOW=2026-12-01

fail() { echo "FAIL $1"; failures=$((failures + 1)); }
expect_status() { [ "$status" -eq "$1" ] || fail "$CASE: status $status, expected $1"; }
expect_line() { grep -qxF -- "$1" <<<"$out" || fail "$CASE: missing line: $1"; }
expect_match() { grep -qF -- "$1" <<<"$out" || fail "$CASE: no output containing: $1"; }
expect_no_match() { ! grep -qF -- "$1" <<<"$out" || fail "$CASE: unexpected output containing: $1"; }
expect_log() { grep -qF -- "$1" "$STUB_LOG" || fail "$CASE: gh not called with: $1"; }
expect_no_log() { ! grep -qF -- "$1" "$STUB_LOG" || fail "$CASE: unexpected gh call: $1"; }

# run_case <name> [env...] -- <args...>: sets $out (stdout+stderr) and $status
run_case() {
    CASE=$1
    shift
    local envs=()
    while [ "$1" != -- ]; do envs+=("$1"); shift; done
    shift
    : >"$STUB_LOG"
    out=$(env "${envs[@]}" bash "$SCRIPT" "$@" 2>&1)
    status=$?
}

# --- Input checks -------------------------------------------------------------

run_case no-file --
expect_status 1
expect_match "security.txt missing"

run_case missing-file -- "$tmp/nope.txt"
expect_status 1
expect_match "File not found"

printf 'Contact: mailto:cyber@enabel.be\nExpires: 2027-11-19T23:00:00Z\n' >"$tmp/unsigned.txt"
run_case unsigned -- "$tmp/unsigned.txt"
expect_status 1
expect_match "not a clear-signed PGP message"

run_case expired SECURITY_TXT_NOW=2027-11-20 -- "$SIGNED"
expect_status 1
expect_match "expired on 2027-11-19T23:00:00Z"

sed 's/^Expires: .*/Expires: soon/' "$SIGNED" >"$tmp/bad-expires.txt"
run_case bad-expires -- "$tmp/bad-expires.txt"
expect_status 1
expect_match "Unreadable Expires: soon"

# --- Signature ----------------------------------------------------------------

run_case signature-ok SECURITY_TXT_DRY_RUN=1 -- "$SIGNED" "$KEY"
expect_status 0
expect_line "signature OK (DCECB137A4929AD9CB5CACE865F0408C285E4B17)"

sed 's/^Preferred-Languages: .*/Preferred-Languages: en/' "$SIGNED" >"$tmp/tampered.txt"
run_case tampered -- "$tmp/tampered.txt" "$KEY"
expect_status 1
expect_match "Bad signature"

sed 's/openpgp4fpr:DCEC/openpgp4fpr:0000/' "$SIGNED" >"$tmp/other-key.txt"
run_case other-key -- "$tmp/other-key.txt" "$KEY"
expect_status 1
expect_match "is not the key 0000"

# --- Roll-out -----------------------------------------------------------------

run_case dry-run SECURITY_TXT_DRY_RUN=1 -- "$SIGNED"
expect_status 0
expect_line "update AppA (main -> chore/security-txt-2027-11-19)"
expect_line "up to date AppB"
expect_line "::warning::AppD: branch chore/security-txt-2027-11-19 already exists, skipped"
expect_no_match "AppC"
expect_no_log "api -X"
expect_no_log "pr create"

run_case roll-out -- "$SIGNED"
expect_status 0
expect_line "updated AppA https://github.com/Enabel/AppA/pull/1"
expect_log "api -X POST repos/Enabel/AppA/git/refs -f ref=refs/heads/chore/security-txt-2027-11-19 -f sha=head-sha"
expect_log "api -X PUT repos/Enabel/AppA/contents/public/.well-known/security.txt -f branch=chore/security-txt-2027-11-19 -f sha=old-sha"
expect_log "content=$(base64 -w0 "$SIGNED")"
expect_log "pr create -R Enabel/AppA --base main --head chore/security-txt-2027-11-19"
expect_no_log "api -X POST repos/Enabel/AppB"
expect_no_log "api -X POST repos/Enabel/AppD"

run_case no-repo SECURITY_TXT_ORG=Other -- "$SIGNED"
expect_status 1
expect_match "No repository of Other serves public/.well-known/security.txt"

# ------------------------------------------------------------------------------

if [ "$failures" -gt 0 ]; then
    echo "$failures failure(s)"
    exit 1
fi
echo "security-txt-sync: all tests passed"
