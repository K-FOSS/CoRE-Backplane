# CoRE-Backplane Operations/Devices Stack

This Lovely deployment installs optional hardware/device integrations and is
owned by the [Operations/Devices ApplicationSet](../../Apps/Operations/Devices.yaml).

## Projects and services

| Project or service | Deployed version | Upstream documentation | Versioned source |
| --- | --- | --- | --- |
| CPU DRA driver | Chart/application `0.3.1`; image `v0.3.1@sha256:2f9e2ee2ef932471b7b611ee875e8ad6851508eb1591881ceb870e3ae3b0d861`; chart digest `sha256:4bd9830401fb50df1e7be11574a64532469ce4788712bf1583127aae1f94027d` | [CPU DRA user documentation](https://dra-driver-cpu.sigs.k8s.io/docs/user/) | [`dra-driver-cpu` v0.3.1 Helm chart](https://github.com/kubernetes-sigs/dra-driver-cpu/tree/v0.3.1/deployment/helm/dra-driver-cpu) |
| SR-IOV DRA driver | Chart `0.0.0-5125c9d`; image `5125c9d@sha256:719cc5763341243558194feafb2cfe755279dc8c930ece981bc6e4af5f8dc7ca`; chart digest `sha256:f2014a852030af6b3b6454a2d7db0de512f8069592433f6874e1ff6c4224503b` | [SR-IOV DRA policy and MULTUS mode guide](https://github.com/k8snetworkplumbingwg/dra-driver-sriov/blob/5125c9dea8853cc0fad300f845b3e6c5a1000a67/README.md) | [`dra-driver-sriov` Helm chart at `5125c9d`](https://github.com/k8snetworkplumbingwg/dra-driver-sriov/tree/5125c9dea8853cc0fad300f845b3e6c5a1000a67/deployments/helm/dra-driver-sriov) |
| NVIDIA device plugin | Chart/application `0.20.2` | [NVIDIA device plugin v0.20.2 documentation](https://github.com/NVIDIA/k8s-device-plugin/blob/v0.20.2/README.md) | [`k8s-device-plugin` v0.20.2](https://github.com/NVIDIA/k8s-device-plugin/tree/v0.20.2) |
| NVIDIA DRA driver for GPUs | Chart/application `25.8.1` | [NVIDIA DRA driver v25.8.1 release](https://github.com/kubernetes-sigs/dra-driver-nvidia-gpu/releases/tag/v25.8.1) | [`dra-driver-nvidia-gpu` v25.8.1 Helm chart](https://github.com/kubernetes-sigs/dra-driver-nvidia-gpu/tree/v25.8.1/deployments/helm/nvidia-dra-driver-gpu) |
| HAMi | Chart/application `2.7.0` | [HAMi documentation](https://project-hami.io/docs/) | [`HAMi` v2.7.0](https://github.com/Project-HAMi/HAMi/tree/v2.7.0) |
| AMD GPU device plugin | Chart `0.20.0`; application `1.31.0.7` | [AMD GPU device-plugin documentation](https://instinct.docs.amd.com/projects/k8s-device-plugin/en/latest/) | [`k8s-device-plugin` v1.31.0.7 Helm chart](https://github.com/ROCm/k8s-device-plugin/tree/v1.31.0.7/helm) |
| Intel GPU device plugin | Chart/application `0.34.0` | [Intel GPU device-plugin v0.34.0 documentation](https://github.com/intel/intel-device-plugins-for-kubernetes/blob/v0.34.0/cmd/gpu_plugin/README.md) | [`gpu_plugin` v0.34.0 source](https://github.com/intel/intel-device-plugins-for-kubernetes/tree/v0.34.0/cmd/gpu_plugin) |
| Intel device-plugins operator | Chart `0.34.1-helm.0`; application `0.34.0` | [Intel device-plugin operator v0.34.0 documentation](https://github.com/intel/intel-device-plugins-for-kubernetes/blob/v0.34.0/cmd/operator/README.md) | [`operator` v0.34.0 source](https://github.com/intel/intel-device-plugins-for-kubernetes/tree/v0.34.0/cmd/operator) |
| Node Feature Discovery | Chart/application `0.18.3` | [Node Feature Discovery v0.18 documentation](https://release-0-18--kubernetes-sigs-nfd.netlify.app/) | [`node-feature-discovery` v0.18.3](https://github.com/kubernetes-sigs/node-feature-discovery/tree/v0.18.3) |
| Kepler operator | Chart/application `0.24.0` | [Kepler documentation](https://sustainable-computing.io/) | [`kepler-operator` v0.24.0](https://github.com/sustainable-computing-io/kepler-operator/tree/v0.24.0) |

Versions above are the exact constraints in [`Chart.yaml`](Chart.yaml), checked
against the locally resolved charts. Image digests are shown where this stack
overrides the chart image with a digest pin; the remaining image versions and
pull policy come from their pinned upstream charts.

Supported components include NVIDIA device plugin and DRA driver, HAMi,
AMD/Intel GPU plugins, Intel device-plugin operator, Node Feature Discovery and
Kepler. The ApplicationSet also injects Kustomize patches.

GPU/device plugins often require host devices, privileged access, runtime
classes, labels and vendor drivers. Enable only hardware present in the target
cluster. Validate node discovery, allocatable resources, scheduling, device
isolation and workload teardown. Driver/plugin upgrades can strand workloads
or require node reboot.

## CPU DRA for KubeVirt

DC1 enables the upstream [CPU DRA driver v0.3.1 Helm chart](https://github.com/kubernetes-sigs/dra-driver-cpu/tree/v0.3.1/deployment/helm/dra-driver-cpu)
through the [device ApplicationSet](../../Apps/Operations/Devices.yaml). Its OCI
chart digest is `sha256:4bd9830401fb50df1e7be11574a64532469ce4788712bf1583127aae1f94027d`.
The chart creates the node DaemonSet, RBAC, and `dra.cpu` DeviceClass in
`kube-system`. It uses grouped CPU devices by NUMA node. The driver image uses
the released `v0.3.1` tag pinned to the multi-platform manifest digest
`sha256:2f9e2ee2ef932471b7b611ee875e8ad6851508eb1591881ceb870e3ae3b0d861`.
The chart leaves `reservedCPUs` unset. DC1 kubelets currently reserve only
`50m` of CPU for system use, which cannot be represented as a whole-CPU DRA
reservation. Set matching whole-CPU kubelet and driver reservations in a
separate node configuration change before assigning most host CPUs to VMs.

The [CPU DRA installation guide](https://dra-driver-cpu.sigs.k8s.io/docs/user/installation/)
requires cgroup v2, CDI and NRI support, and `cpuManagerPolicy: none`. DC1's
three live kubelets reported `none` and their nodes run containerd 2.3.x when
this change was prepared. Check those prerequisites again before reconciling.
Home1 and K3s leave the driver disabled. The [KubeVirt owner](../VirtualMachines/README.md)
enables `CPUsWithDRA` only on DC1 after the device ApplicationSet's earlier
sync wave. KubeVirt creates CPU claims for VMs with
`dedicatedCPUPlacement: true`; ordinary VM CPU requests continue through the
existing scheduler path.

After reconciliation, confirm the CPU driver DaemonSet is ready on all DC1
nodes, `dra.cpu` exists, its ResourceSlices advertise the intended CPU groups,
and a dedicated CPU test VM receives an allocated claim and pinned CPUs.
KubeVirt v1.10 does not live migrate VMs using CPU DRA. To roll back, stop
CPU DRA VMs, disable `CPUsWithDRA`, then remove the CPU DRA driver after its
claims are released. Keep the kubelet CPUManager policy at `none` unless a
separate, reviewed static-policy migration is intended.

## SR-IOV DRA migration

This stack owns the opt-in SR-IOV DRA policy renderer in
[`templates/SriovDraPolicy.yaml`](templates/SriovDraPolicy.yaml). It is disabled
by default. Each `devices.sriovDra.pools` entry requires a name, a Multus NAD
resource name, an explicit node selector, and hardware resource filters. It
renders `DeviceAttributes` and `SriovResourcePolicy` in this Application's
destination namespace (`kube-system`). The driver must watch `kube-system` and
install its CRDs before enabling the policy. See the upstream
[SR-IOV DRA driver policy and MULTUS mode guide](https://github.com/k8snetworkplumbingwg/dra-driver-sriov/blob/main/README.md).

DC1 enables the upstream controller, kubelet plugin, CRDs, and DeviceClass
through the pinned [SR-IOV DRA Helm chart at commit `5125c9d`](https://github.com/k8snetworkplumbingwg/dra-driver-sriov/tree/5125c9dea8853cc0fad300f845b3e6c5a1000a67/deployments/helm/dra-driver-sriov).
The chart version is `0.0.0-5125c9d` and its OCI digest is
`sha256:f2014a852030af6b3b6454a2d7db0de512f8069592433f6874e1ff6c4224503b`.
The driver image is pinned to
`sha256:719cc5763341243558194feafb2cfe755279dc8c930ece981bc6e4af5f8dc7ca`.
The kubelet plugin runs in `MULTUS` mode; its SR-IOV CNI installer is disabled
because Network/Base already installs that binary. Home1 and K3s leave the
driver disabled.

DC1 currently configures no DRA policy pools, so this installation advertises
no VFs. Before adding a pool, verify Talos CDI support and inventory an
exclusive canary VF set that the device plugin does not advertise. The
[migration plan](../../Network/Base/SRIOV_DRA_MIGRATION.md) records pool
ownership and rollback requirements. The device plugin remains the production
allocator for Tunnelers. Verify the controller and kubelet plugin rollout,
`DeviceClass`, CRDs, and absence of advertised VFs in DRA ResourceSlices
before adding any policies.
To roll back this installation, disable `devices.sriovDra` on DC1; do not
remove the CRDs until claims and policies have been removed.
