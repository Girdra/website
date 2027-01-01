#!/bin/sh
# Tests scripts/update.sh with real Git tags and PGP keys, and a fake docker and cosign: no network, no server.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-generate-key 'Owner <owner@example.test>' ed25519 sign never 2>/dev/null
owner=$(gpg --batch --list-keys --with-colons owner@example.test | sed -n 's/^fpr:::::::::\([0-9A-F]*\):$/\1/p' | head -n 1)
other_home="$work/other"
mkdir -m 700 "$other_home"
GNUPGHOME=$other_home gpg --batch --quiet --passphrase '' --quick-generate-key 'Someone <someone@example.test>' ed25519 sign never 2>/dev/null
other=$(GNUPGHOME=$other_home gpg --batch --list-keys --with-colons someone@example.test | sed -n 's/^fpr:::::::::\([0-9A-F]*\):$/\1/p' | head -n 1)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

mkdir "$work/bin"
cat >"$work/bin/docker" <<'DOCKER'
#!/bin/sh
echo "docker $* WEBSITE_IMAGE=${WEBSITE_IMAGE:-}" >>"$FAKE_LOG"
case "$*" in
"service inspect"*) echo "${FAKE_UPDATE_STATE:-completed}" ;;
esac
exit 0
DOCKER
cat >"$work/bin/cosign" <<'COSIGN'
#!/bin/sh
echo "cosign $*" >>"$FAKE_LOG"
case "$*" in *--new-bundle-format=true*) ;; *) echo "Error: no signatures found" >&2; exit 1 ;; esac
[ "${FAKE_COSIGN:-ok}" = ok ] || { echo "Error: no matching attestations" >&2; exit 1; }
printf '[{"critical":{"image":{"docker-manifest-digest": "sha256:%s"}}}]\n' "$(printf 'a%.0s' $(seq 64))"
COSIGN
chmod +x "$work/bin/docker" "$work/bin/cosign"
export PATH="$work/bin:$PATH" FAKE_LOG="$work/log"

# A remote with a first commit, and a clone that holds the scripts under test.
git init -q --bare -b main "$work/remote.git"
git clone -q -b main "$work/remote.git" "$work/source" 2>/dev/null || git clone -q "$work/remote.git" "$work/source" 2>/dev/null
git -C "$work/source" checkout -q -B main
cd "$work/source"
git config user.email owner@example.test
git config user.name Owner
git config user.signingkey "$owner"
mkdir -p scripts deploy
cp "$root/scripts/update.sh" scripts/
cp "$root/.gitignore" .
printf 'stack\n' >deploy/stack.yaml
printf 'observability\n' >deploy/observability.yaml
git add -A
git commit -q -m 'First' --no-gpg-sign
git push -q origin HEAD:main 2>/dev/null

tag() { # NAME [git tag options]
	name=$1
	shift
	git tag "$@" "$name" -m "$name" 2>/dev/null
	git push -q origin "refs/tags/$name" 2>/dev/null
}

site=$work/site
git clone -q -b main "$work/remote.git" "$site" 2>/dev/null
cat >"$site/deploy/.env" <<ENV
WEBSITE_STACK=website
WEBSITE_SIGNING_FINGERPRINT=$owner
ENV
# deploy/.env and .deployed are ignored by the .gitignore of the repository, as on the server.

failures=0
expect() {
	label=$1
	shift
	if "$@"; then echo "ok   $label"; else echo "FAIL $label"; failures=$((failures + 1)); fi
}
update() { (cd "$site" && ./scripts/update.sh "$@"); }
reset() { : >"$FAKE_LOG"; rm -f "$site/.deployed"; }
deployed() { grep -q 'docker stack deploy' "$FAKE_LOG"; }

reset
update >"$work/out" 2>&1 || true
expect 'no release: nothing to do' grep -q 'No release yet' "$work/out"

tag v0.1.0 --sign
tag v0.2.0-rc.1 --sign
tag v0.1.5 -a
reset
update >"$work/out" 2>&1 && status=0 || status=$?
expect 'an unsigned tag is refused' test "$status" = 1
expect 'an unsigned tag is not deployed' sh -c "! grep -q 'docker stack deploy' '$FAKE_LOG'"
expect 'the prerelease was ignored, the unsigned tag is the latest' grep -q 'v0.1.5' "$work/out"

