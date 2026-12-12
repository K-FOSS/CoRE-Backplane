# CoRE-Backplane Network/Insight Stack

This Helm rendering unit deploys a basic, single-replica OpenNMS Horizon
instance and site-local Minions. The owning `Apps/Network/Insight.yaml`
ApplicationSet selects the configured bare-metal infrastructure sites and
deploys into `core-net-prod`. OpenNMS is enabled at Home1 and a Minion-only
release is enabled at DC1 by default. That namespace enforces the privileged Pod Security profile
required for OpenNMS's narrowly scoped `NET_RAW` capability. Lovely injects the
target's region, datacenter, cluster domain,
site-local PostgreSQL hostname, local provider names, and administrative Secret
name. The deployment uses the writable `psql-home1-yvr` cluster owned by
`Apps/Storage/PSQL.yaml`, not the fleet-wide `psql-main` replication topology or
PGPool endpoint.

The chart pins the
[BJW-S common library 5.0.1](https://github.com/bjw-s-labs/helm-charts/tree/common-5.0.1/charts/library/common)
to generate the StatefulSet, init containers, claim templates, Service,
HTTPRoute, ConfigMap, and NetworkPolicy from `templates/common.yaml`. The
OpenNMS-specific User claim, Authentik Workspace, SecurityPolicy, and
NodeFeatureRule remain direct templates because they are site or controller
CRDs outside the common library's typed resource model. Common 5 requires
Kubernetes 1.31 and Helm 3.18 according to its
[v5 release notes](https://github.com/bjw-s-labs/helm-charts/releases/tag/common-5.0.0).
The target was observed at Kubernetes 1.36.3, and the pinned
[`lovely-vault-plugin` 1.2.5 renderer](https://github.com/crumbhole/lovely)
contains Helm 3.21.2; verify both again before changing either dependency.

## Home1 Minion resource requests

[The owning ApplicationSet](../../Apps/Network/Insight.yaml) injects a Home1-only
`minion.resources.requests.cpu: '100m'` override. The
[common workload template](templates/common.yaml) merges `minion.resources`
over a copy of the shared [resource defaults](values.yaml), so the OpenNMS
core and other sites retain their existing sizing. Home1 Minion keeps its
`2Gi` memory request and `2` CPU / `4Gi` memory limits.

The October 4, 2026 Home1 sample measured about `1.4m` CPU and `2.03Gi` RAM.
This lowers the CPU reservation from one core while retaining memory capacity;
short snapshots do not establish polling or startup peaks. Review Minion
registration, polling results, Kafka IPC health and trap receipt after rollout,
as described in the [upstream Minion guide](https://docs.opennms.com/horizon/36/deployment/minion/introduction.html).
To restore the former request, remove the Home1 override in Git and reconcile
the owner and Home1 child application. Resource changes recreate the single
Minion pod, briefly interrupting its work. Requests affect scheduling and CPU
shares; see [Kubernetes resource management](https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/).

## Site enablement and Minion

`Apps/Network/Insight.yaml` is the site registry for this rendering unit. Each
site entry independently sets `opennms.enabled` and `minion.enabled`. Home1 is
the current OpenNMS core and publishes its HTTP Service as a Cilium global
Service; DC1 runs a Minion-only release that connects to that core. The DC1
release also declares a selector-less Service with the same name, namespace,
and port. Cilium Cluster Mesh merges its remote Home1 endpoint into this local
service so the normal DC1 Service DNS name resolves and routes to the core.
Add a site
entry and set its Minion `id`, `location`, `coreUrl`, and Kafka bootstrap name
when extending the fleet. The location is the OpenNMS distributed-monitoring
location that owns polling for that site. OpenNMS's [Minion overview](https://docs.opennms.com/horizon/36/deployment/minion/introduction.html)
and [container configuration reference](https://docs.opennms.com/horizon/36/reference/configuration/minion-docker.html)
describe the registration and `-c` startup behavior.

The Minion first waits for its local REST listener on TCP port `8181` before
starting the health probes, with a ten-minute startup allowance. It then uses
the image-provided `/health.sh` for readiness and liveness. Readiness marks an
unhealthy Minion unavailable; liveness allows fifteen minutes of failed checks
before restarting it, so short inter-site outages do not trigger restarts
while a persistent broker or core failure can recover without manual pod
deletion. The script calls the Minion health REST probe, which includes core
echo and Kafka broker checks. See upstream
[Minion health-check setup](https://docs.opennms.com/horizon/36/deployment/minion/install.html)
and the [health REST API](https://docs.opennms.com/horizon/36/development/rest/health_rest.html).

The Minion mounts a generated `confd.toml` with `log-level = "info"`.
Confd's debug mode logs rendered configuration values, including Kafka
credentials; keep it below debug in normal operation. The Minion pod watches
its generated `opennms-minion-kafka` Secret through Stakater Reloader so a
rotated OAuth client secret is loaded without waiting for a manual restart.
OpenNMS documents the [Minion container configuration](https://docs.opennms.com/horizon/36/reference/configuration/minion-docker.html)
and the upstream [Minion confd configuration](https://github.com/OpenNMS/opennms/blob/develop/opennms-container/minion/CONFD_README.md).

Cilium Global Services need a same-name Service in each participating cluster.
Cluster Mesh shares the Home1-backed service endpoints and synchronizes their
EndpointSlices for service discovery; see [Cilium Global Services](https://docs.cilium.io/en/stable/network/clustermesh/global-services/).
This is an internal Cluster Mesh path, not an external DNS record. If it is
unavailable, check Cluster Mesh readiness in both clusters, the global
annotation on the Home1 Service, and the matching DC1 Service and synchronized
EndpointSlices.

The Minion image (`repository`, `tag`, `digest`, and `pullPolicy`) and
`nodeSelector` are values-driven. Home1 explicitly selects
`core.resolvemy.host/x86-64-v3=true`; DC1 intentionally leaves `nodeSelector`
empty and uses the pinned `opennms/minion:36.0.5` image.

Minion credentials are generated by a second `User.mylogin.space/v1alpha1`
claim. It creates a dedicated Authentik LDAP service account, assigns the
`OpenNMS Minions` group, and publishes its generated username/password to the
Minion. The core's LDAP mapping grants that group only `ROLE_MINION`. The
Kafka OIDC record named by `minion.kafka.remoteKey` must contain `client_id`
and `client_secret`; an ExternalSecret mounts the generated Kafka
configuration. The ExternalSecret renders the complete `minion-config.yaml`,
including the OAuth-backed Kafka settings for the RPC, Sink, and Twin IPC
modules. The Minion image's confd startup writes the module configuration and
enables the Kafka RPC and Sink features under `featuresBoot.d`. The same
ExternalSecret overlay writes
`/opt/minion/etc/featuresBoot.d/disable-jms.boot` with `!minion-jms` and
`!opennms-core-ipc-jms`, preventing the embedded JMS IPC features from loading.
SNMP traps and informs are enabled on each Minion through the supported
`netmgt.traps` configuration. The Minion listens on `0.0.0.0:1162/udp` as an
unprivileged process; the chart's `minion-traps` Service exposes UDP port 162
and targets that listener. Route the site's SNMP traffic to that Service (or
replace the Service exposure in the target environment) and verify receipt in
the Horizon event UI. OpenNMS documents the
[Minion trap listener configuration](https://docs.opennms.com/horizon/36/deployment/minion/install.html#receive-trap-syslog-messages)
and [SNMP trap/inform behavior](https://docs.opennms.com/horizon/36/reference/configuration/receive-snmp-traps.html).
Follow OpenNMS's [message-broker
setup](https://docs.opennms.com/horizon/36/deployment/core/setup-message-broker.html)
for the role requirement. Verify the Minion `opennms:health-check`
and that it is `up` under Configure OpenNMS → Distributed Monitoring → Manage
Minions after reconciliation.

The OpenNMS core and Minion use the shared `OpenNMS` Kafka instance ID. Keep
that ID and the exact location strings stable because they form the Kafka topic
namespace. The OpenNMS Service is global only when
`serviceGlobal.global.enabled` is true; do not enable that setting for a core whose
cross-cluster HTTP reachability has not been reviewed.

## Runtime and persistence

The StatefulSet runs the official
[`opennms/horizon` container](https://hub.docker.com/r/opennms/horizon) at
version `36.0.5`, pinned to the inspected multi-platform manifest digest. The
image is built from OpenNMS's component-specific
[`opennms-container` source](https://github.com/OpenNMS/opennms/tree/opennms-36.0.5-1/opennms-container).
The configuration follows the upstream
[Horizon 36 container installation procedure](https://docs.opennms.com/horizon/latest/deployment/core/install.html#install-core-docker):
an init container runs the guarded `-i` database/configuration initialization,
then the main container runs `-s`. The image runs as UID/GID `10001` with the
runtime-default seccomp profile. The configuration-preparation container drops
all Linux capabilities. The database-initialization and OpenNMS runtime
containers drop all capabilities and add back only `NET_RAW`, which the pinned
image's capability-bearing Java executable requires for its native ICMP
pollers. Removing `NET_RAW` from the container bounding set causes Linux to
reject Java execution with `EPERM` before OpenNMS can run its configuration
tester. The chart does not expose Karaf or syslog listeners publicly; SNMP trap
and inform ingress is described in the Minion section above.

Two ReadWriteOnce claims retain `/opt/opennms/etc` and `/opennms-data`. The
configuration claim also caches the pinned time-series plugin after its first
verified download. The data claim remains mounted for the image's reports and
MIB directories and is retained for rollback and any historical RRD files, but
the production ApplicationSet selects the integration strategy, so new
performance and latency samples are not written there. Back up both claims and
the PostgreSQL database before changing or rolling back the storage strategy.

Filesystem-backed claims can expose a `lost+found` directory at the volume
root. The pinned
[Horizon 36.0.5 entrypoint](https://github.com/OpenNMS/opennms/blob/opennms-36.0.5-1/opennms-container/core/container-fs/entrypoint.sh)
considers any such entry to be existing configuration and therefore does not
copy `share/etc-pristine`. Before the upstream `-i` initialization, the
`prepare-configuration` init container checks for the required
`opennms.properties` file, adds missing pristine configuration when it is
absent, and ensures `opennms.properties.d` and the optional `featuresBoot.d`
directory exist for mounted configuration.
This operation does not delete or overwrite existing files, so it repairs the
partially initialized claim while preserving deliberate configuration. After
reconciliation, verify all init containers complete and inspect the
`initialize` log for successful confd, config-tester, and schema initialization.

## Namespace and storage migration

The ApplicationSet moves the workload from `core-prod` to `core-net-prod`
because the former namespace rejects `NET_RAW`. This creates a new StatefulSet
and new `config` and `data` PVCs in `core-net-prod`; Kubernetes PVCs cannot move
between namespaces. The original claims remain in `core-prod` after its
StatefulSet is pruned. Do not delete them until any required configuration and
RRD history has been copied to the new claims and the monitoring workflow has
been validated. `migration.replaceStatefulSet` is `false` because the target
namespace receives a new StatefulSet and has no immutable selector to replace.

This is a clean deployment rather than a state-preserving migration. The new
`User` claim creates the distinct `opennms-insight` PostgreSQL role and database
in `core-net-prod`; the failed `core-prod` claim and its orphaned external
objects are not reused. A BJW-S raw resource creates an External Secrets
Operator
[`PushSecret`](https://external-secrets.io/v1.0.0/api/pushsecret/) in
`core-prod` and an `ExternalSecret` in `core-net-prod` to reproduce only the
PostgreSQL administrator credential through `mainvault-core`. The remote record
uses the ApplicationSet-injected
`Network/Insight/core-home1-talos-prod/PostgreSQLAdmin` key, contains no literal
credential in Git, and is retained if the PushSecret is removed. Verify the
PushSecret is synced and the target admin Secret exists before expecting the
new init container to start.

## Identity and PostgreSQL

The namespaced `User.mylogin.space/v1alpha1` claim in `core-net-prod` creates
the `opennms-insight` service identity, role, and database through the
`psql-home1-yvr` SQL and
Terraform ProviderConfigs. Both providers target the Home1 site-local cluster
through
[`provider-sql` 0.14.0](https://github.com/crossplane-contrib/provider-sql/tree/v0.14.0)
and the
[`provider-terraform` Workspace API](https://github.com/crossplane-contrib/provider-terraform).
Its stable local `opennms-creds` Secret supplies `OPENNMS_DBUSER` and
`OPENNMS_DBPASS`; no application database password is stored in Git. The
application connects to
`psql-local.core-home1-talos-prod.home1.yvr.mylogin.space` rather than PGPool or
a chart-private database.

Horizon schema installation and upgrades require a PostgreSQL superuser, as
documented by the upstream installation guide. The init container therefore
reads a synchronized copy of the local-cluster Zalando operator credential
Secret named by `postgresql.adminSecretName`. The owning ApplicationSet selects the
`opsadmin.psql-home1-yvr.credentials.postgresql.acid.zalan.do` Secret so schema
initialization targets the same database as the site-local providers; it does
not create another administrative identity. Confirm the PostgreSQL instance
permits at least the
[70 connections required by the default Horizon pools](https://docs.opennms.com/horizon/latest/deployment/core/install.html#setup-postgresql-pool-size).

The current `sso-user` Composition orphans PostgreSQL roles, databases, and
grants on deletion. Removing the claim or Argo CD Application is not proof that
database state or credentials were removed.

## Kafka message broker

Production enables Horizon's Kafka IPC strategy against the external TLS
listener owned by the
[`Apps/EventStream/Kafka.yaml`](../../Apps/EventStream/Kafka.yaml)
ApplicationSet. Kafka uses Authentik OAuth2 JWT validation and enables OAuth
over SASL/PLAIN for compatible clients; the listener and token flow follow
[Strimzi's OAuth configuration](https://strimzi.io/docs/operators/0.45.2/deploying.html#con-oauth-server-configuration-str)
and Horizon's [message broker setup](https://docs.opennms.com/horizon/36/deployment/core/setup-message-broker.html).

The Kafka Workspace writes its generated `client_id` and `client_secret` to
`core-kafka-oidc` in `core-prod`. A Kafka `PushSecret` stores those fields in
CoreVault at `EventStream/Kafka/OIDC`; this chart's `ExternalSecret` restores
them as `core-kafka-oidc` in `core-net-prod`. The ExternalSecret renders the
complete `kafka.properties` file into that target Secret, and both the
initialization and runtime containers mount it directly. Credentials are not
exposed as pod environment variables. The file uses SASL/PLAIN over TLS. No
credential value is rendered in Git. Removing the claims or applications does
not prove that the Authentik
client or vaulted record was revoked; inspect the Workspace, PushSecret,
ExternalSecret, and provider state explicitly.

The configured broker address is the site-local external bootstrap hostname on
port `9094`. Verify that its certificate covers both the bootstrap and broker
advertised names, that the Kafka Workspace and PushSecret are Ready before the
OpenNMS ExternalSecret is expected to sync. The PushSecret and spoke
ExternalSecret reconcile every five minutes; when the spoke Secret changes,
the targeted [Stakater Reloader Secret annotation](https://github.com/stakater/Reloader#how-to-use-reloader)
rolls the OpenNMS StatefulSet so its mounted `kafka.properties` reloads. Check
the ExternalSecret `refreshTime`, pod start time, and Horizon logs for healthy
Kafka IPC connections. Horizon's [Kafka tuning
reference](https://docs.opennms.com/horizon/36/reference/configuration/tuning-kafka.html)
and [Kafka producer documentation](https://docs.opennms.com/horizon/36/operation/deep-dive/kafka-producer/kafka-producer.html)
cover topic behavior and operational checks.

## Flow intake

The OpenNMS-enabled site entries in `Apps/Network/Insight.yaml` enable a
separate pmacct flow application. The pinned official
[`pmacct` containers](https://github.com/pmacct/pmacct/blob/master/docs/DOCKER.md)
run two `nfacctd` listeners for NetFlow v5/v9 and IPFIX on ports `2055` and
`4739`, plus one `sfacctd` listener for sFlow v5 on port `6343`. The Service is
a `LoadBalancer` by default, preserves the exporter source address with
`externalTrafficPolicy: Local`, and accepts optional platform-specific
annotations through `flow.service.annotations`.

Each daemon uses the pmacct PostgreSQL plugin and writes five-minute accounting
aggregates to the database created by the dedicated
`User.mylogin.space/v1alpha1` claim named `<release>-flow`. The claim publishes
its generated credentials in `flow.database.credentialsSecretName`; the
PostgreSQL administrator Secret is used only by the flow init container to
create the pinned `acct_v4` schema and grant the flow role access. The database
is site-local, using the same `postgresql.host` and provider pair as the core;
it is not a chart-private PostgreSQL instance. pmacct's
[`CONFIG-KEYS` reference](https://github.com/pmacct/pmacct/blob/master/CONFIG-KEYS)
describes the listener and plugin settings. The flow aggregate key includes
source and destination AS (`src_as`, `dst_as`) and does not aggregate MAC addresses. pmacct SQL
table version 6 requires compatibility columns for `class_id`, `mac_src`, and
`mac_dst`; those columns are fixed to blank/zero defaults and are not populated
as metadata by this configuration. The schema uses pmacct SQL table version 6 because that version
supports IP addresses and AS numbers together; the PostgreSQL mapping is
documented in pmacct's [`README.pgsql`](https://github.com/pmacct/pmacct/blob/master/sql/README.pgsql).
The flow init migration resets these compatibility fields to defaults for
existing rows and rebuilds the primary key, so no actual MAC metadata is
retained by the flow pipeline.

ASN values are not inferred by PostgreSQL. For NetFlow/IPFIX, pmacct uses AS
fields carried by the exporter when present. If the exporter does not send
them, pmacct must be given an appropriate BGP/routing lookup source; otherwise
the corresponding `as_src` or `as_dst` value remains zero. The source and
destination IPs are correlated to ASNs by pmacct before the SQL plugin writes
the aggregate row, and the ASN becomes part of that row's key.

When `flow.asnLookup.enabled` is true, the flow Pod's ASN sidecar queries the
recent detail IPs in PostgreSQL every four hours, submits them in bulk to
[Team Cymru's public IP-to-ASN service](https://www.team-cymru.com/ip-asn-mapping),
and writes origin-ASN/prefix entries to pmacct's `networks_file`. It atomically
replaces the map and sends `SIGUSR2` to reload it; if the public lookup fails,
the previous map remains in place. Team Cymru reports a four-hour BGP refresh
cadence, so this is attribution for public origin routes rather than a
real-time guarantee. Private or unrouted addresses remain ASN `0`.
Results are persisted in the `flow_asn_cache` table; subsequent refreshes send
only currently observed public IPs absent from that table, avoiding repeated
requests for known addresses. The cache is updated with the latest returned
prefix, origin ASN, prefix country, and prefix registry when a new lookup
succeeds. Country and registry are RIR prefix metadata, not geolocation.
Static entries in `flow.asnLookup.staticMappings` are retained across refreshes.
Each entry accepts either one `range` or multiple `ranges`, for example:

```yaml
- asn: '64567'
  ranges: ['172.16.0.0/12', '192.168.0.0/12']
```

The default includes `{asn: '6327', range: '10.0.0.0/24'}` for the configured
private network. Hourly, daily, monthly, and yearly rollups retain
`as_src`/`as_dst` dimensions, allowing traffic summaries to be grouped by ASN
pair instead of only by period.
pmacct's [map refresh and flow augmentation documentation](https://github.com/pmacct/pmacct/blob/master/docs/FLOW_AUGMENTATION_PROCESS_DESCRIPTION.md)
describes the lookup precedence and reload behavior. Disable the public lookup
with `flow.asnLookup.enabled: false` when outbound WHOIS access is not allowed.

The flow Pod also runs the pinned
[`sql_exporter`](https://github.com/burningalchemist/sql_exporter) sidecar. Its
annotated Service is discovered by the site Alloy collector and exposes
`opennms_flow_received_per_second` (five-minute average flow records per
second), `opennms_flow_bytes_per_second`, and
`opennms_flow_storage_bytes` plus `opennms_flow_database_size_bytes` for the
whole PostgreSQL database. The rate is a planning signal, not a guarantee
of future growth: combine it with the storage gauge and PostgreSQL table
retention/compaction policy when forecasting capacity. The exporter assembles
its connection from the site-local host and the flow claim's Secret-backed
username/password; no password is stored in a ConfigMap or Git.

The flow Service is scraped every 30 seconds through a
[`ServiceMonitor`](https://prometheus-operator.dev/docs/api-reference/api/#servicemonitor)
consumed by the existing Alloy ServiceMonitor integration. The SQL exporter
also refreshes its query cache every 30 seconds.

Detailed flow rows are retained for approximately two hours by the default 30-minute
`<release>-flow-retention` CronJob. It replaces closed periods older than the
configured `flow.retention.detailHours` value in `flow_hourly`, removes those
rows from `acct_v4`, and rebuilds daily, monthly, and yearly summaries from
the rollup tables in the same PostgreSQL transaction. Change
`flow.retention.schedule`, `flow.retention.detailHours`, or disable the job
with `flow.retention.enabled: false` through the ApplicationSet values.
The job uses the flow claim credentials, while the existing admin-only init
container owns creation and grants for the summary tables. Review a successful
Job and the summary tables before reducing the detail retention window; the
cleanup is intentionally destructive for the deleted detail rows.
The job uses the Kubernetes
[`CronJob`](https://kubernetes.io/docs/concepts/workloads/controllers/cron-jobs/)
controller and PostgreSQL's transactional SQL; normal `DELETE` operations may
leave allocated table space reusable rather than immediately shrinking the
relation on disk.

The exporter also exposes the latest archived period as
`opennms_flow_hourly_flows`, `opennms_flow_daily_flows`, and
`opennms_flow_monthly_flows`, with corresponding `_bytes` metrics. Empty
summary tables export zero rather than disappearing from the scrape.

The `OpenNMS Flow Capacity` dashboard is auto-imported into the Grafana
`OpenNMS` folder through the existing labelled-ConfigMap sidecar integration;
see the [Grafana dashboard sidecar documentation](https://github.com/grafana-community/helm-charts/tree/grafana-12.10.4/charts/grafana#sidecar-for-dashboards).

NetworkPolicy permits UDP packets only from `flow.allowedCidrs`, which
defaults to RFC1918 networks. Set the CIDRs to the actual exporter networks
before enabling a non-private source. The collector does not support TCP or
TLS flow transport in this deployment. Verify the `nfacctd` and `sfacctd` logs
after sending a test export, confirm the `acct_v4` table is receiving rows, and
scrape `/metrics` without logging credentials or other sensitive configuration.
The pmacct
[NetFlow/IPFIX and sFlow quickstart](https://github.com/pmacct/pmacct/blob/master/QUICKSTART)
is the reference for daemon behavior.

To disable intake, set `flow.enabled: false` through the ApplicationSet merge
values and reconcile through Git/Argo CD. Removing the Service does not change
exporter configuration on routers or switches; disable those exporters
separately and review any retained collector logs according to cluster log
retention.

## Time-series storage

Production uses the official OpenNMS
[Prometheus RemoteWrite plugin](https://github.com/OpenNMS-Plugins/opennms-prometheus-remotewrite-plugin/tree/v2.1.0)
2.1.0, following Horizon's
[plugin deployment guidance](https://docs.opennms.com/horizon/36/deployment/time-series-storage/timeseries/prometheus-remotewrite.html),
and Horizon's
[time-series integration strategy](https://docs.opennms.com/horizon/36/deployment/time-series-storage/timeseries/configuration.html)
instead of local RRD storage. The plugin artifact comes from its immutable
[Maven Central 2.1.0 directory](https://repo1.maven.org/maven2/org/opennms/plugins/timeseries/org.opennms.plugins.timeseries.prometheus.remotewrite.assembly.kar/2.1.0/)
and must match the SHA-256 stored in `values.yaml`. The
`install-timeseries-plugin` init container downloads it only when the cached
copy on the configuration claim is absent or has the wrong digest. A first
installation therefore requires egress to `repo1.maven.org`; later starts use
the verified cache. The runtime mounts the KAR into `deploy`, enables
`opennms-plugins-prometheus-remotewrite`, and sets
`org.opennms.timeseries.strategy=integration`.

Writes go to the cluster-local central Alloy Service at
`core-collectors-alloy.core-prod` on port `9090`. Alloy's
[`prometheus.receive_http`](https://grafana.com/docs/alloy/latest/reference/components/prometheus/prometheus.receive_http/)
receiver forwards samples through the existing Mimir remote-write component,
which adds `cluster=core-home1-talos-prod` and the site `dc` label. OpenNMS
reads its graphs through the internal `core-mimir` Cilium global Service and
Mimir's
[remote-read API](https://grafana.com/docs/mimir/latest/references/http-api/#remote-read).
Reads deliberately bypass `core-mimir-proxy` because
its `prom-label-proxy` handles PromQL and label APIs, not the protobuf
remote-read protocol. Both paths remain private ClusterIP/global-Service
traffic and use no credential stored in this chart; Mimir currently has
multitenancy disabled and maps traffic to its configured `core` tenant.

This is a cutover, not a migration. Existing RRD samples remain on the retained
data PVC and are not copied into Mimir or visible through integration-backed
graphs. The current
[`core-observability-metrics` owner](../../Apps/Observability/Metrics.yaml)
retains only 12 hours at YXL, and Home1 depends on Cilium ClusterMesh to reach
that backend. Confirm the required history and capacity before increasing
collection scope. To roll back, restore the RRD strategy through Git and keep
the data PVC; samples collected only in Mimir during the integration interval
will not be backfilled into RRD. OpenNMS keeps its integration buffer in memory
by default; the data PVC is not a fallback if Alloy or Mimir is unavailable, so
an extended write-path outage can create a permanent collection gap.

## Dragonfly compatibility

The site-local `dragonfly-core` service is deliberately not connected to this
basic deployment. Horizon's upstream
[`opennms.properties` reference](https://github.com/OpenNMS/opennms/blob/opennms-36.0.5-1/opennms-base-assembly/src/main/filtered/etc/opennms.properties)
offers Redis only as the external metadata cache for the Newts time-series
strategy. This chart instead uses the Prometheus RemoteWrite integration and
deploys no Cassandra. Supplying unused Redis environment variables would not
make Horizon consume Dragonfly. Consequently this chart reserves no logical
database in the
[`dragonfly-core` allocation registry](../../Storage/Dragonfly/CoRE/README.md).
Introduce Newts/Cassandra as a separately reviewed architecture change before
allocating and configuring a Dragonfly database.

## Access and first login

The public route is `https://insight.mylogin.space/opennms`. It uses the same
fail-closed Envoy Gateway external authorization pattern as the Media stacks:
a Crossplane Terraform Workspace creates an Authentik `forward_single` proxy,
an application under `Infrastructure`, the `insight-access` entitlement, and
bindings for `Server Admins`. An Authentik
[proxy-provider property mapping](https://docs.goauthentik.io/add-secure-apps/providers/proxy/custom_headers/)
adds `X-OpenNMS-Roles`; the SecurityPolicy sends cookies to the shared
`aaa-myloginspace-proxy` service and forwards only Authentik's verified username
and that OpenNMS-specific role header. See Authentik's
[proxy-provider documentation](https://docs.goauthentik.io/add-secure-apps/providers/proxy/)
and Envoy Gateway's
[external authorization documentation](https://gateway.envoyproxy.io/v1.8/tasks/security/ext-auth/).

A read-only `public-url.properties` file sets
`opennms.web.base-url=https://insight.mylogin.space/opennms/` in both the
database-initialization and runtime containers. Horizon uses this public HTTPS
URL for its HTML base element, so browser assets, navigation, and redirects do
not resolve to the internal HTTP Service address. The value is rendered from
`gateway.hostname`; keep that value aligned with the HTTPRoute hostname. This
follows Horizon's
[system-property override guidance](https://docs.opennms.com/horizon/36/operation/deep-dive/admin/configuration/system-properties.html)
and the pinned Horizon 36.0.5
[`opennms.web.base-url` reverse-proxy setting](https://github.com/OpenNMS/opennms/blob/opennms-36.0.5-1/opennms-base-assembly/src/main/filtered/etc/opennms.properties).

The chart enables Horizon 36's documented
[HTTP-header pre-authentication](https://docs.opennms.com/horizon/36/operation/deep-dive/user-management/pre-authentication.html)
and granted-authorities user-details service. The Authentik username therefore
becomes the named Horizon principal without a duplicate local password. Members
admitted by the `Server Admins` binding receive `ROLE_USER`, `ROLE_ADMIN`,
`ROLE_REST`, and `ROLE_PROVISION`; adjust that fixed mapping only as a coordinated
Authentik/OpenNMS authorization change.

Username/password login through the Horizon form is also enabled using
Horizon 36's documented
[external LDAP authentication](https://docs.opennms.com/horizon/36/operation/deep-dive/admin/configuration/external-auth.html)
and the pinned
[`ldap.xml.disabled` example](https://github.com/OpenNMS/opennms/blob/opennms-36.0.5-1/opennms-webapp/src/main/webapp/WEB-INF/spring-security.d/ldap.xml.disabled).
The existing `opennms-creds` connection Secret is the only credential source:
the runtime reads its `ldapsURI`, `ldapsBIND`, and `password` keys to bind and
search Authentik's LDAP outpost, then authenticates the submitted user by bind.
The bind password remains a Secret-backed environment value and is not rendered
into the ConfigMap. User searches use `cn` below
`ou=users,dc=ldap,dc=mylogin,dc=space`, and group membership searches use
`member` below `ou=groups,dc=ldap,dc=mylogin,dc=space`. Authentik's
[LDAP provider documentation](https://docs.goauthentik.io/add-secure-apps/providers/ldap/)
describes bind and directory-search behavior. The `User` claim's existing
`LDAPService` group membership must continue to grant this service account the
`Search full LDAP directory` permission; a successful bind without that search
permission is insufficient for user and group resolution.

LDAP and proxy authorization intentionally share `authentik.accessGroups` and
`authentik.proxyAuth.authorities`. A directory user receives access only when a
searched group is one of those configured access groups; the current `Server
Admins` mapping grants the same `ROLE_USER`, `ROLE_ADMIN`, `ROLE_REST`, and
`ROLE_PROVISION` roles as header pre-authentication. Built-in OpenNMS login
remains available for the independent break-glass account. Treat changes to the
LDAP search bases, filters, access groups, or roles as coordinated directory,
Authentik entitlement, and OpenNMS authorization changes.

OpenNMS header authentication is safe only behind a trusted proxy. The
NetworkPolicy permits port `8980` solely from the Envoy pods owned by
`core-prod/main-gw`, and the SecurityPolicy forwards exact header names rather
than the complete `x-authentik-*` set. Keep both controls aligned with any
Gateway rename or relocation. `failOnError` remains false so the built-in login
continues to work without Authentik for emergency recovery from inside the pod;
it is not exposed as a second public route. Immediately replace the upstream
`admin` password with a generated credential stored outside Git, and verify the
break-glass procedure independently of Authentik, DNS, and the Gateway.

## TODO roadmap

The following items describe desired behavior and are not implemented by the
current chart:

- [ ] Add OpenNMS Telemetryd flow ingestion and processing for NetFlow, IPFIX,
  and sFlow following
  OpenNMS's [flows architecture](https://docs.opennms.com/horizon/36/operation/deep-dive/flows/introduction.html)
  and [basic flow setup](https://docs.opennms.com/horizon/36/operation/deep-dive/flows/basic.html).
  Define Telemetryd listeners and adapters, exposed ports and NetworkPolicies,
  classification, inventory enrichment, persistence, index lifecycle and
  retention, capacity limits, and recovery. Decide whether the expected volume
  requires a message broker and Sentinel processing before selecting and
  pinning the search backend and Grafana flow integration.
- [ ] Replace the current single-group access rule with an explicit allowlist
  limited to `Network Admins`, `Network`, `Network Automation Services`, and
  `Server Admins`. Define least-privilege OpenNMS roles per group and update the
  Authentik application entitlement, proxy role header, and LDAP group-to-role
  mapping together. Verify denial for every non-member and preserve independent
  break-glass access.
- [ ] Automate creation, rotation, publication, and revocation of the scoped
  Grafana and NetBox integration identities and tokens. Use `User` claims,
  controller-managed connection Secrets, and provider or Workspace resources;
  do not add literal tokens or parallel credentials. Account for integrations
  where the [OpenNMS REST API](https://docs.opennms.com/horizon/36/development/rest/rest-api.html)
  still requires HTTP Basic credentials, and verify deletion policies for every
  externally retained account or token.
- [ ] Integrate NetBox through the
  [`netbox-opennms-plugin`](https://github.com/no42-org/netbox-opennms-plugin/tree/v0.0.9),
  not through a parallel Terraform inventory synchronization path. Keep NetBox
  as the source of truth and have the plugin render and import OpenNMS
  requisitions through Horizon's REST provisioning API. Extend the existing
  [`Network/IPAM` deployment](../../Network/IPAM/README.md) with a pinned custom
  NetBox image containing a verified compatible plugin release, enable the
  plugin in both the web and worker lifecycle, and supply its OpenNMS connection
  from a controller-managed Secret. Define monitoring intent, dry-run and sync
  triggers, idempotency, conflict reporting, deletion behavior, job status, and
  end-to-end tests. Terraform may provision supporting identities or Secrets,
  but must not become a second owner of synchronized inventory.
- [ ] Install and pin the OpenNMS Plugin for Grafana, then provision its entity,
  performance, and flow data sources with Secret-backed credentials. Follow the
  plugin's [data-source setup](https://docs.opennms.com/grafana-plugin/9/getting_started/basic_walkthrough.html)
  and the repository's existing
  [`Observability/Dashboards` ownership](../../Observability/Dashboards/README.md),
  and validate queries and dashboards rather than only Grafana provisioning
  health.
- [ ] Add passthrough OIDC for browser and service-to-service integration,
  modeled on the [Metrics](../../Apps/Observability/Metrics.yaml),
  [Logs](../../Apps/Observability/Logs.yaml), and
  [Grafana SecurityPolicy](../../Observability/Dashboards/templates/GrafanaOAuth.yaml)
  and [Authentik Workspace](../../Observability/Dashboards/templates/GrafanaAuthentik.yaml)
  configuration. Generate the client and scopes, synchronize the client Secret,
  validate JWT issuer and audience, forward only the required claims or access
  token, and prevent credentials intended for Grafana, NetBox, or OpenNMS from
  reaching unrelated backends.

## Reconciliation, verification, and removal

Before sync, the target cluster must have the `User`, Terraform `Workspace`,
Gateway API `HTTPRoute`, Envoy Gateway `SecurityPolicy`, PushSecret, and
ExternalSecret CRDs; the
`psql-home1-yvr` PostgreSQL service, matching SQL and Terraform ProviderConfigs,
and local admin Secret; the `authentik` ProviderConfig
and named flows; the `Server Admins` group; the public Gateway; and the shared
Authentik proxy service. The Collectors and Metrics ApplicationSets are created
in wave 20 before Insight's wave 30, but that ordering does not prove their
downstream services are healthy. Confirm the Home1 central Alloy Service has
its port-`9090` receiver and the `core-mimir` global Service has healthy YXL
query and write backends before Insight starts collecting.

After reconciliation, verify the User claim and composite, generated Role and
Database, grants, the admin PushSecret and ExternalSecret, `opennms-creds`, and
the synchronized admin credential before checking the init container.
Verify the plugin init container reports either a valid cache hit or a
successful checksum, the Karaf feature and time-series integration health check
are active, and OpenNMS logs contain no TSS write/read failures. Verify Alloy's
`prometheus.receive_http` request and forwarded-sample metrics, Mimir accepted
samples carrying the expected `cluster` and `dc` labels, and a graph read back
through OpenNMS after one collection cycle. Confirm that no new RRD files are
created after the cutover. Then verify the StatefulSet is Ready, both PVCs are
mounted, the HTTPRoute is Accepted, the SecurityPolicy is attached, and the
Authentik Workspace and
downstream provider, property mappings, application, and bindings are healthy.
Confirm the rendered NetworkPolicy selectors match the actual Envoy data-plane
pods before sync. Test denial for an unauthenticated user and a non-member,
automatic named Horizon login and effective roles for a `Server Admins` member,
form login with a directory username/password for a `Server Admins` member,
rejection of a valid directory user outside the configured access group,
rejection of spoofed headers through any non-Gateway path, break-glass local
login, node provisioning, the configured ICMP and SNMP polling mechanisms,
alarm generation, Mimir-backed graphing, and restart persistence. Pod readiness
alone does not validate the monitoring workflow.

### Recovering a stale changelog lock

Horizon uses both `databasechangeloglock` and `cm_databasechangeloglock` in its
`opennms-insight` PostgreSQL database. A stale lock in either table prevents
startup; checking only the first table can miss the blocker. Read both rows
from the current `psql-home1-yvr` leader and compare the `lockedby` pod identity
and `lockgranted` time with current pods and migration activity. The lock holder
address may have been reused by another pod, so its current owner alone does
not prove the original process still exists.

If the recorded OpenNMS process is gone and no schema migration is active,
release only the stale row with a transaction that matches its table, `id`,
`lockedby`, and `lockgranted` values. Require exactly one updated row before
committing; otherwise roll back and investigate again. This is a one-time
database recovery action, not an Argo CD sync or a recurring chart job.
Liquibase documents the [changelog lock table](https://docs.liquibase.com/community/user-guide-5-0-5/what-is-the-database-changelog-lock-table)
and its [lock release operation](https://docs.liquibase.com/community/reference-guide-5-0-5/database-inspection-change-tracking-and-utility-commands/release-locks).
After release, confirm both lock rows are clear, the StatefulSet becomes Ready
without another restart, and the Horizon and Minion workflows above succeed.

Rollback through Git and Argo CD. The ApplicationSet preserves resources on
deletion, PVCs retain local configuration and RRD data, the User composition
orphans external database objects, and Terraform resources may have finalizers.
Take a coordinated backup and explicitly verify every retained or destroyed
resource before deleting PVCs, claims, Workspaces, or finalizers. The namespace
move creates new PVCs and the distinct `opennms-insight` database identity. It
does not copy configuration or RRD data from the preserved `core-prod` claims
or adopt the orphaned `opennms` database objects. Validate the complete new
monitoring workflow before explicitly retiring those stale resources.
Disabling `timeseries.enabled` removes the runtime plugin configuration and
returns new samples to Horizon's default RRD strategy after restart; the cached
KAR remains inert on the retained configuration PVC. The shared Alloy receiver
remains available to other internal producers and is removed only by reverting
the Collectors change.
