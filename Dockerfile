# The site is built once into static files, then served by an unprivileged nginx.
# The documentation of the release named in docs-ref is fetched during the build.
FROM node:26-alpine@sha256:5f34ae846dc28d3666d2929d94301a3cf79ca946c36f467525ee869dfb171e33 AS build
RUN apk add --no-cache curl && npm install --global pnpm@12.4.1
WORKDIR /app
COPY package.json pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY . .
ARG SITE_URL=https://girdra.com
ENV SITE_URL=$SITE_URL
RUN ./scripts/sync-docs.sh && pnpm build

FROM nginxinc/nginx-unprivileged:1.30-alpine@sha256:f5116ed4606f3eb015dd4a8e28cb9b351476dc0ad4bc6e9f93b19cec130cdf03
ARG VERSION=dev
LABEL org.opencontainers.image.title="Girdra website" \
      org.opencontainers.image.source="https://github.com/Girdra/website" \
      org.opencontainers.image.licenses="AGPL-3.0-only" \
      org.opencontainers.image.version=$VERSION
# Where the access log goes. The entrypoint replaces ${ACCESS_LOG} in the template. See deploy/nginx/default.conf.template.
ENV NGINX_ENVSUBST_FILTER=^ACCESS_ \
    ACCESS_LOG="/dev/stdout site"
COPY deploy/nginx/default.conf.template /etc/nginx/templates/default.conf.template
COPY --from=build /app/dist /usr/share/nginx/html
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s CMD wget -q -O /dev/null http://127.0.0.1:8080/health || exit 1
