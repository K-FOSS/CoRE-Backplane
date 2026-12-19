# CoRE-Backplane Hashicorp/Vault Stack

This stack runs the shared Vault service. The
[Vault ApplicationSet](../../Apps/Hashicorp/Vault.yaml) owns the YXL and YVR
deployments; [Operations/Secrets](../../Operations/Secrets/README.md) documents
the platform secret-store consumers.

## Ownership, targets, and rendering

The ApplicationSet targets `core-dc1-talos-prod` in YXL and
`core-home1-talos-prod` in YVR, installing into each cluster's `core-prod`
namespace. It renders the pinned
[HashiCorp Vault Helm chart](https://developer.hashicorp.com/vault/docs/deploy/kubernetes/helm)
dependency at version `0.24.1`.

The Vault chart owns the site-local `vault-longhorn` StorageClass, ordered
before the StatefulSet. YVR's existing Vault PVC is 50Gi; the YXL migration
target requests a 120Gi ReadWriteOnce PVC. Longhorn keeps two volume replicas
per PVC, and
`migratable: 'false'` leaves Longhorn live volume migration disabled. The
class uses `Retain` so deleting a claim does not automatically delete its
backing volume. See Longhorn's
[StorageClass parameter reference](https://longhorn.io/docs/1.13.0/references/storage-class-parameters/)
for parameter behavior.

Each Vault release also creates a `core-vault-<environment>` Service in its
`core-<environment>` namespace. The identical YXL and YVR Services carry
Cilium's global-service annotations, allowing ClusterMesh clients such as the
Argo CD Lovely Vault replacer to reach the active Vault endpoint through local
cluster DNS. See Cilium's [Global Services documentation](https://docs.cilium.io/en/stable/network/clustermesh/global-services/).

## Current and desired backend layout

YXL Consul at path `MainVault` is the migration source. The first migration
target is a single YXL Raft member on its 120Gi PVC. YVR is held at zero during
this phase; its existing PVC is retained and is not started from the in
progress copy. The migration init container and ConfigMap are rendered only for
the YXL release, with destination node ID
`core-dc1-talos-prod-core-vault-prod-0`.

Keep YXL at one replica until Vault reports Raft storage, unsealing works, and
representative data reads and writes succeed. Do not run Vault against the
Consul source while migration runs. The Consul source and a verified snapshot
must remain available until recovery is proven. Any later YVR rollout must be
planned as its own Raft membership or data migration; Vault's Raft peers do not
automatically span the two sites.

Vault's transit seal remains backed by CoreVault. Raft storage does not replace
that seal dependency or the existing
[Vault Auto Unseal](../VaultAutoUnseal/README.md) recovery path.

## Consul migration and recovery

Changing the YXL Helm storage stanza does not copy the Consul data. Before
reconciling the backend switch, take and verify a Consul snapshot, schedule
Vault downtime, and run HashiCorp's documented
[Consul-to-Raft migration](https://developer.hashicorp.com/vault/docs/concepts/integrated-storage/migrate-consul-storage)
once against the shared Consul source and the YVR destination PVC. Vault must
be offline during this operation. Preserve the Consul source and snapshot
until Vault data and recovery have been verified. The
[`vault operator migrate` reference](https://developer.hashicorp.com/vault/docs/commands/operator/migrate)
describes the source/destination configuration and command.

The migration destination's Raft node ID must match the first YXL pod's
configured ID. The chart sets node IDs from pod names. Bring up only the
migrated YXL member first and verify unseal and data before adding any other
Raft members. Do not initialize a second independent Raft cluster from the
same Consul data.

The migration phase holds the YXL StatefulSet at zero replicas and renders a
one-shot `vault-storage-migration` Job plus ConfigMap. The Job mounts a new
120Gi claim while Vault is stopped, resets any stale Consul migration lock,
then runs the migration once. Resetting only clears the Consul lock; it does
not clear the destination. A failed Job does not retry against its partially
populated destination. The migration file uses source path `MainVault`,
destination `/vault/data`, and node ID
`core-dc1-talos-prod-core-vault-prod-0`. The YXL migration StatefulSet mounts a
new `vault-data-50-migrate3` claim, while the previous `data`, `vault-data`,
`vault-data-100`, and `vault-data-100-migrate2` claims are retained. This gives
the migration an empty Raft destination without deleting earlier PVCs. The
120Gi request expands the active YXL destination PVC in place while
preserving its volume and migration process. The Longhorn StorageClass allows
expansion and keeps the configured two replicas. The StatefulSet claim
template must request the same 120Gi before startup.

The YXL migration Job completed with all keys migrated. The next rollout keeps
the Job and ConfigMap while bringing up one Raft member, with a 120Gi claim
template and the existing `vault-data-50-migrate3` PVC. Keep the temporary
`Force=true,Replace=true` StatefulSet annotation for this replacement because
Kubernetes treats the claim template as immutable. Server-side diff is disabled
for the StatefulSet and Job during migration because Kubernetes rejects dry-run
updates to their immutable templates. After Raft status, auto-unseal, and
representative data have been verified, remove the migration Job and ConfigMap
and the temporary replacement annotations. Keep the PVC manifest annotated
`Prune=false` so cleanup cannot delete the migrated data.

Run the migration once against the fresh claim while Vault is offline. Do not
retry the migration against a populated destination or remove either PVC until
the migrated data has been verified against the retained Consul source and
snapshot.

Enabling Vault data storage adds a StatefulSet `volumeClaimTemplate`, which is
immutable on an existing release. The migration revision replaces the current
YXL StatefulSet because its `data` claim already contains Raft state. Its
retention policy keeps that old claim, and each replacement template creates a
separate claim (`vault-data`, `vault-data-100`, `vault-data-100-migrate2`, then
`vault-data-50-migrate3`). The existing YVR
StatefulSet is scaled to zero; preserve its PVC while the YXL migration is
evaluated. The chart's server update strategy is `OnDelete`, so a ConfigMap
update alone does not switch a running pod from Consul to Raft.

## Operational verification

Vault exports [Prometheus telemetry](https://developer.hashicorp.com/vault/docs/internals/telemetry/enable-telemetry)
on a pod-only listener at TCP 8203. The listener permits unauthenticated
`/v1/sys/metrics?format=prometheus` requests; it is not included in a Vault
Service or public route. The [PodMonitor](templates/PodMonitor.yaml), using the
[Prometheus Operator API](https://prometheus-operator.dev/docs/api-reference/api/#monitoring.coreos.com/v1.PodMonitor), selects
the server pods in this release and is discovered by the clustered Alloy
gateway, which sends metrics to Mimir. The [dashboard ConfigMap](templates/Dashboards.yaml)
imports pinned revision 1 of Grafana's [Vault Lite](https://grafana.com/grafana/dashboards/26039-hashicorp-vault-lite/)
and [Vault Overview](https://grafana.com/grafana/dashboards/25314-vault-overview/)
dashboards into the Infrastructure folder. These dashboards cover both Vault
and CoreVault through their job and instance variables. The dashboard importer
downloads the pinned JSON at import time, so Grafana must reach grafana.com.
Metrics can expose operational details to pods that can reach port 8203; keep
that port out of Services and public routes.

After a rollout, check the PodMonitor target and `vault_core_unsealed` in
Mimir, then select the site and Vault job in Grafana and inspect the health and
request panels. The Vault StatefulSet uses `OnDelete`; a changed listener
configuration takes effect only when its pod is deliberately replaced. Follow
the migration and Raft recovery procedure above before replacing that pod.

After migration, verify that YXL reports Raft storage, its single member is
healthy, the leader is stable, and transit auto-unseal works. Read and write a
representative non-secret test value through the Vault API, verify the
`mainvault-core` External Secrets store and its consumers, inspect the YXL PVC
and Longhorn replica health, and test the snapshot/restore procedure. Argo CD
health and pod readiness alone do not prove the migration succeeded.
