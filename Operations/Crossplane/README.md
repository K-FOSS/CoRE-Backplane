# CoRE-Backplane Operations/Crossplane Stack

This stack installs Crossplane, provider packages, functions, and provider configurations for CoRE. It is owned by the [Crossplane ApplicationSet](../../Apps/Infra/Crossplane/Crossplane.yaml) and is part of the [Operations deployment set](../README.md).

## Crossplane and provider versions

These are the versions declared by the [Helm chart](Chart.yaml), [values](values.yaml), and provider manifests in this stack. Documentation links point to the source at the installed package version, so they match the APIs and behavior shipped here.

| Component | Version | Documentation | Project repository | Provider details |
| --- | --- | --- | --- | --- |
| Crossplane | `2.1.5` | [v2.1.5 Helm chart README](https://github.com/crossplane/crossplane/blob/v2.1.5/cluster/charts/crossplane/README.md) | [crossplane/crossplane](https://github.com/crossplane/crossplane) | Core controller, package manager, and composition engine. |
| Authentik provider | `v0.1.0-1.g74ef781` | [Provider README at package commit](https://github.com/MacroPower/provider-authentik/blob/74ef781c86d818f518a3d13c2706bce440854617/README.md) | [MacroPower/provider-authentik](https://github.com/MacroPower/provider-authentik) | Manages Authentik API resources through Upjet. |
| Kubernetes provider | `v1.0.0` | [v1.0.0 provider README](https://github.com/crossplane-contrib/provider-kubernetes/blob/v1.0.0/README.md) | [crossplane-contrib/provider-kubernetes](https://github.com/crossplane-contrib/provider-kubernetes) | Manages Kubernetes objects on the configured cluster. |
| MinIO provider | `v0.4.5` | [v0.4.5 provider README](https://github.com/vshn/provider-minio/blob/v0.4.5/README.md) | [vshn/provider-minio](https://github.com/vshn/provider-minio) | Manages MinIO resources, including buckets and users. |
| SQL provider | `v0.14.0` | [v0.14.0 provider README](https://github.com/crossplane-contrib/provider-sql/blob/v0.14.0/README.md) | [crossplane-contrib/provider-sql](https://github.com/crossplane-contrib/provider-sql) | Manages databases, users, roles, and grants in existing SQL servers. |
| Terraform provider | `v0.20.1` | [v0.20.1 GHCR package](https://github.com/crossplane-contrib/provider-terraform/pkgs/container/provider-terraform?tag=v0.20.1) and [provider README](https://github.com/crossplane-contrib/provider-terraform/blob/v0.20.1/README.md) | [crossplane-contrib/provider-terraform](https://github.com/crossplane-contrib/provider-terraform) | Reconciles Terraform `Workspace` resources. The `dc1-k3s-node1` target uses the site registry image at the same version. |
| Vault provider | `v2.1.0` | [v2.1.0 provider README](https://github.com/upbound/provider-vault/blob/v2.1.0/README.md) | [upbound/provider-vault](https://github.com/upbound/provider-vault) | Manages HashiCorp Vault resources through Upjet. |

## Composition functions and templating

The [function manifests](templates/Providers/Functions/) declare these Crossplane packages. A Composition's `functionRef.name` selects the installed Kubernetes `Function` name shown below; the package tag identifies the function implementation. References describe compositions in this repository and do not imply that every target cluster currently runs those pipelines.

| Function name | Declared package version | Documentation | Project repository | Templating role and repository use |
| --- | --- | --- | --- | --- |
| [`function-go-templating`](templates/Providers/Functions/GoTemplate/GoFunctionTemplate.yaml) | `v0.10.0` | [v0.10.0 README](https://github.com/crossplane-contrib/function-go-templating/blob/v0.10.0/README.md) | [crossplane-contrib/function-go-templating](https://github.com/crossplane-contrib/function-go-templating) | Renders inline Go templates for the [User](../SSO/User/templates/User/UserComposition.yaml), [Cluster](../Clusters/templates/CrossplaneOps/ClusterComposition.yaml), and [ClusterNode](../Clusters/templates/CrossplaneOps/ClusterNodeComposition.yaml) compositions. |
| [`function-patch-and-transform`](templates/Providers/Functions/Misc/PatchAndTransform.yaml) | `v0.1.4` | [v0.1.4 package documentation](https://marketplace.upbound.io/functions/crossplane-contrib/function-patch-and-transform/v0.1.4) | [crossplane-contrib/function-patch-and-transform](https://github.com/crossplane-contrib/function-patch-and-transform) | Applies patches and transforms in the [MetalMachineInit pipeline](../Provisioning/templates/Jobs/MetalMachineInit/MetalMachineInitJobComposition.yaml). |
| [`function-auto-ready`](templates/Providers/Functions/Misc/AutoReady.yaml) | `v0.4.1` | [v0.4.1 README](https://github.com/crossplane-contrib/function-auto-ready/blob/v0.4.1/README.md) | [crossplane-contrib/function-auto-ready](https://github.com/crossplane-contrib/function-auto-ready) | Derives composite readiness from composed resources in the [MetalMachineInit pipeline](../Provisioning/templates/Jobs/MetalMachineInit/MetalMachineInitJobComposition.yaml). |
| [`function-sequencer`](templates/Providers/Functions/Misc/FunctionSequencer.yaml) | `v0.2.2` | [v0.2.2 README](https://github.com/crossplane-contrib/function-sequencer/blob/v0.2.2/README.md) | [crossplane-contrib/function-sequencer](https://github.com/crossplane-contrib/function-sequencer) | Delays dependent resource creation in the [MetalMachineInit pipeline](../Provisioning/templates/Jobs/MetalMachineInit/MetalMachineInitJobComposition.yaml). |
| [`ts-testing`](templates/Providers/Functions/TypeScript/TestingTypeScriptFunction.yaml) | `alpha` (mutable tag) | [TypeScript template README](https://github.com/EntraptaJ/ts-testing-crossplane/blob/main/README.md) | [EntraptaJ/ts-testing-crossplane](https://github.com/EntraptaJ/ts-testing-crossplane) | Test TypeScript composition step in the [MetalMachineInit pipeline](../Provisioning/templates/Jobs/MetalMachineInit/MetalMachineInitJobComposition.yaml); the registry mirror and `alpha` tag do not identify an immutable source revision. |
| [`function-cel-filter`](templates/Providers/Functions/Misc/FilterShell.yaml) | `v0.1.1` | [v0.1.1 README](https://github.com/crossplane-contrib/function-cel-filter/blob/v0.1.1/README.md) | [crossplane-contrib/function-cel-filter](https://github.com/crossplane-contrib/function-cel-filter) | Filters composed resources with CEL; no Composition reference appears in this repository. |
| [`function-shell`](templates/Providers/Functions/Shell/FunctionShell.yaml) | `v0.3.0` | [v0.3.0 README](https://github.com/crossplane-contrib/function-shell/blob/v0.3.0/README.md) | [crossplane-contrib/function-shell](https://github.com/crossplane-contrib/function-shell) | Runs shell commands as a composition function; no Composition reference appears in this repository. |

The [Crossplane ApplicationSet](../../Apps/Infra/Crossplane/Crossplane.yaml) supplies cluster values to [Lovely](https://github.com/crumbhole/argocd-lovely-plugin/blob/main/README.md), which renders this Helm stack and the Composition manifests first. The inline Go templates in the User and Cluster compositions are escaped through Helm and then evaluated by `function-go-templating` when Crossplane reconciles a composite resource. The [User](../SSO/User/values.yaml) and [Cluster](../Clusters/values.yaml) values select that function by name. Terraform HCL embedded in rendered `Workspace` resources runs later through `provider-terraform`; its plugin inventory follows below.

## Terraform providers used by Workspaces

The Crossplane `provider-terraform` package runs Terraform plugins selected by each `tf.upbound.io` `ProviderConfig` or inline `Workspace` configuration. The provider name links to documentation for the declared version; the configuration link identifies where this repository pins it. This inventory includes conditional and site-specific stacks, so a declared plugin is not necessarily running on every cluster. These Terraform plugins are separate from the Crossplane provider packages above.

| Terraform provider name and versioned docs | Version | Project repository | Repository configuration and use |
| --- | --- | --- | --- |
| [aminueza/minio](https://registry.terraform.io/providers/aminueza/minio/3.2.2/docs) | `3.2.2` | [terraform-provider-minio](https://github.com/aminueza/terraform-provider-minio) | [`minio-s3`](templates/Providers/Terraform/Minio/MinioTF.yaml): shared MinIO resources. |
| [aminueza/minio](https://registry.terraform.io/providers/aminueza/minio/3.6.3/docs) | `3.6.3` | [terraform-provider-minio](https://github.com/aminueza/terraform-provider-minio) | [Tenant S3 ProviderConfigs](../../Storage/S3/TenantLab/templates/Crossplane.yaml): site and peer MinIO resources. |
| [cyrilgdn/postgresql](https://registry.terraform.io/providers/cyrilgdn/postgresql/1.21.1-beta.1/docs) | `1.21.1-beta.1` | [terraform-provider-postgresql](https://github.com/cyrilgdn/terraform-provider-postgresql) | [`psql`](templates/Providers/Terraform/PSQL/PSQLProvider.yaml) and [site PostgreSQL ProviderConfig](../../Databases/PSQL/templates/PSQL/Crossplane/PSQLTFProvider.yaml): databases, roles, and grants. |
| [dell/redfish](https://registry.terraform.io/providers/dell/redfish/1.5.0/docs) | `1.5.0` | [terraform-provider-redfish](https://github.com/dell/terraform-provider-redfish) | [`tf-provisioning`](templates/Providers/Terraform/Provisioning/ProvisioningTF.yaml): physical machine provisioning. |
| [e-breuninger/netbox](https://registry.terraform.io/providers/e-breuninger/netbox/3.10.0/docs) | `3.10.0` | [terraform-provider-netbox](https://github.com/e-breuninger/terraform-provider-netbox) | [NetBox ProviderConfig](../../Network/IPAM/templates/Netbox/NBTerraform.yaml): IPAM objects. |
| [goauthentik/authentik](https://registry.terraform.io/providers/goauthentik/authentik/2026.8.0/docs) | `2026.8.0` | [terraform-provider-authentik](https://github.com/goauthentik/terraform-provider-authentik) | [`authentik`](templates/Providers/Terraform/Authentik/AuthentikTerraformConfig.yaml): identities and applications. |
| [goharbor/harbor](https://registry.terraform.io/providers/goharbor/harbor/3.10.19/docs) | `3.10.19` | [terraform-provider-harbor](https://github.com/goharbor/terraform-provider-harbor) | [Harbor ProviderConfig](../../Development/templates/Harbor/Terraform/HarborTFProvider.yaml): registry configuration. |
| [grafana/grafana](https://registry.terraform.io/providers/grafana/grafana/4.49.0/docs) | `4.49.0` | [terraform-provider-grafana](https://github.com/grafana/terraform-provider-grafana) | [Grafana ProviderConfig](../../Observability/Dashboards/templates/GrafanaDashboardSyncProvider.yaml): dashboard service configuration. |
| [hashicorp/aws](https://registry.terraform.io/providers/hashicorp/aws/5.100.0/docs) | `5.100.0` | [terraform-provider-aws](https://github.com/hashicorp/terraform-provider-aws) | [Site-local Garage ProviderConfig](../../Lab/Storage/templates/Garage/SiteLocal/SiteLocalGarageCrossplane.yaml): Garage's S3-compatible API. |
| [hashicorp/http](https://registry.terraform.io/providers/hashicorp/http/3.4.1/docs) | `3.4.1` | [terraform-provider-http](https://github.com/hashicorp/terraform-provider-http) | [`minio-s3`](templates/Providers/Terraform/Minio/MinioTF.yaml) and [Tenant S3 ProviderConfigs](../../Storage/S3/TenantLab/templates/Crossplane.yaml): HTTP data sources. |
| [hashicorp/http](https://registry.terraform.io/providers/hashicorp/http/3.4.5/docs) | `3.4.5` | [terraform-provider-http](https://github.com/hashicorp/terraform-provider-http) | [NetBox ProviderConfig](../../Network/IPAM/templates/Netbox/NBTerraform.yaml): HTTP data sources. |
| [hashicorp/local](https://registry.terraform.io/providers/hashicorp/local/2.8.0/docs) | `2.8.0` | [terraform-provider-local](https://github.com/hashicorp/terraform-provider-local) | [Cluster composition Workspace](../Clusters/templates/CrossplaneOps/ClusterComposition.yaml): local files for cluster configuration. |
| [hashicorp/random](https://registry.terraform.io/providers/hashicorp/random/3.9.1/docs) | `3.9.1` | [terraform-provider-random](https://github.com/hashicorp/terraform-provider-random) | [`authentik`](templates/Providers/Terraform/Authentik/AuthentikTerraformConfig.yaml): generated values used by identity Workspaces. |
| [hashicorp/vault](https://registry.terraform.io/providers/hashicorp/vault/3.24.0/docs) | `3.24.0` | [terraform-provider-vault](https://github.com/hashicorp/terraform-provider-vault) | [Vault ProviderConfig](../../Hashicorp/Vault/templates/VaultTF.yaml): Vault configuration. |
| [RiskIdent/mongodb-driver](https://registry.terraform.io/providers/RiskIdent/mongodb-driver/0.2.1/docs) | `0.2.1` | [terraform-provider-mongodb-driver](https://github.com/RiskIdent/terraform-provider-mongodb-driver) | [MongoDB ProviderConfig](../../Databases/MongoDB/templates/Crossplane/MongoDBCrossplane.yaml): MongoDB users and grants. |
| [siderolabs/talos](https://registry.terraform.io/providers/siderolabs/talos/0.8.1/docs) | `0.8.1` | [terraform-provider-talos](https://github.com/siderolabs/terraform-provider-talos) | [`tf-talos`](../Clusters/templates/CrossplaneOps/TFTalosFactory.yaml): Talos factory configuration. |
| [siderolabs/talos](https://registry.terraform.io/providers/siderolabs/talos/0.12.0/docs) | `0.12.0` | [terraform-provider-talos](https://github.com/siderolabs/terraform-provider-talos) | [Cluster composition Workspace](../Clusters/templates/CrossplaneOps/ClusterComposition.yaml): Talos v1.14 machine configuration. |
| [xiwenc/redis](https://registry.terraform.io/providers/xiwenc/redis/0.2.1/docs) | `0.2.1` | [terraform-provider-redis](https://github.com/xiwenc/terraform-provider-redis) | [Dragonfly ProviderConfig](../../Storage/Dragonfly/CoRE/templates/TFProvider.yaml): Redis-compatible Dragonfly configuration. |

## Monitoring and dashboard

Crossplane core and RBAC manager metrics are enabled through the official
chart's `crossplane.metrics.enabled` value. The chart exposes port `8080` and
adds the standard Prometheus scrape annotations described in the upstream
[Crossplane metrics guide](https://docs.crossplane.io/latest/guides/metrics/).
The shared Alloy collector discovers those annotated pods and writes their
metrics to Mimir. The Terraform `DeploymentRuntimeConfig` applies the same
annotations to provider pods so controller-runtime and managed-resource
metrics cover the provider responsible for Terraform Workspaces as well as
Crossplane core.

[`CrossplaneDashboard.yaml`](templates/CrossplaneDashboard.yaml) publishes the
dashboard ConfigMap in `core-prod`, an explicitly approved namespace watched by
the shared dashboard syncer. It is filed under Grafana's `Infrastructure`
folder and scopes queries by the collector-provided `cluster` label and the
selected Crossplane namespace. The dashboard covers scrape health, reconcile
errors and latency, managed-resource readiness and sync state, queue depth, and
queue retries.

Crossplane does not publish an official Grafana dashboard. This dashboard
adapts the controller-runtime panels from Orange's community
[`grafana-crossplane-dashboard.json`](https://github.com/orange-cloudfoundry/crossplane-benchmark/blob/8889976d2e44663ee92b3af4f00bae467ff63a9d/monitoring/grafana-crossplane-dashboard.json)
at immutable commit `8889976d2e44663ee92b3af4f00bae467ff63a9d` and replaces its
environment-specific API-server queries with current metrics from the official
Crossplane metrics guide. After reconciliation, verify both core and provider
targets are up and confirm the dashboard variables return the intended cluster
and namespace before relying on aggregate panels.

## Ownership and targets

The ApplicationSet selects registered clusters with tenant `core.mylogin.space` and renders [this deployment](.). It injects the cluster name, domain, environment, and Crossplane namespace. Terraform reconciliation is capped at rate `1` on every target to prevent concurrent Authentik provider updates from overwhelming the shared API and PostgreSQL database. YVR (`core-home1-talos-prod`) and Talos DC1/YXL (`core-dc1-talos-prod`) retain explicit provider resource requests and limits.

The [ApplicationSet](../../Apps/Infra/Crossplane/Crossplane.yaml) uses the same deletion protections as the User stack: its Argo CD resource annotation sets `Prune=false,Delete=false`; `applicationsSync: create-update` prevents the ApplicationSet controller from deleting generated Applications; and `preserveResourcesOnDeletion: true` protects their child resources if an Application is deleted. Generated Applications also set `Prune=false` and `Delete=false`. See the upstream [ApplicationSet resource modification controls](https://argo-cd.readthedocs.io/en/stable/operator-manual/applicationset/Controlling-Resource-Modification/) and [sync options](https://argo-cd.readthedocs.io/en/stable/user-guide/sync-options/) for the separate controller and application behaviors.

The provider and its runtime settings are declared in [`TerraformProvider.yaml`](templates/Providers/Terraform/TerraformProvider.yaml). Argo CD applies the `DeploymentRuntimeConfig` before the Terraform `Provider` through the provider's sync wave. A change to the runtime configuration rolls the provider deployment; it does not replace Terraform-managed external resources.

The default package is the upstream [`crossplane-contrib/provider-terraform`](https://github.com/crossplane-contrib/provider-terraform) package from `ghcr.io`. The [Crossplane ApplicationSet](../../Apps/Infra/Crossplane/Crossplane.yaml) overrides this package only for the `dc1-k3s-node1` YXL K3s target, where it uses the site registry image `registry.writemy.codes/library/terraform:v0.20.1`.

The runtime uses the stable `provider-terraform` service account so the supplemental [`TerraformProviderRBAC.yaml`](templates/Providers/Terraform/TerraformProviderRBAC.yaml) binding remains valid across ProviderRevision upgrades. The binding grants only `delete` on Terraform `ProviderConfigUsage` objects, complementing the permissions generated by Crossplane's provider RBAC manager. This is required because the Terraform provider cleans up stale usage records during normal reconciliation. See the upstream [Crossplane provider runtime configuration documentation](https://docs.crossplane.io/latest/packages/providers/) and [RBAC documentation](https://docs.crossplane.io/latest/concepts/pods/#crossplane-clusterroles) for the ownership and runtime-permission model.

## Terraform provider runtime and workload

The runtime configuration sets:

- `--sync=2h` and `--poll=30m` for periodic resynchronization and external drift checks.
- `--max-reconcile-rate=1` on every target, preventing a burst of concurrent Workspace plans/applies from rebuilding Authentik provider permissions in parallel.
- On YVR (`core-home1-talos-prod`), a `128m` CPU and `128Mi` memory request, with `4 CPU` and `4Gi` limits. On Talos DC1/YXL (`core-dc1-talos-prod`), a `1 CPU` and `1Gi` memory request, with `8 CPU` and `8Gi` limits. The Terraform provider runs Terraform subprocesses, so its resource use can exceed the controller's steady-state usage during plans and applies.
- No shared Terraform plugin cache. Multiple Workspace reconciles can run Terraform initialization at once, and HashiCorp documents that a shared plugin cache is not concurrency-safe.
- Provider logs use JSON encoding and the Pod template carries the `logs=loki-myloginspace` label selected by the shared [Grafana Alloy Kubernetes log discovery](https://grafana.com/docs/alloy/latest/reference/components/discovery/discovery.kubernetes/) pipeline. Alloy forwards those records through the [OpenTelemetry log exporter](https://grafana.com/docs/alloy/latest/reference/components/otelcol/otelcol.exporter.otlp/) to Loki; the label is on the Pod template rather than only on the Deployment so provider records are actually discovered.

The upstream [Terraform provider documentation](https://github.com/crossplane-contrib/provider-terraform#further-configuration) explains that polling runs `terraform plan` for existing Workspaces, while changes to a Workspace specification are reconciled immediately. The rate cap intentionally trades Terraform throughput for serialized external API mutations while the Authentik provider upgrade settles. The `30m` poll interval only changes how quickly out-of-band drift is detected; it does not wait 30 minutes to reconcile a changed Workspace specification.

Terraform installs provider plugins in each Workspace's working directory. The shared cache stays disabled because concurrent `terraform init` operations have undefined behavior when they write to it; see HashiCorp's [Terraform CLI plugin cache documentation](https://developer.hashicorp.com/terraform/cli/config/config-file#provider-plugin-cache). This trades repeated downloads for safe concurrent configuration. If registry traffic becomes material, use a provider installation mirror or another design with single-writer cache semantics. The provider container remains bounded at `8Gi` so Terraform subprocesses retain working memory during plans and applies.

## Configuration and data flow

Applications create Crossplane claims and composed managed resources. Terraform-backed managed resources reference `ProviderConfig` objects, which select the provider credentials and Terraform backend. The provider turns Workspace specification changes into Terraform operations and periodically checks existing Workspaces for external drift. Connection outputs are published through the resource's configured Kubernetes Secret reference; never inspect or print Secret values while troubleshooting.

### Garage resources composed by User claims

On `core-dc1-talos-prod`, Crossplane composes the Garage `GarageBucket` and
`GarageKey` resources requested by the `mylogin.space` User Composition. Its
controller needs cluster-wide `get`, `list`, and `watch` access because its
composed-resource cache lists these namespaced kinds at cluster scope. The
additional writer Role grants `create`, `update`, `patch`, and `delete` only in
`core-prod`, where Garage-backed User claims are allowed. The
[Crossplane RBAC model](https://docs.crossplane.io/latest/concepts/pods/#crossplane-clusterroles)
and [Garage resource reference](https://rajsinghtech.github.io/garage-operator/reference/custom-resources/)
describe the relevant controllers and resource kinds.

The Crossplane ApplicationSet enables this narrow permission set only for
`core-dc1-talos-prod`; other clusters render no Garage RBAC resources. The
Garage operator remains responsible for reconciling bucket and key status.
Verify the read grant is available to the Crossplane service account, that
Garage writes are allowed in `core-prod`, and that writes are denied in other
namespaces:

```sh
kubectl --context core-dc1-talos-prod auth can-i list garagebuckets.garage.rajsingh.info --as=system:serviceaccount:crossplane-system-prod:crossplane
kubectl --context core-dc1-talos-prod auth can-i create garagekeys.garage.rajsingh.info -n core-prod --as=system:serviceaccount:crossplane-system-prod:crossplane
kubectl --context core-dc1-talos-prod auth can-i create garagekeys.garage.rajsingh.info -n default --as=system:serviceaccount:crossplane-system-prod:crossplane
```

## Authentik provider upgrades

The shared [`authentik` Terraform ProviderConfig](templates/Providers/Terraform/Authentik/AuthentikTerraformConfig.yaml) pins `goauthentik/authentik` for all Workspaces that reference it and sets `pluginCache: false`. Each Workspace maintains its own Terraform dependency lock. Updating the pin alone does not upgrade an existing lock; Terraform initialization fails with a locked-version mismatch until that Workspace runs [`terraform init -upgrade`](https://developer.hashicorp.com/terraform/cli/commands/init#upgrade).

For a provider upgrade, verify the selected [Authentik Terraform provider release](https://github.com/goauthentik/terraform-provider-authentik/releases) and its compatibility with the deployed server, then keep the version constraint exact. Apply `forProvider.initArgs: ['-upgrade']` temporarily to every Authentik Workspace source, including composed `User` Workspaces and consumer repositories. Reconcile in scoped cohorts and monitor Workspace `Synced` and `Ready` conditions; provider initialization can also update other unpinned providers required by a module. After all existing Workspaces have initialized successfully and their plans are healthy, remove the temporary argument and reconcile the same sources. New Workspaces use the exact provider constraint without needing an upgrade flag.

An Authentik provider version change can expose real plan differences. Review those as Terraform drift or provider/API compatibility issues; a successful `init` alone is not evidence that managed Authentik objects remained unchanged. Keep the remote Kubernetes Terraform state backend and Workspace identities stable throughout the upgrade.

Authentik TLS signing certificate data sources set both `fetch_key = false` and
`fetch_certificate = false` when the Workspace only needs the certificate-key
pair ID for a provider's `signing_key`. This avoids fetching private-key and
certificate payloads that Terraform does not consume. Keep either fetch option
enabled only when a Workspace explicitly uses that data source output. See the Authentik provider's
[certificate-key-pair data source schema](https://github.com/goauthentik/terraform-provider-authentik/blob/main/docs/data-sources/certificate_key_pair.md).

The shared Authentik Terraform ProviderConfig already pins the
[HashiCorp Random provider to 3.9.1](https://registry.terraform.io/providers/hashicorp/random/3.9.1).
The `User` OIDC Composition uses its `random_id` resource when a claim omits
`spec.oidc.clientId`; existing Authentik Workspaces also use `random_password`.
If the Random pin changes later, existing Workspaces locked to another version
need the same scoped `terraform init -upgrade` procedure described above.
Review each resulting plan and `Synced`/`Ready` condition; do not accept a plan
that replaces identity credentials without an explicit rotation decision.

## Operations and verification

After changing the provider runtime configuration, reconcile only the affected Crossplane child applications. Confirm the `DeploymentRuntimeConfig` arguments and resource requests and limits, then observe provider CPU and memory alongside node utilization. Verify that new Workspace changes begin reconciling promptly and that existing Workspace conditions settle.

Useful read-only checks include:

```sh
kubectl --context logged-user -n crossplane-system-prod get deploymentruntimeconfig provider-terraform -o yaml
kubectl --context logged-user -n crossplane-system-prod get deployment -l pkg.crossplane.io/provider=provider-terraform
kubectl --context logged-user -n crossplane-system-prod top pods
kubectl --context logged-user get workspaces.tf.upbound.io -A
```

Use the target cluster context when checking YXL or another cluster. Provider readiness alone does not prove each Workspace succeeded; inspect Workspace `Ready` and `Synced` conditions and diagnose failed Terraform runs before retrying them.

## Security and recovery

The Terraform runtime may receive provider credentials through referenced Secrets and may access network services while initializing modules and providers. Keep credentials in Secret references, retain TLS mounts injected by the installed Crossplane package runtime, and do not copy Secret values into logs or manifests. To roll back a runtime change, publish a corrective Git commit and reconcile the affected child application; this rolls the provider deployment but does not delete Terraform-managed infrastructure.
