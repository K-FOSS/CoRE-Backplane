# Bare Metal network chart

This chart deploys the network-facing Tinkerbell and static-artifact services
used by CoRE's Bare Metal Provisioning System. It is owned by
`Apps/Network/BareMetal.yaml` and selected for bare-metal infrastructure
clusters.

## Components and dependencies

- Tinkerbell stack, Tink server and Hegel metadata service.
- Static artifact access through S3-backed/proxy services.
- Crossplane-generated S3 users and Vault-backed credentials.
- Routes and services used before a machine has Kubernetes installed.

It requires DHCP/PXE/iPXE reachability, Tinkerbell hardware inventory, object
storage, DNS/routing/firewall policy, and the Cluster Operations compositions.
See [the BMPS documentation](../../Operations/Clusters/BMPS.md).

Tinkerbell's OTLP/gRPC endpoint in [values.yaml](values.yaml) and the
[Kustomize patch](kustomization.yaml) uses the desired
`core-collectors-alloy.core-prod` Service on port 4317. The
[Collectors stack](../../Observability/Collectors/README.md) generates that
name from the tenant ID. K3s currently still has the legacy
`dc1-k3s-node1-collectors-alloy` Service because its collector Application is
OutOfSync. Reconcile the K3s collector and verify the new Service before
switching Tinkerbell to this endpoint.

Changes can prevent machines from booting or target incorrect hardware.
Validate endpoint addresses, DHCP options, artifact URLs, hardware identity,
installation disks and workflow status. Test with quarantined hardware and
preserve console/out-of-band access.

| Label | Typical values | Purpose |
| --- | --- | --- |
| `resolvemy.host/computetype` | `baremetal`, `virtualmachine`, `container` | Compute implementation. |
| `resolvemy.host/nodetype` | `infra`, `compute`, `init` | Node role. |
