#!/bin/sh
# Prepares a server for the website on Docker Swarm with Traefik, then deploys the latest verified release.
#   scripts/install.sh --domain example.org --fingerprint FPR --key-file signer.asc [options]
#
#   --domain HOST          public host name of the site (required)
#   --fingerprint FPR      fingerprint of the PGP key that signs the releases (required)
#   --key-file FILE        public key of that signer, imported into a keyring of its own (required the first time)
#   --traefik              deploy Traefik too (HTTPS with Let's Encrypt). Without it, a Traefik must already run
#   --acme-email ADDRESS   address for Let's Encrypt (required with --traefik)
#   --observability        also deploy the collector, Prometheus and the public Grafana
#   --grafana-domain HOST  host name of the Grafana (required with --observability)
#   --stack NAME           name of the stack (default: website)
#   --network NAME         overlay network shared with Traefik (default: edge). An existing one is reused
#   --cert-resolver NAME   certificate resolver of your Traefik (default: acme)
#
# With a Traefik that already runs, leave out --traefik: it is not touched. Give --network and --cert-resolver if
# yours are named differently.
#
# It changes the server only as listed: it starts Swarm when it is off, creates the overlay network `edge` when it is
# missing, writes deploy/.env, and then runs scripts/update.sh, which deploys the release only if its signatures are
# valid. Run it again to change an option: it never overwrites a file without saying so.
set -eu

fail() {
	echo "$1" >&2
	exit 1
}

domain= fingerprint= keyfile= traefik= email= observability= grafana= stack=website network=edge resolver=acme
while [ "$#" -gt 0 ]; do
	case "$1" in
	--domain | --fingerprint | --key-file | --acme-email | --grafana-domain | --stack | --network | --cert-resolver)
		[ "$#" -ge 2 ] || fail "$1 needs a value."
		case "$1" in
		--domain) domain=$2 ;;
		--fingerprint) fingerprint=$2 ;;
		--key-file) keyfile=$2 ;;
		--acme-email) email=$2 ;;
		--grafana-domain) grafana=$2 ;;
		--stack) stack=$2 ;;
		--network) network=$2 ;;
		--cert-resolver) resolver=$2 ;;
		esac
		shift
		;;
	--traefik) traefik=1 ;;
	--observability) observability=1 ;;
	*) fail "Unknown option: $1. Read the top of scripts/install.sh." ;;
	esac
	shift
done

[ -n "$domain" ] || fail '--domain is required.'
[ -n "$fingerprint" ] || fail '--fingerprint is required.'
[ -z "$traefik" ] || [ -n "$email" ] || fail '--acme-email is required with --traefik.'
[ -z "$observability" ] || [ -n "$grafana" ] || fail '--grafana-domain is required with --observability.'
printf '%s' "$domain" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$' || fail "$domain is not a host name."
[ -z "$grafana" ] || printf '%s' "$grafana" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$' || fail "$grafana is not a host name."
printf '%s' "$stack" | grep -Eq '^[a-z][a-z0-9-]*$' || fail "$stack is not a valid stack name."
printf '%s' "$network" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9_.-]*$' || fail "$network is not a network name."
printf '%s' "$resolver" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9_.-]*$' || fail "$resolver is not a resolver name."
fingerprint=$(printf '%s' "$fingerprint" | tr -d ' ' | tr '[:lower:]' '[:upper:]')
printf '%s' "$fingerprint" | grep -Eq '^[0-9A-F]{40}$' || fail '--fingerprint must be the 40 hexadecimal characters of the key.'

cd "$(dirname -- "$0")/.."

for tool in docker git gpg cosign; do
	command -v "$tool" >/dev/null 2>&1 || fail "$tool is required and was not found."
done

env_file=${WEBSITE_ENV:-deploy/.env}
gnupg=${WEBSITE_GNUPGHOME:-$PWD/.gnupg}

