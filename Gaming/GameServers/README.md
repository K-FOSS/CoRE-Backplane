# CoRE-Backplane Gaming/GameServers Stack

This stack creates two fresh Minecraft worlds and one shared Velocity 4.3.1 proxy in
`core-prod`. It is owned by [`Apps/Business/Gaming.yaml`](../../Apps/Business/Gaming.yaml).

The ApplicationSet uses a matrix generator. Its `prod` row selects clusters
with `resolvemy.host/env=prod`, deploys both worlds in `core-prod`, and uses
the production hostnames. Its `lab` row selects the repository's lab/testing
clusters with `resolvemy.host/env=testing`, deploys only Survival in
`core-testing`, and uses `mc.lab.mylogin.space`. The enabled-world and
hostname map is passed to Helm through `LOVELY_HELM_MERGE`; disabled chart
dependencies are omitted entirely.

## Components and traffic flow

Velocity is the only Minecraft proxy. It performs Java authentication, modern
Velocity forwarding, hostname selection, and hosts Geyser/Floodgate for
Bedrock. Java is `MainGW TCPRoute :25565 -> Velocity :25565`; Envoy emits
PROXY v2 and Velocity accepts it. Bedrock is `MainGW UDPRoute :19132 ->
Velocity/Geyser :19132`.

Both production sites expose the same local proxy route. K8GB publishes
`mslb.gslb.mylogin.space` from the two `minecraft-java` TCPRoutes with
failover and YVR (`home1`) as the primary geotag. YXL's proxy is a regional
edge, not a second proxy hop: its Velocity backend entries point directly to
the YVR Survival/Create Services. The cross-cluster Service DNS suffix must
remain reachable from YXL; verify site-to-site DNS and routing before
enabling the production records. The public game hostnames remain explicit
route hostnames; the K8GB name is the cross-site load-balancing endpoint.

`mc-router` is used only as the Java wake/router front: it discovers annotated
Services, scales the matching world StatefulSet, and forwards the connection
to the always-on Velocity proxy. Velocity remains the only component that
authenticates players and selects the destination. Its TCP-only design means
Bedrock remains direct to Geyser. Gate does not provide Velocity authentication
or Geyser integration. Kuvel labels are retained for future pod discovery.

