# CoRE-Backplane Development Stack

This chart deploys CoRE's shared software-development services. It combines
large upstream charts for GitLab, Harbor, Forgejo, Artifact Hub, Renovate, and
Hoppscotch with local resources for Eclipse Che, MQTTX, CRD documentation,
identity provisioning, Vault-backed secrets, Gateway API routes, and
Crossplane Terraform automation.

The [Development ApplicationSet](../Apps/Development/DevelopmentStack.yaml)
owns cluster selection and injected settings. See the
[repository overview](../README.md) for the parent stack.

This is a platform-specific integration chart, not a portable collection of
upstream defaults. It assumes CoRE's domains, shared PostgreSQL, object
storage, cache services, Authentik/LDAP, Vault hierarchy, Gateway, and
Crossplane APIs.

## Fleet ownership

[`Apps/Development/DevelopmentStack.yaml`](../Apps/Development/DevelopmentStack.yaml)
is the fleet entry point. It selects production clusters and injects
cluster-specific feature flags and endpoints through the Lovely plugin. The
checked-in [`values.yaml`](values.yaml) provides common configuration and
standalone defaults; the ApplicationSet merge determines what actually runs
on each cluster.

Current fleet intent:

| Cluster | GitLab | Harbor | Forgejo | Gitea Mirror | Che | Artifact Hub | CRD docs | MQTTX |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `core-dc1-talos-prod` | Off | On | On | Off | Off | Off | Off | Off |
| `core-home1-talos-prod` | On | On | On | On | On | Off | Off | Off |
| `dc1-k3s-node1` | On | Off | Off | Off | Off | Off | Off | Off |

Hoppscotch is enabled from the checked-in values. Renovate is enabled only
when Forgejo is enabled and the target region is neither YVR nor YXL; it is
therefore disabled for the current YVR and YXL production clusters. The
ApplicationSet sets `hub: false` for every current target, so hub-only
credential producers do not render.

Generated Applications use server-side apply, respect configured ignore
differences, retain three revisions, and are preserved when removed from the
ApplicationSet. Do not assume removing a target or component flag deletes its
stateful data.

## Render pipeline

Lovely merges Helm and Kustomize inputs:

```text
Chart.yaml + values.yaml + LOVELY_HELM_MERGE
  -> enabled upstream subcharts
  -> local templates and BJW-S common resources
  -> kustomization.yaml + LOVELY_KUSTOMIZE_MERGE
  -> final manifests
```

The Kustomize merge currently patches the Hoppscotch Service and Deployment:
it fixes the target port, container port, startup probe, revision history, and
token/origin environment variables. A Helm-only render does not include these
production patches.

## Components

