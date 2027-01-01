# Deployment

The server deploys the website by itself. GitHub holds no key, no password and no address of the server, and nothing in
GitHub can reach it: a compromised workflow, pull request or repository cannot deploy anything.

```mermaid
flowchart LR
  owner["Owner: signed tag"] --> ci["Release workflow (owner approves)"]
  ci --> registry["ghcr.io: signed image"]
  server["Server: timer"] -- "fetches tags" --> owner
  server -- "pulls" --> registry
```

## What happens

1. The owner runs `just release v1.2.3`: it signs the tag with their PGP key and pushes it.
2. The `release` workflow starts and waits until the owner approves it in GitHub. It builds the image for `linux/amd64`
   and `linux/arm64`, pushes it to `ghcr.io/girdra/website` and signs it with cosign (keyless: the signature names the
   workflow and the tag that made it).
3. On the server, a systemd timer runs `scripts/update.sh` every 15 minutes. It fetches the tags and takes the highest
   stable version. If that is newer than the one deployed, it checks two things:
   - the tag is signed by the key of the fingerprint in `WEBSITE_SIGNING_FINGERPRINT` (`git verify-tag`);
   - the image is signed by the release workflow of this repository for that tag (`cosign verify`).
4. Only then does it check out the tag and run `docker stack deploy`, with the image **by the digest that cosign
   verified**, so that a moved tag changes nothing. Swarm starts the new task before it stops the old one, and goes back
   to the previous image if the new one does not stay healthy.

A release that fails a check is ignored and the script exits with an error, which `systemctl --failed` shows. Nothing is
deployed from a branch or a pull request.

## What the trust rests on

- **The PGP key of the owner.** Whoever can sign a tag with it can deploy. Keep it on a hardware key if you can.
- **The fingerprint on the server.** It is written in `deploy/.env` on the server, never taken from this repository.
  Check it against another channel when you write it.
- **The updater is not a sandbox.** Its user must run `docker`, which is root on the host. The protection comes from the
  two checks above, not from the privileges of the user. Keep the clone for the updater alone, with no other use and no
  other remote.

## Install on a server

The default is Docker Swarm with Traefik: the stack carries Traefik labels and joins the overlay network `edge`. You need
a Linux server with Docker, `git`, `gpg`, `openssl` and [cosign](https://docs.sigstore.dev/cosign/), and ports 80 and 443
open. The DNS record of the site must point to the server before Traefik asks Let's Encrypt for a certificate.

Create a user for the deployment and a clone that nothing else uses:

```sh
sudo useradd --system --create-home --home-dir /var/lib/website-updater --shell /usr/sbin/nologin website-updater
sudo usermod -aG docker website-updater
sudo git clone https://github.com/Girdra/website.git /opt/website
sudo chown -R website-updater: /opt/website
```

Get the public key of the signer and its fingerprint from a channel you trust, for example
`https://github.com/<maintainer>.gpg`, and compare the fingerprint with the one the maintainer publishes elsewhere. Then
run the installer as that user, in the clone:

```sh
cd /opt/website
sudo -u website-updater ./scripts/install.sh \
  --domain example.org \
  --fingerprint <40 characters> --key-file signer.asc \
  --traefik --acme-email admin@example.org
```

The installer:

1. starts Swarm if it is off, and creates the overlay network `edge` if it is missing;
2. with `--traefik`, deploys [`deploy/traefik.yaml`](https://github.com/Girdra/website/blob/main/deploy/traefik.yaml)
   (HTTPS with Let's Encrypt). Leave the option out if a Traefik already runs on the network `edge`;
3. imports the key into a keyring of its own and pins the fingerprint in `deploy/.env`;
4. runs `scripts/update.sh`, which deploys the latest release **only if** its tag and image signatures are valid.

### With a Traefik that already runs

Leave out `--traefik`: the installer then touches neither Traefik nor its configuration. It reuses the overlay network if
it exists, and refuses one that is not an overlay network of the Swarm. Name the network and the certificate resolver of
your Traefik if they are not `edge` and `acme`:

```sh
sudo -u website-updater ./scripts/install.sh \
  --domain example.org --fingerprint <40 characters> --key-file signer.asc \
  --network proxy --cert-resolver letsencrypt
```

The site only needs what `deploy/stack.yaml` carries: Traefik labels for the router, the `websecure` entry point and the
resolver. Asking for `--traefik` on a Swarm that already runs one is refused, so that two Traefik never fight for
ports 80 and 443.

It never overwrites `deploy/.env`: edit that file to change a setting (see
[`deploy/.env.example`](https://github.com/Girdra/website/blob/main/deploy/.env.example)). Run it again to add an option,
such as `--observability --grafana-domain grafana.example.org`.

To follow the new releases, start the timer:

```sh
sudo cp /opt/website/deploy/systemd/website-update.* /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now website-update.timer
journalctl -u website-update.service --since today
```

Traefik reads the labels through the Docker socket, which gives it the power of the Docker API even when it is mounted
read-only. On a server with other services, prefer a socket proxy in front of it, or the Traefik you already run.

### The observability stack

Run the installer with `--observability --grafana-domain <host>`, or set `WEBSITE_OBSERVABILITY=true` and `GRAFANA_DOMAIN`
in `deploy/.env` and create the admin password of Grafana once. Nothing can use it: the login form is off. Grafana
still needs one.

```sh
openssl rand -hex 32 | docker secret create grafana_admin_password -
```

See [Observability](observability.md) for what is measured and what the public can read.

## Set up GitHub

These settings are not in a file, so check them when you create the repository:

- **Environment `release`:** required reviewer, the owner. The release workflow does not start until they approve.
- **Actions, Fork pull request workflows:** require approval for all outside collaborators.
- **Ruleset of `main`:** a pull request is required, squash only, with the check `quality`.
- **Secrets:** none. The release workflow uses the token of the run only.

## Go back

Swarm goes back by itself when an update fails. To go back to an earlier release by hand, deploy it with the digest that
was recorded in its GitHub release:

```sh
cd /opt/website
git checkout --detach v1.2.2
WEBSITE_IMAGE=ghcr.io/girdra/website@sha256:... docker stack deploy --detach=false -c deploy/stack.yaml website
echo 1.2.2 > .deployed
```

Then publish a fixed release: the updater only goes forward.
