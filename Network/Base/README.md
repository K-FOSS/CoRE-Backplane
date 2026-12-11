# CoRE-Backplane Network/Base Stack

This rendering unit installs the foundational networking services used by CoRE
bare-metal infrastructure clusters. It is live, site-specific desired state;
changes can affect pod networking, DNS, ingress, BGP, load balancers, and direct
device access on every selected cluster.

## Ownership and target selection

[`Apps/Network/Base.yaml`](../../Apps/Network/Base.yaml) owns this directory.
Its `ApplicationSet` selects Argo CD cluster secrets with these labels:

- `mylogin.space/tenant=core.mylogin.space`
- `resolvemy.host/computetype=baremetal`
- `resolvemy.host/nodetype=infra`

The merge generator currently supplies site networking values for
`core-dc1-talos-prod` and `core-home1-talos-prod`. A cluster must also match the
cluster-secret selector and its name must match a list-generator element.
Resources are deployed to `kube-system`. Argo CD uses server-side apply and
preserves resources when a generated Application is deleted.

## Rendering and reconciliation

The `argocd-lovely-plugin` renders the local Helm chart and Kustomize unit, then
merges two ApplicationSet-provided layers:

1. `LOVELY_HELM_MERGE` injects cluster and site settings: cluster name and ID,
   cluster-mesh peers, NodePort address range, cluster domain, tenant, and the
   ExternalDNS owner ID.
2. `LOVELY_KUSTOMIZE_MERGE` patches the Multus DaemonSet and generated FRR-K8s
   startup ConfigMap, reapplies the pinned Multus/SR-IOV image references, and
   adds the Home1 `load=testing:NoSchedule` toleration to FRR-K8s.

Argo CD applies the result, after which each controller reconciles its own
resources. Argo CD `Healthy` or `Synced` does not establish that datapaths, BGP
sessions, DNS publication, gateways, load balancers, or SR-IOV allocations work.

## Components and current behavior