| Component | Enable value | Responsibility |
| --- | --- | --- |
| [GitLab CE](https://about.gitlab.com/) ([docs](https://docs.gitlab.com/ee/)) | `gitlab.enabled` | Git hosting, projects, CI application services, Gitaly/Praefect, KAS, and toolbox operations. |
| [Harbor](https://goharbor.io/) ([docs](https://goharbor.io/docs/)) | `harbor.enabled` | OCI registry, external object storage/database/cache integration, LDAP authentication, and public pull-through caches. |
| [Forgejo](https://forgejo.org/) ([docs](https://forgejo.org/docs/latest/)) | `forgejo.enabled`, `forgejoRunner.enabled` | Site-local Git hosting backed by local PostgreSQL, Dragonfly, persistent repository storage, Authentik OIDC and LDAP, plus a site-local [Actions runner](https://forgejo.org/docs/latest/user/actions/overview/). |
| [Gitea Mirror](https://github.com/RayLabsHQ/gitea-mirror/tree/v3.40.3/helm/gitea-mirror) ([deployment docs](https://gitea-mirror.raylabs.io/docs/deployment/)) | `gitea-mirror.enabled` | YVR-only mirror management UI behind the Authentik proxy; no repository jobs are preconfigured. |
| [Eclipse Che](https://eclipse.dev/che/) ([docs](https://eclipse.dev/che/docs/stable/)) | `che.enabled` | Browser IDE and per-user DevWorkspaces backed by persistent storage. |
| [Artifact Hub](https://artifacthub.io/) ([docs](https://artifacthub.io/docs/)) | `artifact-hub.enabled` | Internal artifact/catalog service with external PostgreSQL and OIDC. |
| [Hoppscotch](https://hoppscotch.com/) ([docs](https://docs.hoppscotch.io/)) | `hoppscotch.enabled` | API development client exposed at `rest.writemy.codes`. |
| [Renovate](https://github.com/renovatebot/renovate) ([docs](https://docs.renovatebot.com/)) | `renovate.enabled` | Site-local scheduled dependency update discovery against the matching Forgejo instance. |
| [MQTTX](https://mqttx.app/) ([docs](https://mqttx.app/docs)) | `mqttx.enabled` | Lightweight MQTT web client generated through the [BJW-S common chart](https://github.com/bjw-s-labs/helm-charts/tree/common-3.7.1/charts/library/common). |
| [CRD docs](https://doc.crds.dev/) ([BJW-S docs](https://bjw-s-labs.github.io/helm-charts/)) | `crddocs.enabled` | CRD documentation workload and optional identity. |

The upstream chart dependencies are declared in [`Chart.yaml`](Chart.yaml).
GitLab, Harbor, Forgejo, Artifact Hub, Renovate, and Hoppscotch are conditional
dependencies; the BJW-S common chart is always required.

## Shared prerequisites

- Argo CD with the Lovely config-management plugin.
- External Secrets with `mainvault-core` and `corevault-rootsecrets`
  ClusterSecretStores; PushSecret support is required for hub workflows.
- The `mylogin.space/v1alpha1` User API and its database/S3/identity
  compositions.
- Gateway API and the shared `main-gw` Gateway.
- ExternalDNS and the platform's public/private service-label controllers.
- External PostgreSQL, object storage, and cache endpoints referenced by the
  enabled products.
- Authentik OIDC and LDAP providers with matching client/outpost credentials.
- Crossplane's Terraform provider and Harbor provider support for Harbor
  post-configuration.
- Prometheus Operator CRDs where upstream ServiceMonitors are enabled.
- Eclipse Che Operator, DevWorkspace Operator, suitable StorageClasses, and
  the `eclipse-che` namespace when Che is enabled.

Several local templates hardcode production domains, namespaces, Vault paths,
Gateway names, and service names. Changing top-level `domain` or `gateway`
values does not replace every hardcoded reference; inspect the final render.

## Top-level values

| Value | Meaning |
| --- | --- |
| `hub` | Selects hub-only identity generation and secret publication. |
| `env` | Environment suffix/label used by local resources. |
| `domain` | Base development domain, notably used by Che. |
| `cluster.name`, `cluster.domain` | Cluster identity and service DNS suffix. |
| `datacenter`, `region` | Build cluster-qualified DNS names. |
| `gateway` | Intended shared Gateway configuration; some templates currently use fixed values instead. |
| `artifact-hub`, `gitlab`, `harbor`, `forgejo`, `renovate`, `hoppscotch` | Values passed to the corresponding upstream charts. |
| `forgejoRunner` | Site-local runner, DinD, default job image, data volumes, and resource configuration. |
| `gitHttp` | Allowlisted smart Git clone/fetch redirects through `core-prod.writemy.codes`; see the [Git HTTP routing guide](GIT_HTTP.md). |
| `che`, `mqttx`, `crddocs` | Feature flags for local templates. |

Feature flags control both their conditional dependency and most associated
local resources. Render the disabled case before assuming it is empty; local
resources and Kustomize patches can have separate conditions or name
assumptions.

## GitLab

GitLab uses the upstream GitLab chart in Community Edition mode. Its bundled
ingress, cert-manager, PostgreSQL, cache chart, registry, Prometheus, and
runner are disabled in favor of platform services or intentionally disabled
features.

### External dependencies

- PostgreSQL uses `psql-int.mylogin.space`, with configured replica/load
  balancing hosts and the `gitlab-user` password Secret.
- The GitLab application cache points to the configured external cache host.
- LDAP authentication uses Authentik LDAP and credentials from `gitlab-user`.
- OIDC configuration is rendered into `gitlab-oidc-prod`.
- SMTP uses the shared mail service and credentials from `gitlab-user`.
- KAS, Rails, Workhorse, Shell, runner cache, backups, and S3 connection
  details come from dedicated Kubernetes Secrets.
- Gitaly is enabled and Praefect is configured for repository coordination
  with its own database identity.

The local `User` resources request the GitLab database identity, LDAP service
membership, and S3 buckets. ExternalSecrets map Vault data into the exact
Secret formats required by the upstream chart.

| Secret | Purpose |
| --- | --- |
| `gitlab-user` | Database, LDAP, and SMTP service identity generated by the User composition. |
| `gl-praefect-creds` | Praefect database credentials. |
| `gitlab-oidc-prod` | Authentik OpenID Connect provider configuration. |
| `gitlab-prod-rails-secret` | Rails encryption/signing material. |
| `gitlab-kas-prod` | KAS shared secret. |
| `gitlab-workhorse-prod` | Workhorse shared secret. |
| `gitlab-shell-prod` | GitLab Shell shared secret. |
| `gitlab-s3-prod` | S3 connection configuration. |
| `gitlab-s3-backups-prod` | Toolbox backup client configuration. |
| `gitlab-s3-runner` | Runner cache S3 credentials. |

The GitLab HTTPRoute exposes the configured web hostname through Gateway API.
Review its hostname, backend Service/port, timeout, and TLS termination
together with `gitlab.global.hosts`.

### GitLab change safety

GitLab upgrades can run database migrations and coordinate Rails, Sidekiq,
Gitaly, and Praefect state. Before upgrading:

1. Confirm a recent database backup and repository backup.
2. Read the upstream chart and GitLab version upgrade paths.
3. Verify PostgreSQL/Praefect compatibility and connectivity.
4. Check all ExternalSecrets and generated User resources.
5. Render migration hooks, replica changes, PDBs, and resource requests.
6. Test web login, clone over HTTPS/SSH, push, job execution, KAS, and backup
   restore after reconciliation.

Do not rotate Rails, Workhorse, Shell, KAS, or OIDC signing material as an
incidental chart cleanup.

## Harbor

Harbor uses an external PostgreSQL database, external cache service, and
S3-compatible image/chart storage. Its integrated Trivy adapter is enabled for
both fleet Harbor deployments and uses the configured external cache service.
It is exposed through the
`registry.<cluster>.<datacenter>.<region>.writemy.codes` HTTPRoute, whose rules
direct Docker API and token paths to Harbor core and ordinary UI paths to the
portal.

The YXL Harbor route also accepts `registry.writemy.codes` as an alternate
hostname. The cluster-qualified hostname remains Harbor's canonical
`externalURL`; the alternate hostname is routed to the same core and portal
services and is included in the YXL Authentik OIDC callback allow-list.

The ApplicationSet injects per-cluster `psql-local`, Dragonfly, S3, LDAP, and
public endpoints plus a cluster-qualified Helm release name. Every enabled
site has its own `harbor-<cluster>` PostgreSQL role and database.

Each enabled site also reconciles a site-local Authentik OAuth2 provider and
application named `harbor-<cluster>`. Its strict redirect URI is
`https://registry.<cluster>.<datacenter>.<region>.writemy.codes/c/oidc/callback`,
and its generated client secret is kept in the namespace-local `harbor-oidc`
Secret. The application is placed in the `<datacenter>-<cluster>` Authentik
group for catalog organization. Harbor remains configured for Authentik LDAP
by the separate `Harbor/<cluster>-sso` Workspace; creating this OIDC
application does not switch Harbor's authentication mode. If OIDC is enabled
later, verify Harbor's redirect URI and preserve the local `admin` break-glass
login. See Harbor's [OIDC authentication documentation](https://goharbor.io/docs/2.12.0/administration/configure-authentication/oidc-auth/)
and Authentik's [OAuth2 provider documentation](https://docs.goauthentik.io/add-secure-apps/providers/oauth2/).

### Harbor credentials and post-configuration

Local ExternalSecrets create Harbor's general, core, registry, job-service,
S3, and Redis configuration credentials. On `core-dc1-talos-prod`, a separate
`harbor-admin` ExternalSecret reads the existing `Harbor/User` password from
Vault. The Helm chart and Terraform Harbor ProviderConfig use that password
for the persisted local `admin` account. The `harbor-user` password remains the
site-local PostgreSQL and LDAP service credential; the LDAP Workspace uses a
separate `ldap_password` ProviderConfig file. Harbor does not reset an admin
password already stored in its database when the chart's Secret changes.
Verify the admin API login and both Harbor Workspaces after credential changes.

Every enabled site creates a
`harbor-user` claim with PostgreSQL enabled; the claim provisions the local
role/database through both site-local `psql-<datacenter>-<region>` providers
and writes the stable namespace-local `harbor-user` Secret. The
former hub PushSecret and non-hub shared credential pull are no longer part of
the database service identity lifecycle. `Harbor/User` remains required for
the YXL admin login; `Harbor/Database` is not consumed by the current chart.

Harbor uses the target site's TLS-enabled `dragonfly-core` endpoint. Its
logical allocations are recorded in
[`Storage/Dragonfly/CoRE/README.md`](../Storage/Dragonfly/CoRE/README.md).
Harbor chart 1.19.2 cannot render `redis.external.existingSecret` offline
because it uses Helm `lookup`. The `harbor-redis-config` ExternalSecret and
ApplicationSet Kustomize patches therefore supply runtime URLs and the job
service config from a Secret, without putting the password in rendered
ConfigMaps. See the upstream [Harbor chart source](https://github.com/goharbor/harbor-helm/tree/v1.19.2)
and [high-availability guidance](https://github.com/goharbor/harbor-helm/blob/v1.19.2/docs/High%20Availability.md).

A Terraform `ProviderConfig` uses the Harbor admin credential. Two Workspaces
then:

- set Harbor authentication to Authentik LDAP; and
- create public proxy-cache projects for Docker Hub, GHCR, registry.k8s.io,
  GCR, and Quay.

Terraform state is stored in Kubernetes Secrets. Confirm ProviderConfig
readiness and Workspace state before changing provider versions, registry
names, or authentication mode.

The YXL proxy-cache Workspace was recreated after the five registries and
projects already existed in Harbor. The ApplicationSet pins their observed
Harbor API IDs as [Terraform import blocks](https://developer.hashicorp.com/terraform/language/import/single-resource)
so the new Workspace adopts those objects into its own state. Verify the IDs
and registry-to-project links against the Harbor API before changing the
mapping. The provider's [registry import format](https://registry.terraform.io/providers/goharbor/harbor/3.10.19/docs/resources/registry)
and [project import format](https://registry.terraform.io/providers/goharbor/harbor/3.10.19/docs/resources/project)
use `/registries/<id>` and `/projects/<id>` respectively.

### Harbor change safety

- Back up the Harbor database and verify S3 versioning/retention before an
  upgrade.
- Keep the admin credential, internal component secrets, and object-storage
  keys stable.
- Test login, push, pull, deletion/garbage collection, vulnerability scanning,
  and every proxy cache.
- Confirm `externalURL` and Gateway routing; an incorrect token-service URL
  breaks registry clients even when the portal loads.
- Coordinate changes across both enabled Harbor clusters to avoid
  inconsistent public routing or replication behavior.
- Changing the desired database endpoint does not copy the existing Harbor
  database. Before reconciliation, quiesce writes, back up and restore the
  existing database into each intended `psql-local` database, then validate
  schema migrations and object-store consistency. Roll back to the former
  endpoint only while its database remains a valid point-in-time source.

## Forgejo

Forgejo is deployed independently at both infrastructure sites through the
official [Forgejo Helm chart](https://code.forgejo.org/forgejo-helm/forgejo-helm/src/tag/v17.3.5)
and a digest-pinned [Forgejo 17.0.5 rootless image](https://forgejo.org/releases/17.x/).
This chart also creates the cluster-scoped
`ha-core-dev-<environment>` Longhorn StorageClass with two replicas and
`migratable: 'false'`; the YXL Forgejo deployment selects it for its RWX PVC. See the
[Longhorn StorageClass parameter reference](https://longhorn.io/docs/1.12.1/references/storage-class-parameters/).
Each site uses
an ApplicationSet-owned hostname: YXL uses
`forge.core-dc1-talos-prod.dc1.yxl.writemy.codes`, while YVR uses
`forge.core-home1-talos-prod.home1.yvr.writemy.codes`. Each deployment has one replica and a retained 50 GiB
persistent volume for repositories and application data. YXL currently uses
ReadWriteMany; other sites retain their configured access mode. The
`forgejo-user` claim exists for every enabled site; only YXL additionally
provisions the site-local S3 bucket and credentials.
External SSH routing is not configured; HTTPS clone and web traffic use the
Gateway API HTTPRoute. The fleet post-render patch labels that public route
with `wan-mode: 'public'`, matching the chart-owned public routes in this
deployment.
The embedded Forgejo SSH server is disabled because the rootless image already
starts OpenSSH on its internal port; the SSH Service remains cluster-local and
is not routed externally. This does not prevent outbound SSH push mirrors.

Forgejo OAuth access tokens last 12 hours through
`gitea.config.oauth2.ACCESS_TOKEN_EXPIRATION_TIME: '43200'`. Forgejo applies
this setting to every OAuth client on each instance, including Che's Git
integration; it is not a Che-only setting. Forgejo issues refresh tokens as
part of its OAuth flow. See Forgejo's
[OAuth2 configuration reference](https://forgejo.org/docs/v16.0/admin/config-cheat-sheet/)
for the access token validity setting.

Forgejo on both Talos regions allows outbound webhooks to external hosts and
the local Kubernetes service range from the Argo CD cluster annotation
`cluster.kubernetes.io/service-cidr-v4`. This allows webhooks to reach the
private Argo CD service address without opening all private networks. See
Forgejo's [webhook configuration reference](https://forgejo.org/docs/v17.0/admin/config-cheat-sheet/#webhook)
for `webhook.ALLOWED_HOST_LIST` syntax.

The enabled Forgejo instances set
`security.REVERSE_PROXY_TRUSTED_PROXIES` from the local
`cluster.kubernetes.io/pod-cidr-v4` annotation so Forgejo trusts forwarded
client headers from the cluster's Gateway proxy pods. See Forgejo's
[reverse proxy documentation](https://forgejo.org/docs/v17.0/admin/setup/reverse-proxy/)
for the trusted proxy setting.

### CoRE repositories on Forgejo

YVR Forgejo at `forge.core-home1-talos-prod.home1.yvr.writemy.codes` is the canonical home for the `main`
branches of both CoRE repositories. GitHub and the YXL Forgejo are mirrors and
must not be treated as desired-state authorities.

| Repository | YVR canonical web repository | HTTPS clone URL | YXL mirror |
| --- | --- | --- | --- |
| CoRE-Backplane | [CoRE/CoRE-Backplane](https://forge.core-home1-talos-prod.home1.yvr.writemy.codes/CoRE/CoRE-Backplane) | `https://forge.core-home1-talos-prod.home1.yvr.writemy.codes/CoRE/CoRE-Backplane.git` | [YXL Forgejo](https://forge.core-dc1-talos-prod.dc1.yxl.writemy.codes/CoRE/CoRE-Backplane) |
| CoRE-Business | [CoRE/CoRE-Business](https://forge.core-home1-talos-prod.home1.yvr.writemy.codes/CoRE/CoRE-Business) | `https://forge.core-home1-talos-prod.home1.yvr.writemy.codes/CoRE/CoRE-Business.git` | — |

The shared CoRE-Backplane clone/fetch URL is
`https://core-prod.writemy.codes/CoRE/CoRE-Backplane.git`. Its redirect service
can route to site-local Forgejos for availability; it does not change which
repository owns `main`. Only allowlisted smart Git read operations are routed.
Configure repository aliases and backend owners in the ApplicationSet's
top-level `repos` list; see the [Git HTTP routing guide](GIT_HTTP.md) for
configuration, verification, security boundaries, and recovery.

Use the YVR Forgejo repositories for browsing and Git operations. Do not add
mirror credentials, tokens, or browser cookies to Git or this repository.
Repository mirror settings and credentials are maintained in Forgejo's
administration UI; consult Forgejo's
[repository mirroring documentation](https://forgejo.org/docs/v16.0/user/repo-mirror/)
for pull/push direction, synchronization, and the warning that push mirrors
can overwrite their destination.

When validating a mirror, compare its advertised default-branch commit with
the YVR Forgejo canonical branch and inspect the mirror status. A reachable web
page alone does not prove that branches, tags, or recent commits are current.
Forgejo's user heatmap is enabled; it attributes activity to the contributing
user, including contributions made in repositories owned by that user's
organizations. Forgejo 16 has no separate organization-contributions toggle.
The chart removes only the disposable stale `/data/git/.ssh/environment` file
before Forgejo's rootless initialization chmods the persistent SSH directory;
if the PVC denies unlinking it, repair that file's ownership at the storage
layer before retrying the deployment. The Forgejo image digest must match the
chart's `rootless: true` image suffix; a digest from the non-rootless image can
silently select a different entrypoint and filesystem layout.

The site-local `forgejo-user` claim provisions the matching PostgreSQL role
and database on `psql-local` through both
`psql-<datacenter>-<region>` providers and publishes the password in the
stable `forgejo-user` Secret. It also creates the per-cluster
`forgejo-<cluster>` bucket in the site-local S3 tenant and publishes a
long-lived service-account key in the namespace-local `forgejo-s3` Secret.
The claim also requests temporary LDAP-derived S3 credentials in the separate
`forgejo-s3-credentials-2700068d4785d5b1` Secret; those credentials are not
consumed by Forgejo.
Forgejo uses the site-local PostgreSQL primary for writes and the corresponding
`psql-local-rep` service for eligible read-only queries, with `RoundRobin`
selection when multiple replica endpoints are available. The PostgreSQL chart
publishes the replica service through ExternalDNS. Forgejo bounds its database
client pool at 50 open and 10 idle connections, recycles connections after 30
minutes or 5 minutes idle, and retries database initialization up to 10 times
with a three-second backoff. These settings are kept in both the chart defaults
and the fleet ApplicationSet override; see Forgejo's [database configuration
reference](https://forgejo.org/docs/latest/admin/config-cheat-sheet/) and
[primary/replica database guidance](https://forgejo.org/docs/v17.0/admin/installation/database-preparation/)
for the upstream semantics. Replica routing is read scaling rather than
failover: verify replica health and replication lag before enabling it.
The directory init container runs as root only to repair PVC ownership, then
assigns `/data/git` and `/data/gitea` to UID/GID `1000`; the configuration,
migration, and Forgejo containers remain unprivileged.
Forgejo's shared [storage configuration](https://forgejo.org/docs/latest/admin/setup/storage/)
uses that bucket for attachments, LFS, avatars, repository avatars, archives,
packages, and Actions storage. Queue, cache, and session state use Dragonfly
databases `90`, `91`, and `92`; Kubernetes expands the namespace-local
Dragonfly password into Forgejo's runtime environment before `app.ini` is
generated. A CreatedOnce External Secrets password generator creates the local
break-glass `forgejo-admin` Secret. Consult Forgejo's [database preparation guide](https://forgejo.org/docs/latest/admin/installation/database-preparation/)
and [configuration reference](https://forgejo.org/docs/latest/admin/config-cheat-sheet/).

### Forgejo LDAP and OIDC

Both sites configure two idempotently managed external authentication sources
through the upstream chart's `configure-gitea` init container. The
[`forgejo-user` claim](templates/Forgejo/User.yaml) remains the single service
identity for both PostgreSQL and LDAP. Its `ldapsBIND` and `password`
connection keys are mapped into the init container after Helm rendering; they
are never copied into chart values or rendered as literals.

The `authentik-ldap` source connects with verified LDAPS to the target
cluster's `ldap.<cluster>.<datacenter>.<region>.mylogin.space:636` endpoint. It
searches `ou=users,dc=ldap,dc=mylogin,dc=space` for an exact `cn` match that is
also a member of the Authentik `Developers` group, and maps `cn`, `name`,
`lastname`, and `mail` into the Forgejo profile. LDAP bulk synchronization and
LDAP-derived administrator privileges are deliberately not enabled. Verify
that a Developer can log in and a non-Developer is rejected by the LDAP source.
See Forgejo's [LDAP behavior](https://forgejo.org/docs/latest/user/authentication/)
and [authentication-source CLI](https://forgejo.org/docs/latest/admin/command-line/#admin-auth-add-ldap).

Each site also reconciles a separate Authentik OAuth2/OIDC provider and
application displayed as `Forgejo`, with the unique slug `forgejo-<cluster>`.
Its only redirect URI is the strict
`https://<site-hostname>/user/oauth2/authentik/callback` callback. Forgejo uses
the application-specific discovery document and requests only `email` and
`profile` in addition to OpenID Connect's required `openid` scope. The
Authentik application is placed in the site group
`<datacenter>-<cluster>`; this organizes the application catalog and does not
grant access or create an Authentik group binding. This follows the upstream
[Authentik Gitea integration](https://docs.goauthentik.io/integrations/services/gitea/)
and [OAuth2/OIDC provider guidance](https://docs.goauthentik.io/add-secure-apps/providers/oauth2/).

External Secrets generates the `forgejo-oidc` client Secret once. The
Workspace uses the shared `authentik` Terraform ProviderConfig for its
Authentik API credential. It receives the generated OIDC client secret
separately as a sensitive Terraform JSON variable file, while the Forgejo
chart consumes the same Secret's `key` and `secret` entries. Neither credential
is published to Git or Vault. The pod reloader watches the OIDC,
LDAP/database, Dragonfly, and local administrator Secrets. Prerequisites are a
ready `authentik` Terraform ProviderConfig and its `authentik-credentials`
Secret, the named default Authentik authorization/invalidation flows, the
`tls` signing key, the site-local LDAP endpoint and certificate chain, and a
working External Secrets Password generator.

When Eclipse Che is enabled, the [Forgejo OAuth application API](https://forgejo.org/docs/latest/user/api-usage/)
Job creates one user-owned OAuth client per Che target and publishes its
credentials through the namespace-local Secret and PushSecret. The Job
recovers an application by name and patches an existing empty Secret, so an
interrupted Kubernetes Secret write does not create duplicate Forgejo clients
on retry. Verify the Job completes and the corresponding PushSecret reports
`Synced` before testing Che sign-in.

After reconciliation, verify the Password generator, `forgejo-oidc`
ExternalSecret/Secret, Authentik Workspace, provider/application, both
authentication sources, strict callback, and successful login through LDAP
and OIDC at each hostname. Test account linking with a non-administrator before
using both sources for an existing identity; matching LDAP and OIDC attributes
do not by themselves prove that Forgejo will merge existing accounts. Finally,
verify the namespace-local `forgejo-admin` login so Authentik or LDAP failure
does not remove break-glass access.

Removing the Helm values does not delete authentication sources already stored
in Forgejo's PostgreSQL database; remove them deliberately through Forgejo's
administration UI or CLI after confirming no users depend on them. Removing the
Workspace deletes the corresponding Authentik application/provider according
to Crossplane's default deletion behavior. To rotate OIDC credentials, replace
the CreatedOnce Secret, force the Workspace to reconcile the new client
secret, and restart Forgejo as one coordinated operation; rotating only one
side causes an OIDC lockout.

The PostgreSQL database and persistent repository volume form one recovery
unit. Back them up consistently; Dragonfly queue/cache/session data is
disposable, but losing queued work can interrupt asynchronous operations.
Removing the `User` claim or Application does not prove the orphaned database
or retained PVC was deleted. Verify the claim/composite, provider resources,
database grants, PVC, HTTPRoute, login, repository creation, HTTPS clone,
push, issue updates, and background jobs after reconciliation.

### Forgejo Actions runners

Both Forgejo sites run runners in the dedicated
`core-development-<environment>` namespace. The full matrix has one runner
for each Forgejo target in each site, so each Forgejo instance has runners in
both sites. Forgejo itself remains in `core-prod`. The owning ApplicationSet
enables runners independently from the Forgejo target, and each runner accepts
one job at a time and serves the `docker` and `ubuntu-latest` labels. Both
Each runner pod uses `dnsPolicy: None` with the local cluster DNS service address
from the BMPS-published `cluster.kubernetes.io/kubernetes-dns` annotation,
and `ndots: 0`; external queries follow the
cluster DNS upstream configuration. Both labels use the same digest-pinned
[YXL Forgejo `action-runner:ubuntu24` job image](https://forge.core-dc1-talos-prod.dc1.yxl.writemy.codes/CoRE/Core-Docker/src/branch/main/Images/ActionRunner),
which provides the Docker CLI, Git, Node.js, and Python 3 required by the
current workflows. The image is published only in the DC1 YXL Forgejo
registry, so runners in both sites must retain network and registry access to
that endpoint.
The runner also exposes the DinD sidecar's Docker CLI to job containers, so
Docker-based JavaScript actions such as
[Docker Setup QEMU](https://github.com/docker/setup-qemu-action) can reach the
same TLS-protected daemon. Workflow containers remain unprivileged; the
privileged DinD sidecar permits the action's binfmt installation container to
use Docker's `--privileged` flag.
The runner itself is the official [Forgejo Runner 13.1.0 image and source](https://code.forgejo.org/forgejo/runner/src/tag/v13.1.0),
and its configuration follows the upstream [runner configuration reference](https://forgejo.org/docs/latest/admin/actions/configuration/).

Registration is declarative. Each Forgejo/runner-site pair has a unique
registration Secret generated in the Forgejo namespace, pushed into the
site-local Vault, and read into the runner site so Forgejo's init container and
the matching runner use the same credential. An External Secrets
[Password generator](https://external-secrets.io/latest/api/generator/password/)
creates 20 random bytes and hex-encodes them as Forgejo's required
40-character shared secret. A CreatedOnce `forgejo-runner-<runner-site>`
ExternalSecret publishes the credential. An External Secrets
[PushSecret](https://external-secrets.io/latest/api/pushsecret/) writes that
data through the site-local [Vault provider](https://external-secrets.io/latest/provider/hashicorp-vault/),
and runner-site ExternalSecrets read the matching records back. During every
Forgejo pod initialization, the existing `configure-gitea` container runs an
idempotent offline registration command for each runner location against the
local PostgreSQL database before the Forgejo container starts. Each runner
derives its UUID from its matching secret. This is the IaC flow documented by
Forgejo's [offline runner registration guide](https://forgejo.org/docs/latest/admin/actions/registration/#offline-registration);
no registration token, runner token, or generated runner file is stored in
Git. Actions are explicitly enabled and unqualified actions resolve through
`https://data.forgejo.org`.

The YVR Forgejo site keeps the local `core-home1-talos-prod` runner at one
replica but currently scales its DC1-targeted runner Deployment to zero. The
DC1-targeted runner remains registered and its Secret is retained, so restoring
capacity only requires changing the target replica override and reconciling.

Each runner pod contains an unprivileged Forgejo Runner container and a
privileged, digest-pinned Docker 29.3.1 DinD sidecar based on the
[Docker Official Image source](https://github.com/docker-library/docker/tree/8d9e3502aba39127e4d12196dae16d306f76993d/29/dind).
The DinD daemon, certificates, build layers, and workspaces are pod-local
`emptyDir` data by default. The `forgejoRunner.volumes.runner`,
`forgejoRunner.volumes.docker`, and `forgejoRunner.volumes.tmp` values override
the Kubernetes volume sources for runner data, Docker data, and temporary data.
Set each `type` to `emptyDir` (the default) or `persistentVolumeClaim`, then
configure the matching `emptyDir` or `persistentVolumeClaim` map. Each source
follows the
[Kubernetes volume documentation](https://kubernetes.io/docs/concepts/storage/volumes/).
Workflow containers share the DinD/pod network and
receive access only to that disposable daemon; the pod does not receive a
Kubernetes service-account token, and workflow volume mounts are restricted to
the DinD client certificates. This keeps jobs away from the Talos host's
container runtime, but it does not make instance-wide runners safe for
untrusted workflows. Anyone who can change a workflow that these global
runners accept can execute code with the runner pod's network access and can
control its DinD daemon. Review Forgejo's [Actions security guidance](https://forgejo.org/docs/latest/admin/actions/security/)
and [Docker-in-Docker guidance](https://forgejo.org/docs/latest/admin/actions/docker-access/)
before expanding repository access, labels, runner capacity, allowed volumes,
or container privileges.

After reconciliation at both sites, verify the Password generators,
ExternalSecrets, generated Secrets, Vault PushSecrets, runner-site
ExternalSecrets, all four Forgejo registrations, and the four
`forgejo-runner-<target>` Deployments. Confirm that each namespace has the
privileged Pod Security Admission labels. In each Forgejo site administration,
confirm both expected runner names are online with only `docker` and
`ubuntu-latest`, then run
a non-sensitive test workflow that checks out a repository, executes a Node
action, installs or supplies a Docker client to build a disposable container
image, and exercises the Actions cache.
Runner pod readiness alone does not prove registration, label selection, job
logs, cache reachability, or DinD access works.

Setting a site's `forgejo.runners` selection to false removes the generated
credential resources and runner Deployments and removes the registration patch
from Forgejo, but it does not remove Vault records or runner records stored in
Forgejo's PostgreSQL database. Remove those records deliberately through site
administration after confirming no queued jobs depend on them. Because the
ApplicationSet preserves resources when an entire generated Application is
deleted, inspect retained resources explicitly in that case. The matrix
migration also leaves the former single-runner record and Vault path behind;
after all four new runners are online, remove those legacy records deliberately.
Rotating a CreatedOnce Secret rotates one runner identity: first stop that
runner, remove its prior Forgejo record, allow Forgejo to reconcile the new
shared secret, and then start and verify the replacement runner.

## Gitea Mirror on the YVR primary site

The [Development ApplicationSet](../Apps/Development/DevelopmentStack.yaml)
enables [Gitea Mirror chart 3.40.3](https://github.com/RayLabsHQ/gitea-mirror/tree/v3.40.3/helm/gitea-mirror)
only on `core-home1-talos-prod`. The instance is reached at
`https://mirror.core-home1-talos-prod.home1.yvr.mylogin.space`. YXL and the
legacy K3s cluster do not run this component. The chart's workload, Service,
and 50 GiB PVC are configured in [values.yaml](values.yaml); the ApplicationSet
injects the hostname, HTTPS auth origin, site StorageClass, and a Kustomize
patch for restricted Pod Security and resource requests. Chart 3.40.3 cannot
render a nonempty `deployment.resources` value because its Deployment template
dereferences the wrong scope, so the patch supplies those resources. The chart keeps
its SQLite database and any bare repository clones under `/app/data`, with one
pod and a `Recreate` rollout. See the upstream [deployment and data directory
guide](https://gitea-mirror.raylabs.io/docs/deployment/).

The [runtime Secret generators](templates/GiteaMirror/Secrets.yaml) create
independent session-signing and token-encryption secrets through External
Secrets. Both are `CreatedOnce`; their values are supplied to the pod without
entering Git or a chart-generated Secret. Losing the encryption Secret makes
tokens already saved in SQLite unreadable, so restore the PVC and its Secrets
together. A retained PVC is not erased by disabling the chart.

The [HTTPRoute and Envoy SecurityPolicy](templates/GiteaMirror/Route.yaml)
publish the hostname through `main-gw` and require the existing Authentik proxy
with `failOpen: false`. The separate `/outpost.goauthentik.io` route handles the
proxy callback. The [Authentik Workspace](templates/GiteaMirror/Authentik.yaml)
creates a forward-auth application bound to the `Developers` group. Proxy
authentication protects the entire Gitea Mirror UI, including first-account
signup and its API. Gitea Mirror's own local account login remains enabled;
the first authenticated Developer must create the first local account before
using the UI. This deployment does not register Gitea Mirror's optional native
OIDC provider. See the upstream [authentication model](https://gitea-mirror.raylabs.io/docs/authentication/)
and Authentik's [proxy-provider documentation](https://docs.goauthentik.io/add-secure-apps/providers/proxy/).

No source account, destination, token, or repository is preconfigured in the
application database. The chart sets scheduling and cleanup off and disables
automatic import. In the UI, select Gitea/Forgejo with
`https://forge.core-home1-talos-prod.home1.yvr.writemy.codes` as the source and GitHub
as the destination, then select only repositories whose primary is YVR. Start with
`CoRE/CoRE-Backplane`; do not import the peer's copies as separate sources.
Gitea Mirror supports one destination per repository. For a peer-site copy,
configure a separate [Forgejo push mirror](https://forgejo.org/docs/latest/user/repo-mirror/)
from the primary repository to that peer. GitHub push destinations in Gitea
Mirror are [beta and force-update branches and tags](https://gitea-mirror.raylabs.io/docs/destinations/);
they do not copy issues, pull requests, releases, wiki, or LFS. Review target
ownership, token scope, and target-only branches before starting a mirror job.

After reconciliation, verify the two Password generators and ExternalSecrets,
their target Secret key names without displaying values, the Authentik
Workspace and `Developers` binding, the route's accepted parent and Envoy
SecurityPolicy, PVC binding, and `/api/health`. An unauthenticated request to
the public hostname should be redirected through Authentik, and a Developer
should reach Gitea Mirror's local login or signup. Only after configuring a
repository in the UI, verify its source and GitHub target refs independently;
Argo CD health and a ready pod do not establish that a mirror is correct.

To stop the service, disable its ApplicationSet flag and reconcile the YVR
child application. Its database and bare clones remain on the PVC until that
claim is deliberately removed. Deleting the Authentik Workspace removes its
proxy application and access binding, so keep the route protected whenever
the UI is exposed. Restore the matching runtime Secrets with the PVC during
recovery; do not regenerate the encryption key against an existing database.

## TODO

- Verify YVR Forgejo clone, fetch, and push through Che's browser-approved
  OAuth connection. YXL Forgejo clone and push have been confirmed. Include
  browser handoff, cancellation, workspace restart, and credential revocation
  in the YVR test, and document token expiry and cleanup behavior. For
  repositories mirrored to public forges, establish Forgejo as the receive
  authority and fan out only after it accepts a push, using separate scoped
  credentials; never forward Forgejo tokens, browser cookies, or askpass data
  to a mirror. Review the Forgejo [OAuth application configuration](https://forgejo.org/docs/v16.0/admin/config-cheat-sheet/),
  [authentication-source documentation](https://forgejo.org/docs/latest/user/authentication/),
  and [Git credential-helper behavior](https://git-scm.com/docs/gitcredentials).
- Add a shared Forgejo Actions cache server for Development runners, with
  persistent storage and runner `cache.external_server` configuration. Use the
  upstream [runner configuration reference](https://forgejo.org/docs/latest/admin/actions/configuration/)
  and [Actions cache documentation](https://forgejo.org/docs/v15.0/user/actions/advanced-features/#cache)
  when implementing and document its retention, access restrictions, and
  operational verification.
- Add a site-local [APT-Cacher-NG](https://apt-cache.privex.io/acng-doc/html/)
  Deployment, Service, and persistent cache volume for Forgejo runner jobs.
  Mount an APT proxy configuration into the runner and DinD containers so
  direct `apt-get` usage in job containers reuses packages across jobs and pod
  restarts. Test HTTPS repository behavior, restrict access to runner
  namespaces, and size/monitor the cache volume. Document separate proxy
  handling for `apt-get` inside `docker build`, and keep digest-pinned job
  images with common dependencies as the reproducible default.

## Eclipse Che

The local Che templates create a `CheCluster` named `devspaces`, Gateway API
route, GitHub/GitLab SCM OAuth Secrets, autoscalers for Che components, and a
profile ConfigMap for a user workspace namespace.

Key behavior:

- workspaces use a per-user PVC strategy and persist the user home directory;
- namespaces are auto-provisioned as `<username>-che`;
- the default editor is Che Code with the configured universal developer
  image pulled through Harbor; its terminal container receives `TZ`,
  `DATACENTER`, and `REGION` from the Development ApplicationSet. The YXL
  region uses `America/Winnipeg` (Sioux Lookout/Northern Ontario Central
  Time); YVR uses `America/Vancouver`;
- inactive workspaces idle after 6 hours; the absolute runtime cap is disabled;
- Che 7.123.0 CLI activity tracking keeps terminal Codex processes active,
  including unattended sessions;
- each user may run four workspaces, with no configured total-workspace cap;
- startup may take up to 30 minutes;
- workspace containers are currently configured with privileged security
  context; and
- access is limited to the Authentik `Developers` group.

Che depends on a wildcard/appropriate TLS Secret, the configured Authentik
client, SCM OAuth clients, the Che/DevWorkspace operators, cluster capacity,
and dynamic storage. The public route is protected by an Envoy Gateway
[OIDC SecurityPolicy](https://gateway.envoyproxy.io/v1.10/tasks/security/oidc/)
using the same `IDE/Che/Authentik` provider as Che's gateway, preserving the
`Developers` group restriction. Envoy forwards that access token as an
`Authorization` header; the existing Che `oauth-proxy` accepts verified JWT
bearer tokens, so the browser does not need a second OIDC client or login
session. See the [Che gateway architecture](https://eclipse.dev/che/docs/stable/discover/gateway/)
and [oauth2-proxy bearer-token behavior](https://oauth2-proxy.github.io/oauth2-proxy/7.2.x/configuration/overview/).

[`CheEnvoyOIDCSecret.yaml`](templates/Che/CheEnvoyOIDCSecret.yaml) mirrors
only the existing Che client secret from Main Vault into the namespace-local
`che-envoy-oidc` Secret for Envoy. [`CheSecurityPolicy.yaml`](templates/Che/CheSecurityPolicy.yaml)
combines the existing-provider OIDC flow with stable cookies, `SameSite=Lax`,
exact-origin CORS, and access-token forwarding. CORS controls browser-origin
and preflight behavior, not direct non-browser requests; OIDC and the Che
proxy remain the access-control boundary. The OIDC policy targets only the
Che IDE `HTTPRoute`, and the route adds security response headers including a
`Content-Security-Policy` `frame-ancestors` directive that permits the
`https://office.mylogin.space` iframe. Other Development routes do not receive
Che's token forwarding or this iframe allowance.

When Che is enabled, `CheTalosOIDCClientID.yaml` reads only the Authentik
client ID from Main Vault and publishes it to CoreVault at
`Operations/Clusters/OIDC/Che` with a PushSecret. The client secret is not
published. The Operations/Clusters ExternalSecret consumes that CoreVault
entry for Talos API authentication. This publication is owned by the Che
deployment stack, so it exists only in the cluster where Che is enabled.

The profile ConfigMap is currently fixed to namespace `kjones-che` and exposes
an alias that reads Argo CD's initial admin password. Treat this as
operator-specific and security-sensitive; it is not a general profile for all
users.

The `CheAIToolRegistry` template registers the upstream-maintained [Claude
Code](https://github.com/che-incubator/che-ai-tool-images/tree/main/dockerfiles/claude-code),
[Gemini CLI](https://github.com/che-incubator/che-ai-tool-images/tree/main/dockerfiles/gemini-cli),
and [OpenCode](https://github.com/che-incubator/che-ai-tool-images/tree/main/dockerfiles/opencode)
injector images with Che's dashboard. The registry is a Technology Preview
feature in [Che's AI provider documentation](https://eclipse.dev/che/docs/stable/administration-guide/configuring-ai-providers/).
The `next` injector tags intentionally follow the upstream development images;
move them to reviewed immutable release references before treating this feature
as production-stable. Users enter provider API keys through Che's AI Providers
page; no key is stored in this stack.

The default provider is controlled by `che.aiToolRegistry.defaultAiProviders`.
Disable `che.aiToolRegistry.enabled` to hide the AI Provider selector. Existing
user API-key Secrets are not deleted when the registry is disabled, consistent
with Che's documented behavior.

Codex activity uses the native [Che machine-exec CLI watcher](https://github.com/eclipse-che/che-machine-exec/blob/7.123.0/timeout/CLI-WATCHER.md).
The operator dependency in `IDE/Che` is pinned to 7.123.0 because 7.121.0
lacks this watcher and its CheCluster fields. `che.cliActivityTracker` enables
60-second process checks. Its maximum process age is the largest supported
positive int32 (about 68 years), avoiding the default six-hour process cap.
The watcher also detects other terminal CLI work using upstream defaults.

`che-codex-activity` is a [globally synchronized workspace ConfigMap](https://eclipse.dev/che/docs/stable/administration-guide/configuring-a-user-namespace/).
It mounts `/home/user/.noidle` at workspace startup and explicitly treats
`codex`, `claude`, and `opencode` as non-interactive: even a Codex, Claude Code,
or OpenCode process waiting for input prevents idling until it exits. PID 1
and processes without a user terminal are not covered by this native watcher.
Project `.noidle` files and
`CLI_ACTIVITY_TRACKER_CONFIG` override the home configuration.
The mount-on-start annotation prevents this ConfigMap from restarting active
sessions. Existing workspaces need a planned restart with a 7.123.0 editor
image/tooling; old editor contributions or project editor overrides may need
updating through the dashboard before the watcher is available.

Reconcile the tenant's `ide-che` operator application before the per-site
`development` CheCluster and ConfigMap. Che enablement remains an explicit
per-site Development value. The Development ApplicationSet's existing cluster
matrix derives `che.peerClusters` from every same-tenant matrix entry with
`forgejo.enabled`, including its hostname, so peer URLs are not duplicated in
the Che operator stack. The same matrix derives `forgejo.oidcApps` from every
Che-enabled entry. A Development-chart Job registers each app with
the site-local Forgejo API, creates the generated credential Secret through
the Kubernetes API, and a [PushSecret](https://external-secrets.io/latest/api/pushsecret/)
publishes them under `IDE/Che/Forgejo/<forgejo-cluster>/<che-cluster>` in Vault.
The Job name uses `che-<cluster>`, while the Vault key uses `<cluster>` to match
the Che ExternalSecret lookup.
Home1 Che currently serves `ide.core-home1-talos-prod.home1.yvr.writemy.codes`;
the registered callback must use that hostname and `/api/oauth/callback` over
HTTPS; the standard HTTPS port is intentionally omitted from the URI.
The same ApplicationSet callback is injected into the Che server's
`CHE_OAUTH_GITHUB_REDIRECTURIS` extra property. Che 7.122 otherwise omits
`redirect_uri` from its authorization request when the request host does not
match a configured callback, and Forgejo rejects it. See the
[Che OAuth authenticator source](https://github.com/eclipse-che/che-server/blob/7.123.0/wsmaster/che-core-api-auth/src/main/java/org/eclipse/che/security/oauth/OAuthAuthenticator.java).
Changing an existing callback requires a new `jobRevision` in the ApplicationSet
because completed Jobs do not rerun. The Job updates the existing Forgejo OAuth
application and republishes its rotated client secret; verify both PushSecret
and Che ExternalSecret after the update.
The Che-side [ExternalSecret](https://external-secrets.io/latest/api/externalsecret/)
pulls that record into `eclipse-che` with Che's OAuth SCM labels and the
Forgejo endpoint. Forgejo's OAuth application endpoint and OAuth provider
behavior are documented in the [Forgejo OAuth2 provider guide](https://forgejo.org/docs/latest/admin/advanced/oauth2-provider/)
and [API reference](https://forgejo.org/docs/latest/user/api/).
[Che Server 7.123.0 binds only two GitHub-compatible OAuth providers](https://github.com/eclipse-che/che-server/blob/7.123.0/wsmaster/che-core-api-auth-github/src/main/java/org/eclipse/che/security/oauth/GithubModule.java).
The YVR Development ApplicationSet reserves both slots for the YXL and YVR
Forgejo endpoints by disabling the `che-github` ExternalSecret there. Its
operator-owned `github-oauth-config` Secret is removed with that ExternalSecret,
so GitHub.com no longer appears as a Che OAuth connection on YVR. This does
not change Forgejo's Authentik sign-in or existing Git repositories. Confirm
both Forgejo entries in Che's Git Services page, authorize YVR Forgejo through
the browser, and test clone and push from a workspace. Restore GitHub.com OAuth
only after providing a supported third provider slot or retiring one Forgejo
connection.
The [Forgejo GitHub API compatibility route](templates/Forgejo/GitHubAPICompat.yaml)
rewrites `/api/v3` requests to `/api/v1` on each enabled Forgejo hostname.
Che 7.123's [GitHub Enterprise API client](https://github.com/eclipse-che/che-server/blob/7.123.0/wsmaster/che-core-api-factory-github-common/src/main/java/org/eclipse/che/api/factory/server/github/GithubApiClient.java)
uses `/api/v3/user` to validate the OAuth token and `/api/v3/repos/...` for
repository metadata, while Forgejo serves those operations under `/api/v1`.
The dedicated [Gateway API URL rewrite](https://gateway-api.sigs.k8s.io/guides/user-guides/http-redirect-rewrite/)
keeps the existing Forgejo root route and authentication behavior. Verify the
compatibility HTTPRoute is accepted and `/api/v3/user` yields the same
unauthenticated status as `/api/v1/user`; a successful Che factory connection
also needs an authorized OAuth token and access to the repository.
The separate `ide-che` stack only installs the operator and CRD.
The operator chart is shared with other production registrations; its version
pin is desired state there too, but only Home1 needs reconciliation for this
workspace policy. Check the operator rollout, CheCluster `Active` status,
`che-user-settings` activity tracker environment, and copied ConfigMaps in user
namespaces. After a planned workspace restart, confirm machine-exec logs show
Codex activity ticks, then observe an unattended terminal Codex session beyond
the inactivity timeout. Once Codex exits, inactivity idling resumes.

To roll back, disable `che.cliActivityTracker.enabled`, restore
`che.secondsOfRunBeforeIdling: 43200`, and remove the activity ConfigMap via a
reviewed pruning operation. Restart workspaces to remove their mounted policy.
Keep the operator at 7.123.0; disabling the feature does not require a CRD
or controller downgrade. Storage and workspace deletion policies are unchanged.
See the [CheCluster field reference](https://eclipse.dev/che/docs/stable/administration-guide/checluster-custom-resource-fields-reference/)
and [7.123.0 release notes](https://github.com/eclipse-che/che/releases/tag/7.123.0).

Before a Che change, test OIDC login, workspace creation, PVC attachment,
image pull, each generated Forgejo SCM secret and callback, SCM authorization,
editor startup, idling, restart, and deletion. The registration hook is
idempotent for an existing generated credential Secret; changing a redirect
URI requires deleting that one generated Secret and allowing the reviewed
PostSync hook to register a replacement application.
Avoid changing workspace storage strategy without a migration plan.

## Artifact Hub

Artifact Hub chart 1.23.0 is backed by external PostgreSQL and uses Authentik OIDC. A local
`User` requests its database/service identity and a PushSecret publishes the
generated connection details to Vault. The upstream scanner is disabled,
while tracking and database migration remain part of the deployment.

The Artifact Hub route and application configuration currently use
`artifacthub.int.mylogin.space`. Cookie/CSRF example defaults in
`values.yaml` are unsafe for production unless replaced by Lovely/Vault
material. Do not enable Artifact Hub until those keys, OIDC credentials,
database credentials, Docker credentials, and SMTP settings are verified.

Artifact Hub is disabled on all current fleet targets.

## Hoppscotch

Hoppscotch is enabled by checked-in defaults and exposed at
`rest.writemy.codes`. An ExternalSecret reads JWT, database encryption,
session, and GitHub OAuth values from Vault. The ApplicationSet's Kustomize
patch changes its runtime port and supplies access/refresh token validity,
allowed origin, and subpath settings.

Because the patch targets names derived from the cluster-specific Helm release,
validate that both patch targets match before syncing. Test API/UI loading,
authentication callbacks, database migrations, WebSocket behavior, and
secret rotation.

## Renovate, MQTTX, and CRD docs

Renovate is the upstream
[Renovate dependency-update bot](https://github.com/renovatebot/renovate),
installed from its [Helm chart](https://docs.renovatebot.com/helm-charts/).
The ApplicationSet enables one site-local bot only when Forgejo is enabled and
the target region is neither YVR nor YXL. It injects the matching Forgejo
hostname as `endpoint`; the chart appends `/api/v1` for Renovate's Forgejo API.

Each enabled bot creates a daily CronJob using the configured
`renovate/renovate:44.106.0` image. Its JavaScript configuration sets
`platform: 'forgejo'`, `autodiscover: true`, `onboarding: false`, and
`platformAutomerge: false`, so it discovers repositories and opens dependency
pull requests without creating onboarding PRs or merging changes
automatically. The chart's bundled Redis dependency is disabled.

The `renovate-token` ExternalSecret reads the Renovate account PAT from the
site-local Vault path `Forgejo/<cluster>/Renovate` and publishes only
`RENOVATE_TOKEN` to the CronJob. Create the PAT with the scopes listed in
Renovate's [Forgejo authentication documentation](https://docs.renovatebot.com/modules/platform/forgejo/);
do not put it in Git. If Renovate needs to read package metadata or changelogs
from another service, configure that credential through the supported secret or
host-rule mechanism rather than embedding it in `config.js`.

Operational verification is the Vault ExternalSecret, CronJob completion and
logs, Forgejo repository autodiscovery, and a test dependency pull request.
Keep `platformAutomerge` disabled until branch protection and Actions checks
have been verified.

The current YXL and YVR site bots are intentionally disabled. If Renovate is
later enabled for another region, verify its Vault ExternalSecret, CronJob
completion, logs, repository autodiscovery, and a test dependency pull request.
Disabling or removing Forgejo does not revoke an existing Renovate PAT; revoke
that credential in Forgejo and remove its Vault record deliberately.

MQTTX is a simple web Deployment and ClusterIP Service using a moving
`latest` image tag. Pin the tag before treating it as reproducible.

CRD docs creates a documentation workload through the BJW-S common chart.
When both `crddocs.enabled` and `crddocs.hub` are true, it also creates a
platform User resource. Both MQTTX and CRD docs are disabled by current fleet
overrides.

## Rendering and validation

The dependency charts are not committed under `Development/charts`. Build
them before local Helm validation:

```sh
helm dependency build Development
helm lint Development
helm template development Development \
  --namespace core-prod > /tmp/development.yaml
```

Dependency constraints using `>=` are not reproducible without a committed
lock file. Inspect the selected versions after building dependencies and avoid
updating them accidentally during unrelated work.

A Helm-only render is incomplete for production because it omits the
ApplicationSet's Kustomize merge. To reproduce a target cluster:

1. Copy its feature flags and cluster metadata from
   `Apps/Development/DevelopmentStack.yaml`.
2. Include the injected Harbor and Forgejo database, Dragonfly, route, and
   fullname overrides, plus Harbor's S3 endpoint.
3. Apply the Hoppscotch Kustomize patches to the Helm output.
4. Compare the resulting resource names with the patch targets and Secret
   references.

Useful manifest checks:

```sh
yq 'select(.kind == "ExternalSecret" or .kind == "PushSecret" or
  .kind == "User") | [.kind, .metadata.namespace, .metadata.name]' \
  /tmp/development.yaml
yq 'select(.kind == "HTTPRoute") |
  {name: .metadata.name, namespace: .metadata.namespace,
   parents: .spec.parentRefs, hosts: .spec.hostnames}' \
  /tmp/development.yaml
yq 'select(.kind == "StatefulSet" or .kind == "Deployment") |
  [.kind, .metadata.name, .spec.replicas]' /tmp/development.yaml
```

After reconciliation:

```sh
kubectl -n core-prod get pods,pdb,jobs
kubectl -n core-prod get externalsecret,pushsecret
kubectl -n core-prod get user
kubectl -n core-prod get httproute
kubectl -n core-prod get workspace,providerconfig
kubectl -n eclipse-che get checluster,devworkspace
kubectl -n core-development-prod get pods,externalsecret
kubectl get namespace core-development-prod --show-labels
```

Use the actual Application destination namespace and release-derived names
for each cluster.

## Troubleshooting order

For a failed component:

1. Check whether its final merged feature flag is enabled.
2. Check Lovely manifest-generation and Kustomize patch errors.
3. Check CRDs and operators required by local custom resources.
4. Check User/ExternalSecret/PushSecret readiness without printing secret
   data.
5. Check database, object storage, cache, LDAP/OIDC, DNS, and Gateway
   reachability.
6. Check migration or initialization Jobs.
7. Check workload scheduling, PVCs, probes, and application logs.
8. Test the internal Service before the public route.

This order separates desired-state generation failures from secret,
infrastructure, migration, workload, and ingress failures.

## General change safety

- GitLab and Harbor contain durable, shared data. A successful Helm render
  does not validate database migrations, repository/object integrity, or
  restore procedures.
- Back up databases and object storage, and test restoration before major
  upgrades.
- Avoid changing shared identity, encryption, signing, or component secrets
  during routine version bumps.
- Verify the fleet matrix so a feature is not unintentionally enabled on every
  selected cluster by a checked-in default.
- Review every public hostname, service label, and Gateway parent; development
  tools often expose source code, credentials, build artifacts, or privileged
  workspaces.
- Preserve administrator and `kubectl` recovery paths while changing OIDC,
  LDAP, Gateway routes, or Crossplane-managed credentials.
- Check upstream chart release notes for each enabled dependency independently.
  This umbrella chart can upgrade products with unrelated migration and
  rollback constraints.
