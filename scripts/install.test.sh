#!/bin/sh
# Tests scripts/install.sh with a real PGP key, a fake docker and cosign, and a stub of scripts/update.sh.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

export GNUPGHOME="$work/signer"
mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-generate-key 'Owner <owner@example.test>' ed25519 sign never 2>/dev/null
fpr=$(gpg --batch --list-keys --with-colons owner@example.test | sed -n 's/^fpr:::::::::\([0-9A-F]*\):$/\1/p' | head -n 1)
gpg --batch --export owner@example.test >"$work/owner.pub"
unset GNUPGHOME

mkdir "$work/bin"
cat >"$work/bin/docker" <<'DOCKER'
#!/bin/sh
echo "docker $*" >>"$FAKE_LOG"
case "$*" in
"info"*) echo "${FAKE_SWARM:-inactive}" ;;
"network inspect"*)
	[ "${FAKE_NETWORK:-missing}" = present ] || exit 1
	echo "${FAKE_NET_KIND:-overlay swarm}"
	;;
"service ls"*) printf '%s\n' ${FAKE_SERVICES:-} ;;
"secret inspect"*) [ "${FAKE_SECRET:-missing}" = present ] ;;
esac
DOCKER
printf '#!/bin/sh\nexit 0\n' >"$work/bin/cosign"
chmod +x "$work/bin/docker" "$work/bin/cosign"
export PATH="$work/bin:$PATH" FAKE_LOG="$work/log"

failures=0
expect() {
	label=$1
	shift
	if "$@"; then echo "ok   $label"; else echo "FAIL $label"; failures=$((failures + 1)); fi
}

fresh() { # a copy of the scripts and deploy files, with a stub in place of update.sh
	rm -rf "$work/site"
	mkdir -p "$work/site/scripts" "$work/site/deploy"
	cp "$root/scripts/install.sh" "$work/site/scripts/"
	cp "$root/deploy/traefik.yaml" "$work/site/deploy/"
	printf '#!/bin/sh\necho "update.sh" >>"$FAKE_LOG"\n' >"$work/site/scripts/update.sh"
	chmod +x "$work/site/scripts/"*.sh
	git -C "$work/site" init -q
	: >"$FAKE_LOG"
}
install() { (cd "$work/site" && ./scripts/install.sh "$@"); }
ok_args="--domain site.example.test --fingerprint $fpr --key-file $work/owner.pub"

fresh
install >"$work/out" 2>&1 && status=0 || status=$?
expect 'no domain is refused' test "$status" = 1

install --domain site.example.test --fingerprint "$fpr" --traefik --key-file "$work/owner.pub" >"$work/out" 2>&1 && status=0 || status=$?
expect 'traefik without an address is refused' test "$status" = 1

install --domain 'bad host' --fingerprint "$fpr" >"$work/out" 2>&1 && status=0 || status=$?
expect 'a bad host name is refused' test "$status" = 1

install --domain site.example.test --fingerprint 0000000000000000000000000000000000000000 --key-file "$work/owner.pub" >"$work/out" 2>&1 && status=0 || status=$?
expect 'a key that is not the fingerprint is refused' test "$status" = 1
expect 'nothing was deployed' sh -c "! grep -q 'update.sh' '$FAKE_LOG'"

fresh
install $ok_args >"$work/out" 2>&1 || cat "$work/out"
env=$work/site/deploy/.env
expect 'swarm is started when it is off' grep -q 'docker swarm init' "$FAKE_LOG"
expect 'the network is created' grep -q 'docker network create --driver overlay --attachable edge' "$FAKE_LOG"
expect 'traefik is not deployed by default' sh -c "! grep -q 'deploy/traefik.yaml' '$FAKE_LOG'"
expect 'the settings are written' grep -qx 'WEBSITE_DOMAIN=site.example.test' "$env"
expect 'the fingerprint is pinned' grep -qx "WEBSITE_SIGNING_FINGERPRINT=$fpr" "$env"
expect 'the keyring is the one of the site' grep -qx "GNUPGHOME=$work/site/.gnupg" "$env"
expect 'the settings are private' sh -c "[ \"\$(ls -l '$env' | cut -c1-10)\" = '-rw-------' ]"
expect 'the release is then deployed by update.sh' grep -qx 'update.sh' "$FAKE_LOG"

: >"$FAKE_LOG"
printf 'WEBSITE_DOMAIN=kept.example.test\n' >"$env"
(export FAKE_SWARM=active FAKE_NETWORK=present; install $ok_args) >"$work/out" 2>&1 || cat "$work/out"
expect 'swarm already active is left alone' sh -c "! grep -q 'docker swarm init' '$FAKE_LOG'"
expect 'an existing network is left alone' sh -c "! grep -q 'docker network create' '$FAKE_LOG'"
expect 'existing settings are kept' grep -qx 'WEBSITE_DOMAIN=kept.example.test' "$env"

# A Traefik and a network that already exist.
fresh
(export FAKE_SWARM=active FAKE_NETWORK=present FAKE_SERVICES='traefik:v3.1 nginx:1'; install $ok_args --network proxy --cert-resolver letsencrypt) >"$work/out" 2>&1 || cat "$work/out"
expect 'an existing traefik is not deployed again' sh -c "! grep -q 'traefik.yaml' '$FAKE_LOG'"
expect 'the existing network is reused' sh -c "! grep -q 'docker network create' '$FAKE_LOG' && grep -q 'reused' '$work/out'"
expect 'its name and resolver are written' sh -c "grep -qx 'WEBSITE_TRAEFIK_NETWORK=proxy' '$work/site/deploy/.env' && grep -qx 'WEBSITE_TRAEFIK_CERT_RESOLVER=letsencrypt' '$work/site/deploy/.env'"
expect 'the site is then deployed' grep -qx 'update.sh' "$FAKE_LOG"

fresh
(export FAKE_SWARM=active FAKE_NETWORK=present FAKE_SERVICES='traefik:v3.1'; install $ok_args --traefik --acme-email admin@example.test) >"$work/out" 2>&1 && status=0 || status=$?
expect '--traefik is refused when one already runs' test "$status" = 1
expect 'nothing is changed' sh -c "! grep -q 'traefik.yaml\|update.sh' '$FAKE_LOG'"

fresh
(export FAKE_SWARM=active FAKE_NETWORK=present FAKE_NET_KIND='bridge local'; install $ok_args) >"$work/out" 2>&1 && status=0 || status=$?
expect 'a network that is not an overlay one is refused' test "$status" = 1

fresh
(export FAKE_SWARM=active FAKE_NETWORK=present; install $ok_args) >"$work/out" 2>&1
expect 'a missing traefik is a warning, not an error' grep -q 'no Traefik service found' "$work/out"

fresh
install $ok_args --traefik --acme-email admin@example.test --observability --grafana-domain grafana.example.test >"$work/out" 2>&1 || cat "$work/out"
expect 'traefik is deployed when asked' grep -q 'docker stack deploy --detach=false -c deploy/traefik.yaml traefik' "$FAKE_LOG"
expect 'the grafana secret is created' grep -q 'docker secret create grafana_admin_password' "$FAKE_LOG"
expect 'observability is written in the settings' grep -qx 'GRAFANA_DOMAIN=grafana.example.test' "$work/site/deploy/.env"

if [ "$failures" -gt 0 ]; then
	echo "$failures check(s) failed." >&2
	exit 1
fi
echo 'All install tests passed.'
