# CoRE-Backplane ArgoCD Stack

This directory installs the Argo CD control plane used to reconcile CoRE
Backplane. The [`core-argocd` ApplicationSet](../Apps/Infra/ArgoCD/ArogCDProd.yaml)
owns the deployment, and the [repository overview](../README.md) describes the
parent platform. The upstream
[Argo CD Helm chart 10.20.0](https://github.com/argoproj/argo-helm/tree/argo-cd-10.20.0/charts/argo-cd)
and [CAPI-to-Argo cluster operator](https://github.com/dntosas/capi2argo-cluster-operator)
are combined with local Gateway API and External Secrets resources, Authentik
OIDC provisioning, and a Kustomize patch that adds the Lovely configuration
management plugin to the repository server.

This is a self-management path: an existing Argo CD instance applies an
Application that upgrades Argo CD itself. Treat rendering, secret
availability, repository-server changes, and rollback access as control-plane
operations.

## Fleet bootstrap and ownership

Three manifests under `Apps/Infra/ArgoCD` form the fleet-level entry point:

- [`ArgoCDProject.yaml`](../Apps/Infra/ArgoCD/ArgoCDProject.yaml) creates the
  permissive `core` AppProject used by platform Applications.
- [`ArgoCDApplications.yaml`](../Apps/Infra/ArgoCD/ArgoCDApplications.yaml)
  deploys the recursive `Apps/` directory to selected infrastructure clusters.
- [`ArogCDProd.yaml`](../Apps/Infra/ArgoCD/ArogCDProd.yaml) deploys this chart
  to selected bare-metal infrastructure clusters and injects cluster-specific
  sizing, DNS, Gateway, Redis, and service-discovery values.

The production ApplicationSet targets `HEAD`, uses the Lovely plugin, enables
server-side apply, and preserves resources when generated Applications are
deleted. Its merged values are authoritative; [`values.yaml`](values.yaml)
contains common defaults rather than the complete production configuration.

The ApplicationSet controller keeps the fleet-wide `sync` policy and enables
per-ApplicationSet policy overrides in [`values.yaml`](values.yaml). This lets
the [User ApplicationSet](../Apps/Infra/Crossplane/User.yaml) use
`create-update` to retain generated Applications when its generator changes.
The [Argo CD ApplicationSet controls](https://argo-cd.readthedocs.io/en/latest/operator-manual/applicationset/Controlling-Resource-Modification/)
explain why the override is needed when a global policy is configured.

## Render pipeline

Lovely processes both Helm and Kustomize inputs:

```text
Chart.yaml + values.yaml + LOVELY_HELM_MERGE
  -> upstream Argo CD and cluster-registration subcharts
  -> local templates
  -> kustomization.yaml + LOVELY_KUSTOMIZE_MERGE
  -> repo-server Lovely sidecar and argocd-secret type patch
```

[`argocd-lovely-plugin.yaml`](argocd-lovely-plugin.yaml) is a strategic merge
patch for `argocd-repo-server`. It adds a `lovely-plugin` sidecar, a
memory-backed temporary volume, and access to the repo-server plugin sockets.
The sidecar follows the upstream [Argo CD Config Management Plugin
installation model](https://argo-cd.readthedocs.io/en/stable/operator-manual/config-management-plugins/)
and reads Vault configuration from `argocd-vault-config`.

The pinned [Lovely plugin 2.0.0](https://github.com/crumbhole/argocd-lovely-plugin/releases/tag/v2.0.0)
ships Kustomize 5.8.1 and Helm 4. The cache wrapper calls the bundled `helm3`
binary to preserve this stack's Helm 3 rendering behavior. Its
[Helm processor](https://github.com/crumbhole/argocd-lovely-plugin/blob/v2.0.0/pkg/processor/helmProcessor.go)
passes a fixed `/tmp/.helm` repository config, registry config, and chart-index
cache to Helm. It also adds chart repositories and runs `helm repo update`
during manifest generation. Since the sidecar handles concurrent generation
requests, those writes can overlap and leave empty index files. The
[`argocd-helm-cache-wrappers` ConfigMap](kustomization.yaml) supplies a wrapper
for Lovely and Helm: each Lovely invocation gets a private temporary cache and
repository configuration shared by its Helm commands, then removes it when
rendering exits. This keeps repository updates enabled while isolating
concurrent applications. The scripts validate the fixed arguments from the
pinned plugin version and fail closed if an upstream image changes them. A
forced process kill can leave a temporary directory behind until the
repo-server pod is replaced; `/tmp` remains bounded by the sidecar's 4 GiB
memory-backed volume.

To verify the fix, check the Lovely sidecar logs for the absence of
`empty index.yaml file` errors during concurrent renders, and compare the
repo-server pod's memory use with its `/tmp` volume limit. Reverting this
change restores the shared-cache behavior.

The ApplicationSet also changes `argocd-secret` to Crossplane's connection
secret type because the Authentik Terraform Workspace writes its connection
details into that Secret.

## Components

| Component | Responsibility |
| --- | --- |
| Application controller | Reconciles Applications; configured with three replicas and cluster-cache tuning by default. |
| Repository server | Generates manifests and hosts the Lovely sidecar; configured with two replicas and bounded in-memory work volumes. |
| API server | Serves the UI/API and native gRPC through one Gateway API HTTPRoute. |
| ApplicationSet controller | Generates fleet Applications; applications in any namespace are enabled. |
| Notifications controller | Enabled by the upstream chart values. |
| External Redis | Dragonfly endpoint injected by the ApplicationSet; in-chart Redis and Redis HA are disabled. |
| CAPI-to-Argo cluster operator | Registers Cluster API-managed clusters with Argo CD. |
| Local home1 cluster registration | Registers the local cluster at `https://kubernetes.default.svc` with the Argo CD Application controller's in-cluster identity and the labels consumed by the fleet ApplicationSets. |
| Authentik Workspace | Creates the Argo CD OAuth provider/application and writes OIDC outputs to `argocd-secret`. |
| Lovely plugin | Renders Helm/Kustomize content and resolves Vault-backed placeholders. |

The production ApplicationSet enables metrics and ServiceMonitors for the
application controller, repo-server, ApplicationSet controller, notifications
controller, and API server at a 30-second interval. Alloy's clustered
ServiceMonitor pipeline forwards these metrics to Mimir. The Grafana dashboard
ConfigMap retains the Argo CD project's [v3.6.3 example dashboard](https://github.com/argoproj/argo-cd/blob/v3.6.3/examples/dashboard.json)
and the pinned [Argo CD / Application / Overview dashboard](https://grafana.com/grafana/dashboards/19974-argocd-application-overview/)
(Grafana revision 1), alongside the repository-owned `Argo CD Operations`
dashboard. The operations dashboard covers controller CPU, throttling,
reconciliation rate, cluster-cache age, Kubernetes API requests, and scrape
health without requiring the dashboard syncer to reach Grafana or GitHub at
runtime. The syncer nests this path under the cluster folder, for example
`core-home1-talos-prod/Ops/ArgoCD`. Argo CD's [metrics
documentation](https://argo-cd.readthedocs.io/en/v3.6.3/operator-manual/metrics/)
describes the component endpoints and available metric families.

The YVR production overlay runs two application-controller replicas with `2`
CPU requested and `4` CPU/`6Gi` memory limits per replica. A live scale check
found 224 Applications across three managed clusters and about 32,505 cached
Kubernetes resource objects. At the sample, the busier replica used about
`1.38` CPU and `2.67Gi` memory; its peer used about `18m` CPU and `0.97Gi`
memory. The overlay now requests `4Gi` memory per replica, leaving scheduling
headroom for the observed active cache while avoiding the previous `64Mi`
request. These are point-in-time readings, not historical peaks. The cache
list page size remains `500`; its buffer is reduced from `2` pages to `1` to
limit concurrent list buffering. Event batching and its one-second interval
remain enabled to reduce churn across inter-site links. The repo-server
container remains at `250m` requested and `2` CPU limited in the production
overlay, while the Lovely manifest-generation sidecar remains at `2` CPU
requested and `4` CPU limited.

Dex and OpenShift integration are disabled. Argo CD's local admin account is
currently enabled, while Authentik is the configured OIDC provider.

## Secret and identity chain

The chart depends on three separate credential flows:

1. `argocd-redis` reads the target cluster's
   `Storage/DragonFly/CoRE/<region>/<datacenter>/<cluster>/Creds` path from the
   `corevault-rootsecrets` ClusterSecretStore and creates
   `argocd-redis-password`.
2. `argocdvault-secret-sync` reads the Vault token and creates
   `argocd-vault-config`, which is loaded by the Lovely sidecar.
3. When `authentik.autoconfigure` is true, a Crossplane Terraform Workspace
   uses the configured Authentik provider, creates the OAuth provider and
   application, and writes `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`,
   `OIDC_ISSUER_URL`, and related outputs to `argocd-secret`.

The upstream Argo CD chart expands `$OIDC_*` references in `oidc.config` from
keys in `argocd-secret`. A healthy Argo CD workload therefore does not prove
that OIDC, Redis, or plugin generation is healthy; check each Secret producer
and consumer separately.

The repo-server Deployment carries the
`secret.reloader.stakater.com/reload: argocd-vault-config` annotation. Stakater
Reloader rolls the repo-server pods when External Secrets updates the Vault
configuration Secret, refreshing the Lovely sidecar's environment from the
new Vault token or endpoint.

Argo CD maps the External Secrets Operator `PushSecret` `Ready` condition to
resource health. This allows sync waves containing PushSecrets to advance only
after they report `Ready=True`; failed readiness is surfaced as `Degraded`.

`argocd-vault-config` points the Lovely replacer at
`core-vault-<environment>.core-<environment>.svc.<cluster-domain>`. The Vault
ApplicationSet creates that same-name Service in YXL and YVR with Cilium Global
Service annotations, so the repo-server uses ClusterMesh service discovery
instead of the public Vault hostname. The [Cilium Global Services guide](https://docs.cilium.io/en/stable/network/clustermesh/global-services/)
documents the matching Service names and namespaces required across clusters.
The upstream [Lovely plugin README](https://github.com/crumbhole/argocd-lovely-plugin)
and [Vault-enabled plugin variation](https://github.com/crumbhole/argocd-lovely-plugin/blob/main/doc/variations.md)
describe the sidecar that consumes `VAULT_ADDR` and resolves Vault placeholders.

The `cluster-core-home1-talos-prod` registration is rendered from
[`templates/HomeCluster.yaml`](templates/HomeCluster.yaml). It targets the
local Kubernetes API service and sets `config` to an empty object so Argo CD
uses the Application controller's in-cluster credentials. This avoids retaining a
separate client certificate in Argo CD's cluster Secret. The chart enables
`cluster.inClusterEnabled` for this local endpoint. Its labels preserve the
selectors and cluster metadata used by the production ApplicationSets.

Required external APIs and controllers include External Secrets, the
`corevault-rootsecrets` ClusterSecretStore, Crossplane's Terraform provider
and its Authentik ProviderConfig, Gateway API, Envoy Gateway policy CRDs,
ExternalDNS/Gateway infrastructure, and the CAPI cluster-registration CRDs.

## Important values

### Platform values

| Value | Meaning |
| --- | --- |
| `cluster.name`, `cluster.domain` | Cluster identity and service DNS suffix used by local templates. |
| `datacenter`, `region`, `domain` | Construct the public Argo CD callback and service names. |
| `gateway` | Shared Gateway identity. Some local route fields remain hardcoded; inspect rendered routes. |
| `authentik.autoconfigure` | Creates the Authentik OAuth application through a Terraform Workspace. |
| `terraform.authentikProvider` | ProviderConfig used by that Workspace. |
| `tenant.name`, `oidc.indexKey`, `oidc.authentik.urlBase` | Form the Authentik application slug and issuer URL. |
| `argo-cd` | Values passed directly to the upstream Argo CD chart. |

`oidc.groups` and `oidc.scopes` are present as platform values, but the current
local Workspace uses a fixed managed-scope set and the RBAC policy is defined
under `argo-cd.configs.rbac`. Do not assume changing those top-level lists
changes the generated provider or RBAC policy.

### Operationally significant upstream values

- `argo-cd.configs.cm` controls the public URL, OIDC configuration, and
  resource tracking. The stack keeps only its PushSecret health mapping; Argo
  CD's upstream chart owns the default diff/update-ignore and exclusion
  behavior.
- `argo-cd.configs.rbac.policy.csv` grants Argo CD roles to Authentik groups.
  The defaults grant `role:admin` to both Developers and Server Admins.
- `argo-cd.configs.params` controls controller/repo-server concurrency,
  reconciliation, cache behavior, application namespaces, and API-server
  behavior.
- `argo-cd.controller`, `repoServer`, `server`, and `applicationSet` control
  replicas, PodDisruptionBudgets, resources, affinity, metrics, and arguments.
- Metrics Services and Prometheus Operator `ServiceMonitor` resources default
  off. Each cluster opts in through `values.monitoring.enabled` in the
  production ApplicationSet's list override. Opted-in clusters expose the
  controller, repository server, API server, ApplicationSet, and notifications
  metrics; their `ServiceMonitor` resources carry
  `resolvemy.host/metrics=mimir` for Grafana Alloy discovery.
- Central Alloy discovers both `ServiceMonitor` and `PodMonitor` resources;
  both paths are enabled and use a 30-second scrape interval. The 30-second
  PodMonitor default is important for dashboards that depend on pod-level
  container CPU and throttling series.
- `argo-cd.externalRedis` is injected by the ApplicationSet and refers to the
  externally synchronized password Secret.

The stack does not add local diff-ignore or resource-exclusion rules. This
keeps controller-written drift visible and lets the pinned
[Argo CD Helm chart](https://github.com/argoproj/argo-helm/tree/argo-cd-10.20.0/charts/argo-cd)
carry its maintained defaults. The local PushSecret health mapping remains
because it exposes the External Secrets Operator `Ready` condition to sync
waves.

## Networking

The upstream chart exposes the Argo CD server through one HTTPRoute whose
hostname and parent Gateway are injected per cluster. That route carries the
web UI, HTTP API, and gRPC-Web traffic on the same hostname. Server-sent event
watch and followed-log paths have no request or backend deadline because they
are long-lived streams. Other requests have a `300s` deadline. This avoids
dropping streams while bounding ordinary requests. The local
`argocd-webhook-route` exposes only `/api/webhook`, and `BackendTrafficPolicy`
enables compression for the main HTTP route.

The production ApplicationSet applies `appProtocol: kubernetes.io/ws` to the
`argocd-server` Service's `http` port. The pinned upstream chart does not expose
that setting for its regular HTTP port, so this is a narrow Kustomize patch.
Gateway API implementations use this protocol hint to handle WebSocket
upgrades; Argo CD's UI watch and log-follow streams themselves use server-sent
events. The HTTPS Gateway connection can negotiate HTTP/2 with clients, while
the Gateway-to-server connection remains cleartext HTTP. Do not mark that
backend as h2c: native gRPC remains disabled on this overlapping hostname and
the supported CLI path is gRPC-Web. See the [Gateway API backend protocol
guide](https://gateway-api.sigs.k8s.io/guides/user-guides/backend-protocol/)
and [Argo CD v3.6.3 ingress documentation](https://argo-cd.readthedocs.io/en/v3.6.3/operator-manual/ingress/#gateway-api).

The main `argocd-server` HTTPRoute is protected by the local
[`SecurityPolicy`](templates/SecurityPolicy.yaml), which uses the shared
`aaa-myloginspace-proxy` Authentik outpost in `core-prod` for Envoy external
authorization. Authentik cookies and authorization/session headers are
forwarded to Argo CD, and source-IP consistent hashing keeps a client on one
proxy replica. The separate webhook route remains unauthenticated so external
source-control webhooks can reach `/api/webhook`; keep that route restricted to
the webhook path. The Authentik stack's
[`ReferenceGrant`](../AAA/templates/Authentik/RefGrant.yaml) permits this
`argocd`-namespace policy to reference the proxy Service in `core-prod`.

The Argo CD chart's Authentik Terraform
[`Workspace`](templates/Authentik.yaml) creates the forward-single proxy
provider and application, then attaches that provider to the existing
`myloginspace-proxy` outpost. The native Argo CD OAuth application remains a
separate provider for Argo CD's in-application SSO.
The configuration follows Authentik's [forward-auth provider
model](https://docs.goauthentik.io/add-secure-apps/providers/proxy/create-proxy-provider/)
and the Terraform provider's [`authentik_provider_proxy`
resource](https://registry.terraform.io/providers/goauthentik/authentik/latest/docs/resources/provider_proxy).
Its `blank://blank` launch URL hides the forward-auth-only application from
the Authentik application dashboard while leaving route authorization active.

Gateway API requires implementations to reject an HTTPRoute and GRPCRoute
that attach to the same listener with overlapping hostnames. Consequently,
the upstream GRPCRoute is deliberately disabled. The supported alternatives
are a GRPCRoute on a distinct hostname, such as `grpc.argocd.example.com`, or
using the Argo CD CLI's gRPC-Web mode over the HTTPRoute when native gRPC is
not required. See the [Gateway API GRPCRoute cross-serving rules](https://gateway-api.sigs.k8s.io/api-types/grpcroute/#cross-serving),
the [Gateway API backend protocol guide](https://gateway-api.sigs.k8s.io/guides/user-guides/backend-protocol/),
and [Envoy Gateway gRPC routing documentation](https://gateway.envoyproxy.io/v1.8/tasks/traffic/grpc-routing/).
Argo CD's [ingress configuration guide](https://argo-cd.readthedocs.io/en/release-3.3/operator-manual/ingress/#gateway-api)
describes the server's HTTP/gRPC behavior and the CLI's gRPC-Web fallback.

The local webhook route uses the same cluster, region, domain, and Gateway
values as the main route. Argo CD runs with `server.insecure: true`, so TLS is
terminated at the Gateway and both routes use the Service's cleartext HTTP
port.

Replicated control-plane components are spread across hostnames when capacity
allows. The larger `srv2`/`srv3` nodes are a scheduling preference rather than
a hard dependency, which keeps the chart deployable at sites that use
different node names.

## Rendering and validation

The current dependency pin is `argo-cd` chart `10.20.0`, which deploys Argo CD
`v3.6.3`. Review the upstream [Argo CD 3.6.3 release notes](https://github.com/argoproj/argo-cd/releases/tag/v3.6.3)
and [argo-cd 10.20.0 chart release](https://github.com/argoproj/argo-helm/releases/tag/argo-cd-10.20.0).
From the previous deployed `v3.3.6`, review the upstream
[v3.3 to v3.4 upgrade notes](https://argo-cd.readthedocs.io/en/release-3.5/operator-manual/upgrading/3.3-3.4/)
and [v3.4 to v3.5 upgrade notes](https://argo-cd.readthedocs.io/en/release-3.5/operator-manual/upgrading/3.4-3.5/).
Also review the [v3.5 to v3.6 upgrade notes](https://argo-cd.readthedocs.io/en/release-3.6/operator-manual/upgrading/3.5-3.6/).
Argo CD 3.5 bundles Helm 4, so review rendered application differences for
Helm-based sources as part of an upgrade.

Update chart dependencies only when intentionally changing locked dependency
versions:

```sh
helm dependency build ArgoCD
```

Render the Helm layer:

```sh
helm lint ArgoCD
helm template argocd ArgoCD --namespace argocd \
  > /tmp/argocd-helm.yaml
```

A Helm-only render does not apply the Kustomize patch. The closest production
render must also supply the `LOVELY_HELM_MERGE` and
`LOVELY_KUSTOMIZE_MERGE` values from `ArogCDProd.yaml` through the Lovely
plugin. At minimum, inspect:

- container images, replicas, PDBs, resource limits, and affinity;
- the repo-server sidecar, volumes, and `argocd-vault-config` reference;
- Redis endpoint, TLS flags, and password Secret;
- HTTPRoute host and parent Gateway reference, path-specific stream timeouts,
  the WebSocket `appProtocol` on the `argocd-server` HTTP port, and the absence
  of an overlapping GRPCRoute or h2c backend declaration;
- OIDC issuer, callback URL, Workspace status, and `argocd-secret` keys;
- RBAC policy, AppProject scope, and the retained PushSecret health mapping; and
- CRDs/API versions required by every rendered custom resource.

After reconciliation:

```sh
kubectl -n argocd get pods,pdb,httproute,grpcroute
kubectl -n argocd get service argocd-server \
  -o jsonpath='{.spec.ports[?(@.name=="http")].appProtocol}{"\n"}'
kubectl -n argocd get externalsecret
kubectl -n argocd get workspace
kubectl -n argocd get applications,applicationsets
kubectl -n argocd describe deploy argocd-repo-server
```

Use `argocd app get <application>` and controller/repo-server logs to
distinguish reconciliation failures from manifest-generation failures.

## Safe changes and recovery

- Preserve an authenticated `kubectl` path before changing OIDC, RBAC, routes,
  Redis, repository generation, or the Argo CD server.
- Keep the local admin recovery credential available until OIDC login and RBAC
  are verified. Disable local admin only with a tested break-glass procedure.
- A broken Lovely sidecar can prevent every Lovely-managed Application from
  generating manifests. Test representative repositories before rollout.
- A Redis credential/TLS mismatch can affect all controllers at once.
- Respect PDBs and verify spare node capacity before changing replica
  placement.
- Changes to the recursive `Apps/` ApplicationSet or permissive `core`
  AppProject have fleet-wide scope.
- Do not delete the Argo CD Application or namespace as a rollback mechanism.
  Reapply a known-good rendered control plane from outside Argo CD if
  self-management is unable to recover.

Record the current Argo CD version, rendered manifests, healthy replica count,
Application status, and a known-good commit before an upgrade.
