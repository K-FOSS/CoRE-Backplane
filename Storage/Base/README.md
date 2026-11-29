# Storage Base chart

This chart deploys Longhorn and CoRE storage classes, UI routing and
authentication policy. It is owned by the [Base ApplicationSet](../../Apps/Storage/Base.yaml).

## Components

- Longhorn **1.12.1** manager, engine and supporting components, pinned through
  the [upstream Helm chart](https://github.com/longhorn/charts/tree/longhorn-1.12.1/charts/longhorn).
  See the [release notes](https://github.com/longhorn/longhorn/releases/tag/v1.12.1)
  and [versioned Helm values](https://longhorn.io/docs/1.12.1/references/helm-values/).
- Default and SSD-oriented storage classes.
- Deployment-specific non-redundant storage class.
- Home1's `mastodon-upload-rwx` class for the Mastodon temporary upload PVC.
  It follows the site's default Longhorn V1 replica and filesystem settings,
  but sets `migratable: 'false'` as required for a generic filesystem
  [`ReadWriteMany` volume](https://longhorn.io/docs/1.12.1/nodes-and-volumes/volumes/rwx-volumes/).
  The [Base ApplicationSet](../../Apps/Storage/Base.yaml) enables it only on
  `core-home1-talos-prod`; the class uses `Delete` reclaim policy and allows
  PVC expansion. Verify the class parameters and a bound RWX claim before
  switching Mastodon web and Sidekiq to the shared volume.
- Authentik/security policy and HTTPRoute for the Longhorn UI.

Longhorn manager Prometheus metrics are enabled through the pinned chart's
`metrics.serviceMonitor` at a 30-second interval with a 10-second timeout. The
ServiceMonitor is consumed by the clustered Alloy service collector and
forwarded to Mimir; no Prometheus server is deployed. The dashboard is
imported by the standalone Grafana syncer from the pinned [Longhorn Monitoring
dashboard](https://grafana.com/grafana/dashboards/16888-longhorn-monitoring/)
into its `Infrastructure` folder. Longhorn's official
[Prometheus and Grafana setup guide](https://longhorn.io/docs/1.12.1/monitoring/prometheus-and-grafana-setup/)
documents the `/metrics` endpoint and ServiceMonitor integration.
- Longhorn backup `User` claims for local and Matrix-configured peer S3
  ProviderConfigs.
- Kubernetes CSI snapshot support: the pinned [external-snapshotter v8.6.0
  CRDs and controller](https://github.com/kubernetes-csi/external-snapshotter/tree/78e32cd84e0abec2621924a30e38c755f93e180a/deploy/kubernetes/snapshot-controller)
  is merged into this stack, and the `longhorn` `VolumeSnapshotClass` targets
  `driver.longhorn.io`. The upstream [external-snapshotter installation
  guidance](https://github.com/kubernetes-csi/external-snapshotter/tree/v8.6.0#usage)
  and [Longhorn CSI snapshot documentation](https://longhorn.io/docs/1.12.1/snapshots-and-backups/csi-snapshot-support/enable-csi-snapshot-support/)
  describe the controller/CRD contract and supported snapshot operations.

## Prerequisites

Nodes require supported disks/filesystems, mount and iSCSI tooling, sufficient
free capacity and correct topology labels. Backup targets require independent
S3 credentials and reachability.

The owning [Base ApplicationSet](../../Apps/Storage/Base.yaml) merges cluster
metadata with local and peer S3 providers. For each merged target this chart
creates a `User` claim that creates a long-lived service account and writes its
AWS-compatible credential Secret to `longhorn-system`. The S3 User composition
also publishes the full `AWS_ENDPOINTS` URL and explicitly selects
path-style S3 addressing with `VIRTUAL_HOSTED_STYLE=false`.

The local target is configured through Longhorn’s `defaultBackupStore`; peer
targets are registered as named `BackupTarget` resources. Longhorn 1.11
recurring jobs use the default target, so peer targets are available for
explicit backup or restore workflows rather than being written by the same
recurring job.

The DC1 local target uses the `dc1/` object prefix in its existing bucket.
The optional `prefix` on the ApplicationSet's first backup target is consumed
by `defaultBackupStore.backupTarget`; other targets retain their existing URLs.
Longhorn [rejects duplicate backup target URLs](https://github.com/longhorn/longhorn-manager/blob/v1.11.3/datastore/longhorn.go)
even when different credential Secrets select different S3 endpoints. Without
this prefix, `default` conflicts with `peer-home1` and the manager cannot apply
the local target configuration. An empty prefix retains the bucket root, as
currently configured for Home1. This changes DC1's local discovery path, not
the peer path: any older local backups at the bucket root must be restored
from their original URL, not assumed to appear under `dc1/`. No such backups
were recorded in DC1's Longhorn API during the 2026-09-26 preflight.

Before rolling managers, selectively sync `longhorn-default-resource` in the
DC1 storage-base application and wait for `BackupTarget/default` to become
available. The installed 1.11.3 manager watches this ConfigMap; no restart is
needed. Check the target condition separately from the backup `User` claims,
because healthy identities do not prove usable backups. Home1/YVR S3 was
reported offline due to disk capacity during this preflight; do not retry or
reconcile that site's storage as part of the DC1 upgrade. A local S3 target
backed by this same Longhorn cluster is not an independent site recovery copy.

## Operational risks

Storage-class parameters are inherited by newly created volumes and may differ
from existing volumes. Replica count does not protect against correlated site,
power, filesystem or operator failure.

Before node maintenance, verify volume robustness, replica placement, rebuild
headroom, snapshots/backups and workload disruption. Test restoration from the
configured backup target; do not use successful replica rebuilds as evidence
that backups work.

## Upgrade to 1.12.1

The desired chart version is 1.12.1. The dc1 manager and volume engines were
observed at 1.11.3 before this change; editing Git does not upgrade running
volumes. The ApplicationSet uses the Lovely Helm renderer and selects registered
CoRE bare-metal infrastructure clusters. Its explicit backup metadata covers
`core-dc1-talos-prod` and `core-home1-talos-prod`; verify the generated applications
and destination clusters before syncing. It preserves resources on application
deletion and does not configure automated sync.

Follow the [upstream upgrade procedure](https://longhorn.io/docs/1.12.1/deploy/upgrade/):
upgrading from 1.11.x to 1.12.1 is supported, skipping minor versions is not.
Kubernetes 1.25 or newer is required. Verify each target's installed version,
node readiness, replica placement, free capacity, backing-image health and
recoverable backups before reconciling. Investigate faulted or unexpectedly
unknown volumes first. Create a system backup and confirm a data backup can be
restored independently. This chart enables V1 and disables V2; if live state
contains V2 volumes, detach them and stop their replicas before upgrading.

The Argo CD pre-upgrade Job remains disabled, while manager version checks stay
enabled. Reconcile through Git and the owning Argo CD application, then check
manager/CSI rollout and logs, engine-image readiness, volume robustness and
workload read/write access. Existing volume engines require a separate
[engine upgrade](https://longhorn.io/docs/1.12.1/deploy/upgrade/upgrade-engine/).
Verify local and peer backup-target availability, perform a backup/restore test,
and confirm the authenticated UI and Prometheus scraping still work.

Version 1.12.1 enables
[internal network restrictions](https://longhorn.io/docs/1.12.1/advanced-resources/security/network-policy/)
by default, independently of `networkPolicies.enabled`. This chart explicitly
sets `networkPolicies.restrictInternalTraffic: false` to preserve the existing
connectivity model during this upgrade, including cross-namespace Prometheus
scraping. Enabling restrictions requires validating Talos/CNI compatibility and
adding scoped monitoring access as described in the
[monitoring guide](https://longhorn.io/docs/1.12.1/monitoring/prometheus-and-grafana-setup/).

A successful upgrade cannot be rolled back by reverting the chart pin:
Longhorn does not support downgrades. Recovery requires the upstream restoration
procedure and verified backups. Do not uninstall or enable the deletion
confirmation setting as an upgrade recovery step; removing storage resources
can destroy volume data. Retain backup claims and their credential references
until restoration is verified.

### DC1 rollout preflight, 2026-09-26

The requested 1.11.3 to 1.12.1 rollout passed Helm lint, representative rendering
with the live application's injected values, and non-persistent API validation
using Argo CD's existing field manager. There were no immutable-field or
admission failures. Both published backup configuration syncs were restricted
to DC1's `longhorn-default-resource`; the parent sync selected only the storage
ApplicationSet. No Home1 storage application was synced.

DC1 had three ready nodes and 32 V1 volumes: 25 attached/healthy and seven
detached/unknown. The detached volumes had previously healthy, stopped replicas;
none was faulted. Four volumes had a single replica, including one detached
volume. No V2 volumes or backing images were present. All managers and engines
were still 1.11.3; automatic engine upgrades were disabled (per-node limit `0`).

The duplicate backup URL was corrected through Git and Argo CD. The local
`default` target subsequently reported `available: true`. Home1's peer remained
offline, consistent with the owner's report of disk capacity problems. No
`Backup`, `BackupVolume` or `SystemBackup` resources were recorded. DC1 MinIO's
500 GiB Longhorn volume had approximately 211 GiB free during inspection; it
shares the upgraded storage system's failure domain. These observations do not
establish recoverability. The manager rollout was initially held pending the
owner's decision; enabling a target alone is not backup/restore verification.

### DC1 rollout result, 2026-09-26

The owner explicitly authorized proceeding without creating local S3 backups
after reporting Home1/YVR S3 offline. No backups were created. This decision
applies to this rollout and does not waive backup requirements for future work.

Argo CD application `core-dc1-talos-prod-storage-base` reconciled revision
`bbe69ac310fcb014c698ff31a21c043ffd4b1306` with pruning disabled and completed
its post-upgrade hook. Its final state was `Synced`, `Healthy`, and `Succeeded`.
All three managers, the UI and driver deployer run 1.12.1; CSI deployments and
the node plugin are ready. Both engine images are ready on all three nodes.
All 32 existing volume engines remain on 1.11.3, with automatic engine upgrades
disabled. Volume counts remain 25 attached/healthy and seven detached/unknown,
with no faulted volumes.

A full sync initially encountered transient webhook connection refusals during
the manager rollout. After all managers and webhook endpoints were ready,
retrying the same revision succeeded without bypassing admission or deleting
pods manually. New kubectl-requested operations must clear completed Argo
operation state as documented in [the operations runbook](../../docs/OPERATIONS.md).

Both RWX share managers moved to 1.12.1. The lab writer and three browser pods
recovered; a temporary synthetic file written on their shared PVC was read
through each browser on `srv1`, `srv3`, and `srv7`, then removed. The existing
lab request-writer HTTP probe returned EOF, so this check used a direct write
inside the existing lab writer pod rather than claiming that endpoint worked.
DC1 MinIO readiness returned HTTP 200 and an existing persisted format file
remained readable. Longhorn metrics remained accessible; the UI returned its
authentication redirect, without an authenticated UI test. `psql-main-0`
remained unready as it was before the rollout; this was not repaired here.

The local backup target is available, but backup/restore recoverability remains
unverified. The Home1 peer remains unavailable. No Home1 storage rollout,
legacy KeyDB change, volume-engine upgrade, or backup creation was performed.

### Home1/YVR rollout, 2026-09-26

The owner subsequently requested the Home1 update, continuing the instruction
not to create local S3 backups. Preflight found five ready nodes/managers on
1.11.3 and 106 V1 volumes: 55 attached/healthy, three attached/degraded,
47 detached/unknown, and one detached/faulted. The faulted volume is the
existing production S3 PVC; its only remaining failed replica is on `srv2`'s
`longhorn-0` disk, with approximately 2 GiB available. The degraded consumers
are a Che workspace, the photos ML cache, and `pgdata-psql-main-1`.

The [upstream upgrade guidance](https://longhorn.io/docs/1.12.1/deploy/upgrade/)
advises avoiding upgrades with faulted volumes because failed replicas can be
deleted. The remaining S3 replica is active, matches the retained 1.11.3 volume
image, and has `lastHealthyAt` set. The pinned
[1.12.1 volume controller](https://github.com/longhorn/longhorn-manager/blob/v1.12.1/controller/volume_controller.go)
retains such a failed replica when no other replica is safe to use. Check that
replica explicitly after reconciliation; this is not evidence of recoverability.
Keep automatic engine upgrades disabled and do not salvage, delete, or retry
the S3 volume as part of this controller update.

Helm lint and rendering with Home1's live injected values passed; admission
dry-run accepted all non-hook resources. No backing images or V2 volumes were
present. The local desired backup URL uses the distinct `home1/` prefix to
avoid collision with `peer-dc1`, matching DC1's earlier fix. The existing local
target was unavailable and the DC1 peer available; no backup is requested.

Home1 retained an `OnDelete` manager DaemonSet strategy owned by an older
Argo CD action. The upstream chart's default specifies `rollingUpdate` but
omits `type`, so reconciliation did not replace the old pods. The
[upstream post-upgrade hook](https://github.com/longhorn/longhorn-manager/blob/v1.12.1/app/post_upgrade.go)
only waits for replacement. This chart now explicitly owns `type: RollingUpdate`
and retains the upstream `maxUnavailable: 100%` default. This also makes the
strategy explicit for DC1; only Home1 is synced for this rollout.

#### Home1 rollout result, 2026-09-27

Argo CD application `core-home1-talos-prod-storage-base` reconciled revision
`62b313af9851bbe6aa7a40b0ae9e6a1d64b922ea` and completed its post-upgrade hook;
the final state is `Synced`, `Healthy`, and `Succeeded`. All five managers, the
driver deployer, UI, CSI deployments and node plugin run 1.12.1 and are ready.
The 1.12.1 engine image is ready on all five nodes. Existing volumes retain
their 1.11.3 engine image; automatic engine upgrade limit remains `0`.

After the update, 58 volumes were attached and healthy, 47 detached and unknown,
and one detached and faulted. The faulted volume is the existing production S3
PVC. Its failed replica on `srv2` remains present and stopped, with the same
1.11.3 image and original failure timestamps. This confirms the upgrade did
not delete that replica; it does not recover or validate S3 data. The three
previously degraded volumes became healthy. The four Home1 lab file-browser and
writer pods are ready after restart. No new Longhorn backup resources were
created; no S3 backup or restore was run.

The first manager rollout attempt waited because the prior live DaemonSet had
`OnDelete`. An Argo operation termination then stalled. The single incident
patch setting the DaemonSet strategy to the Git-published `RollingUpdate`
value let the chart's post-upgrade hook replace managers and complete. This
was reconciled through Argo to the same declared strategy. A later Argo
comparison timed out while checking the Longhorn admission Service; after all
five webhook endpoints were ready, the same revision synced successfully. The
GPUStack Kueue webhook also briefly refused admission and recovered before the
successful sync. No admission bypass, pod deletion command, salvage, engine
upgrade, or data-volume mutation was used.

The local `main` branch now matches `origin/main` at this revision. All
pre-existing staged, unstaged and untracked work was restored after rebasing;
it remains outside the committed rollout changes.
