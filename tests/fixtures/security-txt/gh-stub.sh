#!/usr/bin/env bash
# Fake gh for tests/security-txt-sync.test.sh. Every call is appended to $STUB_LOG.
#   AppA: old security.txt -> updated     AppB: already up to date ($STUB_BLOB)
#   AppC: no security.txt  -> ignored     AppD: renewal branch exists -> skipped
echo "$*" >>"$STUB_LOG"
case "$*" in
    "repo list"*) printf 'AppA\tmain\nAppB\tmain\nAppC\tmaster\nAppD\tmain\n' ;;
    "api repos/Enabel/AppA/contents/"*"?ref=main -q .sha") echo old-sha ;;
    "api repos/Enabel/AppB/contents/"*"?ref=main -q .sha") echo "$STUB_BLOB" ;;
    "api repos/Enabel/AppD/contents/"*"?ref=main -q .sha") echo old-sha ;;
    "api repos/Enabel/AppD/git/ref/heads/chore/"*) echo '{}' ;;
    "api repos/Enabel/AppA/git/ref/heads/main -q .object.sha") echo head-sha ;;
    "api -X POST"* | "api -X PUT"*) echo '{}' ;;
    "pr create"*) echo "https://github.com/Enabel/AppA/pull/1" ;;
    *) echo "HTTP 404" >&2; exit 1 ;;
esac
