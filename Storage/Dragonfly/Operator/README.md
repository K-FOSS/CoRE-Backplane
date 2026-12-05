# CoRE-Backplane Storage/Dragonfly/Operator Stack

This stack installs the Dragonfly Operator and its CRD. The
[Dragonfly Operator ApplicationSet](../../../Apps/Storage/Dragonfly/Operator.yaml)
owns the deployment; see the [Storage overview](../../README.md) for the parent
stack.

## Ownership and targets

The ApplicationSet selects infrastructure bare-metal clusters in the CoRE
tenant. Its current generated applications target `core-dc1-talos-prod` (YXL)
and `core-home1-talos-prod` (YVR), both in `dragonfly-operator-system`. The
operator watches the cluster-wide `Dragonfly.dragonflydb.io/v1alpha1` CRD and
reconciles the shared CoRE and PGPool instances on both sites, plus the Sharing
instance in YVR. This stack must reconcile before its Dragonfly consumers.

## Rendering and components

The [Kustomize resource](kustomization.yaml) imports the upstream v1.8.0
operator manifest at release commit `097189ef2149d01edab647fb646e0d75695bdb12`:

```text
https://raw.githubusercontent.com/dragonflydb/dragonfly-operator/097189ef2149d01edab647fb646e0d75695bdb12/manifests/dragonfly-operator.yaml
```

The pin corresponds to the upstream [v1.8.0 release](https://github.com/dragonflydb/dragonfly-operator/releases/tag/v1.8.0)
and its [component-specific source](https://github.com/dragonflydb/dragonfly-operator/tree/v1.8.0/manifests).
Lovely combines the Kustomize output with the local [Helm alert template](templates/OperatorAvailability.yaml).
The remote manifest installs one CRD, the controller Deployment, RBAC, and an
authenticated metrics Service. Its controller image is
`docker.dragonflydb.io/dragonflydb/operator:v1.8.0`; the adjacent RBAC proxy is
`quay.io/brancz/kube-rbac-proxy:v0.16.0` (see the
[kube-rbac-proxy source](https://github.com/brancz/kube-rbac-proxy)).

## Monitoring

[`OperatorAvailability.yaml`](templates/OperatorAvailability.yaml) alerts when
the controller Deployment has unavailable replicas for 10 minutes. Alloy's
`alloy-rules` component synchronizes the `PrometheusRule` into Mimir on
clusters with a reachable Mimir service. It uses the existing
`kube-state-metrics` stream, so the rule does not create another scrape path.

The current upstream operator manifest exposes controller process metrics
through an HTTPS `kube-rbac-proxy` Service. Alloy does not currently have a
token mounted for that Service's RBAC authorization. A direct operator metrics
scrape therefore needs a narrowly scoped collector identity or another
authenticated scrape path. The Dragonfly data-plane metrics and dashboard are
owned by the [CoRE instance chart](../CoRE/README.md#metrics-and-dashboard).

## Upgrade and recovery

Both current target clusters already run operator v1.8.0. This change pins the
manifest source rather than changing the observed controller image. Before a
future upgrade, compare the new release's manifest, CRD schema, RBAC, image,
namespace, and [release notes](https://github.com/dragonflydb/dragonfly-operator/releases)
with the installed versions and render the complete Lovely directory. Verify
all target Dragonfly CRs remain accepted, the operator becomes available, and
their replica roles, replication, and primary Service endpoints remain healthy.
See the upstream [operator README](https://github.com/dragonflydb/dragonfly-operator/blob/v1.8.0/README.md)
for the controller behavior.

The v1.8.0 manifest no longer grants the operator `networkpolicies` access.
Both sites still have NetworkPolicies owned by earlier Dragonfly operator
reconciliations, including the core and PGPool instances. This source pin does
not remove those policies. Review their effective rules and ownership before
any separate cleanup; deleting an operator-owned policy can change client
reachability.

For a future rollback, pin the prior reviewed manifest commit and reconcile
only the two operator child applications. Reverting a CRD schema may reject
fields already in use, so inspect live Dragonfly CRs before such a rollback.
Restoring the former moving `main` URL would not reliably restore a known
version. Do not delete the CRD, operator namespace, or Dragonfly instances as
part of an operator rollback; those actions have different data and lifecycle
effects.
