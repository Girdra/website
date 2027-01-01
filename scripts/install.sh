#!/bin/sh
# Deploys everything from one file: copy deploy/.env.example to deploy/.env, adjust the values, run this script.
#   scripts/install.sh
#
# Only the host name is needed. The rest is found or made: the network, certificate resolver and entry point of the
# Traefik that already runs, the public key of the signer (deploy/release-key.asc) and its fingerprint, the secret of
# Grafana. What it finds is written back into the file, so that the later updates use the same values.
#
# It changes the server only as listed: it starts Swarm when it is off, creates the overlay network when it is missing,
# deploys Traefik when WEBSITE_TRAEFIK_DEPLOY=true, imports the key of the signer into a keyring of its own, creates the
# secret of Grafana when the observability stack is on, and then runs scripts/update.sh, which deploys the latest release
# only if its signatures are valid. It can run again after a change of the file. See docs/deployment.md.
set -eu

fail() {
	echo "$1" >&2
	exit 1
}

[ "$#" = 0 ] || fail 'Usage: scripts/install.sh (it reads deploy/.env, or the file named by WEBSITE_ENV)'

cd "$(dirname -- "$0")/.."

env_file=${WEBSITE_ENV:-deploy/.env}
[ -f "$env_file" ] || fail "$env_file not found: copy deploy/.env.example to $env_file and adjust the values."
set -a
# shellcheck disable=SC1090
. "$env_file"
set +a

domain=${WEBSITE_DOMAIN:-}
stack=${WEBSITE_STACK:-website}
network=${WEBSITE_TRAEFIK_NETWORK:-}
resolver=${WEBSITE_TRAEFIK_CERT_RESOLVER:-}
entrypoint=${WEBSITE_TRAEFIK_ENTRYPOINT:-}
traefik=${WEBSITE_TRAEFIK_DEPLOY:-false}
email=${TRAEFIK_ACME_EMAIL:-}
keyfile=${WEBSITE_SIGNING_KEY_FILE:-deploy/release-key.asc}
observability=${WEBSITE_OBSERVABILITY:-false}
grafana=${GRAFANA_DOMAIN:-}
gnupg=${GNUPGHOME:-$PWD/.gnupg}

# Writes KEY=value into the env file: replaces the line of the key, or adds one.
setting() {
	if grep -q "^$1=" "$env_file"; then
		sed "s|^$1=.*|$1=$2|" "$env_file" >"$env_file.new"
	else
		{ cat "$env_file"; echo "$1=$2"; } >"$env_file.new"
	fi
	cat "$env_file.new" >"$env_file"
	rm -f "$env_file.new"
}

host_name='^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$'
name='^[A-Za-z0-9][A-Za-z0-9_.-]*$'
[ -n "$domain" ] || fail "WEBSITE_DOMAIN is not set in $env_file."
printf '%s' "$domain" | grep -Eq "$host_name" || fail "WEBSITE_DOMAIN '$domain' is not a host name."
[ "$domain" != example.test ] || fail "WEBSITE_DOMAIN is still the example of $env_file."
printf '%s' "$stack" | grep -Eq '^[a-z][a-z0-9-]*$' || fail "WEBSITE_STACK '$stack' is not a valid stack name."
for pair in "$network:WEBSITE_TRAEFIK_NETWORK" "$resolver:WEBSITE_TRAEFIK_CERT_RESOLVER" "$entrypoint:WEBSITE_TRAEFIK_ENTRYPOINT"; do
	[ -z "${pair%%:*}" ] || printf '%s' "${pair%%:*}" | grep -Eq "$name" || fail "${pair#*:} '${pair%%:*}' is not a valid name."
