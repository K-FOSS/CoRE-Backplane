# CoRE-Backplane Observability/Logs Stack

This stack runs the shared Grafana Loki log store in microservices mode and
connects it to the existing S3 identity, Authentik policy, collectors, and
global client Service. The
[`core-observability-logs` ApplicationSet](../../Apps/Observability/Logs.yaml)
owns its deployment. See the [observability overview](../README.md) for its
collectors and consumers.

## Ownership, targets, and rendering

DC1/YXL and Home1/YVR now run Loki data-plane workloads. Each site uses its
local Observability Garage S3 service with credentials provisioned through the
`loki-s3` `User` claim. The global `loki-core` client Service uses local
affinity and synchronized EndpointSlices for failover. Loki's memberlist
Service remains cluster-local so ring traffic does not cross the WAN.
The ApplicationSet injects cluster identity, storage backend, component counts,
and Cilium annotations through `LOVELY_HELM_MERGE`.

The rendering unit includes this parent chart, the pinned
[Loki chart 6.46.0 README](https://github.com/grafana/loki/blob/helm-loki-6.46.0/production/helm/loki/README.md),
its [source](https://github.com/grafana/loki/tree/helm-loki-6.46.0/production/helm/loki),
and [`kustomization.yaml`](kustomization.yaml). Loki's
[microservices mode](https://grafana.com/docs/loki/latest/get-started/deployment-modes/#microservices-mode)
is selected with `deploymentMode: Distributed`.

Loki and its canary intentionally omit the `logs=loki-myloginspace` pod label
used for opt-in Kubernetes pod log collection. This prevents the backend from
ingesting its own logs; other explicitly labeled workloads remain eligible.

The pinned Grafana chart names Loki's main process containers after their roles
(`distributor`, `ingester`, `querier`, and others), and does not expose a
container-name value. Its `kustomization.yaml` post-render patch sets those
main process container names to `loki`, matching the shared dashboards'
`container="loki"` selectors while retaining each workload's
`app.kubernetes.io/component` label. The NGINX gateway and Loki Canary keep
their distinct container names. This stack renders the upstream Loki chart,
not BJW-S; the override uses Kustomize's [targeted JSON patches](https://kubectl.docs.kubernetes.io/references/kustomize/kustomization/patches/).

| Component | DC1 replicas | Home1 replicas | Workload |
| --- | ---: | ---: | --- |
| Gateway | 3 | 3 | Deployment |
| Distributor | 3 | 3 | Deployment |
| Ingester | 3 | 3 | StatefulSet |
| Querier | 3 | 3 | Deployment |
| Query frontend | 3 | 3 | Deployment |
| Query scheduler | 2 | 2 | Deployment |
| Index gateway | 3 | 3 | StatefulSet |
| Compactor | 1 | 1 | StatefulSet |
| Ruler | 1 | 1 | StatefulSet |

The gateway overrides the pinned [Loki chart's required pod anti-affinity](https://github.com/grafana/loki/blob/helm-loki-6.46.0/production/helm/loki/values.yaml)
with preferred hostname anti-affinity in [chart values](values.yaml). The
scheduler still favors separate nodes, but a rollout replacement can share a
node with another gateway when no empty eligible node has capacity. This
placement change applies to the gateway on both sites; other Loki components
retain their chart placement rules. Check gateway pod placement and ready
Service endpoints after reconciliation.

The simple-scalable and former single-binary targets remain at zero. Both sites
run the distributed read and write paths with a global Loki ownership ring and
replication factor 1. YVR and YXL are separate backend failure domains;
Garage is the shared durable layer. Hostname spreading and disruption budgets
protect rollouts and node loss within each site.

## Architecture and global Service

```text
Alloy -> loki-core:3100 -> Loki gateway -> distributor -> ingester -> S3
Grafana -> Envoy/JWT -> loki-core:3100 -> query frontend -> scheduler
        -> querier -> index gateway and S3
```

[`GlobalService.yaml`](templates/GlobalService.yaml) defines `loki-core`
because the upstream distributed gateway is named `loki-core-gateway`. This
small direct Service preserves the existing client DNS name, port `3100`,
Cilium pairing, and ClusterIP while selecting gateway pods. The upstream
gateway routes API paths to their owning components. The public
[`HTTPRoute`](templates/HTTPRoutes.yaml) uses the same stable Service.

Both sites set `service.cilium.io/global` and EndpointSlice synchronization on
the client and memberlist Services. Cilium affinity prefers the local site and
cross-site endpoints provide failover. The memberlist Service is global so
both sites participate in one logical Loki query/ownership ring. This follows the
[Cilium global Service](https://docs.cilium.io/en/stable/network/clustermesh/global-services/)
model. Loki's replication factor is `1`, so each stream has one active Loki
ingester owner rather than a second cross-site payload replica. This preserves
access to recent in-memory logs from either site's query path while Garage
provides durable cross-site object replication.

Garage remains the shared durability and cross-site replication layer for
`loki-chunks`, `loki-rules-temp`, and `loki-admin`. This avoids a second copy
of each stream in the remote Loki ingester while preserving query access
through the shared bucket namespace. The global Loki ring can still route a
write or recent-data query across the inter-site link; it carries one payload,
not a synchronous replica. YVR egress pressure must therefore be managed with
local batching, bounded retries, and backpressure rather than a higher Loki
replication factor.
Compactor and ruler ownership remain a separate failover concern because both
sites use the same durable bucket. The default profile runs them in YXL only;
YVR's replicas are zero until an ordered regional promotion fences YXL and
enables the YVR lifecycle owners.

## Observability S3 and Loki credentials

On YXL and YVR, the `loki-s3` claim uses the `garage` backend in the existing
[`User` Composition](../../Operations/SSO/User/README.md). The claim creates
the Garage buckets and a scoped, long-lived Garage key, then publishes its
stable connection Secret as `loki-core` and credentials Secret as
`loki-core-s3-creds`. Loki reads the full `AWS_ENDPOINTS` URL, `AccessKey`, and
`SecretAccessKey` from the credential Secret. No Garage bucket or key CR is
declared directly by this chart. The Garage API is enabled for YXL in the
[User ApplicationSet](../../Apps/Infra/Crossplane/User.yaml), and the Garage
operator and cluster must be ready first.

| Existing object | Purpose |
| --- | --- |
| `loki-core` User connection Secret | Claim connection details, including `S3Hostname` |
| `loki-core-s3-creds` User credential Secret | Scoped `AWS_ENDPOINTS`, `AccessKey`, and `SecretAccessKey` |
| `loki-chunks` Garage bucket | Chunks and TSDB index |
| `loki-rules-temp` Garage bucket | Ruler data |
| `loki-admin` Garage bucket | Administrative data |

The claim grants read/write access only to those three Garage buckets and
disables the username-named bucket. `loki.global.extraEnv` injects the stable
User Secret references for endpoint and credentials into every microservice.
The chunks bucket is fixed to `loki-chunks`; the config uses an empty session
token because Garage service-account keys do not use temporary tokens. Loki
uses region `garage`, HTTPS through the
`observability-garage-s3` route, and path-style addressing. The schema remains
TSDB `v13` from `2024-04-01`, prefix `loki_index_`, with a 24-hour period.

## Native OTLP ingestion and mapping

The pinned Loki chart `6.46.0` deploys Loki `3.5.7`. That version supports the
native OTLP write endpoint and structured metadata with the existing TSDB `v13`
schema. `allow_structured_metadata` remains enabled. This change keeps the
existing schema period and storage layout; it does not rewrite historical data.
The pinned chart gateway includes `/otlp/v1/logs` routing to the distributor;
the local `loki-core` Service continues to select gateway pods on port `3100`.
See the [Loki OTLP ingestion guide](https://grafana.com/docs/loki/latest/send-data/otel/),
the [native OTLP versus Loki exporter format](https://grafana.com/docs/loki/latest/send-data/otel/native_otlp_vs_loki_exporter/),
and the [6.46.0 chart changelog](https://github.com/grafana/loki/blob/helm-loki-6.46.0/production/helm/loki/CHANGELOG.md).

The central Alloy processor sends logs to the site's `loki-core` service at
`http://loki-core.core-prod.svc.<cluster-domain>:3100/otlp`. Alloy's
`otelcol.exporter.otlphttp` appends `/v1/logs`; `X-Scope-OrgID` remains the
ApplicationSet-injected tenant (`core`). The Cilium Global Service keeps local
site affinity and remote endpoint failover. Metrics and traces retain their
existing exporters and paths.

The `limits_config.otlp_config.resource_attributes` mapping ignores Loki's
default OTLP index-label list and selects four labels explicitly:

| OTLP resource attribute | Loki index label | Use |
| --- | --- | --- |
| `cluster` | `cluster` | Source cluster selection and cross-site identity. |
| `dc` | `dc` | Datacenter selection retained by existing dashboards. |
| `k8s.namespace.name` | `k8s_namespace_name` | Namespace selection. Loki normalizes dots to underscores. |
| `service.name` | `service_name` | Stable workload/service identity and dashboard grouping. |

All other resource attributes, instrumentation scope attributes, and log
attributes remain structured metadata. This includes `k8s.cluster.name`,
`k8s.pod.name`, `k8s.pod.uid`, `k8s.container.name`, `k8s.node.name`, and
deployment/statefulset/daemonset/job/cronjob names. `service.name` preserves an
existing source value; otherwise Alloy derives it from deployment, statefulset,
daemonset, job, cronjob, pod, then container name. Pod and node names stay
structured metadata to avoid adding high-cardinality stream labels; the Cilium
dashboard filters node through `k8s_node_name` after the indexed stream
selector. Cilium JSON `level` maps to OTel severity numbers TRACE=1, DEBUG=5,
INFO=9, WARN=13, ERROR=17, and FATAL=21. The line body remains unchanged.

For example, a new Cilium query filters indexed cluster and namespace labels,
then structured node and severity metadata and the original message body:

```logql
{cluster="core-home1-talos-prod", dc="home1", k8s_namespace_name="kube-system", service_name="cilium"} | k8s_node_name="hpc3" | severity_text="info" |= "Starting GC"
```

Legacy entries remain queryable in the existing `core` tenant. They keep the
`exporter="OTLP"` label and JSON envelope produced by the old Loki exporter;
the dashboard's historical panel uses:

```logql
{exporter="OTLP"} | json | line_format "{{.body}}"
```

Historical entries are not converted or reindexed. Their previous labels and
wrapped body remain as stored, while new entries use the native labels,
structured metadata, and raw body.

This is a fresh store, matching the Mimir Garage cutover. Existing MinIO
buckets and Loki objects are not copied, queried, or deleted. MinIO resources
created by the previous `User` Composition use orphan retention; inspect them
separately before any later cleanup. The old single-binary PVCs also remain
retained for recovery.

The local Garage endpoint is selected from each cluster's domain, so both Loki
deployments write through site-local Garage while federation maintains the
shared object-storage layout. This is the intended cross-site durability
mechanism; Loki itself must not be treated as the replication layer. Loki's
`S3_ENDPOINT` is sourced from the
credential Secret's `AWS_ENDPOINTS` key, preserving the scheme and endpoint
format generated by the Garage operator.
Grafana documents TSDB as the
[recommended single-store index](https://grafana.com/docs/loki/latest/operations/storage/tsdb/)
and describes schema continuity in the
[storage schema guide](https://grafana.com/docs/loki/latest/operations/storage/schema/).

Ingester WAL, index-gateway, compactor, and ruler working data use PVCs. The
supported retention policies are `Retain`; former `storage-loki-core-*` PVCs
also remain retained for rollback and need a separate cleanup decision. S3
remains the durable store.

Distributed Loki components retain chart-provided PodDisruptionBudgets and
rolling-update limits. Ingesters use the chart's zone-aware StatefulSets and a
long termination grace period; distributors, gateways, queriers, query
frontends, and schedulers run with multiple replicas so reads and writes remain
available during node drains and controlled scale changes. See the upstream
[Loki Helm zone-aware replication guidance](https://grafana.com/docs/loki/latest/setup/install/helm/concepts/)
and [hash-ring guidance](https://grafana.com/docs/loki/latest/get-started/hash-rings/).

## Retention, monitoring, and access

The existing 31-day retention and 24-hour `{env="testing"}` override remain.
One compactor enforces retention and keeps delete requests in S3. Do not run a
second compactor against this store.

Loki Canary runs on every node and the parent chart creates a
[`ServiceMonitor`](templates/ServiceMonitor.yaml) for component metrics. The
clustered Alloy deployment discovers it and writes the metrics to Mimir.
Verify the canary write/read loop and component metrics;
readiness alone does not prove S3 ingestion or querying.

The pinned Loki 6.46.0 chart publishes its bundled mixin dashboards through
`loki.monitoring.dashboards.enabled`, except `loki-logs.json`. That dashboard's
log panels query legacy push labels (`namespace`, `pod`, and `container`) and
parse logfmt lines, so [`kustomization.yaml`](kustomization.yaml) removes that
one data key. The [native OTLP logging dashboard](templates/LokiLoggingDashboard.yaml)
provides the same `logs` UID and `Loki / Logs` title with selectors matching
the current index labels and structured metadata. The dashboard ConfigMaps use the
`grafana_dashboard: 'true'` label and import into Grafana's `Loki` folder. Its
monitoring rules are enabled to provide mixin recording rules, with alert rules
disabled. See the [upstream chart dashboard and rules values](https://github.com/grafana/loki/blob/helm-loki-6.46.0/production/helm/loki/values.yaml)
and [Loki mixin dashboards](https://github.com/grafana/loki/tree/helm-loki-6.46.0/production/helm/loki/src/dashboards).
The repository-managed `Loki / Container Logging Volume` dashboard is also
owned here and imports into `Observability`; it uses Alloy's cluster,
datacenter, namespace, pod, and container log labels. Loki's ServiceMonitor
sets `cluster` to the injected cluster name so the dashboard syncer's query
scoping matches the labels in Mimir. It also maps the distributed query
components to the `core-prod/loki-read` job and distributor/ingester components
to `core-prod/loki-write`, which are the job labels expected by the bundled
Loki mixin dashboards and recording rules. Other Loki components retain their
component-specific job labels.

External access uses
`logs.<cluster>.<datacentre>.<region>.<externalDomain>`. The
[`SecurityPolicy`](templates/SecurityPolicy.yaml) validates the configured
Authentik issuers, requires `oauth.allowedGroups`, and forwards `orgID` as
`X-Scope-OrgID`. Loki runs with `auth_enabled: true`, so every API request must
carry a tenant ID in `X-Scope-OrgID`. Kubernetes tenants are derived from the
cluster's `mylogin.space/tenant` label (currently `core.mylogin.space` maps to
`core`); the Alloy writers use that tenant ID. This header selects an isolated
Loki tenant; it is not caller authentication by itself. The public route
continues to rely on Envoy JWT validation and the allowed Authentik groups for
caller authentication and authorization. See Loki's
[multi-tenancy](https://grafana.com/docs/loki/latest/operations/multi-tenancy/)
and [authentication](https://grafana.com/docs/loki/latest/operations/authentication/)
guides.

The chart Canary uses its separate `self-monitoring` tenant when auth is
enabled, as described in the [Loki Canary guide](https://grafana.com/docs/loki/latest/operations/loki-canary/).

Logs written before tenant authentication was enabled were stored in Loki's
single-tenant `fake` tenant because Loki ignored tenant headers in that mode.
They remain in the existing S3 buckets and are not visible to normal `core`
tenant queries. This change does not copy, delete, or expose those historical
objects. Any later migration or historical-query access to `fake` needs a
separate reviewed plan.

## Validation and operations

The production route is JWT protected at `logs.mylogin.space` through K8GB.
Each site also serves it at `logs.gslb.mylogin.space`; only that site route
carries the `wan-mode: 'public'` label and ExternalDNS hostname annotations.
The K8GB `Gslb` owns the global record. See the [K8GB resource reference](https://www.k8gb.io/latest/resource_ref/),
[K8GB dynamic zones](https://www.k8gb.io/latest/dynamic_zones/), and
[ExternalDNS Gateway API source](https://github.com/kubernetes-sigs/external-dns/tree/master/provider/kubernetes-sources).
Both routes give Loki read APIs a 300-second backend request and a 330-second
end-to-end request, aligned with Loki's default five-minute query timeout.
The `/loki/api/v1/tail` WebSocket path disables request deadlines and remains
bounded by the Gateway's connection idle policy. Writes and other paths keep
the Gateway default. See the
[HTTPRoute timeout fields](https://gateway-api.sigs.k8s.io/api-types/httproute/#timeouts-optional)
and [Envoy Gateway timeout behavior](https://gateway.envoyproxy.io/docs/tasks/traffic/http-timeouts/).
Loki's [HTTP API](https://grafana.com/docs/loki/latest/reference/loki-http-api/)
documents the query and tail endpoints.

The route uses an Envoy Gateway `BackendTrafficPolicy` that prefers local-zone
Loki gateway endpoints, actively checks `/ready`, and passively ejects
endpoints returning repeated 5xx responses before falling back to
Cilium-synchronized remote endpoints. The existing JWT SecurityPolicy remains
required. The K8GB GSLB uses `failover` with the site's datacenter geotag as
`primaryGeoTag`, so each site's DNS answer prefers its own healthy Loki route
and falls back to the peer when local Loki is unavailable. This is site-primary
failover; GeoIP/EDNS-based client location selection remains deferred.

Resolve the ignored dependency locally and render both fleet roles:

```bash
helm dependency build Observability/Logs
helm lint Observability/Logs --strict
helm template logs Observability/Logs --namespace core-prod
helm template logs Observability/Logs --namespace core-prod \
  --set loki.gateway.replicas=0 --set loki.distributor.replicas=0 \
  --set loki.ingester.replicas=0 --set loki.querier.replicas=0 \
  --set loki.queryFrontend.replicas=0 --set loki.queryScheduler.replicas=0 \
  --set loki.indexGateway.replicas=0 --set loki.compactor.replicas=0 \
  --set loki.ruler.replicas=0
```

Inspect the rendered config and workloads. On YXL, confirm all Loki processes
receive the User Secret references, fixed chunks bucket, and expansion flag;
the User claim must specify the Garage backend and service account. On Home1,
confirm Loki remains disabled and its MinIO claim is unchanged. Internal
addresses must use the component Services, stateful PVCs must retain,
`loki-core` must select gateway pods on port `3100`, and only the intended
global Service has global annotations.

After reconciliation, verify DC1 replica and ring health, ingestion from both
sites into tenant `core`, an existing query within `core`, a new uniquely
labelled stream, compactor/ruler S3 access, Canary success, Mimir metrics,
synchronized Home1 endpoints, accepted route/policy conditions, rejection of
requests without a tenant header, and rejection of an unauthenticated public
query. Historical `fake` data remains stored but outside normal `core`
queries. Do not print production logs, generated bucket names, or credentials.

## Migration and recovery

Chart 6.46.0 cannot run SingleBinary and Distributed targets together. The
rollout follows Grafana's
[SSD-to-Distributed migration guide](https://grafana.com/docs/loki/latest/setup/migrate/ssd-to-distributed/)
through supported transitions:

1. `SingleBinary<->SimpleScalable`: run the existing three single-binary
   replicas alongside the simple-scalable targets. `loki-core` remains on the
   single-binary Service while the S3-backed targets warm up.
2. `SimpleScalable<->Distributed`: after stage one is healthy, remove the
   single-binary target, start all Distributed components beside the scalable
   targets, and point the same `loki-core` Service at the chart gateway.
3. `Distributed`: after checking ingestion and queries through the stable
   Service, scale the simple-scalable targets to zero.

The ingester flushes its WAL on shutdown. The transition requires temporary
capacity for both topologies, which was checked on YXL before rollout. Keep the
old retained single-binary PVCs through the observation window. Verify each
stage before publishing/reconciling the next one; the next stage is not
automatically applied until its health checks pass.

If validation fails, restore the prior Git revision and point `loki-core` back
to the three ready single-binary pods before removing distributed workloads.
That revision uses the existing MinIO `User` claim again. MinIO objects and
retained PVCs are left in place, but the stores are not synchronized: writes
made after cutover remain in Garage and will not appear after rollback. The
Garage buckets have Retain deletion policy; check the User Composition's key
deletion behavior before reverting the claim, and preserve the buckets until
they are no longer needed. Home1 remains dependent on DC1 and ClusterMesh;
this change does not add a second serving site.
