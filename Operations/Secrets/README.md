# CoRE-Backplane Operations/Secrets Stack

This Lovely deployment installs External Secrets Operator and defines the
CoreVault/Main Vault secret stores plus bootstrap token synchronization. It is
owned by [`Apps/Infra/ExternalSecrets.yaml`](../../Apps/Infra/ExternalSecrets.yaml).
The deployment also enables the dashboard bundled by the upstream
[External Secrets Helm chart](https://github.com/external-secrets/external-secrets/tree/helm-chart-2.15.0/deploy/charts/external-secrets)
and places it in Grafana’s `Infrastructure` folder.

## Ownership, targets and rendering

The ApplicationSet targets every `core.mylogin.space` cluster in the `prod`
environment and renders this directory through the Lovely Helm plugin into the
cluster-local `core-prod` namespace. The chart dependency is pinned to External
Secrets chart `2.15.0`; Renovate annotations manage the chart and controller,
webhook, and certificate-controller image references. Those images use the
upstream multi-architecture image digest for `v2.15.0`. Review the
[release notes](https://github.com/external-secrets/external-secrets/releases/tag/v2.15.0)
and [upgrade guidance](https://external-secrets.io/v2.15.0/introduction/stability-support/#upgrading)
before future updates. This upgrade moves directly from 1.3.2 to 2.15.0 to
include the upstream fix for a [templating denial-of-service vulnerability](https://github.com/external-secrets/external-secrets/security/advisories/GHSA-g532-v72x-9hhj).
The 2.0.0 release removed the unsupported Alibaba and Device42 providers; this
stack configures Vault stores.

The reachable Home1 cluster currently runs Kubernetes `v1.36.8`. ESO lists
Kubernetes `1.37` for its 2.15 release in the
[support matrix](https://external-secrets.io/v2.15.0/introduction/stability-support/);
the chart metadata declares `>= 1.19.0-0`. The DC1 API was unreachable during
this review, so its Kubernetes version remains unverified. Confirm ESO behavior
on every ApplicationSet target during reconciliation.

## Secret tiers

- **CoreVault** holds bootstrap material required before the main platform
  secret chain is available.
- **Vault** holds most application and user/service credentials.
- `ExternalSecret` pulls credentials into Kubernetes.
- `PushSecret` publishes generated credentials back to an authorized store.

## Metrics and dashboard

The upstream chart creates the External Secrets dashboard ConfigMap in
`core-prod`, with the `grafana_dashboard: 'true'` label and
`grafana_folder: 'Infrastructure'` annotation used by the dashboard syncer.
The controller, webhook and certificate-controller metrics Services and the
chart’s `ServiceMonitor` are enabled so Alloy can forward ESO metrics to
Mimir. The dashboard follows the upstream
[metrics reference and dashboard documentation](https://external-secrets.io/v2.15.0/api/metrics/).

## Bootstrap

Rebuilding currently requires introducing a CoreVault token out of band. Do
not paste the real value into Git, shell history, tickets or shared logs.
Create it through a protected input path, verify the ClusterSecretStore, and
rotate/revoke bootstrap credentials when supported.

Example bootstrap Secret using a placeholder token:

```sh
kubectl create secret generic central-corevault-token \
  --namespace core-prod \
  --from-literal=token=hvs.TOKEN_HERE
```

Replace `hvs.TOKEN_HERE` only in a protected operator session. The placeholder
must remain unchanged in committed documentation.

Before controller/store changes, inventory dependent ExternalSecrets, refresh
intervals, deletion/creation policies and target-secret ownership. Validate a
non-critical read and push path, then monitor synchronization errors and
credential rotation. Preserve an emergency credential outside the systems it
must recover.
