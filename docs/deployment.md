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
copy the example settings, adjust them and run the installer, as that user, in the clone:

```sh
cd /opt/website
sudo -u website-updater cp deploy/.env.example deploy/.env
sudo -u website-updater editor deploy/.env            # the host name, the fingerprint, the key file, Traefik...
sudo -u website-updater ./scripts/install.sh
```

`deploy/.env` holds every setting, and is the only thing to edit. The main ones:

| Setting | Meaning |
| --- | --- |
| `WEBSITE_DOMAIN` | Public host name. Its DNS record must point to the server. |
| `WEBSITE_SIGNING_FINGERPRINT`, `WEBSITE_SIGNING_KEY_FILE` | Fingerprint of the key that signs the releases, and the file of its public key. |
| `WEBSITE_TRAEFIK_NETWORK`, `WEBSITE_TRAEFIK_CERT_RESOLVER` | Network and resolver of Traefik (`edge` and `acme`). |
| `WEBSITE_TRAEFIK_DEPLOY`, `TRAEFIK_ACME_EMAIL` | `true` deploys a Traefik too, with Let's Encrypt. |
| `WEBSITE_OBSERVABILITY`, `GRAFANA_DOMAIN` | `true` also deploys the [observability stack](#the-observability-stack). |

The installer refuses the unedited example, and then:

1. starts Swarm if it is off, and creates the overlay network if it is missing;
2. deploys [`deploy/traefik.yaml`](https://github.com/Girdra/website/blob/main/deploy/traefik.yaml) if
   `WEBSITE_TRAEFIK_DEPLOY=true` (HTTPS with Let's Encrypt);
3. imports the key into a keyring of its own, and checks that it holds the fingerprint;
4. creates the secret of Grafana if the observability stack is on;
5. runs `scripts/update.sh`, which deploys the latest release **only if** its tag and image signatures are valid.

To change a setting, edit `deploy/.env` and run `./scripts/install.sh` again: it reconciles the server with the file.
`scripts/update.sh`, run later by the timer, reads the same file.

### With a Traefik that already runs

Keep `WEBSITE_TRAEFIK_DEPLOY=false`: the installer then touches neither Traefik nor its configuration. It reuses the
overlay network if it exists, and refuses one that is not an overlay network of the Swarm. Set the network and the
certificate resolver of your Traefik in `deploy/.env` if they are not `edge` and `acme`:

```sh
WEBSITE_TRAEFIK_NETWORK=proxy
WEBSITE_TRAEFIK_CERT_RESOLVER=letsencrypt
```

The site only needs what `deploy/stack.yaml` carries: Traefik labels for the router, the `websecure` entry point and the
resolver. `WEBSITE_TRAEFIK_DEPLOY=true` on a Swarm that already runs a Traefik is refused, so that two of them never
fight for ports 80 and 443.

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

Set `WEBSITE_OBSERVABILITY=true` and `GRAFANA_DOMAIN` in `deploy/.env` and run `./scripts/install.sh` again. It creates the
admin password of Grafana as a Docker secret. Nothing can use it: the login form is off, but Grafana needs one.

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
