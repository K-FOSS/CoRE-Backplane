# CoRE-Backplane Network/NATPuncher Stack

NATPuncher deploys CoTURN for STUN/TURN connectivity and runs a scheduled UPnP
mapping job where enabled. It is part of the [Network stack](../README.md) and
is owned by the [NATPuncher ApplicationSet](../../Apps/Network/NATPuncher.yaml).

The ApplicationSet injects the site-specific settings. Chart defaults are in
[`values.yaml`](values.yaml), and workload resources are rendered by
[`templates/common.yaml`](templates/common.yaml).

## CoTURN service configuration

The chart exposes the CoTURN Service settings under `coturn.service`:

```yaml
coturn:
  enabled: true
  service:
    type: 'LoadBalancer'
    loadBalancerClass: ''
    annotations: {}
    labels:
      wan-mode: 'public'
```

The [NATPuncher ApplicationSet](../../Apps/Network/NATPuncher.yaml) overrides
these generic defaults with the YXL PureLB class, public address, DNS names,
and dashboard labels. Keep site-specific load-balancer annotations and labels
in that ApplicationSet rather than in the chart defaults. `loadBalancerClass`
selects the Kubernetes load-balancer implementation; leave it empty when the
cluster's default implementation should be used. See the Kubernetes
[Service documentation](https://kubernetes.io/docs/concepts/services-networking/service/)
for the supported Service fields.

## YXL XB7 UPnP controller

The YXL (`core-dc1-talos-prod`) deployment runs one replica of the
`CoRE-NetworkLab/Controllers/XB7Controller` component,
which monitors the Rogers/Shaw XB7 WebUI and restores UPnP only when the
gateway reports it disabled. It preserves the gateway's existing advertisement
period, TTL and Zero Config settings, and verifies the change after writing.
The controller is disabled on YVR.

The YXL ApplicationSet injects `MODEM_URI` as
`https://<path:CORE0_SITE1/data/Network/Public/YVR#PublicHostname>:8181` using
the Lovely Vault replacer. An ExternalSecret populates the `xb7-admin` Secret
from the CoreVault `Network/NATPuncher/yvr/home1/Modem` record, mapping its
`Username` and `Password` properties to the keys consumed by the controller;
credentials are not stored in Git. The image repository is injected from
`Network/NATPuncher/Modem#Repository` through the Vault replacer, and the image
is pinned to the latest tracing-enabled controller commit. When enabled, the
controller exports OTLP HTTP/protobuf traces and logs to the cluster-local
`core-collectors-alloy-otlp` Service on port `4318`.
Metrics are enabled on TCP `9090` and scraped by the generated `PodMonitor`
every 30 seconds. The generated Cilium policy permits metrics only from the
cluster-local `core-collectors-alloy-metrics` Alloy Pods and keeps TCP `8080`
available for health and webhook requests; Cilium enforces this policy on the
target cluster. Its egress rules permit cluster DNS, OTLP HTTP on port `4318`,
and only the Vault-injected `targetModems` hostname and port (`8181` for the
YVR modem).
Review the controller's deployment and security notes before changing its image
or modem access policy.

CoTURN's `portRange.min` and `portRange.max` are inclusive. YVR currently uses
the 50-port relay range `15000–15049`; the ApplicationSet also publishes that
range through UPnP for the configured target and both TCP and UDP protocols.
The AVoIP RTPEngine media range is published separately as UDP
`11000–11279` to the KubeVIP VLAN 150 address `10.0.0.39`; keep the inclusive
UPnP end aligned with the AVoIP chart's exclusive `max` of `11280` in the
[Business ApplicationSet](../../Apps/Business/AVoIP.yaml).

The YVR LiveKit KubeVIP address `10.0.0.43` is also published through UPnP
for TCP `7881` and UDP `7882`, matching the live LiveKit media Service. CoTURN
uses the KubeVIP VLAN 150 address `10.0.0.46`; NATPuncher must keep that VIP's
TCP and UDP `3478` UPnP mappings aligned with the CoTURN Service. The KubeVIP
agent's VLAN 150 UPnP attachment and service forwarding behavior are described
in the [Network Base runbook](../Base/README.md#values-and-generated-resources).
See also KubeVIP's [Service UPnP configuration](https://kube-vip.io/docs/usage/kubernetes-services/#using-upnp-to-expose-a-service-to-the-outside-world).
DC1 leaves `portRange` unset and uses the chart default of `15000–16000`.

## UPnP mappings

When `UPNP.enabled` is true, the `upnp` controller runs a Kubernetes CronJob
every 30 minutes. It uses `upnpc` from the
[`kristianfjones/upnp:jobs` image](https://hub.docker.com/r/kristianfjones/upnp)
to list existing IGD mappings and submit each entry in `UPNP.ports` with its
interface, target, ports, protocol and lease duration. Existing single-port
entries use `internalPort` and `externalPort`. A range entry uses inclusive
`internal.start`/`internal.end` and `external.start`/`external.end` fields:

```yaml
UPNP:
  ports:
    - target: '10.0.0.42'
      internal:
        start: 5000
        end: 5050
      external:
        start: 5000
        end: 5000
      protocol: TCP
      duration: 8600
```

The example maps matching internal and external ports from 5000 through 5050;
an external range with one port is treated as the base of a same-length mapping
range. For a translated range, provide equally sized internal and external
ranges. The job requests or renews router mappings; it does not configure
Kubernetes Services or prove that the router accepted the mappings or forwards
traffic externally.

The source and build documentation are in the publicly accessible DC1 Forgejo
[`CoRE/Core-Docker` repository](https://forge.core-dc1-talos-prod.dc1.yxl.writemy.codes/CoRE/Core-Docker).
Follow its UPNP image instructions for the Docker context, dependencies, build
arguments, tags and publishing. This chart currently uses
`kristianfjones/upnp:jobs` without an image digest or a build workflow in this
repository. Verify the published image and source revision in Forgejo before
releasing a replacement. Forgejo is publicly accessible, while account
registration is restricted.

The [fleet ApplicationSet](../../Apps/Network/NATPuncher.yaml) currently
disables UPnP on `core-dc1-talos-prod` and enables it on
`core-home1-talos-prod`. It injects the active port list and SR-IOV interface;
the values in [`values.yaml`](values.yaml) are chart fallbacks, not the
authoritative site configuration.

For the enabled site, verify the interface can reach the router at Layer 2,
the SR-IOV resource is available, and router policy permits the mappings.
Inspect CronJob and Job events and logs, then test each mapping from outside
the routed network. When updating the image, record its source revision, build
inputs, immutable digest and runtime compatibility in the Forgejo build docs,
then pin the deployment to that artifact. Keep the chart command and `upnpc`
flags compatible with the image.

## CoTURN

CoTURN provides STUN/TURN and uses REST/shared-secret authentication. The
`natpuncher-turn-auth` Secret is generated by External Secrets and injected at
startup; its value is not stored in Git or the ConfigMap. TURN clients derive
time-limited credentials using CoTURN's
[REST API authentication format](https://github.com/coturn/coturn/blob/master/README.turnserver).
The workload uses the upstream [CoTURN 4.18.0-r0 container release](https://github.com/coturn/coturn/releases/tag/docker/4.18.0-r0),
pinned by digest to the multi-architecture Docker Hub image. CoTURN 4.17 made
DTLS listeners opt-in; this configuration explicitly enables the TLS listener
with `tls-listening-port` and does not depend on the DTLS default.

CoTURN connects to the site-local Dragonfly Service ClusterIP and uses the
public Dragonfly hostname as TLS SNI. Update `dragonflyAddress` in the
[ApplicationSet](../../Apps/Network/NATPuncher.yaml) if that Service is
recreated with a different ClusterIP.

CoTURN request logging is disabled with `no-stdout-log` and a `/dev/null` log
target. The [CoTURN server configuration reference](https://github.com/coturn/coturn/blob/master/examples/etc/turnserver.conf)
documents these logging options; use metrics and allocation checks when
troubleshooting instead of relying on request logs.

The CoTURN pod is watched by [Stakater Reloader](https://github.com/stakater/Reloader)
for its generated configuration ConfigMap, `dragonfly-core-password`, and
`natpuncher-turn-auth`; changes to those resources trigger a rolling restart.
The chart does not include the configuration hash in the pod template, so
Reloader is the sole configuration-change restart mechanism.

The generated `natpuncher-turn-auth` Secret is published to CoreVault using
the [External Secrets Operator PushSecret](https://external-secrets.io/latest/api/pushsecret/)
at `Network/NATPuncher/<region>/<datacenter>/<cluster>/TurnAuth`, under
`Password`. Consumers on other clusters should read that path through an
ExternalSecret. Do not copy the Kubernetes Secret or store its value in Git.

Validate STUN discovery and authenticated TURN allocations from outside the
cluster. Test UDP and TCP/TLS separately, and monitor allocation failures,
bandwidth, port exhaustion and authentication errors.

Do not enable anonymous relay, expose management interfaces, or use weak static
credentials.
