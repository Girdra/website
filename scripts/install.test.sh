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
"service ls"*) [ -z "${FAKE_SERVICES:-}" ] || printf '%s\n' "$FAKE_SERVICES" | tr ';' '\n' ;;
"service inspect"*) [ -z "${FAKE_TRAEFIK_ARGS:-}" ] || printf '%s\n' "$FAKE_TRAEFIK_ARGS" | tr ';' '\n' ;;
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
	cp "$root/deploy/traefik.yaml" "$root/deploy/.env.example" "$work/site/deploy/"
	cp "$work/owner.pub" "$work/site/deploy/release-key.asc"
	printf '#!/bin/sh\necho "update.sh GNUPGHOME=$GNUPGHOME" >>"$FAKE_LOG"\n' >"$work/site/scripts/update.sh"
	chmod +x "$work/site/scripts/"*.sh
	: >"$FAKE_LOG"
}
# Writes deploy/.env from the example, with the given KEY=value lines on top of a valid base.
settings() {
	{
		echo "WEBSITE_DOMAIN=site.example.test"
		for line in "$@"; do echo "$line"; done
	} >"$work/site/deploy/.env"
}
install() { (cd "$work/site" && ./scripts/install.sh "$@"); }
run() { # [FAKE_X=y ...]: the fakes for this run only
	(
		for pair in "$@"; do export "${pair?}"; done
		install
	) >"$work/out" 2>&1 && status=0 || status=$?
}

fresh
run; [ "$status" = 0 ] || cat "$work/out"
expect 'no env file is refused' test "$status" = 1
expect 'it says to copy the example' grep -q 'copy deploy/.env.example' "$work/out"

fresh
cp "$work/site/deploy/.env.example" "$work/site/deploy/.env"
run; [ "$status" = 0 ] || cat "$work/out"
expect 'the unedited example is refused' test "$status" = 1

fresh; settings 'WEBSITE_DOMAIN=bad host'; run
expect 'a bad host name is refused' test "$status" = 1

fresh; settings 'WEBSITE_TRAEFIK_DEPLOY=true'; run
expect 'traefik without an address is refused' test "$status" = 1

fresh; settings 'WEBSITE_OBSERVABILITY=true'; run
expect 'observability without a domain is refused' test "$status" = 1

fresh; settings 'WEBSITE_SIGNING_FINGERPRINT=0000000000000000000000000000000000000000'; run
expect 'a key that is not the fingerprint is refused' test "$status" = 1
expect 'nothing was deployed' sh -c "! grep -q 'update.sh' '$FAKE_LOG'"

fresh; settings; run
expect 'no fingerprint: the key of the repository is trusted' grep -q 'Trusting the release key of this repository' "$work/out"
expect 'its fingerprint is pinned in the file' grep -qx "WEBSITE_SIGNING_FINGERPRINT=$fpr" "$work/site/deploy/.env"

fresh; settings "WEBSITE_SIGNING_FINGERPRINT=$fpr" "WEBSITE_SIGNING_KEY_FILE=$work/owner.pub"; run
expect 'an explicit signer is accepted' test "$status" = 0
expect 'an explicit signer is not announced as the default' sh -c "! grep -q 'Trusting the release key' '$work/out'"

fresh; settings; run
expect 'a complete file is accepted' test "$status" = 0
expect 'swarm is started when it is off' grep -q 'docker swarm init' "$FAKE_LOG"
expect 'the network is created' grep -q 'docker network create --driver overlay --attachable edge' "$FAKE_LOG"
expect 'traefik is not deployed by default' sh -c "! grep -q 'deploy/traefik.yaml' '$FAKE_LOG'"
expect 'the release is then deployed by update.sh' grep -q '^update.sh' "$FAKE_LOG"
expect 'the keyring is the one of the site' grep -q "GNUPGHOME=$work/site/.gnupg" "$FAKE_LOG"

fresh; settings 'WEBSITE_TRAEFIK_NETWORK=proxy' 'WEBSITE_TRAEFIK_CERT_RESOLVER=letsencrypt'
run FAKE_SWARM=active FAKE_NETWORK=present 'FAKE_SERVICES=traefik_traefik traefik:v3.1;web_web nginx:1'
expect 'an existing traefik is not deployed again' sh -c "! grep -q 'traefik.yaml' '$FAKE_LOG'"
expect 'swarm already active is left alone' sh -c "! grep -q 'docker swarm init' '$FAKE_LOG'"
expect 'the existing network is reused' sh -c "! grep -q 'docker network create' '$FAKE_LOG' && grep -q 'reused' '$work/out'"
expect 'the site is then deployed' grep -q '^update.sh' "$FAKE_LOG"

