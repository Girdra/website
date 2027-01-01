#!/bin/sh
# Creates the signed tag of a release and pushes it, which starts the release workflow.
#   scripts/release.sh v0.5.0       (or: just release v0.5.0)
# The tag is signed with your PGP key (git tag -s). It must be made from an up-to-date main, with nothing
# uncommitted. The workflow then waits for the approval of a reviewer. See docs/deployment.md.
set -eu

fail() {
	echo "$1" >&2
	exit 1
}

[ "$#" = 1 ] || fail 'Usage: scripts/release.sh vMAJOR.MINOR.PATCH'
tag=$1
printf '%s' "$tag" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$' ||
	fail "$tag is not a version such as v1.2.3 or v1.2.3-rc.1."

cd "$(dirname -- "$0")/.."

[ "$(git branch --show-current)" = main ] || fail 'Switch to main first.'
[ -z "$(git status --porcelain)" ] || fail 'The repository has uncommitted changes or untracked files.'
git fetch --quiet origin main --tags
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail 'main is not the same as origin/main: pull or push first.'
! git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null || fail "The tag $tag already exists."
git config --get user.signingkey >/dev/null || fail 'No signing key: set user.signingkey (git config) first.'

echo "Tag $tag on $(git log -1 --format='%h %s')"
printf 'Sign and push it? [y/N] '
read -r answer
case "$answer" in y | Y | yes) ;; *) fail 'Cancelled.' ;; esac

# The passphrase prompt of gpg needs a terminal.
GPG_TTY=$(tty 2>/dev/null || true)
export GPG_TTY

git tag --sign "$tag" --message "$tag"
git push origin "refs/tags/$tag"
echo "Pushed $tag. Approve the run in Actions > Release."
