# Security Filtering

This chart runs Anubis and its Envoy Gateway integration in each selected
production cluster. The [Filtering ApplicationSet](../../Apps/Security/Filtering.yaml)
installs it in `core-prod`, alongside the cluster's Gateway and Dragonfly
service. The ingress stack must be installed first because this chart uses its
Gateway and Envoy Gateway APIs.

Add `mylogin.space/filter: anubis` to an HTTPRoute to opt it into the default
Anubis subrequest check. `anubis-elevated` and `anubis-strict` select stronger
challenge thresholds for browser-like user agents. These tiers add 10 and 20
request weight respectively: the existing `anubis` label retains difficulty 4,
while the elevated and strict thresholds use difficulties 6 and 8. Non-browser
clients such as Git remain on their normal weight. The Envoy extension policy
forwards the request's client IP, host, URI, method, scheme, user agent and
cookies to Anubis. Challenge requests under `/.within.website` are sent directly
to Anubis; the policy sets `X-Real-IP` for those requests and skips the
recursive check callout. See Anubis's [policy definitions](https://github.com/TecharoHQ/anubis/blob/v1.28.2/docs/docs/admin/policies.mdx)
for request weighting and its [version 1.28.2 default policy](https://github.com/TecharoHQ/anubis/blob/v1.28.2/data/botPolicies.yaml)
for the baseline browser weight and challenge configuration.

Challenge state is stored in the site's Dragonfly Redis-compatible service in
database 94 by default. The signing key is generated once and retained in a
Kubernetes Secret. The policy selector defaults to all namespaces, so if an
opted-in route is outside `core-prod`, add that route namespace to
`anubis.routeNamespaces` to create the needed `ReferenceGrant`.

Forgejo and Media routes use this selector. Media routes are in `core-media`;
the chart grants the policy access to those labeled HTTPRoutes and permits
their exact-host challenge routes to reference the Anubis Service in
`core-prod`. Each opted-in media host gets a more-specific challenge route so
Anubis challenge requests bypass app-specific Authentik policies.
Envoy Gateway's Lua extension backend must be enabled in Network/Base, and
Network/Ingress must provide the `main-gw` Gateway before this chart is
reconciled.

Reconcile this Application before enabling the Media route labels so the
cross-namespace grants are present when Envoy Gateway processes those routes.

Rate limiting remains owned by Network/Ingress. Routes that also need the
shared Envoy rate limit should carry `mylogin.space/rate-limit: standard`;
this avoids attaching multiple `BackendTrafficPolicy` resources to one route.

For the ownership transfer, sync each generated `*-security-filtering`
Application before syncing its `*-ingress` Application. This lets the new
Application adopt the existing Anubis resources before the ingress chart
removes them from its desired state, avoiding a prune gap.