git push -q origin ":refs/tags/v0.1.5" 2>/dev/null
git tag -d v0.1.5 >/dev/null
(cd "$site" && git tag -d v0.1.5 >/dev/null)
reset
update --check >"$work/out" 2>&1 && status=0 || status=$?
expect '--check tells a release is waiting' test "$status" = 10
expect '--check deploys nothing' sh -c "! grep -q 'docker stack deploy' '$FAKE_LOG'"

reset
update >"$work/out" 2>&1 && status=0 || status=$?
expect 'a signed tag with a signed image is deployed' test "$status" = 0
expect 'the image is deployed by its verified digest' grep -q "WEBSITE_IMAGE=ghcr.io/girdra/website@sha256:a" "$FAKE_LOG"
expect 'the identity of the release workflow is verified' grep -q 'certificate-identity https://github.com/Girdra/website/.github/workflows/release.yml@refs/tags/v0.1.0' "$FAKE_LOG"
expect 'the observability stack is left out by default' sh -c "! grep -q 'observability.yaml' '$FAKE_LOG'"
expect 'the version is recorded' grep -qx '0.1.0' "$site/.deployed"

: >"$FAKE_LOG"
update >"$work/out" 2>&1
expect 'an up to date site is left alone' sh -c "grep -q 'up to date' '$work/out' && ! grep -q 'docker stack deploy' '$FAKE_LOG'"

tag v0.3.0 -a
reset
printf '0.1.0\n' >"$site/.deployed"
update >"$work/out" 2>&1 && status=0 || status=$?
expect 'a newer unsigned tag is refused' test "$status" = 1
expect 'the version recorded stays' grep -qx '0.1.0' "$site/.deployed"
git push -q origin ":refs/tags/v0.3.0" 2>/dev/null
git tag -d v0.3.0 >/dev/null

# A tag signed by another key is refused.
git config user.signingkey "$other"
(GNUPGHOME=$other_home git tag -s v0.4.0 -m v0.4.0 2>/dev/null)
git push -q origin refs/tags/v0.4.0 2>/dev/null
git config user.signingkey "$owner"
reset
# The keyring of the server only knows the owner: import the other key to prove that the fingerprint is what counts.
GNUPGHOME=$other_home gpg --batch --export >"$work/other.pub"
gpg --batch --quiet --import "$work/other.pub" 2>/dev/null
update >"$work/out" 2>&1 && status=0 || status=$?
expect 'a tag signed by another key is refused' test "$status" = 1
expect 'it says the key is not the expected one' grep -q 'not signed by the expected key\|not valid' "$work/out"
git push -q origin ":refs/tags/v0.4.0" 2>/dev/null
git tag -d v0.4.0 >/dev/null

tag v0.5.0 --sign
reset
(FAKE_COSIGN=fail && export FAKE_COSIGN && update) >"$work/out" 2>&1 && status=0 || status=$?
expect 'an image that cannot be verified is refused' test "$status" = 1
expect 'the reason of cosign is shown' grep -q 'no matching attestations' "$work/out"
expect 'nothing is deployed' sh -c "! grep -q 'docker stack deploy' '$FAKE_LOG'"

reset
(FAKE_UPDATE_STATE=rollback_completed && export FAKE_UPDATE_STATE && update) >"$work/out" 2>&1 && status=0 || status=$?
expect 'a rolled back update fails' test "$status" = 1
expect 'a failed update is not recorded' sh -c "! test -f '$site/.deployed'"

reset
printf 'WEBSITE_OBSERVABILITY=true\nGRAFANA_DOMAIN=g.example.test\n' >>"$site/deploy/.env"
update >"$work/out" 2>&1 || cat "$work/out"
expect 'the observability stack is deployed when asked' grep -q 'deploy/observability.yaml' "$FAKE_LOG"
expect 'the latest stable release wins' grep -qx '0.5.0' "$site/.deployed"

if [ "$failures" -gt 0 ]; then
	echo "$failures check(s) failed." >&2
	exit 1
fi
echo 'All update tests passed.'