Upstream references: [Velocity](https://papermc.io/software/velocity),
[Geyser Velocity setup](https://geysermc.org/wiki/geyser/setup/?host=velocity),
[Floodgate](https://geysermc.org/wiki/floodgate/),
[itzg Minecraft chart](https://github.com/itzg/minecraft-server-charts),
[itzg Minecraft proxy image](https://hub.docker.com/r/itzg/mc-proxy),
[itzg Minecraft server image](https://hub.docker.com/r/itzg/minecraft-server),
[itzg backup image](https://hub.docker.com/r/itzg/mc-backup),
[mc-router](https://github.com/itzg/mc-router),
[VelocityLimboHandler](https://github.com/AkselGlyholt/velocity-limbo-handler),
[K8GB](https://www.k8gb.io/latest/resource_ref/),
[Kuvel](https://github.com/AzisabaNet/Kuvel), and
[Envoy Gateway BackendTrafficPolicy](https://gateway.envoyproxy.io/v1.10/api/extension_types/).

## Worlds and credentials

`survival` is a fresh Paper 26.3 world at `mc.mylogin.space`. `create` is a
fresh Forge 1.20.1 Create Perfect World installation at
`createmc.mylogin.space`. Their PVCs are independent and no old claim is
referenced. Bedrock is deliberately routed only to Survival; Create's modded
content is not assumed to work with Bedrock.

The proxy uses the current itzg Java 25 image and Velocity 4.3.1. The stack
uses the current Minecraft chart `5.3.1`, proxy chart `3.10.0`, and mc-router
chart `1.5.0`. Geyser and Floodgate intentionally use the upstream `latest`
download endpoints so a new Bedrock protocol build is picked up when the
proxy starts; this is an explicit choice to follow current releases rather
than preserve old-stack reproducibility. The Create
server remains Forge 1.20.1 and uses the Java 17 image required by that
modpack line. Velocity's compatibility documentation requires a forwarding
bridge for this Forge range; the current Ambassador
Velocity plugin is included for that purpose. The modpack must be smoke-tested
with the selected Create Perfect World file before deployment; a CurseForge
page URL alone does not prove that every pack revision accepts proxy
forwarding.

Vault/External Secrets must provide the Velocity forwarding secret and
CurseForge token. RCON, restic, DiscordSRV token/webhook credentials, Discord
chat/console channel IDs, and the restricted operator role ID remain required
deployment inputs and are not invented here.

The world charts enable `itzg/mc-backup` restic backups every six hours with
30-day retention. Verify the repository and password Secret mapping against
the site's backup registry before deployment.

## Idle, wake, and restart behavior

`mc-router` watches the two annotated world Services, scales their StatefulSets
from zero to one on a Java connection, and scales each back to zero after its
own idle period (`30m` Survival, `60m` Create). Its status-request timer reset
is disabled, so list pings and scanners do not extend the idle window. The
world chart's termination grace period and `mc-backup` termination hook allow a
clean save before scale-down. Argo's rendered StatefulSets intentionally omit
`spec.replicas` while `autoscaled` is enabled, so Argo does not own the runtime
scale value. mc-router does not expose a separate, documented "status pings
never wake" switch; therefore the timer behavior is implemented, but scanner
non-wake behavior still requires an acceptance test against the deployed
mc-router build.

The always-on proxy has a lightweight `limbo` server. The current
VelocityLimboHandler keeps Java players in a per-destination queue during
backend restarts and transfers them back after readiness checks, without
falling Create players into Survival. mc-router's Java wake hold is enabled;
Create startup may still exceed the configured ten-minute wait and then the
player receives a visible disconnect and must reconnect.

The YXL regional proxy is intentionally configured with direct YVR world
Service backends rather than a Velocity-to-Velocity chain. This preserves one
authentication/proxy layer, but the current stack cannot wake a zero-replica
YVR world from YXL because mc-router's scale-up controller is cluster-local.
Consequently, K8GB failover to YXL is complete only while the YVR worlds are
already running; cold joins after YVR scale-down require the YVR path or an
explicit cross-cluster wake controller. This is an explicit unmet requirement,
not claimed transparent failover.

Bedrock is a known separate limitation: mc-router is TCP-only, so a UDP join
cannot wake a zero-replica world or enter the Java limbo queue. Bedrock players
must reconnect after an operator starts Survival; no Create Bedrock route is
defined. This was not hidden behind ordinary UDP proxying.

The requested cold-join, simultaneous-join, idle, restart, crash, failed-start,
Java, and Bedrock tests require a live cluster and game clients. They were not
run here; Helm lint/render and route/policy inspection passed. Do not treat
this stack as acceptance-tested until those scenarios are exercised, including
the explicit Bedrock reconnect and scanner non-wake cases above.

## Unmet requirement: Bedrock PROXY protocol

Envoy Gateway v1.10 supports `BackendTrafficPolicy.spec.proxyProtocol` for the
TCP route, so Java client addresses are forwarded as PROXY v2. Its v1.10 API
documentation explicitly states that PROXY protocol is unavailable on the UDP
path; a UDPRoute cannot emit a PROXY v2 datagram to Geyser. This stack does not
silently substitute ordinary UDP proxying and does not claim genuine Bedrock
client-IP reporting is complete.

The concrete MainGW-compatible path for review is an Envoy Gateway feature or
supported extension that adds UDP PROXY v2 emission, followed by a packet-level
test against Geyser. Until then, Bedrock cold joins cannot wake a zero-replica
world through this Java-only mc-router path and must reconnect after an
operator-started world; this is a visible limitation, not an invisible
failover. The NetworkPolicy restricts both ports to MainGW Envoy pods; it is
not a substitute for UDP PROXY protocol.
