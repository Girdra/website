# Observability

Nothing is measured unless the observability stack is deployed. By default the web server writes one JSON line per request
to its standard output and nothing else leaves the server.

## What the log holds

```json
{"time":"2027-01-01T17:34:35+00:00","section":"docs_install","status":"200","method":"GET","bytes":57914,"duration":0.000}
```

No address, no user agent, no referrer, no query string. `section` is one of a small, fixed set: `home`, `assets`,
`other`, `docs_<page>` for a documentation page that exists, and `docs_missing` for one that does not. A visitor cannot
create a value of their own, so the number of metrics stays bounded. `scripts/test-container.sh` checks this.

`/health` answers `ok` for the container healthcheck and the uptime checks. It is not logged.

## The stack

`deploy/observability.yaml` adds three services on top of `deploy/stack.yaml`, with the file `-c` of `docker stack deploy`:

- **OpenTelemetry collector** (`deploy/observability/otel-collector.yaml`) receives the log from the web server over
  syslog (UDP, inside the stack network only) and turns it into a counter, `site_requests_total`, by section, status
  and method.
- **Prometheus** keeps the counter for 30 days. It is not published.
- **Grafana** shows the dashboard `deploy/observability/grafana/dashboards/site.json`, provisioned from the repository.

The collector speaks OpenTelemetry, so another backend can replace Prometheus by changing its exporter, without touching
the site. Loki (logs) and Tempo (traces) are not part of it: a static site has almost nothing to trace, and a public
Grafana must never read raw logs.

## The public Grafana

Anyone can read the dashboards; nobody can sign in. The login form and basic authentication are off, sign-up is off,
Explore is off, and the dashboards cannot be edited in the interface. The admin password is a Docker secret that nothing
exposes. A visitor can still run a query against Prometheus through the API of Grafana, which is why Prometheus holds
only these aggregate counters.

To change a dashboard, edit its JSON file and deploy a release.