fresh; settings 'WEBSITE_TRAEFIK_DEPLOY=true' 'TRAEFIK_ACME_EMAIL=admin@example.test'
run FAKE_SWARM=active FAKE_NETWORK=present 'FAKE_SERVICES=traefik_traefik traefik:v3.1'
expect 'traefik is refused when one already runs' test "$status" = 1
expect 'nothing is changed' sh -c "! grep -q 'traefik.yaml\\|update.sh' '$FAKE_LOG'"

fresh; settings
run FAKE_SWARM=active FAKE_NETWORK=present 'FAKE_NET_KIND=bridge local'
expect 'a network that is not an overlay one is refused' test "$status" = 1

fresh; settings
run FAKE_SWARM=active FAKE_NETWORK=present
expect 'a missing traefik is a warning, not an error' sh -c "test '$status' = 0 && grep -q 'no Traefik service found' '$work/out'"

# The settings of an existing Traefik are read from its arguments and written to the file.
fresh; settings
args='--providers.swarm.network=proxy;--certificatesresolvers.letsencrypt.acme.email=a@b.c;--entrypoints.web.address=:80;--entrypoints.secure.address=:443'
run FAKE_SWARM=active FAKE_NETWORK=present 'FAKE_SERVICES=traefik_traefik traefik:v3.1' "FAKE_TRAEFIK_ARGS=$args"
expect 'the network of the traefik is found' grep -qx 'WEBSITE_TRAEFIK_NETWORK=proxy' "$work/site/deploy/.env"
expect 'its certificate resolver is found' grep -qx 'WEBSITE_TRAEFIK_CERT_RESOLVER=letsencrypt' "$work/site/deploy/.env"
expect 'its entry point on 443 is found' grep -qx 'WEBSITE_TRAEFIK_ENTRYPOINT=secure' "$work/site/deploy/.env"
expect 'the site then joins that network' grep -q 'docker network inspect' "$FAKE_LOG"

fresh; settings 'WEBSITE_TRAEFIK_NETWORK=mine'
run FAKE_SWARM=active FAKE_NETWORK=present 'FAKE_SERVICES=traefik_traefik traefik:v3.1' "FAKE_TRAEFIK_ARGS=$args"
expect 'a value set in the file wins over the detected one' grep -qx 'WEBSITE_TRAEFIK_NETWORK=mine' "$work/site/deploy/.env"
expect 'the others are still detected' grep -qx 'WEBSITE_TRAEFIK_CERT_RESOLVER=letsencrypt' "$work/site/deploy/.env"

fresh; settings
run FAKE_SWARM=active FAKE_NETWORK=present 'FAKE_SERVICES=traefik_traefik traefik:v3.1' 'FAKE_TRAEFIK_ARGS=--configfile=/traefik.yml'
expect 'a traefik configured by a file gets the fallbacks and a notice' sh -c "test '$status' = 0 && grep -q 'configured by a file' '$work/out'"

fresh; settings 'WEBSITE_TRAEFIK_DEPLOY=true' 'TRAEFIK_ACME_EMAIL=admin@example.test' 'WEBSITE_OBSERVABILITY=true' 'GRAFANA_DOMAIN=grafana.site.example.test'
run; [ "$status" = 0 ] || cat "$work/out"
expect 'traefik is deployed when asked' grep -q 'docker stack deploy --detach=false -c deploy/traefik.yaml traefik' "$FAKE_LOG"
expect 'the grafana secret is created' grep -q 'docker secret create grafana_admin_password' "$FAKE_LOG"

fresh; settings 'WEBSITE_OBSERVABILITY=true' 'GRAFANA_DOMAIN=grafana.site.example.test'
run FAKE_SECRET=present
expect 'an existing grafana secret is kept' sh -c "! grep -q 'docker secret create' '$FAKE_LOG'"

if [ "$failures" -gt 0 ]; then
	echo "$failures check(s) failed." >&2
	exit 1
fi
echo 'All install tests passed.'
