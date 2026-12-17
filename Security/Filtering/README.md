# Security Filtering

This chart runs Anubis and its Envoy Gateway integration in each selected
production cluster. The [Filtering ApplicationSet](../../Apps/Security/Filtering.yaml)
installs it in `core-prod`, alongside the cluster's Gateway and Dragonfly
service. The ingress stack must be installed first because this chart uses its
Gateway and Envoy Gateway APIs.

Add `mylogin.space/filter: anubis` to an HTTPRoute to opt it into the Anubis
subrequest check. The Envoy extension policy forwards the request's client IP,
host, URI, method, scheme, user agent and cookies to Anubis. Challenge requests
under `/.within.website` are sent directly to Anubis; the policy sets
`X-Real-IP` for those requests and skips the recursive check callout.

Challenge state is stored in the site's Dragonfly Redis-compatible service in
database 94 by default. The signing key is generated once and retained in a
Kubernetes Secret. The policy selector defaults to all namespaces, so if an
opted-in route is outside `core-prod`, add that route namespace to
`anubis.routeNamespaces` to create the needed `ReferenceGrant`.

The initial Forgejo route and its global and K8GB routes use this selector.
Envoy Gateway's Lua extension backend must be enabled in Network/Base, and
Network/Ingress must provide the `main-gw` Gateway before this chart is
reconciled.

Rate limiting remains owned by Network/Ingress. Routes that also need the
shared Envoy rate limit should carry `mylogin.space/rate-limit: standard`;
this avoids attaching multiple `BackendTrafficPolicy` resources to one route.

For the ownership transfer, sync each generated `*-security-filtering`
Application before syncing its `*-ingress` Application. This lets the new
Application adopt the existing Anubis resources before the ingress chart
removes them from its desired state, avoiding a prune gap.
