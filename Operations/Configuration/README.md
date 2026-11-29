# Configuration deployment

This deployment installs Stakater Reloader through Helm. It is owned by
`Apps/Operations/Configurations.yaml`, which selects the `core-dc1-talos-prod`
and `core-home1-talos-prod` infrastructure clusters. The ApplicationSet injects
each cluster's identity and in-cluster Kubernetes API endpoint before Lovely
renders the chart. See the upstream [Reloader chart README](https://github.com/stakater/Reloader/tree/master/deployments/kubernetes/chart/reloader)
and [Reloader usage documentation](https://github.com/stakater/Reloader#how-to-use-reloader).

Reloader restarts workloads when referenced ConfigMaps or Secrets change.
Confirm annotation/auto-discovery scope, RBAC and namespace selection before
enabling broader matching. A secret rotation can otherwise trigger many
simultaneous restarts.

The pinned chart enables its native `PodMonitor`, which scrapes the Reloader
metrics endpoint on port `9090` every 30 seconds. The
[`Reloader` Grafana dashboard](templates/ReloaderDashboard.yaml) shows reload
successes, failures, attempt rate and scrape status in the `Infrastructure`
folder. The dashboard syncer scopes its Prometheus queries to the source
cluster. Reloader's per-namespace counter remains disabled to avoid its
documented high cardinality. See the upstream [Reloader monitoring
guide](https://docs.stakater.com/reloader/1.4/how-to-guides/monitor-reloader.html)
and [chart documentation](https://github.com/stakater/Reloader/tree/master/deployments/kubernetes/chart/reloader).

After changes, update a non-critical referenced object and verify that only the
intended workload rolls and remains available.