done
case "$traefik" in true | false) ;; *) fail 'WEBSITE_TRAEFIK_DEPLOY must be true or false.' ;; esac
case "$observability" in true | false) ;; *) fail 'WEBSITE_OBSERVABILITY must be true or false.' ;; esac
[ "$traefik" = false ] || [ -n "$email" ] || fail 'TRAEFIK_ACME_EMAIL is required when WEBSITE_TRAEFIK_DEPLOY=true.'
if [ "$observability" = true ]; then
	[ -n "$grafana" ] || fail 'GRAFANA_DOMAIN is required when WEBSITE_OBSERVABILITY=true.'
	printf '%s' "$grafana" | grep -Eq "$host_name" || fail "GRAFANA_DOMAIN '$grafana' is not a host name."
	[ "$grafana" != grafana.example.test ] || fail "GRAFANA_DOMAIN is still the example of $env_file."
fi
fingerprint=$(printf '%s' "${WEBSITE_SIGNING_FINGERPRINT:-}" | tr -d ' ' | tr '[:lower:]' '[:upper:]')

for tool in docker git gpg cosign; do
	command -v "$tool" >/dev/null 2>&1 || fail "$tool is required and was not found."
done
[ "$observability" = false ] || command -v openssl >/dev/null 2>&1 || fail 'openssl is required and was not found.'

# The signer. Without a fingerprint in the file, the key of this repository is the one to trust, and its fingerprint is
# pinned in the file from now on: a later change of the repository cannot change who may sign a release.
if [ -z "$fingerprint" ]; then
	[ -f "$keyfile" ] || fail "No WEBSITE_SIGNING_FINGERPRINT in $env_file and no key file $keyfile to take it from."
	fingerprint=$(gpg --batch --show-keys --with-colons "$keyfile" 2>/dev/null | sed -n 's/^fpr:::::::::\([0-9A-F]\{40\}\):$/\1/p' | head -n 1)
	[ -n "$fingerprint" ] || fail "Cannot read a key in $keyfile."
	echo "Trusting the release key of this repository: $fingerprint"
	echo "To trust another signer, set WEBSITE_SIGNING_FINGERPRINT and WEBSITE_SIGNING_KEY_FILE in $env_file before the first run."
	setting WEBSITE_SIGNING_FINGERPRINT "$fingerprint"
fi
printf '%s' "$fingerprint" | grep -Eq '^[0-9A-F]{40}$' || fail "WEBSITE_SIGNING_FINGERPRINT in $env_file must be the 40 hexadecimal characters of the key."