# 1. Swarm.
if [ "$(docker info --format '{{.Swarm.LocalNodeState}}')" != active ]; then
	echo 'Swarm is off: starting it (docker swarm init).'
	docker swarm init >/dev/null || fail 'docker swarm init failed. On a host with several addresses, run it yourself with --advertise-addr.'
fi

# 2. The network shared with Traefik. An existing one is reused, if it can carry the services of a Swarm.
if docker network inspect "$network" >/dev/null 2>&1; then
	kind=$(docker network inspect --format '{{.Driver}} {{.Scope}}' "$network")
	[ "$kind" = 'overlay swarm' ] || fail "The network $network exists but is '$kind', not an overlay network of the Swarm. Give another --network."
	echo "The network $network exists: reused."
else
	echo "Creating the overlay network $network."
	docker network create --driver overlay --attachable "$network" >/dev/null
fi

# 3. Traefik. Only the one that is asked for is deployed: an existing Traefik is never replaced.
traefik_running=$(docker service ls --format '{{.Image}}' | grep -c '^traefik:' || true)
if [ -n "$traefik" ]; then
	[ "$traefik_running" = 0 ] || fail 'A Traefik already runs on this Swarm: leave out --traefik to use it.'
	echo 'Deploying Traefik.'
	TRAEFIK_ACME_EMAIL=$email WEBSITE_TRAEFIK_NETWORK=$network docker stack deploy --detach=false -c deploy/traefik.yaml traefik
elif [ "$traefik_running" = 0 ]; then
	echo 'Warning: no Traefik service found on this Swarm. The site is not reachable until one serves the network '"$network"'.' >&2
else
	echo 'A Traefik already runs: it is used as it is. Its certificate resolver must be named '"$resolver"' (--cert-resolver).'
fi

# 4. The keyring of the signer: this key and nothing else.
mkdir -p "$gnupg"
chmod 700 "$gnupg"
if [ -n "$keyfile" ]; then
	GNUPGHOME=$gnupg gpg --batch --quiet --import "$keyfile" 2>/dev/null || fail "Cannot import $keyfile."
fi
GNUPGHOME=$gnupg gpg --batch --list-keys --with-colons 2>/dev/null | grep -q "^fpr:::::::::$fingerprint:" ||
	fail "The keyring does not hold the key $fingerprint: give --key-file."

# 5. The settings of this server.
if [ -f "$env_file" ]; then
	echo "$env_file exists: left as it is. Edit it to change the settings."
else
	umask 077
	{
		echo "WEBSITE_STACK=$stack"
		echo "WEBSITE_DOMAIN=$domain"
		echo "WEBSITE_TRAEFIK_NETWORK=$network"
		echo "WEBSITE_TRAEFIK_CERT_RESOLVER=$resolver"
		echo "WEBSITE_SIGNING_FINGERPRINT=$fingerprint"
		echo "GNUPGHOME=$gnupg"
		if [ -n "$observability" ]; then
			echo 'WEBSITE_OBSERVABILITY=true'
			echo "GRAFANA_DOMAIN=$grafana"
		else
			echo 'WEBSITE_OBSERVABILITY=false'
		fi
	} >"$env_file"
	echo "Wrote $env_file."
fi

# 6. The admin password of Grafana, which nothing uses: the login form is off.
if [ -n "$observability" ] && ! docker secret inspect grafana_admin_password >/dev/null 2>&1; then
	echo 'Creating the secret grafana_admin_password.'
	openssl rand -hex 32 | docker secret create grafana_admin_password - >/dev/null
fi

# 7. The first deployment goes through the same checks as every update.
./scripts/update.sh

cat <<MESSAGE

Done. Point the DNS record of $domain to this server.
To follow new releases, install the timer:
  sudo cp deploy/systemd/website-update.* /etc/systemd/system/ && sudo systemctl enable --now website-update.timer
See docs/deployment.md.
MESSAGE
