# CoRE-Backplane AAA Stack

This chart deploys CoRE's authentication, authorization, and accounting
services. Authentik provides the primary identity service; local templates add
Vault-backed database and outpost credentials, LDAP/RADIUS/proxy outposts,
Gateway API routing and policy, multi-cluster backends, and an optional legacy
OpenLDAP proxy. See the [parent stack overview](../README.md).

The fleet entry point is
[`Apps/AAA/AAA.yaml`](../Apps/AAA/AAA.yaml). It selects bare-metal clusters,
marks one cluster as the credential hub, and injects cluster identity,
environment, database, service-discovery, and TLS-mount values through Lovely.
Those merged values are authoritative for deployed clusters;
[`values.yaml`](values.yaml) contains shared defaults.

## Architecture

Every selected cluster receives:

- the upstream Authentik server and worker;
- ExternalSecrets for database credentials and the shared Authentik service
  user;
- the current `idp.mylogin.space` HTTPRoute and a separate K8GB route for
  `idp.gslb.mylogin.space`, plus Envoy Gateway traffic/security
  policies and cross-namespace ReferenceGrants;
- the `aaa-core-authentik` Cilium ClusterMesh Service, which publishes local
  Authentik server endpoints to peer clusters with local affinity; and
- optional LDAP, RADIUS, and proxy outpost Deployments and Services; and
- optional Envoy `Backend` objects for peer Authentik clusters.

