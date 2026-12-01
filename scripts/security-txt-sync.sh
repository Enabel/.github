#!/usr/bin/env bash
# Roll out a new security.txt, signed by Information Security, to every
# repository of the organisation that already serves one
# (public/.well-known/security.txt): one pull request per repository, with the
# file committed byte for byte through the GitHub API (no clone, no hooks).
#
# Usage: security-txt-sync.sh <security.txt> [key.asc]
#   key.asc  when given, the signature is checked with gpg against this key and
#            its fingerprint must be the one in the file's Encryption: openpgp4fpr
#
# Environment:
#   SECURITY_TXT_ORG      GitHub organisation (default: Enabel)
#   SECURITY_TXT_DRY_RUN  1 = print what would be done, write nothing
#   SECURITY_TXT_NOW      current time, as a date (tests only; default: now)
#   GH                    gh command (default: gh)
set -euo pipefail

file=${1:-}
key=${2:-}
org=${SECURITY_TXT_ORG:-Enabel}
dry_run=${SECURITY_TXT_DRY_RUN:-0}
read -ra gh_cmd <<<"${GH:-gh}"
target=public/.well-known/security.txt

error() {
    echo "::error::$*" >&2
    exit 1
}

gh() { "${gh_cmd[@]}" "$@"; }

[ -n "$file" ] || error "security.txt missing (usage: security-txt-sync.sh <security.txt> [key.asc])"
[ -f "$file" ] || error "File not found: $file"
head -n1 "$file" | grep -qx -- '-----BEGIN PGP SIGNED MESSAGE-----' ||
    error "$file is not a clear-signed PGP message: ask Information Security for the signed file"

expires=$(sed -n 's/^Expires: *\([^[:space:]]*\).*/\1/p' "$file" | head -n1)
[ -n "$expires" ] || error "$file has no Expires: field"
expires_epoch=$(date -u -d "$expires" +%s 2>/dev/null) || error "Unreadable Expires: $expires"
now_epoch=$(date -u -d "${SECURITY_TXT_NOW:-now}" +%s)
[ "$expires_epoch" -gt "$now_epoch" ] || error "$file expired on $expires"
expires_day=$(date -u -d "$expires" +%F)

if [ -n "$key" ]; then
    [ -f "$key" ] || error "Key not found: $key"
    fingerprint=$(sed -n 's/^Encryption: *openpgp4fpr:\([0-9A-Fa-f]*\).*/\1/p' "$file" | head -n1 | tr a-f A-F)
    [ -n "$fingerprint" ] || error "$file has no Encryption: openpgp4fpr: field to check the key against"
    gnupghome=$(mktemp -d)
    trap 'rm -rf "$gnupghome"' EXIT
    gpg --homedir "$gnupghome" --batch --quiet --import "$key" 2>/dev/null || error "Cannot import $key"
    gpg --homedir "$gnupghome" --batch --with-colons --fingerprint 2>/dev/null |
        awk -F: '$1=="pub"{p=1;next} p&&$1=="fpr"{print $10; exit}' | grep -qx "$fingerprint" ||
        error "$key is not the key $fingerprint advertised by $file"
    gpg --homedir "$gnupghome" --batch --verify "$file" 2>/dev/null || error "Bad signature on $file"
    echo "signature OK ($fingerprint)"
fi

blob=$(git hash-object --no-filters "$file")
branch="chore/security-txt-$expires_day"
title="chore: renew the signed security.txt (expires $expires_day)"
body="Information Security re-signed \`security.txt\`, which now expires on $expires_day.
The file replaces \`$target\` byte for byte; no other change."

repos=$(gh repo list "$org" --no-archived --limit 500 --json name,defaultBranchRef \
    -q '.[] | .name + "\t" + .defaultBranchRef.name')

found=0
while IFS=$'\t' read -r repo base; do
    [ -n "$repo" ] || continue
    current=$(gh api "repos/$org/$repo/contents/$target?ref=$base" -q .sha 2>/dev/null) || continue
    found=$((found + 1))
    if [ "$current" = "$blob" ]; then
        echo "up to date $repo"
        continue
    fi
    if gh api "repos/$org/$repo/git/ref/heads/$branch" >/dev/null 2>&1; then
        echo "::warning::$repo: branch $branch already exists, skipped" >&2
        continue
    fi
    if [ "$dry_run" = 1 ]; then
        echo "update $repo ($base -> $branch)"
        continue
    fi
    head=$(gh api "repos/$org/$repo/git/ref/heads/$base" -q .object.sha)
    gh api -X POST "repos/$org/$repo/git/refs" -f "ref=refs/heads/$branch" -f "sha=$head" >/dev/null
    gh api -X PUT "repos/$org/$repo/contents/$target" -f "branch=$branch" -f "sha=$current" \
        -f "message=$title" -f "content=$(base64 -w0 "$file")" >/dev/null
    url=$(gh pr create -R "$org/$repo" --base "$base" --head "$branch" --title "$title" --body "$body")
    echo "updated $repo $url"
done <<<"$repos"

[ "$found" -gt 0 ] || error "No repository of $org serves $target"
