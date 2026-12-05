# Cluster Operations chart

This Helm chart installs the APIs and controllers used to create Kubernetes
clusters and provision their bare-metal nodes. The current implementation is
alpha-quality and is tailored to Talos Linux, Cluster API, Tinkerbell, Kamaji,
and Crossplane.

## What the chart installs

- Cluster API Operator and infrastructure/bootstrap/control-plane provider
  definitions.
- Kamaji and its configured datastore integration.
- Crossplane composite resource definitions (XRDs) and pipeline Compositions
  for `Cluster`, `ClusterNode`, and `Tenant`.
- Tinkerbell infrastructure provider configuration.
- Example production `Cluster` and `ClusterNode` claims under
  `templates/prod`.

The Crossplane API defaults are configured in `values.yaml`:

| API | Default group/version | Purpose |
| --- | --- | --- |
| `Cluster` | `resolvemy.host/v1alpha1` | Describes a Kubernetes cluster and its shared configuration. |
| `ClusterNode` | `resolvemy.host/v1alpha1` | Describes one machine, its hardware selection, networking, and node-specific configuration. |
| `Tenant` | `mylogin.space/v1alpha1` | Associates cluster resources with a tenant. |

## Architecture

```text
Cluster claim
  -> XCluster / cluster-init Composition
  -> Cluster API Cluster, control plane, machine templates
  -> kubeconfig, Talos config, and provider configuration

ClusterNode claim
  -> XClusterNode / cluster-node Composition
  -> observe its Cluster claim and matching Tinkerbell Hardware
  -> Talos Image Factory schematic and machine configuration
  -> Tinkerbell workflow and machine
  -> Kubernetes Node and node-local networking resources
```

Crossplane uses `function-go-templating` to render the composed resources. Some
Talos resources are managed through Terraform provider workspaces, while
Kubernetes objects are managed through Crossplane Kubernetes provider
configurations.

### BMPS control-plane placement

The BMPS control plane currently runs only on the legacy k3s management
cluster. The [`core-backplane-ops-cluster` ApplicationSet](../../Apps/Infra/Cluster.yaml)
creates the `dc1-k3s-node1-ops-cluster` child application on legacy k3s. That
application owns the production `Cluster` and `ClusterNode` claims and their
Crossplane/Terraform reconciliation for `core-dc1-talos` and
`core-home1-talos`. A separate
`core-dc1-talos-prod-ops-cluster` child application targets the managed Talos
cluster; it is not the owner of the production claims. Preserve this
distinction when refreshing or syncing Cluster Ops during recovery.

Only the child selected from an Argo cluster registration with
`resolvemy.host/nodetype: init` renders the production `Cluster` and
`ClusterNode` claims. The ApplicationSet passes that selection as
`operations.clusterClaims`; other Cluster Ops applications keep the API and
controller resources without creating duplicate production claims or starting
BMPS reconciliation in a Talos workload cluster.

The same registration label selects the Cluster API operator image: the legacy
BMPS management cluster uses `v0.18.0`, while Talos workload-cluster
registrations use the chart default `v0.24.1`. This selection is derived from
the Argo cluster metadata in the [`core-backplane-ops-cluster`
ApplicationSet](../../Apps/Infra/Cluster.yaml), not from cluster names.

### Talos compute-node configuration compatibility

