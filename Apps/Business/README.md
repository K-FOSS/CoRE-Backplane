# Business workloads

The ApplicationSets in this directory are the fleet owners for production
business workloads rendered from the
[CoRE-Business repository](https://writemy.codes/CoRE/CoRE-Business). They
select registered Argo CD clusters, inject the site-specific values required by
each chart, and reconcile into the target cluster's `core-prod` namespace.
YVR Forgejo owns the canonical `main` branch; each ApplicationSet either pins
an immutable commit or follows that branch as specified below.

## Mail

[Mail.yaml](Mail.yaml) owns the production
[CoRE Mail chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Mail). Mail
is an active production service and is no longer classified as a wholly legacy
stack. The `dc1-k3s-node1` deployment remains as a compatibility target while
the DC1 and Home Talos deployments are production targets; its presence does
not make the Talos deployments non-production.
The ApplicationSet fetches the `Mail` component from the canonical YVR
Forgejo repository at `https://writemy.codes/CoRE/CoRE-Business.git` and
follows `HEAD`; linked component documentation is from that same repository.

The merge generator limits Mail to these explicitly approved production
clusters and requires exactly one entry to be marked as the credential hub:

| Argo CD cluster | Role | Site | LDAP | PostgreSQL and S3 providers | Dragonfly credentials |
| --- | --- | --- | --- | --- | --- |
| `dc1-k3s-node1` | Credential hub | `dc1/yxl` | `ldap-dc1.mylogin.space` | `psql-dc1-yxl`, `s3-yxl-dc1-core` | Legacy compatibility alias |
| `core-dc1-talos-prod` | Spoke | `dc1/yxl` | `ldap-dc1-talos.mylogin.space` | `psql-dc1-yxl`, `s3-yxl-dc1-core` | Site-local path |
| `core-home1-talos-prod` | Spoke | `home1/yvr` | `ldap-home1.mylogin.space` | `psql-home1-yvr`, `s3-yvr-home1-core` | Site-local path |

For each target, the ApplicationSet derives the destination API server,
environment, cluster DNS domain, region, and datacentre from the registered
Argo CD cluster Secret. Lovely overrides the chart's legacy K3s defaults with
the selected cluster identity, automatically derived credential hub, target's
LDAP endpoint, site-local PostgreSQL and Dragonfly endpoints, and PostgreSQL/S3
provider names. Credential synchronization is enabled for every target: only
the selected hub manages the Mail `User` claims and pushes their generated
credentials, while each spoke pulls those credentials into its local workload
Secrets. Talos targets use their site-specific Dragonfly credential paths. K3s
retains `Storage/DragonFly/CoRE/Creds` until that compatibility deployment is
removed because it does not publish a current site-specific credential path.
The chart continues to reserve Dragonfly logical database `25` for Rspamd at
each site.

Component ownership, mail flow, prerequisites, and user-facing checks are
documented in the
[Mail operations README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Mail/README.md).
This document and `Mail.yaml` are authoritative for current fleet ownership and
target selection. The chart still follows mutable `HEAD`, preserves generated
resources when a target is removed, and contains shared public mail-address and
egress settings.
Treat target removal, public IP, PureLB, Cilium egress, DNS/MX, PTR/rDNS, SPF,
DKIM, DMARC, TLS, identity, database, object-storage, and Dragonfly changes as
one coordinated production change.

Before sync, render the Mail chart once per target with the corresponding
`LOVELY_HELM_MERGE` values and inspect the `User`, ExternalSecret, Service,
DKIM, DNS, and Cilium resources. Verify the provider objects and stable
connection Secrets without printing their values. After reconciliation,
validate Argo CD plus downstream controller conditions, SMTP/STARTTLS,
authenticated submission, IMAP login, inbound and outbound delivery, spam
filtering, queue health, mail authentication results, and representative data
restore. Roll back through Git; removing a generator entry does not delete the
preserved resources or prove that external identities, databases, buckets, or
Dragonfly data were removed.

Other manifests under `Legacy/` remain legacy fleet owners until they are
individually migrated and documented.

## AVoIP

The [AVoIP owner](https://writemy.codes/CoRE/CoRE-Backplane/src/branch/main/Apps/Business/AVoIP.yaml)
configures External Secrets references for the SMS Twilio account on the YVR and
YXL admin sites. `corevault-rootsecrets` reads `AccountSID` and `Token` from
`AVoIP/SIP/Twilio` into the site-local `avoip-sms-twilio` Secret. The owner
confirmed `AccountSID` is the Twilio Account SID (`AC…`) and `Token` is its
Account Auth Token. The separate `SID` (`SK…`) and `ClientSecret` fields are
Twilio API-key credentials and are not used by the current integration.
Workloads receive only Secret references named
`SMS_PROVIDER_TWILIO_ACCOUNT` and `SMS_PROVIDER_TWILIO_TOKEN`; no credential
values belong in Git or provider rows.

Administrators can create a Twilio SMS provider in AVoIP Admin using those two
environment references, an explicit E.164 number inventory, and the exact callback
URL `https://sms.resolvemy.host/providers/<provider-id>/inbound`. Definitions
remain administrator-managed; this credential mapping does not create or replace
a provider definition, import numbers, change Twilio callbacks, or enable SIP
routing. Account API credentials do not configure SIP trunk digest credentials.
The YVR AVoIP values also provision `twilio-west` as a non-registering
[Twilio Elastic SIP Trunking](https://www.twilio.com/docs/sip-trunking)
FreeSWITCH gateway. It uses Twilio IP ACL authentication, so it has no SIP
credential Secret. The carrier Kamailio egress policy allows TLS on port 5061
only to the [Twilio Oregon signaling range](https://www.twilio.com/docs/sip-trunking/ip-addresses).
The Admin `twilio-west` SIP provider must map its YVR gateway to `twilio-west`;
existing extension assignments remain in Admin. Twilio's trunk IP ACL must
allow YVR's observed public egress IP before calls can complete.
The integration uses the Account SID and Auth Token for [Twilio API
authentication](https://www.twilio.com/docs/usage/requests-to-twilio) and
inbound webhook signature validation. It does not currently support API Key SID
and secret credentials.

Reconcile the owner, then the generated ExternalSecret; verify its Ready condition
before rolling the consuming API, webhook and admin Deployments. Verify only
credential presence, never print Secret values. Environment-based credentials
require a rolling update after rotation. Roll back workload references before
removing the Secret mapping, and retain admin-managed provider metadata.

The owner enables the SMS receiver/API/inbox only on `core-home1-talos-prod`
(YVR). It enables the private site-local administration interface and managed
SIP routing on YVR and `core-dc1-talos-prod` (YXL); the legacy K3s target gets
neither. Managed routing changes the carrier/private Kamailio and FreeSWITCH
configuration, so reconcile the SIP and media resources only after reviewing
both site renders and confirming the admin catalog and routing snapshots are
ready. DNS-only admin CNAMEs
point to each site's existing `nsadmin` HTTPS gateway name; Authentik remains
required and the private HTTPRoutes are not selected for public discovery. See the
[administration rollout and rollback](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/AVoIP/docs/ADMIN.md).
Synchronize SMS webhook replicas before the API/web images, then the admin
resources and their identity/secret dependencies. Select only these resources:
the unrelated registrar migration hook is not part of this rollout. Disabling
admin must not delete the shared User or PostgreSQL data; do not prune on rollback.

The [YVR AVoIP owner](AVoIP.yaml) provisions a dedicated PostgreSQL `User`
claim and schema for the three-replica `internal-websocket` Kamailio registrar.
The already-published database-only stage leaves Asterisk registration and the
public SIPCore routes unchanged. The next YVR stage enables Kamailio Digest
registration for 7101, syncs the existing CoreVault password into the registrar
credential table, and keeps both WSS and TLS on the same HA frontend. FreeSWITCH
remains responsible for call control and routing policy; Asterisk's 7101
registration and callback are disabled, while voicemail remains enabled.
Extension 1234 is temporarily removed from the client allowlist and FreeSWITCH
IVR. Before applying that stage, reconcile and verify the User claim, stable
connection Secret metadata, and schema Job. Afterward, confirm the registrar
pods and FreeSWITCH route before inviting a client call test. Retained database
objects are not removed automatically if either stage is rolled back.


[AVoIP.yaml](AVoIP.yaml) is the active WIP fleet owner for the
[CoRE-Business AVoIP chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/AVoIP).
The ApplicationSet reads the CoRE-Business repository at immutable commit
[`5995410414950cbc7850d051a927cda6361b5104`](https://writemy.codes/CoRE/CoRE-Business/commit/5995410414950cbc7850d051a927cda6361b5104).
Update this pin only after reviewing the upstream chart changes and rendering
the selected target values.
It is prepared for the YVR `core-home1-talos-prod` and DC1
`core-dc1-talos-prod` clusters, plus the legacy `dc1-k3s-node1` cluster, and
renders into each cluster's `core-prod` namespace. Its matrix models
`core-dc1-talos-prod` as the tenant hub and both YVR and legacy K3s as spokes.
The K3s render deliberately retains the existing
`dc1-k3s-node1-business-avoip` Application name. The ApplicationSet derives
each target's cluster name, Kubernetes DNS domain, datacentre, region, and
environment from the registered Argo CD cluster labels; spoke renders also
receive the hub cluster name, datacentre, and region. The chart is given
`meet.mylogin.space`, the shared `core-prod/main-gw` HTTPS listener, and the
cluster-local `myloginspace-default-certificates` Secret. Each cluster's
Kamailio advertised host is
`sip.<cluster>.<datacenter>.<region>.resolvemy.host`, built from the selected
cluster name and its registered datacentre and region.
The Asterisk and FreeSWITCH components are enabled on the DC1 hub and Home1
spoke; the legacy K3s spoke disables them. The FreeSWITCH fax station
identifier is set through `freeswitch.fax.ident` to a region-specific
`<REGION>-CoRE` value (for example, `YXL-CoRE`), while the fax DID remains
sourced from Vault through the chart's top-level `fax.did` value. YVR enables
`freeswitch.fax.g711Only` for the reported working G.711 fax path; DC1 keeps
the chart's T.38-capable default. The upstream [fax identity and routing notes](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/AVoIP/docs/SIP-IDENTITY.md)
describe the current behavior and remaining live verification. YXL keeps
Asterisk enabled for its other call handling but disables local Asterisk
voicemail and the local FreeSWITCH IVR. Both sites use the AVoIP Admin catalog
for inbound DID destinations. The current catalog sends the voice DID to YVR
extension `67` and the other DID to YVR extension `66`; YXL uses the existing
carrier mTLS peer for that handoff. No ApplicationSet DID transfer list is
injected. YVR enables the
three-replica carrier Kamailio instance and two separate `private-sbc`
instances: a one-replica internal SBC using Dragonfly database `52`, and a
three-replica `internal-websocket` instance with WebSocket HA enabled in pilot
mode using database `53` and topology Secret name
`avoip-kamailio-internal-ws-topos`. The internal SBC uses
`avoip-kamailio-internal-topos`. Both allocations are recorded in the
[shared Dragonfly registry](../../Storage/Dragonfly/CoRE/README.md). The chart
renders one ExternalSecret per instance. Both use the site-local Dragonfly
credential reference, while each generated `server` key includes that
instance's database number. The distinct Secret names prevent one instance's
TOPOS configuration from replacing the other's. The
chart's `asterisk.sipCore.ingressKamailioInstance` selects
`internal-websocket` for the Home Assistant WebSocket ingress while
`asterisk.sipCore.kamailioInstance` remains on `internal` for Asterisk's SIP
path. The chart's default empty private peer and route lists fail closed until
a separately reviewed client and extension routing configuration is added.
`network.externalIP` and `network.egressIP` to `66.165.222.120` and enables
`network.ciliumEgressGateway`. That address is assigned to the DC1 node's
`avoip-prod` dummy interface. Home1 and legacy K3s explicitly disable the
Cilium egress gateway policy.

The ApplicationSet enables the chart's `talkHpb` workload only for YVR and
passes the selected cluster name to its guard. This deploys the Home1 Talk
signaling and media components from the chart's pinned AIO Talk image; the
chart's Talk route, media Service, and External Secret configuration remain
owned by the upstream [AVoIP chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/AVoIP).

The separate `livekit` workload is also enabled for YVR at
`livekit-yvr.mylogin.space`. It uses the site-local Dragonfly TLS endpoint and
database `155`, with kube-vip UPnP forwarding for UDP `7882` and TCP `7881`.
Its API credentials are managed by the chart's External Secret resources and
must remain in Vault rather than this repository. The upstream chart documents
the [LiveKit Server deployment and verification](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/AVoIP#livekit-server)
and the [official LiveKit Helm chart](https://github.com/livekit/livekit-helm/tree/master/livekit-server).

Each matrix entry explicitly injects the RTPEngine media range, where the
chart treats `max` as exclusive and renders UDP ports from `min` through
`max - 1` on the public media Service. The current ranges are `11000–11299`
for DC1, `11000–11279` for Home1, and `11000–11249` for the legacy K3s target.
Keep these ranges aligned with the carrier/firewall and any per-site
load-balancer exposure.

The upstream [AVoIP chart source](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/AVoIP)
defines these network values and renders Cilium egress policies for RTPEngine
and, when enabled, FreeSWITCH. Before enabling sync, render the upstream
`AVoIP` path for DC1 and Home1 with their injected values and confirm that only
DC1 receives those policies and that their selectors and egress IP are valid.
Also confirm that its Jitsi route consumes `gateway`, `jitsi.domain`, and
`jitsi.tls.secretName`. Verify the generated HTTPRoute, certificate reference,
Jitsi web health, and media connectivity from an external client. Resource
preservation remains enabled; removing a target does not delete retained
application state or prove that external DNS, certificates, and any persisted
AVoIP data were cleaned up.

## Projects

[Projects.yaml](Projects.yaml) owns the production YVR deployment of the
[CoRE Projects chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Projects).
Its matrix selects `core-home1-talos-prod` as the main hub and renders the
application in `core-prod` with the `projects.mylogin.space` hostname. The
OpenProject PostgreSQL and S3 Secret references are derived from the selected
cluster and production environment; no credential values are stored here.

The upstream [Projects README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Projects/README.md)
documents chart prerequisites and user-facing verification. Before sync,
render the chart with the registered Home1 cluster values and inspect the
Secret references, PostgreSQL, object-storage, Deployment, Service, and
HTTPRoute resources. Removing the matrix entry preserves generated resources,
so decommissioning requires an explicit database, bucket, and retained-data
cleanup decision.

## Personal/Fitness

[Personal/Fitness.yaml](Personal/Fitness.yaml) owns the YVR deployment of the
[CoRE openGym chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Personal/Fitness)
in the dedicated `core-fitness-prod` namespace. It targets
`core-home1-talos-prod`, injects the registered cluster name, datacentre, and
region into the Lovely renderer, and attaches the `gym.mylogin.space` route to
the shared `core-prod/main-gw` HTTPS listener. The chart uses its own passkey
identity and does not consume PostgreSQL, External Secrets, or the Backplane
`User` resource.

The upstream [openGym README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Personal/Fitness/README.md)
documents prerequisites, the retained data and media PVCs, and operational
verification. Before sync, render the chart with the Home1 values and inspect
the two PVCs, Deployments, Services, and HTTPRoute. After reconciliation,
verify the route, `/api/health`, profile creation, passkey sign-in, media
loading, and restore of both PVCs. The chart currently follows mutable `HEAD`
and preserves both PVCs on removal; decommissioning therefore requires an
explicit backup and data cleanup decision.

## Personal/Finances

[Personal/Finances.yaml](Personal/Finances.yaml) owns the YVR deployment of
the upstream [CoRE Finances chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Personal/Finances)
for `core-home1-talos-prod` in the standard `core-prod` namespace. The chart
is rendered through the Lovely plugin with the selected cluster identity and
Home1 PostgreSQL provider injected. It fetches the chart from the CoRE-Business
mirror at `https://writemy.codes/CoRE/CoRE-Business.git` and follows
`HEAD`; the upstream component documentation remains linked above.

The chart deploys Firefly III with a retained 10Gi Longhorn upload PVC, a
PostgreSQL `User` claim, an Authentik forward-auth policy, and a scheduler
CronJob. The externally managed `firefly-app-key` Secret must exist in
`core-prod` with an `APP_KEY` entry before synchronization; no credential value
is stored here. Before sync, resolve the chart dependency and inspect the
rendered User, Workspace, SecurityPolicy, Deployment, CronJob, Service,
HTTPRoute, and PVC. After reconciliation, verify PostgreSQL and Authentik
conditions, the application endpoint, authentication, transaction creation,
scheduler completion, and backup/restore behavior. The ApplicationSet
preserves generated resources on removal; decommissioning must therefore
include an explicit data-retention and cleanup decision.

The optional Financial Dashboard is currently disabled through the
ApplicationSet merge values; Firefly III remains the active workload.

## Personal/Travel

[Personal/Travel.yaml](Personal/Travel.yaml) owns the YVR deployment of the
upstream [CoRE Travel chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Personal/Travel)
for `core-home1-talos-prod`. AdventureLog frontend and backend images are
rebuilt upstream and pinned by digest through the ApplicationSet merge; the
source tag remains `latest` only as the label for those immutable digests.
The authoritative component documentation is the
[AdventureLog chart README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Personal/Travel/README.md).

## Personal/History

[Personal/History.yaml](Personal/History.yaml) owns the YVR deployment of the
upstream [CoRE Personal History chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Personal/History),
which packages [Dawarich](https://dawarich.app/) in the `core-history-prod`
namespace. The ApplicationSet targets `core-home1-talos-prod`, pins the source
to the chart revision that introduced the stack, injects the site-local
PostgreSQL providers, and attaches `dawarich.mylogin.space` to the shared
`core-prod/main-gw` HTTPS listener.

The chart creates the PostgreSQL `User` claim, Authentik OIDC Workspace,
Dragonfly ExternalSecret, and three retained Longhorn PVCs for public data,
watched imports, and application storage. Dawarich uses Dragonfly logical
database `153`, registered in the [Dragonfly allocation registry](https://writemy.codes/CoRE/CoRE-Backplane/src/branch/main/Storage/Dragonfly/CoRE/README.md);
database `152` remains reserved for SnapOtter. The Dragonfly password is read
from the chart's derived site-local Vault path, and no credential value is
stored here.

The upstream [Personal History README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Personal/History/README.md)
documents chart prerequisites and user-facing checks. Before sync, render the
pinned chart with the Home1 values and inspect the User, Workspace,
ExternalSecret, Deployments, Services, HTTPRoute, and PVCs. After
reconciliation, verify PostgreSQL migrations, Dragonfly TLS connectivity,
Authentik callback/login, location import, background processing, and restore
of all three PVCs. Removal preserves generated resources, runtime credentials,
database connection material, and PVCs; decommissioning therefore requires an
explicit data-retention and cleanup decision.

## Personal/Tasks

[Personal/Tasks.yaml](Personal/Tasks.yaml) owns the production YVR deployment of
the [CoRE Personal Tasks chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Personal/Tasks)
in the standard `core-prod` namespace. It targets
`core-home1-talos-prod`, injects the registered cluster name, datacentre, and
region into the Lovely renderer, and attaches the chart's route to the shared
`core-prod/main-gw` HTTPS listener.

The upstream [Personal Tasks README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Personal/Tasks/README.md)
is authoritative for chart prerequisites and user-facing verification. The
ApplicationSet preserves generated resources on removal; decommissioning must
therefore include an explicit data-retention and cleanup decision.

The ApplicationSet injects Firefly III `version-6.7.9` and its immutable Docker
digest. This avoids the mutable `latest` tag and selects the release containing
the patched PHP runtime.

## Landing

[Landing.yaml](Landing.yaml) owns the production YVR deployment rendered from
the [CoRE-Business Landing component](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Landing).
It selects YVR bare-metal infrastructure clusters and reconciles the component
from that repository through the Lovely renderer into `core-prod`. The
ApplicationSet injects the selected environment, region, datacentre, and
cluster name/domain from the registered Argo CD cluster into the chart.
The upstream [Landing README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Landing/README.md)
is authoritative for its prerequisites and user-facing verification.

## Tools/IT-Tools

[Tools/IT-Tools.yaml](Tools/IT-Tools.yaml) owns the production YVR deployment
rendered from the [CoRE-Business IT-Tools component](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Tools/IT-Tools).
It selects YVR bare-metal infrastructure clusters and reconciles the component
from that repository into `core-prod` without ApplicationSet value overrides.
The upstream [IT-Tools README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Tools/IT-Tools/README.md)
is authoritative for prerequisites and user-facing verification.

## Office

[Office.yaml](Office.yaml) owns the production YVR
deployment of the [CoRE-Business Office stack](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Office).
It targets `core-home1-talos-prod`, renders the upstream `Office` component
through the Lovely plugin into `core-prod`, and configures
`office.mylogin.space` as the Nextcloud hostname. The Office stack is therefore
classified as an Office stack while keeping its implementation in the upstream
Office component.

The ApplicationSet preserves generated resources when removed. Before sync,
render the upstream component with the Home1 cluster values and inspect the
Nextcloud hostname and generated workload resources. After reconciliation,
verify the Argo CD application, Nextcloud health, and access through the
configured hostname.

## Social/Fediverse

[Social/Fediverse.yaml](Social/Fediverse.yaml) owns the production YVR and
DC1 deployments rendered from the [CoRE Fediverse chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Social/Fediverse).
The YVR profile retains the full default social stack. The DC1 profile exposes
only the Bluesky/Witchsky web experience; its Bluesky PDS and Tranquil services
remain enabled as required web-login and protocol backends, while Mastodon is
disabled. Both profiles reconcile into `core-prod` through the Lovely renderer.
The ApplicationSet patches the selected environment, region, datacentre, and
cluster name/domain into the chart values. It also configures the public
`mastodon.mylogin.space` hostname, the site-local PostgreSQL and S3 providers,
and the `main-gw` HTTPS listener. The
`social-fediverse-mastodon` Secret must already exist in `core-prod` with the
Mastodon runtime keys; this ApplicationSet references the Secret but does not
create or store its values. The chart's current values and prerequisites are
authoritative in its upstream component directory; federation uses the
[ActivityPub standard](https://www.w3.org/TR/activitypub/).

Mastodon uses the YVR PostgreSQL primary endpoint for writes, migrations, and
database management, and its Mastodon 4.2+ read-replica support is enabled for
eligible reads against
`psql-local-rep.core-home1-talos-prod.home1.yvr.mylogin.space`. The replica uses
the generated `mastodon_production` credentials, has database tasks disabled,
and keeps prepared statements disabled for the transaction-pooled primary
connection. The storage owner publishes the replica endpoint through the
[PostgreSQL ApplicationSet](../../Apps/Storage/PSQL.yaml) and the chart maps
these settings to Mastodon's
[`REPLICA_DATABASE_URL`](https://docs.joinmastodon.org/admin/config/#replica_database_url)
configuration.

## Social/Matrix

[Social/Matrix.yaml](Social/Matrix.yaml) owns the production YVR deployment
rendered from the [CoRE Matrix component](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Social/Matrix).
It targets `core-home1-talos-prod`, follows the upstream `HEAD` revision, and
reconciles into `core-prod` through the Lovely renderer. The ApplicationSet
injects the selected environment, site, cluster identity, and shared HTTPS
gateway values; Matrix-specific defaults and prerequisites remain owned by the
upstream component.

## Conversions

[Tools/Conversions.yaml](Tools/Conversions.yaml) owns the production
[CoRE Conversions chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Tools/Conversions)
for the single YVR target `core-home1-talos-prod`. The chart runs
[SnapOtter 2.2.0](https://github.com/snapotter-hq/SnapOtter/releases/tag/v2.2.0)
at `https://conotter.mylogin.space`; its upstream deployment and recovery
requirements are documented in the
[Conversions README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Tools/Conversions/README.md).

The ApplicationSet injects the selected cluster name, datacentre, and region
into the Lovely Helm merge. This is intentionally a single persistent
deployment: independent instances would conflict on the public hostname and
would split files, sessions, and database state. The chart creates the
PostgreSQL/User and Authentik automation resources, while the namespace-local
`snapotter-runtime` Secret and Redis service remain separately provisioned;
their credential values are never stored here.

Before sync, render the chart with the representative Home1 identity and
inspect the User, PostgreSQL, Workspace, Secret references, PVC, and HTTPRoute.
After reconciliation, verify those downstream conditions, the PVC and
application health, HTTPS, local recovery login, Authentik group access,
conversion and download workflows, and persistence after a pod restart. The
chart retains its PVC and User resources on removal, so decommissioning must
be explicit and coordinated with data backup, identity, and database cleanup.

## Passwords

[Tools/VaultWarden.yaml](Tools/VaultWarden.yaml) owns the production
[CoRE Vaultwarden chart](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Passwords/VaultWarden)
on three explicitly selected clusters. `dc1-k3s-node1` is the credential hub;
`core-dc1-talos-prod` and `core-home1-talos-prod` are spokes. All three serve
the production `passwords.mylogin.space` endpoint and connect to the PGPool
endpoint local to their site.

| Argo CD cluster | Role | PostgreSQL endpoint | Provider |
| --- | --- | --- | --- |
| `dc1-k3s-node1` | Hub | `psql.dc1-k3s-node1.dc1.yxl.mylogin.space` | `psql-dc1-yxl` |
| `core-dc1-talos-prod` | Spoke | `psql.core-dc1-talos-prod.dc1.yxl.mylogin.space` | `psql-dc1-yxl` |
| `core-home1-talos-prod` | Spoke | `psql.core-home1-talos-prod.home1.yvr.mylogin.space` | `psql-home1-yvr` |

Only the K3s render enables the `User.mylogin.space/v1alpha1` claim. That claim
owns the stable `vaultwarden-prod` PostgreSQL identity and `bitwarden` database
grant, then a PushSecret publishes its username, password, and database fields
to the chart's configured Vault record. Each Talos spoke omits the claim and
uses an ExternalSecret to reproduce the same stable connection Secret before
Vaultwarden starts. No credential values are stored in this repository.

The [Vaultwarden operations README](https://writemy.codes/CoRE/CoRE-Business/src/branch/main/Passwords/VaultWarden/README.md)
documents component behavior, prerequisites, credential flow, and validation.
This document and `Tools/VaultWarden.yaml` are authoritative for the current
hub and target selection. Removing the hub, changing `hubCluster`, or rotating
the shared database identity requires a coordinated change across all three
sites. The PushSecret does not delete its remote record, spoke ExternalSecrets
retain orphaned local Secrets, and the PostgreSQL resources use orphaning
behavior; removal from Git is therefore not proof of credential revocation or
database deletion.

Before sync, render all three targets and confirm that only K3s produces one
User and one PushSecret, each Talos target produces one ExternalSecret, and all
three Deployments use their site-local PGPool hostname and the same stable
connection Secret name. After reconciliation, verify the claim and composite,
PostgreSQL Role/Database and Terraform Workspace, PushSecret/ExternalSecret
conditions, application readiness, login, vault read/write, invitations, and
SMTP delivery. Vaultwarden's local `/data` remains ephemeral, so recovery must
also account for local RSA keys, attachments, sends, and icon-cache data rather
than treating PostgreSQL readiness alone as complete recovery.
