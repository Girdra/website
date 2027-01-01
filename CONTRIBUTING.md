# Contributing to the Girdra website

Small fixes can go straight to a pull request. For a new page or a change of design, open an issue first.

1. `pnpm install`, then `./scripts/sync-docs.sh` to copy the documentation.
2. Run `./scripts/quality.sh` before you push: it runs the checks of the CI.
3. Everything is in English, and nothing personal or private goes into the repository.

The documentation of Girdra itself is edited in [the Girdra repository](https://github.com/Girdra/girdra). A maintainer
starts the CI of a first contribution.
