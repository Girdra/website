# Architecture

## Content

The site is built once into static files (`dist/`). A page never reads a file itself: it reads a collection of
Astro, and a collection is filled by a [content source](../src/content-source/source.ts), an interface with one method,
`list()`. Today the source of the `features` collection is a folder of Markdown files (`filesSource`). A CMS will
implement the same interface and replace that line of `src/content.config.ts`; no page changes.

The documentation is the exception: it is copied from a release of Girdra by `scripts/sync-docs.sh` and read by
Starlight, because its single source must stay in the Girdra repository.

## Container

The `Dockerfile` builds the site, then serves `dist/` with an unprivileged nginx (port 8080). The access log is one JSON
line per request, with a bounded `section` and the status, and nothing that identifies a visitor.
[Observability](observability.md) uses that log.

## Release and deployment

A signed tag starts a release workflow that builds and signs the image. The server pulls and verifies it itself; GitHub
never pushes. See [Deployment](deployment.md).
