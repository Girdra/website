# Girdra website

The source of [girdra.com](https://girdra.com): what Girdra is, where to get it, and its documentation.

- [Astro](https://astro.build) with [Starlight](https://starlight.astro.build): the site is static files.
- The documentation is not written here. `scripts/sync-docs.sh` copies the `docs/` folder of a release of
  [Girdra](https://github.com/Girdra/girdra) (the tag in `docs-ref`), so that the site follows each release.
- The content of the pages goes through a [content source](src/content-source/source.ts), so that a CMS can replace the
  folder of Markdown files without touching a page. See [the architecture](docs/architecture.md).

## Work on the site

```sh
pnpm install
./scripts/sync-docs.sh   # copies the documentation of the release in docs-ref
pnpm dev                 # http://localhost:4321
./scripts/quality.sh     # what the CI runs: private references, script tests, build, types, tests
```

To follow a new release of Girdra, run `./scripts/sync-docs.sh --latest` and commit the new `docs-ref`.

## Documentation

- [Architecture](docs/architecture.md): content, observability, deployment.
- [Design](docs/design.md): the charter shared with the app, and where its tokens live.
- [Observability](docs/observability.md): what is measured, the public Grafana.
- [Deployment](docs/deployment.md): install on Swarm with Traefik, signed releases, the server that deploys itself, the GitHub settings.

## Licence

[AGPL-3.0](LICENSE)