| Component | Source and behavior |
| --- | --- |
| [Cilium](https://docs.cilium.io/en/stable/) | Helm dependency providing the primary CNI, cluster mesh, BGP control plane, Hubble node agents, and local `CiliumEgressGatewayPolicy`. See [BGP resources](https://docs.cilium.io/en/stable/network/bgp-control-plane/bgp-control-plane-configuration/), [Hubble](https://docs.cilium.io/en/stable/observability/), and [egress gateway](https://docs.cilium.io/en/stable/network/egress-gateway/egress-gateway/). |
| [Multus CNI](https://github.com/k8snetworkplumbingwg/multus-cni/blob/v4.3.1/docs/thick-plugin.md) | The [v4.3.1 release manifest](https://github.com/k8snetworkplumbingwg/multus-cni/blob/v4.3.1/deployments/multus-daemonset-thick.yml) installs thick Multus and the NetworkAttachmentDefinition CRD. The ApplicationSet pins both DaemonSet Multus images to the same [v4.3.1-thick package digest](https://github.com/k8snetworkplumbingwg/multus-cni/pkgs/container/multus-cni) and patches resources and the host network-namespace path. The fixed manifest release and shared multi-architecture image digest apply to DC1 and Home1; changing either requires a coordinated update. |
| [CNI DHCP IPAM](https://www.cni.dev/plugins/current/ipam/dhcp/) | Installed conditionally into Multus' host CNI binary directory and served by a DHCP daemon sidecar when KubeVIP is enabled. Both containers use the [Rancher hardened CNI plugins v1.10.0-build20261120 release](https://github.com/rancher/image-build-cni-plugins/releases/tag/v1.10.0-build20261120) pinned by multi-architecture digest in the ApplicationSet. |
| [Multus dynamic networks controller](https://github.com/k8snetworkplumbingwg/multus-dynamic-networks-controller/blob/v0.3.9/README.md) | The [v0.3.9 manifest](https://github.com/k8snetworkplumbingwg/multus-dynamic-networks-controller/blob/v0.3.9/manifests/dynamic-networks-controller.yaml) installs the per-node controller; the local patch pins its v0.3.9 multi-architecture image digest. |
| [CNI bridge plugin](https://www.cni.dev/plugins/current/main/bridge/) | Creates the unaddressed node-side `kvip-cilium0` bridge and pod-side `handoff0` veth attachment used only for ingress redirection. |
| [SR-IOV CNI](https://github.com/k8snetworkplumbingwg/sriov-cni/tree/fb96d095ab59683e6ed0c5134eee32c095fdde67) | The remote manifest currently tracks `master`; the pinned image was built from [commit `fb96d095`](https://github.com/k8snetworkplumbingwg/sriov-cni/commit/fb96d095ab59683e6ed0c5134eee32c095fdde67), whose [commit-specific manifest](https://github.com/k8snetworkplumbingwg/sriov-cni/blob/fb96d095ab59683e6ed0c5134eee32c095fdde67/images/sriov-cni-daemonset.yaml) installs the CNI binary on nodes. The local and ApplicationSet patches use the mutable `latest` tag but deploy [digest `sha256:27cdf51d0ed654cf7d358e79728200d8804eb5c783e1b23fade1d34a3048eb9c`](https://github.com/k8snetworkplumbingwg/sriov-cni/pkgs/container/sriov-cni). |
| [SR-IOV network device plugin](https://github.com/k8snetworkplumbingwg/sriov-network-device-plugin/tree/b0b51cb08961c336c3759bbd170b6e3f2907f3af) | The remote manifest currently tracks `master`; the pinned image was built from [commit `b0b51cb0`](https://github.com/k8snetworkplumbingwg/sriov-network-device-plugin/commit/b0b51cb08961c336c3759bbd170b6e3f2907f3af), whose [commit-specific manifest](https://github.com/k8snetworkplumbingwg/sriov-network-device-plugin/blob/b0b51cb08961c336c3759bbd170b6e3f2907f3af/deployments/sriovdp-daemonset.yaml) is a remote Kustomize resource. The local and ApplicationSet patches use the mutable `latest` tag but deploy [digest `sha256:679e56b6a56c74c21717fadb18b35a21d0fe61cf4ad5ad31471dfe31f883df33`](https://github.com/k8snetworkplumbingwg/sriov-network-device-plugin/pkgs/container/sriov-network-device-plugin). Helm renders `sriovdp-config`, and the owning ApplicationSet supplies its resource pools through `sriovDevicePlugin.resourceList`. The local patch sets the `kube-sriovdp` CPU request to `16m`; the ApplicationSet also sets its memory request to `40Mi`. Limits retain upstream values. |
| [SR-IOV Network Operator](https://github.com/k8snetworkplumbingwg/sriov-network-operator/blob/v1.6.0/deployment/sriov-network-operator-chart/README.md) | Optional Helm dependency pinned to chart v1.6.0. It is disabled in `values.yaml`; the standalone SR-IOV CNI and device plugin remain enabled independently. |

| [ExternalDNS v0.18.0](https://github.com/kubernetes-sigs/external-dns/releases/tag/v0.18.0), packaged by [Bitnami chart 9.0.3](https://github.com/bitnami/charts/tree/external-dns/9.0.3/bitnami/external-dns), with [Cloudflare](https://github.com/kubernetes-sigs/external-dns/blob/v0.18.0/docs/tutorials/cloudflare.md) | Enabled under the `cf-dns` value key with `fullnameOverride: external-dns-core-cf`; it publishes only public records selected by `wan-mode=public`, including matching `DNSEndpoint` CRs. K8GB-generated `DNSEndpoint` CRs use `k8gb.io/dnstype=local` and are not selected by this controller. The cluster uses one shared `externaldns.k8s.io/v1alpha1` `DNSEndpoint` CRD; ownership is separated by labels rather than duplicate CRDs. Its native metrics endpoint is scraped by a repository-managed PodMonitor configured under `cf-dns.metrics`, with 30-second intervals and 10-second scrape timeouts. The stack imports [Grafana External DNS dashboard 23969 revision 1](https://grafana.com/grafana/dashboards/23969-external-dns/) from its pinned [dashboard JSON revision](https://grafana.com/api/dashboards/23969/revisions/1/download) into `Network/Base/ExternalDNS`. Credentials come from the referenced Kubernetes Secret and must not be committed here. |
| [PureLB](https://purelb.gitlab.io/purelb/) | Enabled Helm dependency using the Cilium announcer and `purelb.io/purelb` load-balancer class. |
| [KubeVIP](https://kube-vip.io/docs/usage/kubernetes-services/) and [kube-vip-cloud-provider](https://kube-vip.io/docs/usage/cloud-provider/) | Optional KubeVIP v1.2.4 LoadBalancer implementation using ARP on a Multus secondary network; the image is pinned to its multi-architecture digest. KubeVIP metrics are configurable under `kubeVip.metrics` and exposed through a dedicated Service and PodMonitor by default at 30-second intervals with 10-second scrape timeouts. Separate load-balancer class `kube-vip.io/kube-vip-class`; disabled by default. See the [KubeVIP v1.2.4 release](https://github.com/kube-vip/kube-vip/releases/tag/v1.2.4) and [cloud-provider source](https://github.com/kube-vip/kube-vip-cloud-provider). |
| [netshoot](https://github.com/nicolaka/netshoot) | Optional `netshoot` diagnostic sidecar in the KubeVIP DaemonSet. It shares the pod network namespace and is enabled for Home1; its image is pinned to `ghcr.io/nicolaka/netshoot:v0.16`. |
| [Envoy Gateway v1.10.1](https://gateway.envoyproxy.io/news/releases/notes/v1.10.1/) | Enabled OCI Helm dependencies with two replicas, controller and proxy Prometheus monitoring, the pinned [Gateway chart](https://github.com/envoyproxy/gateway/tree/v1.10.1/charts/gateway-helm) and [Gateway Add-ons chart](https://github.com/envoyproxy/gateway/tree/v1.10.1/charts/gateway-addons-helm), Envoy dashboards, and Backend and EnvoyPatchPolicy extension APIs. The controller uses `v1.10.1@sha256:2a44052a88f02ae07e693543b19f88a8b800e6487433b9ec63d3eefff05cf9fd`; the managed proxy remains `distroless-v1.40.2@sha256:09ca6f2140a61ad8df11779a4a30d52b48433d444466328494f9188c9c35eded`. Follow its [Helm installation and upgrade guidance](https://gateway.envoyproxy.io/docs/install/install-helm/) and [Grafana integration guidance](https://gateway.envoyproxy.io/latest/tasks/observability/grafana-integration/). |
| [FRR-K8s](https://github.com/metallb/frr-k8s) | Enabled Helm dependency. The ApplicationSet replaces its startup daemon configuration and permits incoming BGP connections. |

The planned YXL migration to DRA keeps Multus and SR-IOV CNI for attachment
while replacing device-plugin allocation with ResourceClaims. See the
[SR-IOV DRA migration plan](SRIOV_DRA_MIGRATION.md) for current constraints,
including the separate KubeVirt VM passthrough path. No SR-IOV DRA driver is
installed by this stack yet.

The Multus and dynamic networks controller manifests use fixed release tags;
the SR-IOV CNI and device-plugin manifests are selected from `master`, while
their deployed images use the mutable `latest` tag pinned by digest. Review
both the selected manifest and image digest when updating either source. The
SR-IOV device-plugin `master` manifest uses an unprivileged security context.

## Values and generated resources

The primary value groups are `cilium`, `hubble`, `sriov-network-operator`, `cf-dns`,
`sriovDevicePlugin`, `purelb`, `kubeVip`, `envoy-gw`, `envoy-addons`, and `frr-k8s`. Site-specific values
belong in the owning ApplicationSet rather than as additional literals in this
directory.

The pinned [Gateway Add-ons Helm chart](https://github.com/envoyproxy/gateway/tree/v1.10.1/charts/gateway-addons-helm)
is enabled only for its bundled Envoy dashboard ConfigMap. Its Prometheus,
Grafana, Fluent Bit, Alloy, Loki, Tempo, and OpenTelemetry Collector
dependencies remain disabled because those shared services are owned by other
stacks. The dashboard ConfigMap is labelled for the
[Grafana dashboard syncer](../../Observability/Dashboards/README.md) and placed
in the `Envoy` folder.

The [Envoy / Overview dashboard](https://grafana.com/grafana/dashboards/24459-envoy-overview/)
and its linked [Envoy / Upstream](https://grafana.com/grafana/dashboards/24457-envoy-upstream/)
and [Envoy / Downstream](https://grafana.com/grafana/dashboards/24458-envoy-downstream/)
dashboards are imported by the dashboard syncer from pinned upstream revisions:
[Overview revision 3](https://grafana.com/api/dashboards/24459/revisions/3/download),
[Upstream revision 4](https://grafana.com/api/dashboards/24457/revisions/4/download),
and [Downstream revision 3](https://grafana.com/api/dashboards/24458/revisions/3/download).
They are supplied by `EnvoyOverviewDashboard.yaml` and use the existing Envoy
folder and Prometheus datasource normalization. Overview covers proxy traffic,
latency, success rates, and connections; Upstream and Downstream provide
focused traffic views. These dashboards do not enumerate Kubernetes HTTPRoutes
as route objects.

The pinned [Cilium 1.20.5 Helm chart](https://github.com/cilium/cilium/tree/v1.20.5/install/kubernetes/cilium)
is the source for its upstream agent, Operator, and Hubble dashboards. The
agent dashboard and its PodMonitor were already enabled. The Operator
PodMonitor and dashboard are now enabled as well. On DC1, where the
ApplicationSet already enables Hubble, this configuration also enables its
native metrics exporter, PodMonitor, and all four upstream Hubble
dashboards. They are imported from ConfigMaps in `kube-system` by the
[Observability/Dashboards syncer](../../Observability/Dashboards/README.md) into
the `Network/Base/Cilium` folder.

The ApplicationSet relabels Cilium agent metrics to a stable `cluster-name/node`
identity. It also projects that identity into the upstream dashboard's existing
`pod` label so the dashboard remains compatible with the pinned chart while
surviving Cilium pod rollouts. The underlying `node` label is the authoritative
identity for queries and storage; the `pod` label is only a dashboard-compatibility
alias. A live DC1 Mimir check found `up` series for all three DC1 and four Home1
Cilium agent targets, along with `cilium_version`, `cilium_errors_warnings_total`,
`cilium_bpf_map_pressure`, and process/API metrics. The upstream agent dashboard's
`k8s_app="cilium"` and `pod` selectors match those stored labels. Before this
change, the Operator had no PodMonitor and Hubble flow metrics were not
enabled, leaving those upstream dashboards without their required series.

DC1 enables the Hubble metric groups used by the upstream dashboards: DNS,
drops, flows, HTTP, ICMP, port distribution, and TCP. Namespace labels are
included for workload-independent views, with source/destination workload
labels added for HTTP panels. DNS query labels are enabled for the upstream DNS
top-queries panel; they add query-name cardinality. IP-address labels are not
enabled. See the [Cilium metrics guide](https://docs.cilium.io/en/stable/observability/metrics/)
for exporter configuration and metric label behavior.

FRR-K8s v0.0.23 metrics are enabled through a repository-managed PodMonitor.
It scrapes both the controller endpoint and the FRR metrics sidecar over HTTPS;
the chart generates self-signed metrics certificates unless
`frr-k8s.tls.metricsTLSSecret` is provided, so its ServiceMonitor is configured
to skip certificate verification. The monitor adds the pod's Kubernetes node
name, and the clustered Alloy pipeline adds the source cluster, datacenter, and
region labels. See the upstream [FRR-K8s Helm chart](https://github.com/metallb/frr-k8s/tree/v0.0.23/charts/frr-k8s)
and [MetalLB FRR-K8s metric reference](https://metallb.io/prometheus-metrics/#frr-k8s-bgp-and-bfd-metrics).

FRR-K8s does not publish a Grafana dashboard. The
repository-managed [FRR-K8s dashboard](dashboards/frr-k8s.json) uses its
documented `frrk8s_bgp_*` and `frrk8s_bfd_*` series and imports into the
cluster's `Network/Base/FRR` folder. The Grafana community
[FRR Exporter - BGP dashboard](https://grafana.com/grafana/dashboards/22943-frr-exporter-bgp/)
is imported alongside it in `Network/Base/FRR`. It targets `tynany/frr_exporter`
metrics from the Kubernetes route servers; those are separate from the
FRR-K8s metrics shown by the repository-managed dashboard. The route-server
exporter and its scrape configuration are owned by the
[RouteServer stack](../RouteServer/README.md).

Cilium path MTU discovery is enabled with TCP Packetization Layer PMTUD set to
`always`, so agents continuously use packetization-layer probing rather than
waiting for a suspected PMTU black hole. The [Cilium Helm values reference](https://docs.cilium.io/en/stable/helm-values/)
and [PMTU tuning guidance](https://docs.cilium.io/en/stable/operations/performance/tuning/)
describe the mode and its trade-offs. Verify the effective value with
`cilium-dbg config` after reconciliation.

Cilium service topology filtering is enabled in [the shared values](values.yaml)
for Home1 and DC1. Services whose EndpointSlices contain topology hints can
prefer endpoints in the client's zone; services without hints retain normal
backend selection. See [Cilium's traffic distribution guidance](https://docs.cilium.io/en/stable/network/kubernetes/kubeproxy-free/#traffic-distribution-and-topology-aware-hints).
Verify `enable-service-topology: "true"` in the rendered `cilium-config` ConfigMap
and check the affected Service's EndpointSlice hints after reconciliation.

The [owning ApplicationSet](../../Apps/Network/Base.yaml) injects Cilium XDP
load-balancer acceleration by site: `disabled` in Home1/YVR and `best-effort`
in DC1/YXL. The shared chart values set the other load-balancer options.
Verify the rendered `bpf-lb-acceleration` key in each cluster's `cilium-config`
ConfigMap after reconciliation.

The Cilium agent CPU request is set to `128m` with `cilium.resources.requests.cpu`;
this chart value configures the agent container's resource requests in the pinned
[Cilium 1.20.4 chart values](https://github.com/cilium/cilium/blob/v1.20.4/install/kubernetes/cilium/values.yaml).
The YVR `core-home1-talos-prod` ApplicationSet entry sets the Cilium agent
memory request to `512Mi` and memory limit to `4Gi`. The YXL
`core-dc1-talos-prod` entry sets `1Gi` requested and `2Gi` limited memory,
and a `2`-core CPU request based on the observed agent working set of
approximately `737–832Mi` and CPU usage up to `1471m` in the current snapshot;
the retained metrics endpoint did not provide a 24-hour historical series.

Cilium extended IP protocols are enabled through `cilium.extraConfig` so
protocols without transport-layer ports, including VRRP and IGMP, can be
handled by the datapath. See Cilium's [extended IP protocol guidance](https://docs.cilium.io/en/stable/security/policy/host/)
and verify `enable-extended-ip-protocols` with `cilium-dbg config` after
reconciliation.

The DC1 entry in the owning ApplicationSet enables the Cilium Hubble node agent
through `cilium.hubble.enabled` and enables Hubble TLS. Hubble certificates are
issued and rotated by cert-manager through the Vault-backed
[`core-tls-vault` ClusterIssuer](../../Operations/TLS/templates/VaultIssuer.yaml),
matching the ClusterMesh API server configuration. Hubble Relay and Hubble UI
remain disabled, so this exposes flow collection on the agents without adding a
shared relay or dashboard endpoint. Verify the effective setting with
`cilium-dbg status`, the Cilium ConfigMap, and the generated cert-manager
Certificate resources after reconciliation. The [Cilium Hubble TLS
configuration](https://docs.cilium.io/en/stable/observability/hubble/configuration/tls/)
and [Hubble CLI guide](https://docs.cilium.io/en/stable/observability/hubble/hubble-cli/)
describe the certificate and query behavior.

`kubeVip.enabled` is false in the chart and DC1 generator entry; it is enabled
for Home1. The Home1 entry describes the YVR UPnP WAN attachment: SR-IOV
resource `intel.com/intel_x540_netdevice_port0`, VLAN 150, MTU 1500. The resource
is used by the node device plugin, and Multus injects its device request from the
NetworkAttachmentDefinition annotation. When enabled, the generated KubeVIP DaemonSet uses
the secondary interface `wan0` for ARP VIP advertisement while retaining its
primary Cilium interface for Kubernetes API access. The CNI `plugin` map is
passed through, so a site can choose a supported bridge or SR-IOV CNI and
configure IPAM, MTU, VLAN, and related options. Any IPAM configuration must
allocate unique attachment addresses across nodes and preserve API connectivity.
Home1's node affinity restricts KubeVIP DaemonSet pods to nodes `srv2`, `srv3`,
and `hpc3` (their `kubernetes.io/hostname` label values); the cloud-provider
Deployment remains independently scheduled. On an SR-IOV attachment, each pod
requests one device from the selected resource pool so Multus can pass its VF
PCI address to SR-IOV CNI.
Home1 reserves `10.0.0.39-10.0.0.49` as its LoadBalancer VIP range on VLAN 150.
Exclude these addresses from DHCP allocation and keep them unused by other
static hosts.

Home1 sets KubeVIP's `vip_subnet` to `24,64`, corresponding to `/24` for IPv4
and `/64` for IPv6 when advertising VIPs. The chart default remains `32,128`.
See the upstream [KubeVIP flags and environment variables](https://kube-vip.io/docs/installation/flags/).

KubeVIP uses a 180-second lease, a 150-second renewal deadline, and a 30-second
retry period. It receives the elected pod's node name through `vip_nodename`.
The DaemonSet gives a terminating pod 180 seconds, matching the lease duration,
to release its leases and lets the replacement pod acquire them before the old
pod exits. Replacement pods must also remain Ready for 180 seconds before the
next DaemonSet pod rolls. This prioritizes smooth VIP handoff over rollout
speed and relies on KubeVIP's normal leader-election shutdown path; no preStop
sleep is used.
`vip_preserve_on_leadership_loss` is disabled so the handoff controller does not
mistake a preserved stale address for current Service ownership. KubeVIP removes
the VIP on leadership loss and a new leader re-advertises it. See the upstream
[VIP preservation behavior](https://kube-vip.io/docs/modes/arp/#vip-preservation-on-leadership-loss).

KubeVIP is limited to ARP VIP ownership, election, and UPnP. Its former
`lb_enable`, masquerade, and nftables settings are intentionally not rendered;
Service forwarding belongs to Cilium's kube-proxy replacement and DSR path.
This keeps the pod-local WAN namespace from becoming a second load balancer.

When enabling the addon, set `kubeVip.vipRange` to an explicitly reserved CIDR
or range on that L2 network. Rendering fails if the addon is enabled without a
pool or (for SR-IOV) a device-plugin resource name. The pool configures the
cloud provider's `range-global`; it must not overlap existing allocations or
the router's DHCP/static leases. Services opt into this
allocator and advertiser with
`spec.type: LoadBalancer` and
`spec.loadBalancerClass: kube-vip.io/kube-vip-class`; this keeps KubeVIP separate
from the existing PureLB class. The cloud provider assigns addresses, and the
KubeVIP agent advertises them with ARP. See the upstream [pool configuration](https://kube-vip.io/docs/usage/cloud-provider/)
and [class behavior](https://kube-vip.io/docs/usage/kubernetes-services/).

The Home1 values enable KubeVIP's native UPnP support when the addon is enabled.
The DaemonSet keeps its normal pod interface for Kubernetes API traffic and
attaches `wan0` through Multus to the SR-IOV VLAN 150 network for WAN discovery
and ARP advertisement. A LoadBalancer Service requests a UPnP port mapping only
when annotated `kube-vip.io/forwardUPNP: 'true'`; the exposed Service port is
then forwarded by the gateway to the Service VIP. See the upstream
[UPnP service configuration](https://kube-vip.io/docs/usage/kubernetes-services/#using-upnp-to-expose-a-service-to-the-outside-world).

When enabled, KubeVIP also receives `handoff0` from the
`kube-vip-cilium-handoff` bridge NetworkAttachmentDefinition. The bridge CNI
creates the node-side `kvip-cilium0` bridge without an L3 address or default
route. The host-side Cilium configuration must continue to include that bridge;
this stack does not override the existing Cilium device selection. The observed
Home1 runtime configuration is `devices=eno1,kvip-cilium0`.
The `cilium-handoff` sidecar runs [tc](https://man7.org/linux/man-pages/man8/tc.8.html)
with `mirred egress redirect`, never `mirror`. For each VIP in the configured
pool currently owned on `wan0`, it verifies the chain 100 redirect to `handoff0`
before adding a matching chain 0 `goto chain 100` entry. Both filters use IPv4
flower preference `1000 + last octet`; the redirect handle is the last octet
and the entry handle is `1` (shown in hexadecimal by `tc`). This recognizes the
temporary `10.0.0.40` entry at preference 1040, handle `0x1`. The reconciler
preserves unrelated filters and removes an entry before its redirect on ownership
loss. If redirect verification fails, it preserves an existing matching entry
and retries without installing a new one. It checks scoped `tc` JSON when
available, because filtered human-readable
output can omit chain and preference. The Cilium default-route check searches
all routes returned for `eth0` and keeps an existing route via the selected
gateway with metric 50, even when `ip route` omits `dev eth0` from that output.
Each pass reads the WAN VIP addresses once and uses that snapshot for all pool
decisions. The pass runs every 30 seconds, so ownership changes or drift can
take up to the next pass to repair.
It does not inspect or modify ARP, NDP, IPv6, DHCP, UPnP,
source addresses, or Service backends.

This reconciler remains required with KubeVIP v1.2.4 and the current v1.3
development line: KubeVIP owns the VIP and ARP advertisement on `wan0`, while
the script connects that interface to Cilium's DSR path through `handoff0`.
The KubeVIP upgrade does not replace this datapath integration or change the
script's `ip`/`tc` contract. Revalidate the script if the deployment stops
using the secondary WAN attachment or Cilium DSR.

The checked-in Cilium values select `loadBalancer.mode: dsr`,
`loadBalancer.dsrDispatch: geneve`, and `kubeProxyReplacement: 'true'`.
Confirm the effective runtime state before testing with:

    kubectl -n kube-system exec ds/cilium -- cilium-dbg config --all | \
      grep -Ei 'bpf-lb-mode|bpf-lb-dsr|routing-mode|tunnel'

    kubectl -n kube-system exec ds/cilium -- cilium-dbg status

    kubectl -n kube-system exec ds/cilium -- \
      cilium-dbg bpf lb list --frontends | grep -E '10\.0\.0\.(39|40|41)'

The repository is configured for full DSR, not hybrid; runtime output is
authoritative. A hybrid runtime would require documenting TCP DSR separately
from UDP, because SIP/RTPEngine UDP behavior must not be inferred from TCP.
Geneve permits a selected backend on another node; the backend need not share
the kube-vip pod's node. Prove the return source and interface with a backend
capture before declaring success.

## Handoff validation and rollback

Inside the elected KubeVIP pod, inspect `ip -br addr`, `ip route`,
`tc -s filter show dev wan0 ingress chain 0`,
`tc -s filter show dev wan0 ingress chain 100`, `tcpdump -ni wan0`, and
`tcpdump -ni handoff0`. On the host inspect
`tc filter show dev kvip-cilium0 ingress`, the Cilium LB frontend/backend maps,
and `cilium-dbg monitor`. Test TCP 5061, UDP 5060, UDP 11000-11079, and TCP/UDP
53 independently. For TCP, capture the Flowroute source on Kamailio and verify
the DSR response leaves with the Service identity through the normal external
route. Repeat after deleting the elected pod: the Lease, VIP/ARP ownership,
redirect rules, UPnP mapping, and new SIP session must all move.

An Arris UPnP gateway must be tested, not assumed, to associate the direct
DSR response (`10.0.0.41:5061`) with its inbound NAT state. If it rejects that
response, the result is a gateway limitation; do not add SNAT as an implicit
fallback.

Rollback by reverting the handoff change through Git and allowing Argo CD to
reconcile. Before rollback, confirm that no external test is in progress. The
old kube-vip pod returns to its single `wan0` attachment and Cilium's existing
Service configuration remains unchanged.

Home1 also enables the KubeVIP `netshoot` sidecar for network diagnostics. It
runs `sleep infinity`, shares the KubeVIP pod's primary and `wan0` network
namespaces, and grants only `NET_ADMIN` and `NET_RAW` for commands such as
`ip`, `tcpdump`, and packet probes. Disable `kubeVip.debugSidecar` after the
diagnostic window.

Each KubeVIP DaemonSet pod needs a distinct WAN IP for DHCP and UPnP. Home1 uses
the [CNI DHCP IPAM plugin](https://www.cni.dev/plugins/current/ipam/dhcp/) on
VLAN 150 and skips DHCP default-route installation so Cilium remains the pod's
default route. The Multus DaemonSet installs the DHCP CNI binary and runs its
required daemon only while KubeVIP is enabled. Ensure the VLAN 150 DHCP server
has enough leases and excludes `10.0.0.39-10.0.0.49`, the Service VIP pool.
The daemon sidecar receives host-to-container mount propagation for `/run/netns`
so it can enter the `nsfs` mounts created by the container runtime. It also
receives `SYS_ADMIN`, which Linux requires for `setns()` into another network
namespace; without it, DHCP allocation fails with `operation not permitted`.
This capability is limited to the DHCP daemon container and is needed for its
host-side CNI role. See the Linux [`setns(2)` capability requirements](https://man7.org/linux/man-pages/man2/setns.2.html).
`.35` is a single address, so it cannot be statically assigned to every
DaemonSet pod; use a DHCP reservation for one specific VF MAC only if a fixed
lease at `.35` is required. Do not reuse NATPuncher's static `10.0.0.10/24`
attachment: multiple KubeVIP pods would collide. The network `plugin` map is
passed through to Multus so other sites can configure their own IPAM.

`sriovDevicePlugin.resourceList` is required and must contain at least one
device-plugin resource-pool object. Its objects are passed to the upstream
`resourceList` configuration without reshaping, so supported fields include
`resourceName`, `resourcePrefix`, `deviceType`, and `selectors`. The chart default
is deliberately empty and fails rendering until the owning ApplicationSet or a
representative values file supplies the hardware-specific pools.

Each list-generator element owns its cluster's
`sriovDevicePluginResourceList`. The merge generator carries that typed list
into the shared Application template, which serializes it as
`sriovDevicePlugin.resourceList`. DC1 advertises Intel I350 port-specific VFIO
and netdevice pools plus Mellanox CX3 VFIO and kernel-driver pools. Home1
advertises its X540 VF ranges and I350 VFIO pool. Keep these inventories
separate: interface names and driver bindings are node-local contracts, not
portable cluster defaults.

Local templates generate:

- Cilium BGP peer and advertisement policy in `kube-system`.
- A Cilium egress policy routing `k8s-app=kube-dns` traffic to the listed public
  resolver CIDRs through host interface `eno1`.
- `kube-system/sriovdp-config` from `sriovDevicePlugin.resourceList`, including
  hardware-specific PCI vendor, device, driver, PF name, VF range, resource
  name, and resource-prefix selectors.

SR-IOV selectors are physical-host contracts. Confirm interface names, PCI IDs,
drivers, IOMMU/VFIO state, and non-overlapping VF ranges on every target node.
The device plugin advertises resources but does not create VFs or bind drivers.
The SRV1 ClusterNode claim declares Intel I350 VFs (`8086:1520`) on `eno1` and
`eno2`: VFs 0-2 per PF stay kernel-bound, with VF0 reserved for Cilium and
VFs 1-2 for non-VFIO consumers; VFs 3-6 per PF bind to `vfio-pci`. The parent
I350 functions report `8086:1521`. This split matches DC1's existing per-port
VFIO and netdevice resource pools in the ApplicationSet.

## Prerequisites

- Compatible Kubernetes and CRD versions for Cilium, Gateway API, Envoy
  Gateway, PureLB, ExternalDNS, and SR-IOV resources.
- Working Cilium datapath and out-of-band access before changing BGP, DNS
  egress, or node networking.
- Multus directories and container-runtime sockets at the rendered host paths.
- SR-IOV-capable hardware with VFs created and bound to referenced drivers.
- Reachable BGP peers, unique cluster IDs, correct CIDRs, and valid cluster-mesh
  endpoints.
- To enable KubeVIP, a reserved service VIP pool on the selected attachment L2,
  a working SR-IOV resource on each eligible node (when using SR-IOV), and
  verified return routing from the YVR gateway are required.
- An existing DNS-provider Secret and least-privilege Cloudflare token for
  ExternalDNS. Never place its value in Git or rendered validation output.

## Validation

Cilium replacements must remain ready for four minutes (`minReadySeconds: 240`)
before the rolling update advances to the next node. This shared setting applies
to both sites; see [Kubernetes DaemonSet rolling updates](https://kubernetes.io/docs/tasks/manage-daemon/update-daemon-set/).

For the staged migration from disabled Cilium policy enforcement, follow the
[policy enforcement rollout](POLICY_ENFORCEMENT.md). It covers existing policy
inventory, per-site audit stages, workflow verification, and recovery.
The DC1-only `policyRollout` batch adds candidate restrictions for Envoy Gateway
controller egress and Longhorn manager/UI ingress. A render guard requires
audit mode; storage data-plane and recovery validation remains a cutover gate.
The current desired state evaluates policies in `default` mode with daemon
audit mode and policy verdict events enabled on both sites. Would-be L3/L4 denials
remain permitted; L7 proxy policies are not covered by audit mode. Longhorn and API/controller recovery checks must pass before
audit mode is disabled; live adoption requires Argo CD reconciliation and
verification of every agent's effective settings.

Resolve Helm dependencies locally; `Chart.lock` and `charts/` are intentionally
ignored and must not be committed. Render both named clusters with the same
Lovely plugin and injected layers used by Argo CD. At minimum, run:

```console
helm dependency update .
helm lint . -f representative-site-values.yaml
kustomize build . --load-restrictor LoadRestrictionsNone \
  | kubectl apply --dry-run=client -f -
git diff --check -- Network/Base
```

The representative values must include a non-empty
`sriovDevicePlugin.resourceList`; use the owning ApplicationSet configuration
for the target site. Do not invent interface names or VF ranges merely to make
the template pass.

The plain Kustomize command validates only the remote-resource layer. It does
not include Helm output or the ApplicationSet-injected Lovely merge. Inspect
complete renders for namespaces, selectors, resource names, privileges,
host-path mounts, mutable images, and unexpected Secret data.

After a staged Argo CD sync, verify the downstream outcome:

```console
kubectl -n kube-system rollout status daemonset/kube-sriov-device-plugin
kubectl -n kube-system get daemonset kube-sriov-device-plugin \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="kube-sriovdp")].resources.requests.cpu}{"\\n"}'
kubectl get nodes -o json
```

The JSONPath value must be `16m`. Inspect node `status.allocatable` for each
expected extended resource and schedule a representative workload requesting
one resource from the intended pool. Also verify Cilium health and connectivity,
cluster-mesh peers, BGP sessions and learned routes, LoadBalancer allocation,
Gateway listeners and routes, and actual ExternalDNS records.

## Rollback and deletion

Rollback through Git and let Argo CD reconcile the prior render. Reverting the
CPU request restores the prior pod template and rolls the DaemonSet again.
Existing workloads retain allocated devices during a normal plugin restart, but
new allocations may be unavailable until the plugin re-registers with kubelet.

Do not delete the Application as a rollback mechanism. The `ApplicationSet`
uses `preserveResourcesOnDeletion: true`, so deletion can leave unmanaged
resources. Removing Multus, SR-IOV, Cilium, BGP, or Gateway resources can strand
workloads or remove connectivity. First remove dependent workloads and
NetworkAttachmentDefinitions, confirm no devices or routes remain in use, then
remove ownership deliberately through Git while preserving out-of-band access.

## Cluster DNS configuration

Network/Base adopts the Talos-installed CoreDNS (`k8s-app=kube-dns`): the existing
`kube-system/coredns` ConfigMap, Deployment and ServiceAccount, plus the
`system:coredns` ClusterRole and ClusterRoleBinding. The kube-dns Service and
its DNS IP remain bootstrap-owned and unchanged. No additional namespaced
Role/RoleBinding is needed for the observed ServiceAccount access path.

The owning [ApplicationSet](../../Apps/Network/Base.yaml) injects
`kubeDNS.enabled: true`, `kubeDNS.clusterDomain` from
`{{ .values.clusterDomain }}`, and each site's `values.kubeDNS` settings. Both
sites supply `upstreams: ['1.1.1.1', '8.8.8.8']`. The shared Corefile lives in
[`CoreDNSConfig.yaml`](templates/DNS/CoreDNSConfig.yaml), not the ApplicationSet.
Defaults in [`values.yaml`](values.yaml) keep adoption disabled and reject
missing domains/images or empty upstream lists when enabled.

[`CoreDNSWorkload.yaml`](templates/DNS/CoreDNSWorkload.yaml) preserves bootstrap
names, selectors, RBAC, four replicas, resources, tolerations and
`dnsPolicy: Default`. CoreDNS prefers to spread across hostnames through
weighted pod anti-affinity and a `ScheduleAnyway` topology spread constraint;
when eligible nodes are limited or placement conditions require it, multiple
replicas can share a node. Home1 additionally requires CoreDNS pods to avoid
`laptop2`; its four replicas prefer spreading across the four remaining
eligible nodes. DC1 has no node exclusion. Direct manifests are an intentional
common-library exception to preserve fixed bootstrap identities and ordering
without a parallel Deployment or Service. Both sites use the shared
`kristianfjones/coredns-docker:core0`, pinned to registry digest
`sha256:538e1122e930f523c8fecc64c7358148a6f9b52a88d1db202c984efc08730604`.
The image metadata identifies CoreDNS 1.14.7 and the compiled fanout plugin;
see the [image build documentation](https://forge.core-dc1-talos-prod.dc1.yxl.writemy.codes/CoRE/Core-Docker/src/branch/main/Images/CoreDNS/README.md)
and its [source repository](https://forge.core-dc1-talos-prod.dc1.yxl.writemy.codes/CoRE/Core-Docker).
The registry reports this image as `linux/amd64`. Review the upgrade and DNS
reload logs before proceeding to another site.
Both sites use shared `values.yaml` defaults for `NS_ID` from `status.podIP`,
liveness HTTP `/health` on 8080 (60-second initial delay), and readiness HTTP
`/ready` on 8181. Home1 gains these settings and will roll its DNS Deployment;
DC1 preserves its observed settings. See CoreDNS
[health](https://coredns.io/plugins/health/) and
[readiness](https://coredns.io/plugins/ready/) semantics.
RBAC remains list/watch only for endpoints,
Services, Pods, namespaces and EndpointSlices; no Secret access is added.

The ApplicationSet enables CoreDNS tracing only for `core-home1-talos-prod`
(YVR); DC1 leaves it disabled. The Corefile samples one query in every 100 and
sends Zipkin spans to the local `core-collectors-alloy-otlp` Service on TCP/9411. CoreDNS's
[trace plugin](https://coredns.io/plugins/trace/) records query names and
client addresses, so traces remain on the private cluster telemetry path. The
[Alloy Zipkin receiver](https://grafana.com/docs/alloy/latest/reference/components/otelcol/otelcol.receiver.zipkin/)
converts those spans into the existing OTLP pipeline to Tempo. The CoreDNS
image build, pinned above, includes the stock `trace` plugin alongside its
`fanout` extension.

Before adoption, the live configurations observed on 2026-09-26 differ by site:

- Home1 resolves `k8s.home1.resolvemy.host` and `cluster.local` in Kubernetes,
  forwards other queries to `172.31.193.16`, and disables positive and negative
  caching for `k8s.home1.resolvemy.host`.
- DC1 resolves `cluster.local` and `k3s.dc1.resolvemy.host` in Kubernetes,
  forwards to `1.1.1.1`, `1.0.0.1`, `9.9.9.9`, and `8.8.8.8`, disables caching
  for `k3s.dc1.resolvemy.host`, and retains `nsid {$NS_ID}`.

The desired shared template Corefile sends each unmatched query over UDP to
both `1.1.1.1` and `8.8.8.8` using the CoreDNS [fanout plugin](https://coredns.io/explugins/fanout/).
It returns the first non-negative upstream response, serves `cluster.local`
and the injected cluster domain, and disables caching for that domain. This
sends every forwarded query to both resolvers, increasing upstream query
volume and sharing each query with both providers. The image's upstream plugin
source is [networkservicemesh/fanout](https://github.com/networkservicemesh/fanout).
It omits DC1's existing NSID directive. In Home1 this bypasses the current
site-local resolver, so verify any private zones previously resolved by
`172.31.193.16` before adoption. The existing DNS egress-gateway destinations
include both public resolver IPs. See
the CoreDNS [Kubernetes plugin](https://coredns.io/plugins/kubernetes/),
[cache plugin](https://coredns.io/plugins/cache/), and
[NSID plugin](https://coredns.io/plugins/nsid/) for their semantics.

DC1 sets `kubeDNS.forwardUnmatchedClusterDomain: true` so a hostname published
by ExternalDNS beneath `k3s.dc1.resolvemy.host` can resolve from cluster Pods.
CoreDNS first resolves known Kubernetes Service names locally; only names not
found in its Kubernetes zone fall through to the configured upstream resolvers.
Home1 keeps the default `false`. This is needed for the Garage S3 HTTPRoute,
whose route hostname is a valid cluster-domain FQDN and whose A record is
published from the parent Gateway address by the deployed
[ExternalDNS v0.18.0 Gateway API source](https://github.com/kubernetes-sigs/external-dns/blob/v0.18.0/docs/sources/gateway-api.md).
Verify the host resolves from a DC1 workload after the DNS record is published;
the public DNS record alone does not override CoreDNS's Kubernetes zone.

Talos remains responsible for DNS bootstrap. Before initial adoption, verify
all adopted resources, their field managers, and the Deployment's `config-volume`
mount; check for a Talos/bootstrap reconciler that could overwrite them. The initial
server-side dry runs without conflict takeover report `data.Corefile` owned by
`kubectl-edit` in Home1 and Headlamp in DC1. Adoption must transfer that field to
Argo CD; earlier ConfigMap-only dry runs with `--force-conflicts` succeeded on
both clusters. Review the expanded adoption's field conflicts separately and
do not force replacement of bootstrap resources. The desired
forwarding changes require verification of private and external resolution on
both sites before adoption. ConfigMap, ServiceAccount and RBAC use sync wave -4,
then Deployment uses -3. Selective sync does not honor sync waves: adopt the
ConfigMap/ServiceAccount/RBAC first, then Deployment after checking dependencies.
Do not resync the whole networking stack for this adoption. CoreDNS's
[reload plugin](https://coredns.io/plugins/reload/) loads projected ConfigMap
changes without requiring a rollout; Pod-template changes do trigger a rolling
update. Check reload errors and resolve both a
cluster Service name and an external name from workload pods on different nodes:

```console
kubectl --context CONTEXT -n kube-system get configmap coredns -o yaml
kubectl --context CONTEXT -n kube-system logs -l k8s-app=kube-dns --since=10m
kubectl --context CONTEXT exec -n NAMESPACE POD -- nslookup kubernetes.default.svc.CLUSTER_DOMAIN
kubectl --context CONTEXT exec -n NAMESPACE POD -- nslookup github.com
```

Corefile edits take effect only after Git publication and Argo CD reconciliation;
creating these files alone does not change live DNS. Existing configurations
were managed by Talos and manual edits before adoption. Recovery must retain
node/API access independent of cluster DNS. Revert the shared template or site's
injected values in Git and selectively reconcile the affected resources to roll
back; in an incident, record any direct correction and reconcile it back to Git.
All adopted resources use Argo CD
[Prune=false](https://argo-cd.readthedocs.io/en/stable/user-guide/sync-options/#no-prune-resources)
and [Delete=false](https://argo-cd.readthedocs.io/en/stable/user-guide/sync-options/#no-resource-deletion)
so disabling adoption or deleting the Application retains DNS and its access path.
That leaves the last configuration unmanaged until another owner is deliberately
established; it does not restore the bootstrap Corefile automatically.

Run `bash tests/core-dns.sh DC1_VALUES HOME1_VALUES` with fully rendered
ApplicationSet/Lovely injected values files to verify identical base Corefiles,
resource identities, preserved DNS policy and required-value guards. The script
requires Helm, `rg` and jq-backed `yq`. Generated outputs remain in a private
temporary directory; do not publish rendered Secrets. Live query and reload
verification is still required after reconciliation.

Expanded server-side dry runs on 2026-09-26 accepted all five resources on each
site with conflict takeover simulated; prospective Deployment Pod templates
matched live state exactly before the later shared image/probe changes. Home1's
desired Pod template now changes and triggers a rollout. Without takeover,
only `data.Corefile` conflicted
on each site. These checks made no live changes and do not prove runtime DNS
resolution under the new upstreams.