The current HTTPRoute hostname comes from `route.hostnames`, which the fleet
ApplicationSet sets to `idp.mylogin.space`. When ClusterMesh is enabled, this
non-GSLB route targets the `aaa-core-authentik` global Service; the legacy
`dc1-k3s-node1` target keeps using its local Authentik Service because it does
not create the ClusterMesh Service. The separate K8GB HTTPRoute uses
`idp.gslb.mylogin.space` as the per-cluster route and is referenced by
a `Gslb` advertising `idp.mylogin.space`. K8GB owns the global DNS decision;
the per-cluster route sends traffic only to the local Authentik Service. The
AAA GSLB uses the `failover` strategy with `primaryGeoTag: home1`, making the
YVR `core-home1-talos-prod` site the hub while retaining the YXL `dc1` site as
the failover peer. Every AAA child Application receives that primary geotag so
both K8GB controllers reconcile the same hub selection. The
current route can still include explicitly configured peer Backends. The same
external origin is supplied to Authentik through
`AUTHENTIK_WEB__BASE_URL`; Authentik requires only the scheme and host,
without a path. See the [K8GB HTTPRoute resource reference](https://www.k8gb.io/latest/resource_ref/)
and [Authentik base URL
documentation](https://docs.goauthentik.io/install-config/configuration/#authentik_web__base_url).

The ApplicationSet sets `authentik.listen.trusted_proxy_cidrs` to the cluster's
`cluster.kubernetes.io/pod-cidr-v4` annotation. The Cluster Composition derives
that annotation from the configured pod network, so Authentik accepts forwarded
headers only from in-cluster pod addresses rather than all RFC1918 networks.
This setting applies to the Authentik Server; see its [reverse proxy
documentation](https://docs.goauthentik.io/install-config/reverse-proxy/).

Both the primary and K8GB Authentik HTTPRoutes add the
`Strict-Transport-Security: max-age=31536000; includeSubDomains` response
header at Envoy Gateway. The header is emitted only on HTTPS Gateway routes;
the deployment does not enable the optional preload directive.

The [AAA chart values](values.yaml) set Authentik's default and session-scoped
direct database connections to `psql-int.mylogin.space`. The [PostgreSQL fleet
ApplicationSet](../Apps/Storage/PSQL.yaml) places the writable hub at HOME1 and
publishes this global name from its master Service. The [AAA fleet
ApplicationSet](../Apps/AAA/AAA.yaml) keeps the DC1 Talos server's default
connection on that global primary hostname too. The server keeps the global
direct endpoint for Channels LISTEN/NOTIFY, worker advisory locks, and startup
migrations, following [Authentik's pooler guidance](https://docs.goauthentik.io/install-config/configuration/#session-scoped-operations-and-transaction-mode-poolers).
Authentik's applicable cache timeouts are 900 seconds: general cached data,
flow plans, policies, and application-policy results through
`AUTHENTIK_CACHE__TIMEOUT`, `AUTHENTIK_CACHE__TIMEOUT_FLOWS`,
`AUTHENTIK_CACHE__TIMEOUT_POLICIES`, and
`AUTHENTIK_CACHE__TIMEOUT_APPLICATION_POLICIES`. Changing flow bindings,
policies, or application access may require starting a new flow execution or
waiting for the existing cache entry to expire.
Server-side cursors remain enabled (`AUTHENTIK_POSTGRESQL__DISABLE_SERVER_SIDE_CURSORS=false`)
for the direct PostgreSQL connections. Pgpool-II has backend connection caching
enabled, not transaction-mode pooling. Authentik documents setting
`AUTHENTIK_POSTGRESQL__DISABLE_SERVER_SIDE_CURSORS` to `true` for transaction
pooling or cursor-related errors. Connection health checks and a 60-second
maximum connection age guard persistent connections.

The [PGPool configuration](../Databases/PSQL/templates/PGPool/PGPoolConfigTemplate.yaml)
routes Authentik's writes to the detected primary. Each active Authentik server
uses its site's `psql-int-rep.<cluster>.<datacenter>.<region>.mylogin.space`
replica Service for eligible reads. The fleet ApplicationSet renders that
site-local hostname as `Host0` in `aaa-authentik-read-replica`; the Service
selects available standby backends instead of pinning Authentik to individual
pod DNS records. The connection uses the existing `aaa-authentik-database`
Secret for database name, username, and password and has a 60-second maximum
age and health check before reuse. PostgreSQL and AAA select
their hubs independently: AAA's `hub` value controls the `authentik-core`
credential producer, not database leadership.

Each Authentik worker pod runs two worker processes with four Dramatiq threads
per process, providing eight concurrent background task slots per pod. This
covers PostgreSQL `LISTEN` and advisory-lock task coordination on the shared
writable `psql-int.mylogin.space` endpoint. The YXL ApplicationSet override
keeps one worker pod; other clusters use the upstream chart replica default.
The [upstream Helm chart's deployment templates](https://github.com/goauthentik/helm/tree/authentik-2026.11.0/charts/authentik/templates)
append per-component environment entries to the shared values. Server replicas
default to two with a PodDisruptionBudget; enabled workers and outposts depend
on the shared database and secret-store chain.

## Hub and spoke credential flow

`hub` changes how the `authentik-core` service credential is managed:

- On the hub cluster, a `mylogin.space/v1alpha1` `User` named
  `authentik-core` is created in the `LDAPService` group. Its generated
  connection Secret is published to Vault by a `PushSecret`.
- On spoke clusters, an `ExternalSecret` reads the same username and password
  from Vault into a local `authentik-core` Secret.

Exactly one fleet member should be the hub. Changing hubs without sequencing
the User, PushSecret, Vault data, and spoke synchronization can rotate or
remove credentials used by Authentik email or other integrations.

Database and application secrets are read from the `mainvault-core`
ClusterSecretStore:

| Kubernetes Secret | Vault path(s) | Consumer |
| --- | --- | --- |
| `aaa-authentik-database` | `AAA/Authentik/Database`, `AAA/Authentik/General` | Authentik PostgreSQL settings and secret key. |
| `authentik-core` | `AAA/Authentik/User` | Authentik email/service identity. |
| `ldap-credentials` | `AAA/Authentik/LDAP` | LDAP outpost token. |
| `radius-credentials` | `AAA/Authentik/RADIUS` | RADIUS outpost token. |
| `aaa-proxy-credentials` | `AAA/Authentik/Proxy` | Proxy outpost token. |

Secret references in Git are not secret values. Avoid printing synchronized
Secret contents during routine diagnostics.

The LDAP outpost token is sourced by
[`AuthentikLDAPSecrets.yaml`](templates/Authentik/LDAP/AuthentikLDAPSecrets.yaml)
from Vault path `AAA/Authentik/LDAP` into `ldap-credentials`. The current
deployment consumes that token for both the chart-managed LDAP outpost and the
optional PostgreSQL-hosted LDAP sidecar; no additional Authentik Workspace is
needed while that token remains synchronized.

## Prerequisites

- External Secrets with the `mainvault-core` ClusterSecretStore and PushSecret
  support.
- The `User` Crossplane API/composition used on the hub.
- An externally reachable PostgreSQL service and initialized Authentik
  database.
- Gateway API and Envoy Gateway's `BackendTrafficPolicy`, `SecurityPolicy`,
  and `Backend` CRDs.
- The shared Gateway and TLS certificate Secret injected by the ApplicationSet.
- ExternalDNS and any service-label controllers used for public/private
  exposure.
- Prometheus Operator CRDs when Authentik ServiceMonitor/rules are enabled.
- Valid Authentik outpost tokens already created for each enabled outpost.

The chart currently assumes platform-specific domains, Vault paths,
namespaces, and ReferenceGrant consumers. It is not portable without reviewing
the local templates.

## Important values

### Platform values

| Value | Meaning |
| --- | --- |
| `env` | Environment included in resource names and labels. |
| `cluster.name`, `cluster.domain` | Cluster identity and Kubernetes service DNS suffix. |
| `datacenter`, `region` | Form LDAP/RADIUS DNS names and peer identity. |
| `hub` | Selects credential producer (`User` + `PushSecret`) or consumer (`ExternalSecret`) behavior. |
| `gateway.name`, `gateway.namespace` | Parent Gateway used by the Authentik HTTPRoute. |
| `peers` | Additional Envoy backends, each with `cluster` and IP `endpoint`. |
| `authentik` | Values passed to the upstream Authentik chart plus local outpost settings. |
| `openldap.enabled` | Enables the legacy OpenLDAP proxy; disabled by default. |

### Authentik

The upstream subchart consumes `authentik.authentik` for application
configuration and `authentik.global`, `server`, `worker`, and related
deployment settings. Current defaults:

- use an external PostgreSQL host;
- load database credentials and `AUTHENTIK_SECRET_KEY` from
  `aaa-authentik-database`;
- retain background task records for 12 hours before worker cleanup;
- load email credentials from `authentik-core`;
- run two server replicas with a PDB;
- expose the ClusterMesh-facing `aaa-core-authentik` Service as a LoadBalancer
  on `10.1.1.77` with local external-traffic routing;
- enable server metrics, ServiceMonitor, and Prometheus rules;
- enable LDAP, RADIUS, and proxy outposts.

The ApplicationSet mounts `myloginspace-default-certificates` into Authentik
workers. Authentik discovers certificates by the directory containing
`tls.crt` and `tls.key`; the mount directory is cluster-specific, with an
established `tls` exception for the DC1 Talos cluster.

The DC1 and HOME1 `aaa-core-authentik` Services carry PureLB fixed-address
annotations for `10.1.1.77`, using the `anycast` and `core-anycast` ServiceGroups
respectively.

`AUTHENTIK_WORKER__TASK_EXPIRATION` is set to `hours=12` for the chart's
Authentik containers. Authentik's workers purge expired tasks on their cleanup
interval; this changes when a task becomes eligible for deletion and does not
remove task records immediately. See Authentik's [worker configuration](https://docs.goauthentik.io/install-config/configuration/configuration/)
and [background task lifecycle](https://docs.goauthentik.io/worker/).

### Outposts

| Values | Resources and ports |
| --- | --- |
| `authentik.ldap.enabled`, `replicas` | LDAP outpost Deployment, token ExternalSecret, and cluster-scoped Service exposing TCP/UDP 389, 636, and metrics 9300. |
| `authentik.ldap.autoscaling` | Enables the LDAP outpost HPA with 2–4 replicas, CPU/memory targets, and stabilized scale-up/scale-down behavior. |
| `authentik.ldap.service.externalDNSHostname` | Publishes the local LDAP Service through ExternalDNS when set; only HOME1 sets it. |
| `authentik.ldap.clusterMesh.enabled` | Creates the dedicated LDAP global Service and opts it into Cilium global-service discovery and EndpointSlice synchronization. |
| `authentik.ldap.globalService` | Configures the global Service type, class, annotations, labels, node-port allocation, external traffic policy, and traffic distribution. It remains `ClusterIP` by default. |
| `authentik.ldap.globalService.externalDNSHostname` | Publishes the global LDAP Service through ExternalDNS when set by the ApplicationSet. |
| `authentik.ldap.k8gb.enabled`, `service` | Enables the LDAP Service-mode Gslb and its separate site-local LoadBalancer Service. |
| `authentik.radius.enabled`, `replicas` | RADIUS outpost Deployment and Service exposing TCP/UDP 1812 and metrics 9300. |
| `authentik.radius.additionalExternalDNSHostname` | Optional additional hostname appended to the RADIUS Service's cluster-specific ExternalDNS hostname. |
| `authentik.radius.clusterMesh.enabled` | Opts the RADIUS Service into Cilium global-service discovery and EndpointSlice synchronization. |
| `authentik.radius.service` | Configures the RADIUS Service type, class, annotations, labels, node-port allocation, external traffic policy, and traffic distribution. It remains `ClusterIP` by default. |
| `authentik.radius.k8gb.enabled` | Enables the RADIUS Service-mode Gslb; disabled in every fleet target. |
| `authentik.proxy.enabled`, `replicas` | Proxy outpost Deployment, token ExternalSecret, Service on port 80, and `/outpost.goauthentik.io` HTTPRoute. |

LDAP pods include a full Authentik server sidecar using the pinned server image
and `aaa-authentik-database` Secret; the LDAP container connects to it at
`http://127.0.0.1:9000`. RADIUS and proxy outposts connect to the local
Authentik Service. All outpost tokens determine outpost identity and
authorization. Authentik's
[outpost deployment documentation](https://docs.goauthentik.io/add-secure-apps/outposts/)
describes the standard separate-container model.

The owning ApplicationSet enables [Cilium global Services](https://docs.cilium.io/en/stable/network/clustermesh/global-services/)
for LDAP and RADIUS on the two Talos ClusterMesh peers. It leaves the legacy
K3s target local. LDAP uses a dedicated `myloginspace-ldap-global` Service;
the existing `myloginspace-ldap` Service remains cluster-scoped. The global
LDAP Services publish `ldap-dc1.mylogin.space` and `ldap-home1.mylogin.space`
from the ApplicationSet's `datacenter` and `domainRoot` values. Each has the
`wan-mode: public` label required by ExternalDNS, but no `lan-mode` label.
Only HOME1's local LDAP Service publishes
`ldap.core-home1-talos-prod.home1.yvr.mylogin.space`. Global Services have
identical names and namespaces on the mesh peers, so Cilium can combine their
backends. Both outposts' global Services use
[`local` service affinity](https://docs.cilium.io/en/stable/network/clustermesh/affinity/),
preferring same-cluster endpoints when they are available and failing over to
remote endpoints when no local endpoint is available. EndpointSlice
synchronization is also enabled so Kubernetes-aware discovery clients can
observe remote endpoints. Disable either outpost's `clusterMesh.enabled` value
for a cluster before intentionally removing that cluster's backends from the
global Service.

RADIUS continues to append its optional additional hostname to its existing
Service's [ExternalDNS annotation](https://kubernetes-sigs.github.io/external-dns/latest/docs/annotations/annotations/#external-dnsalphakubernetesiohostname).
The ApplicationSet assigns `radius.mylogin.space` only to
`core-dc1-talos-prod`. Per-cluster list-generator values under
`authentik.ldap` and `authentik.radius` set each outpost's `enabled`,
`clusterMesh.enabled`, and `k8gb.enabled`. LDAP's `anycastIP` and
`globalService.serviceGroup` configure its LoadBalancer; RADIUS's `anycastIP`
and `service.serviceGroup` configure its LoadBalancer. The ApplicationSet
injects the PureLB address and ServiceGroup annotations; the chart renders
them as generic Service annotations.

K8GB [LoadBalancer Service mode](https://www.k8gb.io/latest/lbservice-integration/)
advertises `ldap.gslb.mylogin.space` from the existing global LDAP Service.
The Service uses PureLB's [fixed-address annotation](https://purelb.io/docs/operations/services/)
for `10.1.1.36`, allocated from `anycast` in YXL and `core-anycast` in YVR.
The existing RADIUS Service uses `10.1.1.18` from the same site pools, while
its K8GB Gslb remains disabled. Its LoadBalancer spec clears the previous
`66.165.222.113` external IP. The [Cluster claims](../Operations/Clusters/README.md)
reserve both `/32` addresses in each ServiceGroup. Cilium still synchronizes
remote EndpointSlices for the LDAP Service; verify K8GB's per-site health
behavior with a local outpost down
before relying on DNS failover.
The ApplicationSet no longer publishes LDAP ExternalDNS names. Verify that the
LDAP outpost presents a certificate valid for the GSLB hostname before using
`ldap.gslb.mylogin.space:636` with TLS certificate validation.
The Cloudflare ExternalDNS controller currently runs with `--policy=upsert-only`;
removing the old Service annotation does not delete an existing
LDAP DNS records or their ownership TXT records. Remove those
records after the new GSLB name is verified and consumers have migrated.

Current template coupling requires special care:

- the RADIUS credential ExternalSecret is conditional on
  `authentik.ldap.enabled`, not `authentik.radius.enabled`;
- the proxy Service is conditional on `authentik.radius.enabled`, while its
  Deployment and route are conditional on `authentik.proxy.enabled`.

Until those conditions are corrected, changing the feature flags
independently can produce a Deployment without its credentials or Service.
Always inspect the rendered resource set.

### Multi-cluster routing

Each `peers[]` item renders an Envoy Gateway `Backend` named
`aaa-server-<cluster>` pointing to `<endpoint>:80`. The main HTTPRoute includes
all peer Backends at weight 1 alongside the ClusterMesh global Service when
enabled, or the local Authentik Service on the legacy target.

Example:

```yaml
peers:
  - cluster: core-home1-talos-prod
    endpoint: 192.0.2.20
```

Peer endpoints must be reachable from the Gateway data plane and must serve
the same Authentik deployment/state. Verify database sharing, signing
material, session behavior, certificate handling, health checks, and failure
behavior before adding a peer.

### Legacy OpenLDAP

`openldap.enabled` creates a ConfigMap and a single-replica Deployment running
a platform-specific OpenLDAP image. It proxies the configured
`openldap.upstreamURI` (default `ldaps://ldap.gslb.mylogin.space:636`) and
mounts the configured TLS Secret. No Service is created by these templates. This path is disabled by
default and should be treated as legacy rather than a general OpenLDAP chart.

## Gateway and authorization policy

`aaa-authentik` attaches to the configured shared Gateway and serves
`idp.mylogin.space`; `aaa-authentik-k8gb` separately serves the
`idp.gslb.mylogin.space` K8GB route. Neither route uses the
`wan-mode` label: the K8GB route publishes its explicit hostname through the
ExternalDNS annotations and K8GB's `Gslb` resource advertises the global
hostname. Each route has a dedicated `/outpost.goauthentik.io` rule with
30-second backend and 45-second request timeouts, while the general `/` rule
allows 60 seconds to the backend and 75 seconds end-to-end. The general rule
also retries five times for HTTP 404/500 responses with a 100 ms backoff. A
SecurityPolicy applies CORS rules to both routes, while the shared
BackendTrafficPolicy supplies circuit breaking and least-request balancing
without overriding the per-path timeouts. It caps each Envoy backend cluster at
1024 connections, 1024 parallel requests, and 1024 pending requests, matching
the configured Authentik web concurrency envelope without allowing an
unbounded Envoy queue.

The ReferenceGrant permits SecurityPolicies from a fixed set of namespaces to
reference the Authentik server and proxy Services. Adding a namespace expands
which workloads may delegate authentication to AAA; review it as an
authorization boundary. `core-net-prod` is included for the OpenNMS Insight
SecurityPolicy, whose workload requires that namespace's privileged Pod
Security profile for `NET_RAW`.

`aaa-core-authentik` is a separate internal Service for cross-cluster
consumers on the configured ClusterMesh peers. Cilium marks it global, shares
the service identity across the ClusterMesh members, synchronizes EndpointSlices,
and prefers local-cluster endpoints. Its Kubernetes `trafficDistribution` is
`PreferSameNode`, preferring Authentik server endpoints on the client node and
falling back to the same zone or wider endpoint set when needed. It selects
only the Authentik server pods and exposes the upstream chart's HTTP and HTTPS
ports. The non-GSLB route uses this global Service when ClusterMesh is enabled;
the GSLB route and the legacy target continue to use the site-local
`aaa-authentik-server` Service. See the [Cilium global Services
documentation](https://docs.cilium.io/en/stable/network/clustermesh/global-services/),
Kubernetes' [Service traffic distribution documentation](https://kubernetes.io/docs/concepts/services-networking/service/#traffic-distribution),
and [Kubernetes Service documentation](https://kubernetes.io/docs/concepts/services-networking/service/).

The fleet ApplicationSet derives the HTTPRoute and K8GB route hostnames from
its `domainRoot`; the chart defaults remain literal. The Gateway section name,
CORS origin, Vault paths, and some namespaces/domains are currently hardcoded. The
`gateway.sectionName` value is present but the Route currently uses a fixed
section name.

## Rendering and validation

Update dependencies only when intentionally changing the locked Authentik
version:

```sh
helm dependency build AAA
```

Render defaults:

```sh
helm lint AAA
helm template aaa AAA --namespace core-prod > /tmp/aaa.yaml
```

To reproduce a cluster, copy its `hub`, `cluster`, `datacenter`, `region`, and
outpost `authentik.ldap`/`authentik.radius` values from the
[AAA ApplicationSet](../Apps/AAA/AAA.yaml) into a temporary values file,
mapping each `anycastIP` and `serviceGroup` into its Service's
`annotations.purelb.io/addresses` and `annotations.purelb.io/service-group`.
The Lovely merge also supplies Authentik service annotations, labels,
PostgreSQL settings, and worker TLS mounts.

Before syncing, inspect:

- which cluster is the only hub;
- every Secret producer, target name, store, and Vault property;
- PostgreSQL hostname and database credentials;
- the DC1 Talos server's local PGPool and read-replica endpoints, global direct
  endpoint, and the disabled worker's older local direct endpoint;
- Authentik server/worker images, replicas, PDB, probes, and resources;
- enabled outpost Deployments, matching Secrets and Services;
- LDAP GSLB hostname, PureLB address and pool on both sites, the remaining
  RADIUS ExternalDNS hostnames, and Cilium global-service annotations only on
  intended ClusterMesh members;
- Route parent references, peer endpoints, timeouts, and policy targets;
- TLS Secret names and worker mount paths; and
- CRD/API compatibility for Authentik, External Secrets, Gateway/Envoy, and
  Crossplane resources.

The Authentik server uses an HPA with two to four replicas, scaling at 70% CPU
or 80% memory utilization. Its resource requests and limits are defined in
[`values.yaml`](values.yaml) so those utilization targets are measurable. The
Authentik HTTP routes use an Envoy Gateway `BackendTrafficPolicy` with a 1,024
connection circuit-breaker limit and least-request load balancing, so new
sessions prefer the Authentik replica with the fewest active requests.
Authentik LDAP and proxy outpost resource requests and limits are defined
in [`values.yaml`](values.yaml) under `authentik.ldap.resources` and
`authentik.ldap.server.resources` and `authentik.proxy.resources`; the fleet
ApplicationSet only supplies
cluster-specific topology and endpoint settings.

Changing the server read-replica endpoint requires restarting its pods. Before
reconciliation, verify the rendered site-local `psql-int-rep` hostname and the
`aaa-authentik-read-replica` ConfigMap on DC1 Talos and HOME1. Confirm the
Service resolves to healthy standby backends and cross-site routing and TLS
work.
On DC1 Talos, confirm PGPool sees a writable HOME1 backend and the global
`psql-int.mylogin.space` name resolves to its master. After reconciliation,
confirm server writes reach the primary, eligible reads reach the site-local
replica Service, and replication lag permits
complete browser login, OIDC token issuance, and outpost authentication. A
reachable PostgreSQL standby alone does
not prove Authentik is healthy: replica lag can make recent writes invisible to
the next read, and loss of all replica endpoints can interrupt reads even while
the global primary remains available. If the PostgreSQL hub moves, update the
AAA read-replica site selection in the same change and validate the endpoint
before rolling Authentik. To roll back read replicas for a cluster, clear its
`readReplicaHosts` ApplicationSet list and reconcile the server Deployment;
eligible reads then return to the primary. Roll back the DC1 server routing by
removing its ApplicationSet patch and reconciling the server Deployment; this
does not promote PostgreSQL or change stored identity data.

After reconciliation:

```sh
kubectl -n core-prod get pods,pdb,svc,httproute
kubectl -n core-prod get externalsecret,pushsecret
kubectl -n core-prod get backend,backendtrafficpolicy,securitypolicy
kubectl -n core-prod describe externalsecret authentik-database-prod-sync
kubectl -n core-prod logs deploy/aaa-authentik-server
kubectl -n core-prod logs deploy/aaa-authentik-worker
```

Names may vary with the Helm release. First check ExternalSecret readiness and
PostgreSQL connectivity, then Authentik migrations/server readiness, worker
health, outpost token validity, Gateway routing, and finally external DNS.

## Known application-list latency

The Authentik admin Applications page can take close to one second or more to
load. The affected endpoint is `/api/v3/core/applications/`. This is a known
upstream Authentik performance bug involving redundant application queries and
stale PostgreSQL planner statistics; track [Authentik issue
#25288](https://github.com/goauthentik/authentik/issues/25288) for the current
upstream status.

The observed Home1 profile showed approximately 0.7 seconds average request
latency across the two server replicas, while the corresponding application
SELECT statements normally executed in roughly 10–12 ms. PostgreSQL had stale
estimates for Authentik's small policy/application tables and `jit` was enabled,
which can make a poor multi-join plan substantially slower. This indicates an
Authentik ORM/policy-evaluation and planner-statistics problem rather than
general PostgreSQL CPU, connection, or storage saturation.

### Temporary database remediation

After confirming the active writable PostgreSQL primary, refresh the affected
planner statistics with the standard PostgreSQL [`ANALYZE`](https://www.postgresql.org/docs/17/sql-analyze.html)
command:

```sh
kubectl --context logged-user -n core-prod exec <active-psql-primary> -c postgres -- \
  psql -U postgres -d <authentik-database> -v ON_ERROR_STOP=1 -c \
  'ANALYZE authentik_policies_policybindingmodel;
   ANALYZE authentik_core_application;
   ANALYZE authentik_core_provider;
   ANALYZE authentik_providers_oauth2_oauth2provider;'
```

Recheck the application-list latency after refreshing statistics. If it remains
slow, compare a controlled test with PostgreSQL JIT disabled for the Authentik
database/session; do not change the production PostgreSQL setting without a
reviewed PSQL change and a rollback plan. The `ANALYZE` action is maintenance
only and does not modify Authentik records, permissions, or credentials.

## Change safety and recovery

- AAA is a shared login dependency. Preserve an Authentik admin or break-glass
  account before changing database credentials, secret keys, OAuth signing
  certificates, routes, or authorization policy.
- Changing `AUTHENTIK_SECRET_KEY`, the database, or signing material can
  invalidate sessions or make encrypted state unusable.
- Verify email and service credentials after a hub change or Vault rotation.
- Roll server replicas gradually and confirm worker migration completion
  before declaring an upgrade healthy.
- Test LDAP, LDAPS, RADIUS, proxy outpost, browser login, token issuance, and
  an application callback independently.
- Removing a peer should not remove the last healthy identity backend; adding
  one should not route users to an unready or inconsistent instance.
- The ApplicationSet preserves resources on generated Application deletion.
  Inspect Argo CD and Kubernetes ownership before expecting deletion to clean
  up Secrets, database state, or identity objects.

Record the running Authentik version, database backup/recovery point, healthy
replicas, ExternalSecret status, and a tested login path before upgrades.
