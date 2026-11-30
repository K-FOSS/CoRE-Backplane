# CoRE-Backplane Network/Tunnels Stack

This chart deploys WireGuard and IP tunnel endpoints with optional
FRR/BGP/OSPF routing integration. Its primary owner is
[`Apps/Network/Tunneler.yaml`](../../Apps/Network/Tunneler.yaml); legacy
[`Apps/Network/TunnelerOld.yaml`](../../Apps/Network/TunnelerOld.yaml) also
targets it, so inspect both before changing defaults. The
[Network stack overview](../README.md) describes the parent stack.

## SR-IOV DRA claim path

Set `sriovDra: true` on an individual Tunneler only after its VFs are
exclusively advertised by the SR-IOV DRA driver in `MULTUS` mode. The chart
creates one `ResourceClaimTemplate` per SR-IOV interface, references each
claim from the Pod and FRR container, and removes the device-plugin extended
resource limits. Each claim selects the DRA attribute matching the existing
NAD resource name. The default remains the device-plugin path. The
[device policy owner](../../Operations/Devices/README.md) and
[migration plan](../Base/SRIOV_DRA_MIGRATION.md) describe prerequisites. See
the [upstream Multus DRA guide](https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/docs/how-to-use.md)
for the claim-to-network mapping.

`tunnelers` entries define placement, tunnel type, addresses, WireGuard peers
and allowed IPs, services, FRR routing, policies, static routes and bandwidth
settings. Private keys are expected from Vault-path references injected by the
ApplicationSet.

The chart-level image defaults are configured under `images`. A Tunneler can
override the relevant default at its own `nicConfig.image`, `tunnelInit.image`,
`frr.image`, `frr.exporter.image`, or `wireguard.image` path.

Some paths require Linux networking capabilities or privileged containers.
Review rendered security contexts, host networking, device access and sysctls.

## FRR OSPF metrics

When a Tunneler has FRR enabled and its `frr.exporter.enabled` setting is true,
the chart adds the pinned upstream
[`tynany/frr_exporter`](https://github.com/tynany/frr_exporter) as a sidecar.
The exporter shares the FRR Unix-socket directory and explicitly enables its
OSPF collector. The chart creates a namespaced
[`PodMonitor`](https://prometheus-operator.dev/docs/api-reference/api/#monitoring.coreos.com/v1.PodMonitor)
on the configured metrics port (`9342` by default); the clustered central Alloy collector discovers it and forwards
the resulting metrics to Mimir through the existing collector pipeline.

Exporter settings belong under each `tunnelers[].frr.exporter` entry, allowing
metrics to be enabled or disabled independently per Tunneler. The exporter
supports OSPFv4 neighbor and adjacency metrics. OSPFv6 metrics are
not enabled because the upstream exporter documents OSPF6 as unsupported. Use
the upstream [collector documentation](https://github.com/tynany/frr_exporter#collectors)
when adding or changing collector flags.

Tunnel changes can remove cross-site/emergency access. Preserve out-of-band
access; verify both endpoints, keys, MTU, allowed IPs, routing neighbors/routes
and external failover. See [TODO](TODO.md) for migration work.
