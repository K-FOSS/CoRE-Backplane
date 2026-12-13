# CoRE-Backplane Operations/TLS Stack

This deployment installs cert-manager and trust-manager and defines
Cloudflare/Vault-backed issuers and credentials. It is owned by
[the TLS ApplicationSet](../../Apps/Security/TLS.yaml). Its cluster generator
currently selects the Talos clusters `core-dc1-talos-prod` and
`core-home1-talos-prod` through the `mylogin.space/tenant` label.

## Ownership, targets and rendering

The ApplicationSet renders this chart into the `cert-manager` namespace on
each selected cluster and injects that cluster's `cluster.kubernetes.io/domain`
label into Helm as `clusterDomain`. The Vault Issuer uses that suffix for the
Cilium global Service DNS name. The chart pins [cert-manager 1.21.3](https://cert-manager.io/docs/releases/release-notes/release-notes-1.21/)
and [trust-manager 0.26.0](https://github.com/cert-manager/trust-manager/releases/tag/v0.26.0)
from the [Jetstack Helm repository](https://charts.jetstack.io/). Exact pins
keep both clusters on the same tested dependency set; do not replace them with
open-ended constraints.

The cert-manager controller and webhook run with two replicas, a rolling
update strategy that keeps one replica available, and a PodDisruptionBudget.
The controller remains leader-elected, so this protects the API and certificate
reconciliation paths during an upgrade without creating competing active
controllers. The cert-manager controller, webhook, cainjector, and trust-manager
Deployments each retain three old ReplicaSets for rollout rollback, configured
through the pinned charts' revision history values in [values.yaml](values.yaml).

ACME propagation checks use only Cloudflare `1.1.1.1`/`1.0.0.1` and Quad9
`9.9.9.9` on port 53 for DNS-01 and HTTP-01. The
[cert-manager DNS-01 configuration](https://cert-manager.io/docs/configuration/acme/dns01/)
documents why `--dns01-recursive-nameservers-only` is required to prevent the
controller from falling back to cluster-local recursive DNS. This does not
change Kubernetes API or Vault service discovery, which still uses cluster DNS.

## Public IP certificate issuance

The dedicated [`letsencrypt-ip-shortlived` ClusterIssuer](templates/IPIssuer.yaml)
uses Let's Encrypt's [`shortlived` profile](https://letsencrypt.org/docs/profiles/),
which permits IP address identifiers and issues certificates valid for 160 hours.
It uses cert-manager's [Gateway API HTTP-01 solver](https://cert-manager.io/docs/configuration/acme/http01/#configuring-the-http-01-gateway-api-solver),
with a temporary `HTTPRoute` attached to the `http` listener of
`core-prod/main-gw`. The [Ingress stack](../../Network/Ingress/README.md)
owns that Gateway. The solver's Service is `ClusterIP`; Envoy routes public
port 80 challenge requests to it. Gateway API support is explicitly enabled
in the [controller values](values.yaml). The existing `kjdev-cluster` issuer
continues to use DNS-01 for domain certificates.

The short-lived issuer also selects Cloudflare DNS-01 for `syncmy.date`, using
the existing `cf-token` Secret, so the Ingress certificate can include that
DNS name with both Gateway IP addresses. The wildcard
`syncmydate-default-certificates` Certificate remains on `kjdev-cluster` as a
separate Gateway certificate; [Network/Time](../../Network/Time/README.md)
uses the merged short-lived IP certificate for Chrony NTS. The [cert-manager ACME solver
selectors](https://cert-manager.io/docs/configuration/acme/#adding-multiple-solver-types)
choose DNS-01 for the domain and Gateway HTTP-01 for the IP identifiers.

The issuer is installed in both selected clusters. Only the DC1 Ingress
ApplicationSet currently supplies a fixed public IPv4 address, so only DC1
creates an IP Certificate. Issuance requires that address to reach the
Gateway on public port 80, including from cert-manager's self-check. The ACME
account key remains in cert-manager's Secret; the issued private key remains
in the Certificate's namespace. A changing public IP requires updating the
ApplicationSet value and reissuing the Certificate before the old address is
released. Removing the Certificate removes its owned Secret because
`enableCertificateOwnerRef` is enabled; confirm the Gateway no longer
references it before removal.

## Dependencies

- The Cilium global Service `core-vault-prod.core-prod.svc.cluster.local` for
  Vault connectivity, plus External Secrets for issuer credentials. The
  service is published by the [Vault stack](../../Hashicorp/Vault/README.md)
  across the two sites using Cilium ClusterMesh.
- Cloudflare DNS credentials for applicable ACME challenges.
- Reachable ACME and Vault endpoints.
- Correct DNS zones, trust bundles and Gateway consumers.

## Upgrade and verification

Before upgrading, back up cert-manager resources as recommended by the
[cert-manager upgrade guide](https://cert-manager.io/docs/installation/upgrade/).
For a future minor-version change, follow the upstream guidance to upgrade one
minor version at a time using the latest patch release, and review the relevant
[release notes](https://cert-manager.io/docs/releases/) first. This chart is
currently on the supported 1.21 line; cert-manager 1.21 requires Kubernetes
1.22 or newer and trust-manager 0.25 requires Kubernetes 1.25 or newer.

After Argo CD reconciles each child application, verify the cert-manager and
trust-manager Deployments, webhook readiness, all `Issuer` and `ClusterIssuer`
conditions, active ACME `Order`/`Challenge` resources, certificate renewal
times, and trust-manager `Bundle` conditions on both Talos clusters. A healthy
rollout alone does not prove that existing certificates can renew.

The 1.21 upgrade removes the chart-created `serviceaccounts/token` grant and
some aggregate ACME `Challenge`/`Order` permissions. This deployment uses the
Vault token Secret and Cloudflare credentials defined by this stack; it does
not use `serviceAccountRef` pointing at the cert-manager controller ServiceAccount
or create ACME Orders/Challenges directly. If that usage changes, add explicit
RBAC before upgrading. See the [1.20 to 1.21 upgrade notes](https://cert-manager.io/docs/releases/upgrading/upgrading-1.20-1.21/).

Certificate and issuer changes can affect most platform ingress and internal
TLS simultaneously. Validate issuer readiness, challenge/order state,
certificate renewal, secret ownership, served chains and trust-manager bundle
propagation. Preserve emergency access that does not depend on the certificate
path being changed.
