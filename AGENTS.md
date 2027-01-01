# Working on the Girdra website

The site of [girdra.com](https://girdra.com): an Astro and Starlight site of static files. Read [the README](README.md) and
[the architecture](docs/architecture.md) first.

## Repository

- Public repository of the Girdra organization, licence AGPL-3.0. Check the licence of every new dependency.
- Everything is in English: code, comments, documentation, commit messages.
- Nothing personal or tied to one installation: no private domain, name, e-mail, host path or secret.
  `scripts/check-private-references.sh` runs in `./scripts/quality.sh` and in the CI.
- The documentation of Girdra is not edited here. Change it in the Girdra repository, then bump `docs-ref`.
- The content of a page goes through the content source (`src/content-source`), never through a direct file read.

## Commits and pull requests

Work is followed on cards, in a private tracker. A card has a number, such as `GIR-123`.

- One card per commit. Name the card in the **description** of the commit, as a last line `Refs GIR-123`.
- Always name the card in the body of a pull request, as a last line `Refs GIR-123`.
- Never name a card in the commit title, the code or the documentation.
- Never merge, tag or deploy without an explicit request from the owner.

## Validation

`./scripts/quality.sh` runs the checks of the CI: run it before each push.
