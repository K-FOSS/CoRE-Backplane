# Talos Image Factory

This stack deploys the [Sidero Labs Talos Image Factory](https://github.com/siderolabs/image-factory) to YXL infrastructure clusters selected from Argo CD cluster labels in the `core-prod` namespace. The selector follows the Cluster API/BMPS-propagated tenant, compute-type, node-type, and region labels. The stack is owned by [`Apps/Operations/TalosImageFactory.yaml`](../../Apps/Operations/TalosImageFactory.yaml).

The `User.mylogin.space/v1alpha1` claim provisions the `talos-image-factory`
bucket and a long-lived Garage service-account Secret consumed by the Image
Factory. The Lab Storage ApplicationSet grants this claim's `GarageBucket` and
`GarageKey` references from `core-prod` to the `lab-garage-local` cluster in
`core-testing`. Bucket and credential resources are managed by the existing
[SSO User Composition](../SSO/User/README.md); this chart does not contain
credentials.

The factory is published at `https://tfactory.<cluster>.<datacenter>.<region>.writemy.codes`. Its S3 cache uses the site-local `lab-garage-local` Garage service in `core-testing` over HTTP port `3900`, while its Talos core, schematic, and generated-installer OCI repositories use the automated build outputs published by the [`kjones/actions-lab` Forgejo project](https://forge.core-dc1-talos-prod.dc1.yxl.writemy.codes/kjones/actions-lab) in the YXL Forgejo registry. The `talos-image-factory-registry` ExternalSecret reads `Username` and `Token` from the `Talos/ImageFactory/Registry` CoreVault path through the `corevault-rootsecrets` ClusterSecretStore, builds a Docker config Secret for the configured registry, and exposes it through `DOCKER_CONFIG`.

## Current automated build outputs

The Forgejo Actions project is the build and publication boundary for the OCI artifacts consumed by this deployment. The chart does not define or trigger those workflows; it only points Image Factory at their package namespace. The current configured artifact contract is:

| Build output | OCI repository | Image Factory use |
| --- | --- | --- |
| Installer base | `kjones/actions-lab/imager/siderolabs/installer-base` | Base image used when assembling Talos installers. |
| Installer | `kjones/actions-lab/imager/siderolabs/installer` | Generated installer image input. |
| Imager | `kjones/actions-lab/imager/siderolabs/imager` | Image-generation tooling used for requested Talos artifacts. |
| Extension manifest | `kjones/actions-lab/imager/siderolabs/extensions` | Catalog of Talos system extensions. |
| Overlay manifest | `kjones/actions-lab/imager/siderolabs/overlays` | Catalog of platform overlays. |
| `talosctl` | `kjones/actions-lab/imager/siderolabs/talosctl-all` | Published `talosctl` artifacts for the supported platforms. |
| Schematics | `kjones/actions-lab/schematics` | Schematic definitions addressed by Image Factory requests. |
| Internal and external installers | `kjones/actions-lab/talos` | Generated installer repositories configured for both Image Factory paths. |

These paths are the desired values in [`values.yaml`](values.yaml) and the rendered Image Factory configuration in [`templates/common.yaml`](templates/common.yaml), using the [BJW-S common library chart](https://github.com/bjw-s-labs/helm-charts/tree/common-5.0.1/charts/library/common). Image Factory v1.4 prepends `artifacts.core.namespace` to core component and discovered extension paths, so `kjones/actions-lab/imager` plus `siderolabs/imager` resolves to `kjones/actions-lab/imager/siderolabs/imager`. Schematics and generated installers intentionally remain under `kjones/actions-lab`. The internal factory rechecks Talos versions every `1m0s`; production-like deployments should retain the upstream default unless their values explicitly choose another interval. The common chart includes the ConfigMap in the Deployment checksum and uses a `RollingUpdate` strategy with one surge replica, so configuration changes roll out without an intentional service gap. A successful Forgejo run, package publication, and Image Factory pull are separate checks: confirm the relevant workflow run and package tag or digest in the [actions-lab project](https://forge.core-dc1-talos-prod.dc1.yxl.writemy.codes/kjones/actions-lab), then verify Image Factory logs and an end-to-end artifact request. Do not treat a rendered ConfigMap, an Argo CD `Synced` state, or a ready Deployment as proof that the automated build outputs are current or readable.

The package registry is private to the site. Image Factory reads its registry credentials from CoreVault through External Secrets; workflow credentials and token values must remain in Forgejo or CoreVault and must not be copied into this repository. The generated asset cache is stored in the dedicated `kjones/actions-lab/image-factory-cache` OCI repository in that same registry. If a build publishes a new repository name, changes package visibility, or changes the tag/digest contract, update this chart and this table together and validate a real Image Factory request before rollout.

Container signature verification is currently disabled through `containerSignature.disabled: true` in [`values.yaml`](values.yaml), which allows unsigned or otherwise unverified OCI build outputs from the site-local Forgejo registry. Re-enable it before relying on signature-based supply-chain assurance; the supported setting is documented in the [Image Factory v1.4.0 configuration reference](https://github.com/siderolabs/image-factory/blob/v1.4.0/docs/configuration.md#containersignaturedisabled).

The chart creates a namespace-local self-signed cert-manager `Issuer` and `Certificate`; cert-manager generates an ECDSA P-256 PKCS#8 private key in `talos-image-factory-cache-signing-key`. The Image Factory mounts the Secret's `tls.key` as `cache-signing.key`. Private-key rotation is disabled, and the Certificate is marked `Prune=false` and `keep`, so preserve it across rollback or application deletion unless the cache is intentionally being invalidated: changing the key makes previously cached artifacts unverifiable. This requires cert-manager to be installed in the destination cluster. The Image Factory also requires the Forgejo packages to be reachable and readable by the pod; package authentication is not configured by this stack.

Operational verification should follow the `actions-lab` workflow run and package publication, User claim, generated bucket and service-account Secret, Image Factory Deployment, OCI asset-cache pushes to `kjones/actions-lab/image-factory-cache`, S3 cache writes, Forgejo OCI pulls, and HTTPRoute status. An Argo CD `Synced` status alone does not prove those downstream paths are healthy.

Upstream references: [Image Factory Helm chart](https://github.com/siderolabs/image-factory/tree/main/deploy/helm/image-factory), [Image Factory v1.4.0 configuration reference](https://github.com/siderolabs/image-factory/blob/v1.4.0/docs/configuration.md), [Image Factory key generation](https://github.com/siderolabs/image-factory/blob/main/docs/developing.md), [Talos private-registry authentication](https://docs.siderolabs.com/talos/v1.13/platform-specific-installations/boot-assets), [External Secrets ExternalSecret API](https://external-secrets.io/latest/api/externalsecret/), [cert-manager Certificate API](https://cert-manager.io/docs/reference/api-docs/), [custom registry deployment](https://github.com/siderolabs/image-factory/blob/main/docs/air-gapped.md), and [Talos Image Factory API/OCI usage](https://github.com/siderolabs/image-factory/blob/main/internal/frontend/http/templates/llms.txt).