# The Traefik that runs: its network, certificate resolver and entry point are read from its arguments.
services=$(docker service ls --format '{{.Name}} {{.Image}}')
traefik_service=$(printf '%s\n' "$services" | awk '$2 ~ /(^|\/)traefik:/ { print $1; exit }')
if [ -n "$traefik_service" ]; then
	args=$(docker service inspect "$traefik_service" --format '{{range .Spec.TaskTemplate.ContainerSpec.Args}}{{println .}}{{end}}')
	found_network=$(printf '%s\n' "$args" | sed -n -E 's/^--providers\.(swarm|docker)\.network=//p' | head -n 1)
	found_resolver=$(printf '%s\n' "$args" | sed -n 's/^--certificatesresolvers\.\([^.]*\)\..*/\1/p' | head -n 1)
	found_entrypoint=$(printf '%s\n' "$args" | sed -n 's/^--entrypoints\.\([^.]*\)\.address=.*:443$/\1/p' | head -n 1)
	for pair in network:WEBSITE_TRAEFIK_NETWORK resolver:WEBSITE_TRAEFIK_CERT_RESOLVER entrypoint:WEBSITE_TRAEFIK_ENTRYPOINT; do
		kind=${pair%%:*}
		key=${pair#*:}
		eval "current=\$$kind found=\$found_$kind"
		if [ -z "$current" ] && [ -n "$found" ]; then
			eval "$kind=\$found"
			echo "Traefik $traefik_service: $kind $found (written to $env_file)."
			setting "$key" "$found"
		fi
	done
fi
[ -n "$network" ] || network=edge
[ -n "$resolver" ] || resolver=acme
[ -n "$entrypoint" ] || entrypoint=websecure
for pair in "$network:WEBSITE_TRAEFIK_NETWORK" "$resolver:WEBSITE_TRAEFIK_CERT_RESOLVER" "$entrypoint:WEBSITE_TRAEFIK_ENTRYPOINT"; do
	printf '%s' "${pair%%:*}" | grep -Eq "$name" || fail "${pair#*:} '${pair%%:*}' is not a valid name."
done
[ -z "$traefik_service" ] || [ -n "$found_network$found_resolver$found_entrypoint" ] ||
	echo "Traefik $traefik_service is configured by a file: using network $network, resolver $resolver, entry point $entrypoint. Set them in $env_file if they differ."
# 1. Swarm.
if [ "$(docker info --format '{{.Swarm.LocalNodeState}}')" != active ]; then
	echo 'Swarm is off: starting it (docker swarm init).'
	docker swarm init >/dev/null || fail 'docker swarm init failed. On a host with several addresses, run it yourself with --advertise-addr.'
fi

# 2. The network shared with Traefik. An existing one is reused, if it can carry the services of a Swarm.
if docker network inspect "$network" >/dev/null 2>&1; then
	kind=$(docker network inspect --format '{{.Driver}} {{.Scope}}' "$network")
	[ "$kind" = 'overlay swarm' ] || fail "The network $network exists but is '$kind', not an overlay network of the Swarm. Use another WEBSITE_TRAEFIK_NETWORK."
	echo "The network $network exists: reused."
else
	echo "Creating the overlay network $network."
	docker network create --driver overlay --attachable "$network" >/dev/null
fi

# 3. Traefik. Only the one that is asked for is deployed: an existing Traefik is never replaced.
traefik_running=0
[ -z "$traefik_service" ] || traefik_running=1
if [ "$traefik" = true ]; then
	[ "$traefik_running" = 0 ] || fail 'A Traefik already runs on this Swarm: set WEBSITE_TRAEFIK_DEPLOY=false to use it.'
	echo 'Deploying Traefik.'
	TRAEFIK_ACME_EMAIL=$email WEBSITE_TRAEFIK_NETWORK=$network docker stack deploy --detach=false -c deploy/traefik.yaml traefik
elif [ "$traefik_running" = 0 ]; then
	echo "Warning: no Traefik service found on this Swarm. The site is not reachable until one serves the network $network." >&2
else
	echo "A Traefik already runs: it is used as it is. Its certificate resolver must be named $resolver."
fi

# 4. The keyring of the signer: this key and nothing else.
mkdir -p "$gnupg"
chmod 700 "$gnupg"
if [ -f "$keyfile" ]; then
	GNUPGHOME=$gnupg gpg --batch --quiet --import "$keyfile" 2>/dev/null || fail "Cannot import $keyfile."
elif [ -n "${WEBSITE_SIGNING_KEY_FILE:-}" ]; then
	fail "WEBSITE_SIGNING_KEY_FILE '$keyfile' does not exist."
fi
GNUPGHOME=$gnupg gpg --batch --list-keys --with-colons 2>/dev/null | grep -q "^fpr:::::::::$fingerprint:" ||
	fail "The key file $keyfile does not hold the key $fingerprint: set WEBSITE_SIGNING_KEY_FILE to the public key of that signer."

# 5. The admin password of Grafana, which nothing uses: the login form is off.
if [ "$observability" = true ] && ! docker secret inspect grafana_admin_password >/dev/null 2>&1; then
	echo 'Creating the secret grafana_admin_password.'
	openssl rand -hex 32 | docker secret create grafana_admin_password - >/dev/null
fi

# 6. The first deployment goes through the same checks as every update. update.sh reads the same file.
GNUPGHOME=$gnupg ./scripts/update.sh

cat <<MESSAGE

Done. Point the DNS record of $domain to this server, if it is not done yet.
To follow new releases, install the timer:
  sudo cp deploy/systemd/website-update.* /etc/systemd/system/ && sudo systemctl enable --now website-update.timer
See docs/deployment.md.
MESSAGE
