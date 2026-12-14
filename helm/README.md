# KomMonitor Helm Chart

Deploys [KomMonitor](https://www.kommonitor.de) on Kubernetes: data management,
Keycloak, importer, spatial data processor, web client, client config, the
Processes API with Prefect, an nginx router and, optionally, a bundled PostGIS
and an oauth2-proxy for the Prefect UI.

## Requirements

- Kubernetes ≥ 1.25, Helm ≥ 3.8, an Ingress controller (cert-manager optional)
- A PostGIS-enabled PostgreSQL, or `postgresql.enabled: true`
- A `ReadWriteMany` StorageClass for the Prefect results volume (or set
  `persistence.processesResults.accessMode: ReadWriteOnce` and run the
  Processes API and Prefect worker on the same node)

## Install

```bash
helm dependency build ./helm

cat > my-values.yaml <<'EOF'
externalUrl: https://kommonitor.example.com
postgresql:
  enabled: true        # or configure `database` for your own PostgreSQL
ingress:
  certManager:
    clusterIssuer: letsencrypt-prod
EOF

helm upgrade --install kommonitor ./helm -n kommonitor --create-namespace -f my-values.yaml
```

## Database

**Bundled** (`postgresql.enabled: true`): a single PostGIS StatefulSet
(`postgis/postgis`) with the databases `kommonitor`, `keycloak` and `prefect`.
Credentials are generated into the secret `kommonitor-postgresql`. Meant for
evaluation and small setups; no backups, no HA.

**Bring your own** (default): create the three databases (data management with
the `postgis` extension) and one secret per service with `username` and
`password`, then set:

```yaml
database:
  host: my-postgres
  port: 5432
  dataManagement: { name: kommonitor, existingSecret: kommonitor-db-datamgmt }
  keycloak:       { name: keycloak,   existingSecret: kommonitor-db-keycloak }
  prefect:        { name: prefect,    existingSecret: kommonitor-db-prefect }
```

Key names can be changed with `usernameKey` / `passwordKey`.

## Key values

| Value | Default | Purpose |
| --- | --- | --- |
| `externalUrl` | `https://kommonitor.example.com` | Public base URL (`scheme://host`) |
| `keycloakRealm` | `kommonitor` | Realm name |
| `postgresql.enabled` | `false` | Bundled PostGIS |
| `database.*` | | Your own PostgreSQL |
| `persistence.<volume>.size` / `.accessMode` | | `clientConfig`, `spatialDataProcessor` (RWO), `processesResults` (RWX) |
| `ingress.maxBodySize` | `1g` | Upload limit (nginx and ingress-nginx annotation) |
| `ingress.annotations` | `{}` | Extra Ingress annotations |
| `ingress.certManager.clusterIssuer` | `""` | Adds the cert-manager annotation |
| `webClient.customCss` | `""` | Mounted as `kommonitor-custom.css` |
| `geocoderUrl` | public demo instance | Use your own in production |
| `oauth2-proxy.enabled` | `false` | Keycloak login for the Prefect UI |

## Notes

- **Secrets:** a pre-install/pre-upgrade hook creates missing secrets with
  random values (Keycloak admin, client secrets, database). Post hooks set the
  client secrets in Keycloak and restart services whose secret changed. Argo
  CD maps the Helm hooks to its sync phases. Hook image: `alpine/k8s`.
- **Realm import** runs only if the realm does not exist; console changes are
  kept.
- **Prefect UI** is unauthenticated unless `oauth2-proxy.enabled: true`; then
  only users with the realm role `kommonitor-creator` get access.
- **Prefect server** must stay at one replica (migrations run on start).
- **Web client config:** the client-config volume keeps the
  `webClientAppConfig.js` it was first seeded with, so an upgrade or a changed
  `externalUrl` does not rewrite it. On an installation that predates the
  Processes API, add `window.__env.targetUrlToProcessesApi` in the admin UI, or
  delete the file from the volume to have it rendered again.

## Uninstall

```bash
helm uninstall kommonitor -n kommonitor
```

Generated secrets and the bundled database volume (`data-kommonitor-postgresql-0`)
are kept and must be deleted manually.
