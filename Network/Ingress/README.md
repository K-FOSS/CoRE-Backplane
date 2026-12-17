# CoRE-Backplane Network/Ingress Stack

This chart defines CoRE's shared ingress layer using Envoy Gateway and Gateway
API resources. It is owned by the [Ingress ApplicationSet](../../Apps/Network/Ingress.yaml)
and sits within the [Network stack](../README.md). The Envoy Gateway
controller itself is enabled through [Network Base](../Base/README.md).

## Components

- GatewayClass and shared Gateway resources.
- EnvoyProxy and BackendTrafficPolicy configuration.
- HTTP routes and HTTPS redirects for `mylogin.space` and `writemy.codes`, including their wildcard subdomains.
- Authentik forward-auth/security policy.
- Specialized Home Assistant and UniFi integration.
- Backend and certificate reference grants.
- Envoy proxy tracing to the cluster-local Alloy OTLP/gRPC Service.

## Backend authentication

Each entry under `routes` in [`values.yaml`](values.yaml) may set
`forwardAuth: true`. The chart then creates an Envoy Gateway
[`SecurityPolicy`](https://gateway.envoyproxy.io/latest/api/gateway_api/extension_types/securitypolicy/)
targeting that route, and an Authentik Terraform
[`Workspace`](https://registry.terraform.io/providers/goauthentik/authentik/latest/docs)
that creates the matching `forward_single` proxy application. The proxy
external host is derived from the first backend hostname, while Envoy calls
the shared Authentik outpost in `core-prod`.

Disable the field before removing a protected backend so the generated policy
and Authentik Workspace are reconciled together.

The Home Assistant backend uses this Authentik forward-auth path for its OIDC
login session and sets a route-level `Content-Security-Policy` allowing the
application to be embedded by `https://office.mylogin.space`. The iframe
allowance is scoped to that hostname; it does not disable the authentication
policy or permit arbitrary framing.

`backends` entries define Envoy Gateway `Backend` resources independently of
`routes`. A route can omit `backendRefs` to create a filter-only HTTPRoute, for
example the HTTP-to-HTTPS redirect, which is configured in `values.yaml` with
an HTTP listener `parentRefs` entry. Routes may provide a `filters` list
containing any Gateway API HTTPRoute filter supported by the installed Envoy
Gateway version. The values are copied to the route rule as-is, so validate
filter compatibility and ordering against the [Gateway API HTTPRoute filter
documentation](https://gateway-api.sigs.k8s.io/api-types/httproute/#filters).

## Anubis route integration

The chart runs Anubis in subrequest mode. Add
`mylogin.space/filter: anubis` to any HTTPRoute to preserve that route's
existing backendRefs while having Envoy call Anubis before forwarding each
request. The label-selected `anubis-route-filter` EnvoyExtensionPolicy sends a
check with the client IP, original URI, method, host, scheme, user agent and
cookies. It allows Anubis 200 responses, redirects 401 challenge responses to
the Anubis challenge UI, denies 403 responses, and returns 503 if the callout
fails or returns an unexpected status. Challenge UI and API traffic under
`/.within.website` goes directly to Anubis through a dedicated HTTPRoute.

Envoy Gateway Lua and extension backend support must be enabled in Network
Base for this callout. The Gateway Service uses `externalTrafficPolicy: Local`
to preserve the client address at Envoy. Anubis challenge state uses the local
Dragonfly Redis-compatible store on database 94; the signing key is generated
once and held in an ExternalSecret-managed Kubernetes Secret.
The Forgejo chart-generated route and its global and K8GB routes carry this
label so requests are checked before reaching Forgejo.

For routes in namespaces other than the ingress release namespace, add each
namespace to `anubis.routeNamespaces`. The chart creates a `ReferenceGrant` in
each listed namespace so Envoy Gateway can apply the Anubis and rate-limit
selectors there. The initial Forgejo routes share the `core-prod` ingress
namespace, so they need no grant. Add other route namespaces there once they
contain selected routes.

This uses Envoy Gateway's Lua extension backend as the fleet-wide alternative
to the existing Authentik per-route SecurityPolicy and Terraform Workspace.
Like Authentik forward auth, the policy checks each request before it reaches
the application; unlike a traditional auth decision, Anubis can return a
browser challenge and continue the original request after the challenge passes.
For ordinary identity authentication, keep using `forwardAuth: true` and the
existing Authentik integration.

Global rate limiting is configured through Envoy Gateway's Redis rate-limit
service and uses site-local Dragonfly with the dedicated key prefix
`core:envoy-ratelimit:` in its default database. Routes labeled
`mylogin.space/rate-limit: standard` receive an enforced limit of 600 requests
per client IP per minute per route. The Forgejo global and K8GB routes use this
label alongside the Anubis selector. Requests over the limit receive HTTP 429.
Each route has its own bucket, and counters are per-site, so traffic split
across routes or sites has independent limits.

| Label | Meaning |
| --- | --- |
| `resolvemy.host/gw` | Gateway name. |
| `resolvemy.host/gw-ns` | Gateway namespace. |
| `resolvemy.host/security` | Exposure/authentication mode. |
| `mylogin.space/rate-limit: standard` | Applies the shared per-client Envoy rate limit. |
| `mylogin.space/filter: anubis` | Opts a route into Anubis subrequest checks. |

Dependencies include Gateway API/Envoy Gateway, Cilium and LoadBalancer
addresses, cert-manager, DNS/ExternalDNS and Authentik.

The shared [EnvoyProxy](templates/EnvoyProxy.yaml) uses `Endpoint` routing so
Envoy sends requests to ready Service endpoints. The generated LoadBalancer
Service uses `externalTrafficPolicy: Local` to preserve the original client
address for Anubis and client IP rate limits. The [Ingress ApplicationSet](../../Apps/Network/Ingress.yaml)
sets three replicas in DC1 and six in Home1. Keep the Service's client-IP
affinity and check source-address behavior when changing the external traffic
policy. Envoy Gateway documents the supported [`Endpoint` routing type](https://gateway.envoyproxy.io/v1.10/api/extension_types/#routingtype).
After reconciliation, compare the EnvoyProxy spec, generated Service, ready
replicas, endpoint health, request latency, and 5xx rates at both sites.

The shared EnvoyProxy samples 10% of proxy requests by default and exports
traces over OTLP/gRPC to the cluster-local `core-collectors-alloy-otlp` Service
in `core-prod`. The same service name is present in each Talos production
cluster, so the configuration targets the local Alloy instance; Alloy then
forwards traces to the configured Tempo backend. The Authentik HTTPRoutes use a
route-level policy to raise their sampling fraction to 100%. See the
[Envoy Gateway proxy tracing documentation](https://gateway.envoyproxy.io/docs/tasks/observability/proxy-trace/)
and [Grafana Alloy OTLP exporter documentation](https://grafana.com/docs/alloy/latest/reference/components/otelcol/otelcol.exporter.otlp/)
for the upstream behavior.

The shared Gateway and Envoy TLS origination prefer the hybrid
`X25519MLKEM768` curve, with `X25519` and `P-256` fallbacks. The shared curve list is configured in
[`values.yaml`](values.yaml) and is applied to both the downstream
`ClientTrafficPolicy` and `EnvoyProxy.spec.backendTLS`. This uses Envoy Gateway's
[`ClientTrafficPolicy` TLS settings](https://gateway.envoyproxy.io/latest/api/extension_types/)
and [backend TLS settings](https://gateway.envoyproxy.io/v1.10/tasks/security/backend-tls/),
as well as Envoy's [TLS settings](https://www.envoyproxy.io/docs/envoy/v1.40.2/intro/arch_overview/security/ssl).
Cipher-suite and signature-algorithm restrictions are intentionally left at
the Envoy defaults for client compatibility.
TLS 1.0 and 1.1 are disabled by the TLS 1.2 minimum. Both stateful and
stateless TLS session resumption are enabled; resumption may fail after load
balancing to a different Envoy replica because their in-memory caches and
ticket keys are not shared.

Client HTTP/3 is enabled by the shared [`ClientTrafficPolicy`](templates/EnvoyTraffic.yaml)
and its QUIC listener tuning is applied by [`EnvoyPatchPolicy`](templates/EnvoyPatch.yaml).
The YVR/KubeVIP deployment uses smaller flow-control and buffer values for its
20 Mbit/s WAN path; the VyOS WAN-GW2 shaper remains the authoritative rate cap.
Envoy Gateway's supported HTTP/3 client setting is documented in the
[HTTP/3 task guide](https://gateway.envoyproxy.io/docs/tasks/traffic/http3/).

The shared HTTPS listener uses [Gateway API certificate references](https://gateway-api.sigs.k8s.io/guides/user-guides/tls/)
for every public hostname it terminates. Its certificate list includes the
`accessmyporndownload-default-certificates` Secret declared by
`Network/TLS/Certificates` so the Stash route can serve
`accessmyporn.download`. The Stash ApplicationSet currently deploys only to
`core-home1-talos-prod`; adding the certificate to a shared listener does not
create a route on other clusters.

The shared Gateway exposes dedicated SIP, mail, and IMAP listener sections for
cross-namespace `UDPRoute`, `TCPRoute`, and `TLSRoute` attachments:
`sip-udp`/`sip-tcp` on `5060` and `sips-tls` on `5061`. The SMTP and IMAP
listener definitions are currently commented out pending application route
backends. The TLS listeners use passthrough mode because the attached
`TLSRoute` owns the backend TLS flow; certificates and route backend Services
remain owned by the application charts.

The `sips-no-sni-fallback` [EnvoyPatchPolicy](https://gateway.envoyproxy.io/docs/api/extension_types/#envoypatchpolicy)
removes the generated SNI match from the `sips-tls` filter chain so TLS clients
without SNI can still reach the Kamailio TLS backend. Keep this patch aligned
with the single SIPS TLSRoute and verify its `Accepted` and `Programmed`
conditions after Gateway reconciliation.

Verify Gateway/HTTPRoute `Accepted`, `Programmed` and `ResolvedRefs`, DNS, SNI
and certificate chains, redirects, backend health, and login/logout flows.
Avoid changing shared listeners, policies, DNS and certificates in one
unvalidated rollout.