The `cluster-node` Composition detects the installed Talos version with
[`talosctl version`](https://docs.siderolabs.com/talos/v1.12/reference/cli) and
compares it with the intended cluster version. It emits the separate
multi-document network/storage/device patches only when both versions are
Talos v1.12 or newer. Talos v1.12 introduced this multi-document model; older
nodes continue to receive the legacy machine configuration shape while they
are upgraded. If the version probe cannot reach a node, legacy mode is used
conservatively. Reconciliation after the node upgrade then switches it to the
multi-document patches.

This is implemented in
[`templates/CrossplaneOps/ClusterNodeComposition.yaml`](templates/CrossplaneOps/ClusterNodeComposition.yaml), using the
[Talos machine configuration apply resource](https://github.com/siderolabs/terraform-provider-talos/blob/main/docs/resources/machine_configuration_apply.md).

### Kubernetes API OIDC authentication

Talos v1.14 and newer use Talos multi-document configuration for Kubernetes
API authentication. Set `Cluster.spec.oidc.apps` to the applications and their
client ID sources. Control-plane `ClusterNode` Workspaces read the referenced
Secret keys through Terraform Workspace `env.secretKeyRef` inputs and render
the JWT configuration into the Talos node configuration; the `Cluster`
Composition does not inject the authentication document. This uses the
[Terraform Workspace resource's Secret environment references](https://registry.terraform.io/providers/upbound/provider-terraform/latest/docs/resources/workspace).
The Che and
Headlamp stacks publish their own client IDs to CoreVault with
[External Secrets PushSecrets](https://external-secrets.io/latest/api/pushsecret/).
This chart reads those values with an
[ExternalSecret](https://external-secrets.io/latest/api/externalsecret/).
Headlamp's Authentik Terraform Workspace also outputs `OIDC_ISSUER_URL`; the
stack publishes it in a sibling key named by adding `Issuer` to the client ID
key. The node Workspace derives that key automatically when `issuer` is not
specified. `issuerKey` can override the derived key. Che keeps its existing
`/che/` issuer because its app is not created by a Workspace in this repository.
CoreVault paths are `Operations/Clusters/OIDC/Che` and
`Operations/Clusters/OIDC/Headlamp/<cluster-name>`; production uses the
`core-dc1-talos-prod` and `core-home1-talos-prod` Headlamp entries. These values
are assembled into the `cluster-oidc-client-ids` Secret in the Cluster claims'
`core-prod` namespace.
All apps that use `clientIDSecretRef` within one Cluster must reference the same
Secret name; each app can use a different key in that Secret. The referenced
Secret must exist before authentication can be applied. External Secrets reads
the current values from CoreVault into `cluster-oidc-client-ids`; the node
Workspace references those keys directly and Terraform receives them as
sensitive `TF_VAR_` inputs. Secret values are not copied into the Cluster claim,
the Terraform Workspace manifest, or Crossplane observed Object status. The
Workspace runner and resulting Talos configuration/state still require access
controls appropriate for OIDC client credentials.

```yaml
spec:
  oidc:
    apps:
      - issuer: 'https://idp.mylogin.space/application/o/che/'
        clientIDSecretRef:
          name: cluster-oidc-client-ids
          key: 'che'
      - clientIDSecretRef:
          name: cluster-oidc-client-ids
          key: 'dc1Headlamp'
```

For Talos v1.14+, the control-plane node Workspace applies the
`KubeAuthenticationConfig` document through `talos_machine_configuration_apply`.
An app may set an explicit `issuer`; otherwise, when using `clientIDSecretRef`,
the Workspace derives the issuer key by appending `Issuer` to the client ID key.
Talos manages the authentication config file and kube-apiserver integration from
that document. The legacy `AuthenticationConfiguration` file and
kube-apiserver volume/argument injection have been removed. A control-plane
Workspace with OIDC apps now requires both installed and intended Talos versions
to be v1.14 or newer; it fails its precondition until an older node is upgraded
instead of applying a legacy authentication path. The production DC1 and Home1
Cluster claims declare Che and Headlamp, with Headlamp issuer URLs assembled
automatically from their application Workspace outputs.

The v1.14 Workspace applies `KubeletConfig` and `KubeNodeConfig` to every node
whose installed and intended Talos versions are both v1.14 or newer; this no
longer depends on a node-specific kubelet override. It carries forward existing
kubelet extra arguments, DNS servers, seccomp setting, node
labels, annotations, taints, node IP subnets, and registration settings where
present. The composed Kubernetes `Node` resource also sets
`node-role.kubernetes.io/control-plane` on control-plane nodes and
`node-role.kubernetes.io/worker` on workers. The kubelet image stays aligned
with the intended Kubernetes version.
On control-plane nodes the Workspace also applies `KubeAPIServerConfig`, moving
the Kubernetes API server image and `UserNamespacesSupport` feature gate out of
the legacy `cluster.apiServer` field, plus named `Node` and `RBAC`
[`KubeAuthorizerConfig`](https://docs.siderolabs.com/talos/v1.14/reference/configuration/kubernetes/kubeauthorizerconfig)
documents required by the API server. Nodes still running an older Talos
version keep the legacy configuration until their installed version is
upgraded. The v1.14 control-plane Workspace patches also preserve existing
node behavior through the new configuration documents. `KubeNodeConfig` removes
the control-plane `NoSchedule` taint, `KubeProxyConfig` disables kube-proxy for
Cilium, and the default `KubeFlannelCNIConfig` is deleted. See the Talos
references for
[`KubeNodeConfig`](https://docs.siderolabs.com/talos/v1.14/reference/configuration/kubernetes/kubenodeconfig),
[`KubeProxyConfig`](https://docs.siderolabs.com/talos/v1.14/reference/configuration/kubernetes/kubeproxyconfig),
and [`KubeFlannelCNIConfig`](https://docs.siderolabs.com/talos/v1.14/reference/configuration/kubernetes/kubeflannelcniconfig).

The authentication config keeps anonymous access enabled only for kube-apiserver
health endpoints and rejects usernames beginning with `system:`. Client ID
values are not written into the `Cluster` claim or Terraform Workspace manifest,
but are present in generated Talos configuration and Terraform runtime state.
Protect the management cluster's Workspace runner and bootstrap state
accordingly.

This Talos 1.14 path requires
[CABPT v0.6.13](https://github.com/siderolabs/cluster-api-bootstrap-provider-talos/releases/tag/v0.6.13)
and
[CACPPT v0.5.14](https://github.com/siderolabs/cluster-api-control-plane-provider-talos/releases/tag/v0.5.14).
The referenced Secret is observed through the
[Crossplane Kubernetes provider `Object`](https://github.com/crossplane-contrib/provider-kubernetes/blob/main/docs/enhanced-provider-k8s.md).
See the official [Talos KubeAuthenticationConfig reference](https://docs.siderolabs.com/talos/v1.14/reference/configuration/kubernetes/kubeauthenticationconfig)
and [KubeAPIServerConfig reference](https://docs.siderolabs.com/talos/v1.14/reference/configuration/kubernetes/kubeapiserverconfig),
plus the [Talos 1.14 configuration migration notes](https://docs.siderolabs.com/talos/v1.14/getting-started/what's-new-in-talos).

Control-plane `rolloutStrategy` remains `OnDelete`; changing an OIDC list
updates the desired bootstrap template but does not itself replace running
control-plane machines. Plan and verify any control-plane rollout separately.

This chart is exercised by a real two-site, multi-province private cloud rather
than only a virtual test environment. See
[CoRE deployment environment](ENVIRONMENT.md) for the physical fleet, network
fabric, operator workflow, availability experience, and intended failure
domains. Those details describe this deployment and are not chart
prerequisites.

## Prerequisites

Before installing this chart, the management cluster must provide:

- Crossplane with the Go templating function referenced by
  `crossplane.functionsRef.gotemplate.name`.
- Crossplane Kubernetes and Terraform providers, including the provider
  configurations referenced by the Compositions (`local-k8s`, `tf-talos`, and
  generated per-cluster configurations).
- cert-manager.
- A reachable Tinkerbell stack with its hardware inventory populated.
- Network services required for PXE/iPXE provisioning, including DHCP and the
  Tinkerbell endpoint.
- A PostgreSQL datastore and TLS/authentication secrets matching the Kamaji
  settings when the bundled defaults are used.
- Registry access for Talos, Kubernetes, Tinkerbell, and system-extension
  images.

Review every environment-specific value before deployment. In particular,
`tinkerbell.ip`, Kamaji datastore endpoints and secrets, registry mirrors,
provider versions, namespaces, and example production claims are not portable
defaults.

## Installation and validation

Fetch dependencies and render the chart before applying it:

```sh
helm dependency build
helm lint .
helm template ops-clusters . > rendered.yaml
```

Install or upgrade it with the environment's values file:

```sh
helm upgrade --install ops-clusters . \
  --namespace core-prod \
  --create-namespace \
  --values values.yaml
```

This repository also contains Argo CD tracking annotations and sync waves. In
GitOps environments, prefer reconciliation through the owning Argo CD
application instead of invoking Helm directly.

The repository's future automated validation model is described in the
[testing and ephemeral environments guide](../../docs/TESTING.md). It is not
currently safe to assume that this chart can create a disposable KubeVirt
cluster: the KubeVirt/BMPS path is still being brought up. Shared staging
services and the vCluster control-plane path are separate prerequisites for
integration testing that does not require VM or node isolation.

## Kubelet configuration overrides

Set `Cluster.spec.kubelet.config` to merge Kubernetes kubelet configuration
fields over the platform defaults for every node. A
`ClusterNode.spec.overrides.kubelet.config` value merges on top for one node.
Use the field names from the Kubernetes
[`KubeletConfiguration` API](https://kubernetes.io/docs/reference/config-api/kubelet-config.v1beta1/);
do not include its `apiVersion` or `kind` fields.

```yaml
spec:
  kubelet:
    config:
      maxPods: 384
      shutdownGracePeriod: '30s'
```

The Composition detects the running Talos version. Talos 1.14 and newer nodes
receive the dedicated Talos
[`KubeletConfig`](https://docs.siderolabs.com/talos/v1.14/reference/configuration/kubernetes/kubeletconfig)
and
[`KubeNodeConfig`](https://docs.siderolabs.com/talos/v1.14/reference/configuration/kubernetes/kubenodeconfig)
documents even when Longhorn user disks are configured. Longhorn disks are
provisioned with `UserVolumeConfig`; Talos mounts those volumes under
`/var/mnt/<name>` and propagates them into the kubelet container, so the modern
document path does not need legacy kubelet `extraMounts` ([Talos User Volumes](https://docs.siderolabs.com/talos/v1.14/configure-your-talos-cluster/storage-and-disk-management/disk-management/user)).
Nodes below Talos 1.14 retain the legacy `machine.kubelet` configuration. If
the version probe cannot reach a node, the Composition conservatively uses the
legacy form.

## Kubernetes API server overrides

Set `Cluster.spec.overrides.kubeAPIServer.extraArgs` for API-server arguments
shared by the cluster. A
`ClusterNode.spec.overrides.kubeAPIServer.extraArgs` value is merged on top for
one control-plane node, so the node value wins when both claims set the same
key. The ClusterNode Terraform Workspace carries the merged values into
Talos' [`KubeAPIServerConfig`](https://docs.siderolabs.com/talos/v1.14/reference/configuration/kubernetes/kubeapiserverconfig)
document and the legacy API-server fallback for older nodes.

For a node using the Talos v1.14 documents, its Workspace first removes the inherited legacy
`machine.kubelet`, `machine.nodeLabels`, and
`cluster.allowSchedulingOnControlPlanes` fields with
Talos [strategic-merge delete patches](https://docs.siderolabs.com/talos/v1.14/configure-your-talos-cluster/system-configuration/patching),
then applies the new documents. The inherited node labels are carried into
`KubeNodeConfig`, including the control-plane external-load-balancer exclusion.
Control-plane schedulability is preserved by
removing the default control-plane taint through `KubeNodeConfig`, as described
in the [Talos control-plane workload guide](https://docs.siderolabs.com/talos/v1.14/deploy-and-manage-workloads/workloads-on-controlplane).

The same Workspace always removes inherited `machine.registries` settings with
a Talos strategic-merge delete patch. Nodes therefore use Talos's default
registry endpoints instead of registry mirrors or credentials embedded in the
base machine configuration. This patch applies independently of the kubelet
document migration and removes the entire registry configuration on each node.
For nodes running Talos v1.14 or newer, the Workspace removes the inherited
`machine.logging` configuration with a strategic-merge delete patch, then
applies the logging destinations declared on the Cluster and ClusterNode.
This follows the detected installed version, so the cleanup applies during an
upgrade as soon as the node is running v1.14; older nodes retain the inherited
configuration until then.

### Talos log destinations

Set `Cluster.spec.logging.destinations` to send Talos machine logs to targets
shared by every node. Add `ClusterNode.spec.overrides.logging.destinations` to
append node-specific targets; node destinations do not replace the cluster
list. Each destination requires an `endpoint` using TCP or UDP and
`format: 'json_lines'`. Optional `extraTags` are attached to each log message.
These fields render into Talos `machine.logging.destinations` and are applied
through the node Terraform Workspace. Talos v1.14 and newer first remove the
inherited legacy logging block, then apply this declared destination list.

See the upstream [Talos machine configuration reference](https://docs.siderolabs.com/talos/v1.14/reference/configuration/v1alpha1/config)
for the logging destination fields and supported endpoint formats.

```yaml
spec:
  logging:
    destinations:
      - endpoint: 'tcp://logs.example.net:8092'
        format: 'json_lines'
        extraTags:
          site: 'dc1'
```

## Cluster-wide sysctls

Set `spec.sysctls` on a `Cluster` claim to apply a kernel sysctl to every node
in that cluster:

```yaml
apiVersion: resolvemy.host/v1alpha1
kind: Cluster
metadata:
  name: example
  namespace: core-prod
spec:
  sysctls:
    - name: net.core.bpf_jit_harden
      value: "1"
    - name: vm.max_map_count
      value: "262144"
```

`ClusterNode.spec.sysctls` is applied after the cluster list. A node value with
the same name therefore overrides the cluster value. Values are strings
because that is the format expected by the Talos machine configuration. On
nodes whose installed and intended versions are both Talos 1.14 or newer, the
Workspace carries inherited, built-in, cluster, and node values into a
dedicated [`SysctlConfig`](https://docs.siderolabs.com/talos/v1.14/reference/configuration/runtime/sysctlconfig)
document. It also carries inherited and node-level sysfs values into a
dedicated [`SysfsConfig`](https://docs.siderolabs.com/talos/v1.14/reference/configuration/runtime/sysfsconfig)
document. The Workspace removes the corresponding legacy `machine.sysctls`
and `machine.sysfs` fields before applying those documents. Nodes below Talos
1.14, or nodes whose installed version cannot be detected, retain the legacy
machine configuration fields.

Treat sysctl changes as operating-system changes: validate them against the
deployed Talos version and test them on a non-critical node first.

## Talos kernel modules and binfmt

Talos nodes that host containerized multi-architecture builds need the signed
`binfmt_misc` kernel module and the matching
[`siderolabs/binfmt-misc` system extension](https://factory.talos.dev/). The
DC1 Forgejo runner is pinned to `srv1` and `srv3`; their node claims declare
both settings in
[`templates/prod/DC1`](templates/prod/DC1/). The ClusterNode Composition passes
the extension to the Talos Image Factory and the module into the generated
machine configuration, so changing either setting requires the normal
image-generation and Talos upgrade/reboot flow.

After reconciliation, verify the generated machine configuration and confirm
that `/proc/sys/fs/binfmt_misc` is mounted on both nodes before retrying a
QEMU-dependent workflow. A successful `docker/setup-qemu-action` run is the
end-to-end check; the action installs QEMU through a privileged
`tonistiigi/binfmt` container. See Talos' [kernel module configuration
reference](https://docs.siderolabs.com/talos/v1.13/reference/configuration/v1alpha1/config)
and the [Docker Setup QEMU action](https://github.com/docker/setup-qemu-action)
for the upstream behavior.

Cilium agent configuration can be overridden for a cluster with
`Cluster.spec.networks.cni.cilium.configOverrides` and for an individual node
with `ClusterNode.spec.overrides.cni.cilium.configOverrides`. Both fields are
maps of Cilium configuration keys to string values. The node map is merged on
top of the cluster map and rendered as a `CiliumNodeConfig` selected by the
node's `kubernetes.io/hostname` label. `networkInterfaces`, when set on the
node, is rendered as the Cilium `devices` override.

### Compute-node dummy interfaces

Add a Linux dummy interface to an individual compute node with
`ClusterNode.spec.networking.dummyInterfaces`. Each entry requires a stable
`name` and may specify `mtu`, static `addresses`, and `routes`. The
composition renders these through Talos' multi-document `DummyLinkConfig`
patch mechanism; they are not added to the Tinkerbell physical-interface or
DHCP inventory. Every dummy interface is also advertised by the node's
Cilium BGP control plane using the `Interface` advertisement type.

Additional per-node Cilium advertisements can be supplied with
`ClusterNode.spec.bgp.advertisements`. See Cilium's [BGP advertisement
reference](https://docs.cilium.io/en/stable/network/bgp-control-plane/bgp-control-plane-configuration/)
for the supported advertisement types and selectors.

### Node BGP instances

`Cluster.spec.bgp.instances` supplies defaults to every ClusterNode;
`ClusterNode.spec.bgp.instances` adds instances for one node. Each instance has
an ASN, name, `type`, and peers. The existing `cilium` type creates a
`CiliumBGPNodeConfig` instance. The `frr` type adds numbered peers to the
node's existing `FRRConfiguration` in `kube-system`; this FRR process uses ASN
`64512` for its Cilium loopback session, so an `frr` instance must also use
`64512`. Its external peers receive the existing `CILIUM` outbound prefix
list. These Kubernetes resources require the respective Cilium or FRR-K8s
controllers and their CRDs to be ready. See [Cilium BGP](https://docs.cilium.io/en/stable/network/bgp-control-plane/bgp-control-plane-configuration/)
and [FRR-K8s configuration](https://github.com/metallb/frr-k8s/tree/main/config).

The `talos` type generates a native `BGPInstanceConfig` for Talos v1.14 or
newer. Set `advertise` to the node link names or aliases whose connected
prefixes should be announced, and optionally set `routerID`, `multipath`,
and `installRoutes`. A peer uses `address` for a numbered session or `link`
for an unnumbered session, plus `asn`; `passive` is optional. The Talos
document is appended to the node's machine configuration only after both the
installed and intended versions support v1.14 multi-document configuration.
On nodes upgrading from older Talos, a subsequent reconcile is needed after
the upgrade before BGP starts. Talos owns routes learned by this speaker;
coordinate its listening address and port with Cilium and FRR before enabling
another BGP instance on the same node. See the [Talos BGPInstanceConfig
reference](https://docs.siderolabs.com/talos/v1.14/reference/configuration/network/bgpinstanceconfig).

Check the rendered composition and per-node Terraform machine configuration,
then inspect `talosctl get bgppeerstatus` and the peer's BGP session and route
table. For Cilium and FRR, inspect `CiliumBGPNodeConfig`, `FRRConfiguration`,
and their controller status. Revert by removing the instance from Git and
allowing the responsible Talos, Cilium, or FRR reconciler to remove its
configuration; verify withdrawn routes before relying on the old path.

```yaml
spec:
  networking:
    dummyInterfaces:
      - name: dummy0
        addresses:
          - '192.0.2.10/32'
        mtu: 1500
```

See Talos' [DummyLinkConfig reference](https://docs.siderolabs.com/talos/v1.13/reference/configuration/network/dummylinkconfig)
for the supported address, route, and link behavior. Validate the rendered
machine configuration against the Talos version selected for the node before
using a dummy interface for routing or service advertisement.

## Talos Longhorn volumes

Configure a node's Longhorn storage volume with
`ClusterNode.spec.storage.longhornDisks`. Set `grow: true` to allow the Talos
user volume to expand to the available size of its selected disk; when omitted,
the current default remains `false`.

```yaml
spec:
  storage:
    longhornDisks:
      - grow: true
        maxSize: '900GB'
        selector:
          wwid: 'naa.5000c50090ca23fa'
```

This becomes a Talos `UserVolumeConfig` used for the Longhorn mount. Volume
provisioning settings are generally applied when the volume is first
provisioned; review the [Talos user volume documentation](https://www.talos.dev/v1.12/talos-guides/configuration/disk-management/user/)
before changing an existing node.

## Creating resources

Start with a `Cluster` claim containing its tenant, environment, Talos and
Kubernetes versions, control-plane endpoint, network ranges, and compute type.
Then create one or more `ClusterNode` claims that reference it through
`spec.clusterRef`.

The manifests under `templates/prod` are deployment-specific examples, not a
stable public API reference. The authoritative schemas are:

- `templates/CrossplaneOps/ClusterResource.yaml`
- `templates/CrossplaneOps/ClusterNodeResource.yaml`
- `templates/CrossplaneOps/Tenant.yaml`

## Operations and troubleshooting

Follow reconciliation from the claim down to the composed resources:

```sh
kubectl describe cluster.resolvemy.host -n <namespace> <cluster>
kubectl describe clusternode.resolvemy.host -n <namespace> <node>
kubectl get composite,object,workspace -A
kubectl get clusters,machines,tinkerbellclusters,tinkerbellmachines -A
kubectl get hardware,workflow -A
```

Useful failure boundaries are:

1. The claim is not accepted by its XRD: inspect schema validation and the
   selected Composition.
2. A Composition is not ready: inspect composed `Object` and `Workspace`
   conditions and provider configuration.
3. No hardware is selected: compare the `Hardware` labels with the node and
   machine-template selectors.
4. A workflow does not start or complete: inspect Tinkerbell controller,
   boots, DHCP, and workflow task status.
5. Talos boots but never joins: inspect generated machine configuration,
   control-plane reachability, time synchronization, and Kubernetes/Talos
   version compatibility.

See [CoRE deployment environment](ENVIRONMENT.md) for deployment context,
[Bare Metal Provisioning](BMPS.md) for the provisioning lifecycle, and
[TODO](TODO.md) for known gaps.
