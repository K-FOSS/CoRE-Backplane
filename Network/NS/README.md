# Authoritative DNS

This rendering unit deploys the public PowerDNS authoritative service and its
PowerDNS-Admin UI. The owning `Apps/Network/NS.yaml` ApplicationSet is the
source of truth for target selection and site-specific service annotations.

## Current deployment

The ApplicationSet explicitly merges `core-dc1-talos-prod` and
`core-home1-talos-prod` with registered bare-metal infrastructure clusters.
Both currently receive `hub: false`. The authoritative PowerDNS credentials
continue to use the shared secret path; each site instead provisions its own
PowerDNS-Admin database role and database through a local `User` claim. Argo CD
deploys each release to `core-prod` with the Lovely Helm merge renderer.

The operator-provided authoritative DNS topology is `ns1.resolvemy.host`
through `ns4.resolvemy.host`, with two names assigned to DC1 and two to YVR.
All four are part of this Network/NS PowerDNS service. The ApplicationSet
currently emits `ns4.resolvemy.host` at DC1 address `66.165.222.100` and
`ns2.resolvemy.host` at Home1/YVR. Home1 uses a `ClusterIP` nameserver Service;
its public DNS target is supplied through the YVR ExternalDNS target annotation,
not through KubeVIP, UPnP, or PureLB. DC1 remains the LoadBalancer site using
the assigned PureLB address `66.165.222.100` and service group `anycast`.
The public A/CNAME records emitted from the nameserver Service request a
900-second TTL through ExternalDNS's
[`external-dns.kubernetes.io/ttl` annotation](https://kubernetes-sigs.github.io/external-dns/latest/docs/annotations/annotations/).
Confirm the live DNS target and external reachability before relying on either
site for delegation.
The current values do not emit the other two names, so verify their live
records and site assignments against the authoritative zone before relying on
them for delegation.

Keep the logical nameserver set distinct from PowerDNS pod replicas. The
`Network/NS` values now request three `ns-core-main` replicas per cluster.
Verify the generated Deployment and ready endpoints in each target cluster
before treating that count as available capacity. The main LoadBalancer
Service's `externalTrafficPolicy` is configurable through
`service.main.externalTrafficPolicy` and currently defaults to `Cluster`, so
traffic can reach ready endpoints on other nodes.
The PowerDNS Deployment uses a one-Pod surge and zero unavailable Pods for
rollouts, with readiness gated on its DNS listener and a startup probe allowing
up to five minutes for initialization. A PodDisruptionBudget keeps at least
two replicas available during voluntary disruptions. The single-replica
NSAdmin Deployment also uses surge-before-unavailable behavior and waits for
PowerDNS-Admin's unauthenticated `/ping` startup/liveness and `/healthcheck`
readiness endpoints before receiving route traffic, with up to five minutes
allowed for startup. These endpoints confirm the web process responds; they do
not check PostgreSQL or the local PowerDNS API. The handlers are defined in
the pinned [PowerDNS-Admin v2026.08.1 routes](https://github.com/PowerDNS-Admin/PowerDNS-Admin/blob/v2026.08.1/powerdnsadmin/routes/index.py).
The local PowerDNS API sidecar binds to `127.0.0.1`, so its probes run
`pdns_control rping` against the local control socket instead of trying the
pod IP. PowerDNS documents this command in its
[`pdns_control` manual](https://docs.powerdns.com/authoritative/manpages/pdns_control.1.html).
Its disruption budget prevents
voluntary eviction while the single replica has no replacement. Rollouts can
remain pending if the cluster lacks room for the surge Pod, which preserves the
serving replicas until capacity is available. Kubernetes documents
[Deployment rolling updates](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#rolling-update-deployment)
and [PodDisruptionBudgets](https://kubernetes.io/docs/tasks/run-application/configure-pdb/).
The chart also publishes those ready Pods through the headless
`ns-core-discovery` Service. Network/DNS resolves that Service into individual
PowerDNS backends, health-checks each backend, and round-robins queries across
the healthy replicas. The public `ns-core` Service remains the external
nameserver endpoint.

The chart renders:

- [PowerDNS Authoritative Server 5.1.7](https://doc.powerdns.com/authoritative/changelog/5.1.html)
  backed by PostgreSQL and exposed on TCP and UDP port 53 through PureLB in
  DC1 and KubeVIP in Home1. The
  [official PowerDNS container](https://github.com/PowerDNS/pdns/blob/master/Docker-README.md)
  is pinned to its multi-architecture manifest digest. PowerDNS-Admin's pod
  also runs the same pinned image as a local API sidecar. That sidecar connects
  to the authoritative database and binds its API and DNS listener to pod
  localhost only. Its two-line `pdns.conf` includes the API-key settings from
  the mounted ExternalSecret. The public authoritative pods retain a read-only
  database role and no API listener.
  The owning ApplicationSet injects the PowerDNS image repository, release, and
  manifest digest; the chart does not carry that site-specific image pin.
  Both PowerDNS processes use the shared `powerdns.defaultSoaContent` value
  (`ns.resolvemy.host bots.@ 0 300 60 600 300`) when a zone is created without
  an SOA record. PowerDNS replaces `@` in the RNAME with the created zone name,
  producing the `bots@<zone>` contact. This default affects newly created zones
  only; it does not rewrite existing SOA records. See the upstream
  [`default-soa-content` setting](https://doc.powerdns.com/authoritative/settings.html#default-soa-content).
  PowerDNS also uses a 900-second fallback TTL for records without an explicit
  TTL through its [`default-ttl` setting](https://doc.powerdns.com/authoritative/settings.html#default-ttl).
- [PowerDNS-Admin 2026.08.1](https://github.com/PowerDNS-Admin/PowerDNS-Admin/tree/v2026.08.1)
  provides forward and reverse zone management against this PowerDNS API. Its
  [official multi-architecture image](https://hub.docker.com/r/powerdnsadmin/pda-legacy/tags)
  is pinned by manifest digest. The UI is available
  at a per-site `nsadmin.<cluster>.<datacenter>.<region>.resolvemy.host`
  hostname. Each site has a separate
  [Authentik OAuth2/OIDC provider](https://docs.goauthentik.io/add-secure-apps/providers/oauth2/)
  restricted to the
  `Network` group; native LDAP stays enabled for existing LDAP logins and its
  configured user/admin group role mapping. OIDC-created accounts receive the
  application's default user role until an administrator assigns zone access.
  Local password login and signup are disabled.
- [External Secrets Operator](https://external-secrets.io/latest/) resources
  for the authoritative PowerDNS API key and PowerDNS-Admin credentials. The
  PowerDNS database credentials come from the global `User` claim.
- The [BJW-S common library chart 5.0.1](https://github.com/bjw-s-labs/helm-charts/tree/common-5.0.1/charts/library/common)
  used to generate workloads, Services, storage mounts, and the HTTPRoute.

The chart retains the pre-v4 names of the primary Service and ConfigMap to
avoid changing the public LoadBalancer identity or its volume reference. The
[v3-to-v4 migration](https://bjw-s-labs.github.io/helm-charts/docs/app-template/upgrades/3-to-4/)
changes the immutable Deployment selector label from
`app.kubernetes.io/component` to `app.kubernetes.io/controller`, so the first
5.x reconciliation requires both Deployments to be deliberately recreated.
The [v4-to-v5 migration](https://bjw-s-labs.github.io/helm-charts/docs/app-template/upgrades/4-to-5/)
introduces dedicated ServiceAccount creation by default. This chart opts out,
so workloads use the namespace's default identity without mounting its API
token; neither workload uses the Kubernetes API. The authoritative
PowerDNS container is pinned to the image's `pdns` UID/GID 953. PowerDNS-Admin
runs as UID/GID 10001 with one synchronous Gunicorn worker. Both use the
runtime default seccomp profile, drop all Linux capabilities, forbid privilege
escalation, and run with a read-only root filesystem. Their size-limited,
memory-backed `/tmp` volumes remain writable for temporary files and the
PowerDNS control socket. Gunicorn's separate administrative control socket is
disabled because this workload does not use `gunicornc`; see its upstream
[control socket settings](https://gunicorn.org/reference/settings/#control_socket_disable).
PowerDNS-Admin enables the pinned image's prebuilt asset mode, and a short-lived
init container copies its root-owned asset cache to a read-only-mounted,
memory-backed volume with readable file modes. The pinned
[PowerDNS-Admin release notes](https://github.com/PowerDNS-Admin/PowerDNS-Admin/releases/tag/v2026.08.1)
document this prebuilt-assets setting. The init container also sets `/tmp` to
`root:10001` mode `1770`; it has no Linux capabilities and mounts only these
two temporary volumes. Both workloads have explicit CPU, memory, and
ephemeral-storage requests and limits. Admin ingress is restricted by a
Kubernetes NetworkPolicy to the `main-gw` Envoy pods in `kube-system`; its
Envoy Gateway SecurityPolicy still requires Authentik authorization. See
Kubernetes' [NetworkPolicy documentation](https://kubernetes.io/docs/concepts/services-networking/network-policies/).

The public address, ExternalDNS hostname/target,
[PureLB](https://purelb.gitlab.io/purelb/) sharing key, cluster identity, and
region are injected by the ApplicationSet. Keep site-specific values there
rather than adding another literal to this chart.

`templates/common.yaml` owns the bjw-s resource model: controllers, Services,
route, mounts, and generated ConfigMap. `values.yaml` contains the supported
deployment inputs, including image pins, PowerDNS and PowerDNS-Admin settings,
resource requests, and the ApplicationSet's `service.main.annotations` merge
point. Keep new bjw-s implementation details in the template and expose a value
only when operators or target clusters need to change it.

The authoritative PowerDNS process exposes its native Prometheus `/metrics`
endpoint on the internal `ns-core-metrics` Service. The chart creates a
ServiceMonitor with a 30-second interval; the metrics webserver is restricted
to private network ranges and is not added to the public DNS LoadBalancer.
PowerDNS documents this endpoint in the [Authoritative Server metrics
documentation](https://doc.powerdns.com/authoritative/http-api/index.html).
The shared Grafana dashboard is imported from [PowerDNS authoritative dashboard
20445](https://grafana.com/grafana/dashboards/20445-powerdns-authoritative/).
The dashboard ConfigMap is owned by this stack and imported by the shared
[Grafana dashboard syncer](../../Observability/Dashboards/README.md).

## Reconciliation and prerequisites

Argo CD renders Helm and creates the resources in the target cluster. External
Secrets must populate the referenced Kubernetes Secrets before PowerDNS and
PowerDNS-Admin can become ready. PowerDNS connects to the
[cluster-local PostgreSQL `psql-main` Service](../../Databases/PSQL/README.md) using the
FQDN injected by the ApplicationSet; its database credentials remain
secret-backed. PowerDNS-Admin uses `http://127.0.0.1:8081` to reach its local
PowerDNS sidecar; no Kubernetes Service exposes this API. The
sidecar mounts the ExternalSecret-generated API key configuration and uses
the dedicated `nsadmin-ns-core` database credentials, while the public
authoritative PowerDNS process retains its separate database credentials.
PowerDNS-Admin is protected by the shared
Authentik forward-auth outpost through a fail-closed
Envoy Gateway `SecurityPolicy`. The Authentik proxy application and the native
OIDC application are restricted to the `Network` group. The native PowerDNS
Admin application is displayed as `DNS Admin` and grouped in Authentik under
`<datacenter>-<cluster>`, like other cluster-scoped applications. The Forward
Auth application is hidden from the Authentik application dashboard with the
`blank://blank` launch URL, so it does not show a duplicate launch card; the
policy binding and proxy provider remain active for route authorization.
Authentik documents this as the hiding method before 2026.5 and migrates it to
the dashboard hide setting on upgrade
([application visibility documentation](https://docs.goauthentik.io/add-secure-apps/applications/manage_apps)).
After the proxy admits the request, PowerDNS-Admin handles its own OIDC or LDAP
login and role mapping. The policy uses Authentik's
[proxy provider](https://docs.goauthentik.io/add-secure-apps/providers/proxy/)
through Envoy Gateway's
[external authorization](https://gateway.envoyproxy.io/v1.8/tasks/security/ext-auth/)
integration. The generated HTTPRoute backend targets the full Service name
`ns-core-nsadmin`, rather than the chart's short logical service identifier.

PowerDNS-Admin's PostgreSQL connection is independent at each site. The
`Apps/Network/NS.yaml` injects the site-local `psql-local.<cluster>.<datacenter>.<region>.mylogin.space`
endpoint and matching `psql-<datacenter>-<region>` provider names. The
`ns-core-nsadmin-db` `User` claim uses those values to create the Authentik
service identity, PostgreSQL role and database. The [User claim composition](../../Operations/SSO/User/README.md)
publishes the generated `psqlURI` in the claim Secret; the Deployment consumes
it from `ns-core-nsadmin-creds`, and [Stakater Reloader's Secret annotation](https://docs.stakater.com/reloader/latest/reference/annotations.html)
restarts the app when that Secret changes. These credentials are not pushed to
the shared Vault database path. Claim deletion orphans its PostgreSQL
resources, so removal needs a separate database and role cleanup decision.

Each site also creates the global PostgreSQL `User` claim
`ns-core-psql`. Its username is `ns-core-<region>-<datacenter>`, and its
`psql.databases` list grants access to the existing `DlzcnePHKR` NS database
without creating a user-owned database. The claim uses the global PostgreSQL
hostname and provider configurations injected by the ApplicationSet.
Its generated `ns-core-creds` Secret supplies the username and password to both
PowerDNS containers. The global PostgreSQL chart places a specific `password`
`pg_hba` rule for this role before the LDAP catch-all, so this role uses its
generated password rather than LDAP authentication. The hub still pushes this
Secret to the legacy `NS/Database` Vault path for other consumers that have not
yet migrated to the claim.

The `nsadmin-ns-core` claim provisions a separate global-database service
identity for PowerDNS-Admin. Its PostgreSQL username is suffixed with the
region and datacenter so the two site deployments do not collide in the shared
database cluster. It grants read/write access to the PowerDNS tables
`domains`, `records`, `comments`, `domainmetadata`, `cryptokeys`, `tsigkeys`,
and `supermasters` in the `public` schema of `DlzcnePHKR`, and does not create
a database. Its
`nsadmin-ns-core-creds` Secret is consumed only by the local `pdns-api`
sidecar, which performs the database mutations requested by PowerDNS-Admin.
The public authoritative PowerDNS process continues using its separate,
read-only `ns-core` role. The PostgreSQL `User` Composition applies `ALL` table
privileges only to the listed tables for this claim; writable claims that omit
`tables` retain the existing all-public-tables behavior. The claim is also
given database `CONNECT`, `CREATE`, and `TEMPORARY` privileges and schema-wide
sequence privileges by that Composition.

The global PSQL hub's `psql-ns-database-owner` Crossplane Terraform `Workspace`
imports the existing `DlzcnePHKR` database and assigns it to the separate
`NOLOGIN` role `ns-core-owner` through the injected `psql` Terraform provider.
Terraform is prevented from deleting the database. Keeping ownership separate
from the generated login role allows `ns-core-*` to remain read-only; existing
schema/table ownership still requires separate verification.

The claim explicitly uses SQLAlchemy's `postgresql://` URI scheme; PowerDNS-Admin's
[v0.5.1 release notes](https://github.com/PowerDNS-Admin/PowerDNS-Admin/releases/tag/v0.5.1)
document that SQLAlchemy 1.4 removed support for the old `postgres://` form.

The current PostgreSQL topology makes `core-dc1-talos-prod` a physical standby
of the writable Home1 hub. A standby cannot accept the role/database writes
requested by the DC1 `User` claim, and PowerDNS-Admin also needs a writable
database. The site-local configuration therefore requires DC1 to have a
writable PostgreSQL target before that site's claim and Deployment can become
operational; rendering the manifests does not establish that prerequisite.

The Authentik provider credentials are generated per site by the
[Authentik Terraform provider](https://registry.terraform.io/providers/goauthentik/authentik/latest/docs/resources/provider_oauth2)
Workspace and written to its local `ns-core-nsadmin-oidc` connection
Secret, consumed by the PowerDNS-Admin container. The pod also reloads when the
authoritative API-key Secret changes, so the sidecar rereads its mounted
configuration. The provider registers strict
`/oidc/authorized` and `/oidc/logged-out` URLs for that site's hostname. Keep
these callback URLs aligned if the hostname or OIDC routes change.

The deployment requires the PowerDNS PostgreSQL schema and user, the
`mainvault-core` and `corevault-rootsecrets` `ClusterSecretStore` objects,
External Secrets CRDs, PureLB, Gateway API and Envoy Gateway CRDs, ExternalDNS,
and valid public delegation and glue records. Secret values must remain in the
secret stores and must not be placed in Git or rendered validation output.

## DNSSEC and Cloudflare multi-signer

Both the public PowerDNS process and the NSAdmin API sidecar use the
DNSSEC-enabled PostgreSQL backend (`gpgsql-dnssec=yes`). PowerDNS-Admin uses
that API to manage DNSSEC for individual zones; this backend setting enables
the capability but does not sign every zone automatically. The main server
also sets `direct-dnskey=yes`, which includes externally supplied DNSKEY
records in a signed zone's DNSKEY set. This is needed to publish Cloudflare's
ZSK for RFC 8901 model 2 multi-signer DNSSEC. See the upstream
[PowerDNS generic SQL backend](https://doc.powerdns.com/authoritative/backends/generic-sql.html),
[DNSSEC migration and direct DNSKEY behavior](https://doc.powerdns.com/authoritative/dnssec/migration.html),
and [PowerDNS-Admin](https://github.com/PowerDNS-Admin/PowerDNS-Admin/tree/v2026.08.1).

PowerDNS primary and secondary operation, NOTIFY forwarding, RFC 2136 DNS
UPDATE, and DNS UPDATE forwarding are disabled on both PowerDNS processes.
The sidecar's authenticated REST API remains enabled on loopback for
PowerDNS-Admin. The public authoritative process keeps its API disabled and
its database identity read-only. Network/Base has a separate loopback API
sidecar and writable table identity for ExternalDNS. Neither server initiates
transfers or NOTIFY peers. Any
secondary provider must refresh from SOA timers instead; the default SOA
refresh is 300 seconds. See upstream documentation for
[primary/secondary modes](https://doc.powerdns.com/authoritative/modes-of-operation.html#primary-operation),
[DNS UPDATE controls](https://doc.powerdns.com/authoritative/settings.html#dnsupdate),
and [NOTIFY forwarding](https://doc.powerdns.com/authoritative/settings.html#forward-notify).

AXFR remains available for an explicitly authorized secondary provider, while
unsigned transfers are denied by default (`allow-axfr-ips=`). With primary
operation disabled, the server does not send NOTIFY; secondaries discover
changes by polling the SOA refresh timer. For `mylogin.social`, provision a
dedicated TSIG key in the PowerDNS backend and authorize that key only for
`mylogin.social` with the zone's `TSIG-ALLOW-AXFR` metadata. Configure the same
key name, secret, and algorithm on the Cloudflare secondary peer. PowerDNS
TSIG authorization bypasses its source-IP AXFR ACL, so keep the key exclusive
to this zone and rotate it if it is exposed. Do not put its secret in Git or
rendered manifests. See [PowerDNS TSIG transfer authorization](https://doc.powerdns.com/authoritative/tsig.html),
[PowerDNS zone metadata](https://doc.powerdns.com/authoritative/domainmetadata.html#tsig-allow-axfr),
and [Cloudflare secondary DNS setup](https://developers.cloudflare.com/dns/zone-setups/zone-transfers/cloudflare-as-secondary/setup/).

Cloudflare Secondary DNS must be enabled for the account by Cloudflare. For
the model 2 setup, first create the secondary zone and complete a successful
transfer while the existing delegation remains in place. Enable DNSSEC with
live signing and Multi-signer DNSSEC at Cloudflare. At the PowerDNS primary,
enable DNSSEC for `mylogin.social`, publish Cloudflare's ZSK as a DNSKEY record,
and add Cloudflare's authoritative NS records at the zone apex. Add the
PowerDNS ZSK to Cloudflare's DNSKEY set and the PowerDNS NS records to the
Cloudflare zone. Verify that both authorities return their own signatures and
both providers' ZSKs in the DNSKEY RRset, and that Cloudflare has received the
complete zone, before changing registrar delegation. Then publish a DS for
each provider's KSK at the registrar and delegate to the nameservers from both
providers. Follow Cloudflare's [multi-signer setup](https://developers.cloudflare.com/dns/dnssec/multi-signer-dnssec/setup/)
and [RFC 8901 model 2](https://www.rfc-editor.org/rfc/rfc8901.html), including
their TTL waits and API requirements. Cloudflare currently gates Secondary
DNS on account enablement; confirm availability and the account plan before
starting.

This repository change only prepares PowerDNS to serve DNSSEC and authenticated
transfers. It does not enable signing on the live `mylogin.social` zone, create
or exchange keys, create the Cloudflare secondary zone, or alter registrar DS
and NS records. Those steps require the actual Cloudflare ZSK, a securely
provisioned TSIG secret, verified transfers, and coordinated parent-zone
changes; a DS mismatch can make the domain fail DNSSEC validation.

## Validation and operations

Resolve dependencies and validate both Helm branches before merging:

```sh
helm dependency build .
helm lint . --set hub=false \
  --set cluster.name=core-dc1-talos-prod \
  --set powerdns.database.host=psql.core-prod.svc.cluster.local \
  --set psql.hostname=psql-local.core-dc1-talos-prod.dc1.yxl.mylogin.space \
  --set psql.crossplaneProvider=psql-dc1-yxl \
  --set psql.terraformProvider=psql-dc1-yxl \
  --set service.main.type=LoadBalancer
helm template ns-core . --namespace core-prod --set hub=false \
  --set cluster.name=core-dc1-talos-prod \
  --set powerdns.database.host=psql.core-prod.svc.cluster.local \
  --set psql.hostname=psql-local.core-dc1-talos-prod.dc1.yxl.mylogin.space \
  --set psql.crossplaneProvider=psql-dc1-yxl \
  --set psql.terraformProvider=psql-dc1-yxl \
  --set service.main.type=LoadBalancer >/tmp/ns.yaml
helm template ns-core . --namespace core-prod --set hub=true \
  --set cluster.name=core-dc1-talos-prod \
  --set powerdns.database.host=psql.core-prod.svc.cluster.local \
  --set psql.hostname=psql-local.core-dc1-talos-prod.dc1.yxl.mylogin.space \
  --set psql.crossplaneProvider=psql-dc1-yxl \
  --set psql.terraformProvider=psql-dc1-yxl \
  --set service.main.type=LoadBalancer >/tmp/ns-hub.yaml
```

Use representative ApplicationSet-injected values when reviewing Service
annotations. After reconciliation, confirm the `ExternalSecret` conditions,
PowerDNS database/API connectivity, LoadBalancer address, endpoints, Envoy
authorization, and Application health. Then query every authoritative address
directly over UDP and TCP and verify delegation, SOA serials, transfers and
notifications, DNS updates, and DNSSEC where enabled. Cached recursive answers
are not sufficient evidence.

For the first 3.x-to-5.x sync, recreate only the identified `ns-core-main` and
`ns-core-nsadmin` Deployments in each target cluster after confirming their
site and namespace. Do not force-sync the whole Application. Argo CD then
creates them with the new immutable selectors while preserving the Services,
ConfigMap, routes, and credentials. Confirm both replacements are ready before
continuing with the DNS checks above.

The main authoritative server caches complete and successful backend responses
for 60 seconds, DNSSEC keys for 300 seconds, and zone and metadata lists for
60 seconds. Its negative backend-query cache remains disabled. The PowerDNS-Admin
API sidecar retains zero caches so administration sees database changes at once.
PowerDNS documents these controls in its [authoritative settings](https://doc.powerdns.com/authoritative/settings.html)
and [performance guide](https://doc.powerdns.com/authoritative/performance.html).

The upgrade from 4.9.14 to 5.1.7 follows the
[PowerDNS upgrade notes](https://doc.powerdns.com/authoritative/upgrading.html).
PostgreSQL must be 9.5 or newer for the 5.1 default TSIG replacement query.
During upgrade verification, confirm RFC 2136 updates remain rejected, check
TSIG operations, authorized zone transfers and representative API consumers;
API record representations can be normalized differently in 5.1. Manage
records through PowerDNS-Admin, whose authenticated loopback API sidecar uses
the table-scoped writable `nsadmin-ns-core` role. Updates to LUA records also
remain disabled.

Rollback through Git and let Argo CD reconcile the previous render. Removing
the Application deletes namespaced resources unless Argo CD preservation is
configured elsewhere; it does not remove external Vault data, the shared
database, public delegation/glue, or cached DNS answers. Review TTLs and
database compatibility before version rollback or site removal.

## Local database and ExternalDNS API

The owning [NS ApplicationSet](../../Apps/Network/NS.yaml) supplies the local `psql-main.core-prod.svc.<cluster domain>` database Service name. This avoids a bootstrapping dependency on public DNS while PowerDNS starts. The main Authoritative server remains nonrecursive (`launch=gpgsql`, `dnsupdate=no`); it does not forward missing names. Its positive backend and response caches are 60 seconds, the key cache is 300 seconds, and zone and metadata refresh are 60 seconds; the backend's negative query cache remains disabled. See the [PowerDNS cache settings](https://doc.powerdns.com/authoritative/settings.html#cache-ttl) for their distinct effects. dnsdist separately caps cached negative DNS responses using the authoritative SOA.

The main Authoritative pods keep their API disabled and use the read-only `ns-core-psql` identity. The [Network/Base ExternalDNS provider](../Base/README.md) runs a separate PowerDNS API sidecar using a dedicated writable table identity and a loopback-only API. Its key is supplied through Vault-backed ExternalSecret data, not Git. This separates record publication from both public serving and the PowerDNS-Admin UI lifecycle. Check sidecar API readiness, PostgreSQL grants, and record propagation before relying on the local parent-zone fallback.
