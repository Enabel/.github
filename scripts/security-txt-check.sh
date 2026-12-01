#!/usr/bin/env bash
# Check that every given site serves the reference security.txt (RFC 9116):
# HTTP 200, Content-Type text/plain with charset=utf-8, byte-identical to the
# reference, and that the reference is correctly signed and not about to expire.
# Prints one line per problem and exits 1 if there is any.
#
# Usage: security-txt-check.sh <security.txt> <key.asc> <site URL>...
#   site URL  e.g. https://impala.enabel.be (/.well-known/security.txt is added)
#
# Environment:
#   SECURITY_TXT_WARN_DAYS  days before Expires: that count as a problem (default: 60)
#   SECURITY_TXT_NOW        current time, as a date (tests only; default: now)
set -uo pipefail

reference=${1:-}
key=${2:-}
shift 2 2>/dev/null || true
warn_days=${SECURITY_TXT_WARN_DAYS:-60}
problems=0

problem() {
    echo "::error::$*"
    problems=$((problems + 1))
}

[ -f "$reference" ] || { echo "::error::Reference security.txt not found: $reference" >&2; exit 2; }
[ -f "$key" ] || { echo "::error::Key not found: $key" >&2; exit 2; }
[ $# -gt 0 ] || { echo "::error::No site to check" >&2; exit 2; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# --- Reference: signature and expiry -------------------------------------------

gpg --homedir "$tmp" --batch --quiet --import "$key" 2>/dev/null || problem "Cannot import $key"
gpg --homedir "$tmp" --batch --verify "$reference" 2>/dev/null || problem "Bad signature on the reference $reference"

expires=$(sed -n 's/^Expires: *\([^[:space:]]*\).*/\1/p' "$reference" | head -n1)
if expires_epoch=$(date -u -d "$expires" +%s 2>/dev/null) && [ -n "$expires" ]; then
    now_epoch=$(date -u -d "${SECURITY_TXT_NOW:-now}" +%s)
    days_left=$(((expires_epoch - now_epoch) / 86400))
    if [ "$expires_epoch" -le "$now_epoch" ]; then
        problem "security.txt expired on $expires: ask Information Security to re-sign it"
    elif [ "$days_left" -lt "$warn_days" ]; then
        problem "security.txt expires in $days_left days ($expires): ask Information Security to re-sign it"
    else
        echo "expires in $days_left days ($expires)"
    fi
else
    problem "Unreadable Expires: in the reference: '$expires'"
fi

# --- Each site -----------------------------------------------------------------

for site in "$@"; do
    url="${site%/}/.well-known/security.txt"
    served=$tmp/served
    rm -f "$served"
    if ! result=$(curl -sS -m 20 -o "$served" -w '%{http_code} %{content_type}' "$url" 2>&1); then
        problem "$url: unreachable ($result)"
        continue
    fi
    read -r code content_type <<<"$result"
    if [ "$code" != 200 ]; then
        problem "$url: HTTP $code"
        continue
    fi
    shopt -s nocasematch
    [[ $content_type == text/plain* && $content_type == *charset=utf-8* ]] ||
        problem "$url: Content-Type '$content_type', expected text/plain; charset=utf-8"
    shopt -u nocasematch
    if cmp -s "$served" "$reference"; then
        echo "ok $url"
    else
        problem "$url: differs from the reference security.txt"
    fi
done

[ "$problems" -eq 0 ] || exit 1
