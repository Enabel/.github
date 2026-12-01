#!/usr/bin/env bash
# Fake curl for tests/security-txt-check.test.sh: the host picks the answer.
#   ok.test: the reference ($STUB_REFERENCE)   nocharset.test: same, no charset
#   diff.test: another file                    missing.test: 404   down.test: unreachable
out="" url=""
while [ $# -gt 0 ]; do
    case $1 in
        -o) out=$2; shift 2 ;;
        -w | -m) shift 2 ;;
        -*) shift ;;
        *) url=$1; shift ;;
    esac
done
case $url in
    https://ok.test/*) cp "$STUB_REFERENCE" "$out"; printf '200 text/plain; charset=utf-8' ;;
    https://nocharset.test/*) cp "$STUB_REFERENCE" "$out"; printf '200 text/plain' ;;
    https://diff.test/*) echo "Contact: mailto:someone@example.org" >"$out"; printf '200 text/plain; charset=utf-8' ;;
    https://missing.test/*) echo "<html>" >"$out"; printf '404 text/html' ;;
    *) echo "curl: (6) Could not resolve host" >&2; exit 6 ;;
esac
