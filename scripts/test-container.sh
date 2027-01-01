#!/bin/sh
# Builds the image and checks what it serves and what it logs.
#   scripts/test-container.sh [IMAGE]     by default the image is built from the Dockerfile as girdra-website:test
set -eu

cd "$(dirname -- "$0")/.."

image=${1:-}
if [ -z "$image" ]; then
        image=girdra-website:test
        docker build -q --build-arg VERSION=test -t "$image" . >/dev/null
fi

name=girdra-website-test-$$
trap 'docker rm -f "$name" >/dev/null 2>&1 || true' EXIT
docker run -d --name "$name" -p 127.0.0.1::8080 "$image" >/dev/null
port=$(docker port "$name" 8080/tcp | head -n 1 | sed 's/.*://')

attempts=0
until curl -fs -o /dev/null "http://127.0.0.1:$port/health"; do
        attempts=$((attempts + 1))
        [ "$attempts" -lt 30 ] || { echo 'The container does not answer.' >&2; exit 1; }
        sleep 1
done

failures=0
expect() {
        label=$1
        shift
        if "$@"; then echo "ok   $label"; else echo "FAIL $label"; failures=$((failures + 1)); fi
}
status() { [ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port$1")" = "$2" ]; }

expect 'the home page is served' status / 200
expect 'a documentation page is served' status /docs/install/ 200
expect 'an unknown page is a 404' status /nothing-here/ 404
expect 'security headers are set' sh -c "curl -sI http://127.0.0.1:$port/ | grep -qi '^x-content-type-options: nosniff'"

curl -s -o /dev/null "http://127.0.0.1:$port/docs/random-name/"
curl -s -o /dev/null -A 'a-visitor-agent' -e 'https://referrer.example/' "http://127.0.0.1:$port/docs/install/?q=1"
log=$(docker logs "$name" 2>&1 | grep '^{')
expect 'the log is JSON with a section and a status' sh -c "printf '%s\n' '$log' | grep -q '\"section\":\"docs_install\",\"status\":\"200\"'"
expect 'an unknown page has no value of its own' sh -c "printf '%s\n' '$log' | grep -q '\"section\":\"docs_missing\"' && ! printf '%s\n' '$log' | grep -q 'random-name'"
expect 'the log holds no address, agent or referrer' sh -c "! printf '%s\n' '$log' | grep -Eq '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|a-visitor-agent|referrer.example'"

if [ "$failures" -gt 0 ]; then
        echo "$failures check(s) failed." >&2
        exit 1
fi
echo 'All container tests passed.'
