#!/bin/sh
# Deploys the latest release of the website, if it is genuine. Run it on the server, from a timer (docs/deployment.md):
# the server pulls, GitHub never pushes. It reads deploy/.env (or $WEBSITE_ENV) and works in a clone of the repository
# that is only used for this.
#   scripts/update.sh            deploy the latest stable release when it is newer than the one deployed
#   scripts/update.sh --check    only tell (exit 0: up to date, 10: a release is waiting)
#
# A release is deployed only when both checks pass, otherwise it is ignored (exit 1):
#   1. its tag is signed with the key whose fingerprint is WEBSITE_SIGNING_FINGERPRINT (git verify-tag, with the
#      keyring of GNUPGHOME);
#   2. its image is signed by the release workflow of the repository (cosign). The image is then deployed by the digest
#      that cosign verified, never by a tag that could move.
set -eu

fail() {
	echo "$1" >&2
	exit 1
}

check=
case "${1:-}" in
'') ;;
--check) check=1 ;;
*) fail 'Usage: scripts/update.sh [--check]' ;;
esac

cd "$(dirname -- "$0")/.."

env_file=${WEBSITE_ENV:-deploy/.env}
[ -f "$env_file" ] || fail "$env_file not found: copy deploy/.env.example and fill it in."
set -a
# shellcheck disable=SC1090
. "$env_file"
set +a

: "${WEBSITE_STACK:?Set WEBSITE_STACK in $env_file}"
: "${WEBSITE_SIGNING_FINGERPRINT:?Set WEBSITE_SIGNING_FINGERPRINT in $env_file}"
# The keyring of the signer: the one of the env file, or .gnupg in this clone.
GNUPGHOME=${GNUPGHOME:-$PWD/.gnupg}
export GNUPGHOME
repository=${WEBSITE_REPOSITORY:-Girdra/website}
remote=${WEBSITE_REMOTE:-origin}
image=${WEBSITE_IMAGE_NAME:-ghcr.io/$(printf '%s' "$repository" | tr '[:upper:]' '[:lower:]')}
state=${WEBSITE_STATE_FILE:-.deployed}
fingerprint=$(printf '%s' "$WEBSITE_SIGNING_FINGERPRINT" | tr -d ' ' | tr '[:lower:]' '[:upper:]')
printf '%s' "$fingerprint" | grep -Eq '^[0-9A-F]{40}$' || fail 'WEBSITE_SIGNING_FINGERPRINT must be the 40 hexadecimal characters of the key.'

git fetch --quiet --tags --force "$remote"

# The highest stable version: a prerelease is never deployed.
latest=$(git tag --list 'v[0-9]*.[0-9]*.[0-9]*' | grep -Ex 'v[0-9]+\.[0-9]+\.[0-9]+' | sed 's/^v//' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
[ -n "$latest" ] || {
	echo 'No release yet.'
	exit 0
}

current=$(cat "$state" 2>/dev/null || true)
if [ "$current" = "$latest" ] || { [ -n "$current" ] && [ "$(printf '%s\n%s\n' "$current" "$latest" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)" = "$current" ]; }; then
	echo "The website is up to date (${current})."
	exit 0
fi

if [ -n "$check" ]; then
	echo "Release available: ${current:-none} -> $latest."
	exit 10
fi

tag=v$latest
echo "Release $tag is available (deployed: ${current:-none})."

# 1. The tag is signed by the owner.
verification=$(git verify-tag --raw "$tag" 2>&1) || fail "Ignored $tag: its signature is missing or not valid."
signer=$(printf '%s\n' "$verification" | sed -n 's/^\[GNUPG:\] VALIDSIG .* \([0-9A-F]\{40\}\)$/\1/p' | head -n 1)
[ "$signer" = "$fingerprint" ] || fail "Ignored $tag: it is not signed by the expected key."

# 2. The image is signed by the release workflow of the repository, and the digest is the one that was signed.
# The release workflow signs with the bundle format of cosign 3, which `cosign verify` must be told to read.
verify_log=$(mktemp)
trap 'rm -f "$verify_log"' EXIT
digest=$(cosign verify "$image:$latest" --new-bundle-format=true \
	--certificate-identity "https://github.com/$repository/.github/workflows/release.yml@refs/tags/$tag" \
	--certificate-oidc-issuer https://token.actions.githubusercontent.com 2>"$verify_log" |
	sed -n 's/.*"docker-manifest-digest": *"\(sha256:[0-9a-f]\{64\}\)".*/\1/p' | head -n 1) || true
[ -n "$digest" ] || fail "Ignored $tag: the signature of its image could not be verified ($(grep -v '^$' "$verify_log" | tail -n 1 | cut -c1-200))."

[ -z "$(git status --porcelain)" ] || fail 'The clone has local changes: it must only be used for the deployment.'
git checkout --quiet --detach "$tag"

files="-c deploy/stack.yaml"
[ "${WEBSITE_OBSERVABILITY:-false}" != true ] || files="$files -c deploy/observability.yaml"

echo "Deploying $tag ($digest)."
# shellcheck disable=SC2086 # $files is a list of arguments
WEBSITE_IMAGE="$image@$digest" docker stack deploy --detach=false $files "$WEBSITE_STACK" || fail "The deployment of $tag failed."

update=$(docker service inspect "${WEBSITE_STACK}_web" --format '{{if .UpdateStatus}}{{.UpdateStatus.State}}{{end}}')
case "$update" in
completed | '') ;;
*) fail "The update of ${WEBSITE_STACK}_web ended as: $update. Swarm went back to the previous image if it could." ;;
esac

printf '%s\n' "$latest" >"$state"
echo "The website runs $tag."
