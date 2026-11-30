# CoRE Backplane Testing and Ephemeral Environments

CoRE Backplane is moving toward pull-request validation that proves both
rendering correctness and real controller behavior. The target workflow is a
pull request that can provision a disposable KubeVirt-backed cluster, deploy
the pull request revision through Argo CD, run focused lifecycle tests, publish
redacted reports and timing data on the pull request, and destroy the test
environment reliably.

This is a target operating model, not a claim that the repository currently
has automated staging or pull-request infrastructure. The current repository
has chart-specific validation instructions and production reconciliation, but
no repository-wide pull-request workflow, shared staging runtime, working
KubeVirt/BMPS cluster path, or disposable-cluster test harness. The cluster
provisioning backlog tracks the missing virtual BMPS integration test in
[`Operations/Clusters/TODO.md`](../Operations/Clusters/TODO.md).

The immediate prerequisite is a repeatable staging runtime: one controlled
environment that can start Authentik/LDAP, PostgreSQL, object storage, required
Crossplane providers, and the supporting network and secret plumbing together.
Until that exists, an SSO test can validate templates and mocked reconciliation
but cannot honestly claim to validate the complete User workflow.

There are three related but distinct environment tracks:

- **Shared staging runtime:** the first priority. It supplies stable service
  identities, hostnames, secrets, databases, LDAP, object storage, and provider
  configurations for integration tests.
- **vCluster-based staging:** a lighter-weight path for distributed control
  plane and application tests that do not require VM or kernel isolation. It
  should consume the shared runtime where possible.
- **KubeVirt/BMPS clusters:** a heavier path for testing node provisioning,
  Talos, networking, storage, and VM or hardware-like behavior. This remains
  dependent on the unfinished KubeVirt cluster and BMPS work.

The testing system should not make KubeVirt a prerequisite for every test. Most
SSO, Crossplane, Argo CD, database, and application lifecycle tests should run
against the shared runtime or a vCluster. KubeVirt should be reserved for tests
whose behavior depends on VM separation, node lifecycle, Talos, or BMPS.

## Desired environment and pull-request flow

```text
Shared staging runtime
  -> LDAP/Authentik, PostgreSQL, object storage, providers, secrets, hostnames
  -> vCluster or KubeVirt test target
  -> platform test profile and required providers
  -> PR revision reconciled through Argo CD
  -> lifecycle tests and reports

Future pull request
  -> render, schema, and composition tests
  -> select shared-runtime, vCluster, or KubeVirt target
  -> PR revision reconciled through Argo CD
  -> component lifecycle and user-facing tests
  -> JUnit, diagnostics, and timing artifacts
  -> PR summary/comment and optional baseline comparison
  -> guaranteed cluster cleanup
```

The environment must use the pull request revision for every repository-managed
layer under test. Testing a new Composition against an older Crossplane or
provider installation can hide compatibility failures, so the workflow should
record the chart, provider, function, Kubernetes, Talos, KubeVirt, and cluster
revision inputs.

The eventual virtual cluster path should use the repository's cluster and
provisioning APIs where practical, not a second untracked provisioning model.
The [KubeVirt virtual machine documentation](https://kubevirt.io/user-guide/)
and [Crossplane composition function documentation](https://docs.crossplane.io/latest/composition/compositions/)
are the authoritative upstream references for those layers.

## Runtime substrate

The runtime must be designed before the test workflow. Services should use
stable internal DNS names and environment-scoped configuration rather than
embedding production addresses in test claims. The staging runtime should
publish the same connection contracts that applications consume in production,
while keeping data, identities, credentials, and provider state isolated.

At minimum, the runtime contract should define:

- the staging cluster or vCluster boundary and its DNS domain;
- Authentik and LDAP service names, bind behavior, groups, and test tenants;
- PostgreSQL server, database, role, and grant allocation;
- MinIO or Garage endpoint and bucket/key allocation;
- Crossplane ProviderConfigs and the credentials used by each provider;
- CoreVault/ExternalSecret or equivalent secret bootstrap;
- network policy and egress needed by Terraform providers;
- reset behavior between runs, including database, LDAP, bucket, and secret
  cleanup;
- ownership and retention of persistent state.

The runtime should be resettable without deleting the host environment. A test
run must be able to receive a unique tenant or namespace prefix, and cleanup
must be idempotent. A shared staging runtime must not become a second
production environment with ambiguous ownership.

### vCluster track

The vCluster path is the likely first real integration target for SSO and
distributed control-plane work. It should validate namespace and API behavior,
Argo CD reconciliation, Crossplane compositions, provider connectivity, and
application workflows without requiring VM-level isolation. The vCluster
implementation is still work in progress; document its control-plane owner,
host cluster, networking, storage, and lifecycle before making it a CI target.

### KubeVirt/BMPS track

KubeVirt-backed clusters are required for VM separation and BMPS/Talos/node
provisioning tests, but that path is not currently working. It must first prove
KubeVirt capacity, image import, networking, storage, Talos bootstrap, and BMPS
cleanup in a manually operated staging environment. Only then should a PR
workflow be allowed to allocate and destroy such clusters automatically.

## Test layers

### Pull-request fast path

Every relevant pull request should run inexpensive tests before allocating a
cluster:

- Helm dependency resolution, linting, and representative rendering.
- YAML and Kubernetes schema validation with the CRDs that the target stack
  actually installs.
- Crossplane Composition rendering with empty, partial, ready, failed, and
  previously observed resources.
- Tests for resource identity, ownership, deletion policy, secret references,
  and readiness gates.
- A diff check that rejects rendered secrets or credentials in logs and test
  artifacts.

The fast path is especially important for Composition templates. A template
must not dereference missing early-reconciliation fields, and a temporary
missing prerequisite must not remove an already-created composed resource from
the desired set.

### Runtime integration path

The slower workflow should first target the shared staging runtime, using a
vCluster when an isolated Kubernetes API is needed. The first SSO cohort needs
Crossplane, the Go-templating function, provider-terraform, provider-sql,
Authentik/LDAP, PostgreSQL, and one supported S3 backend. Additional providers
should be added only when a test requires them. KubeVirt becomes an alternative
target after its cluster lifecycle is proven.

The cluster must have:

- a unique test identifier and namespace boundary;
- short-lived test credentials generated outside Git;
- a timeout and owner label for orphan cleanup;
- resource quotas and network policy appropriate for untrusted pull-request
  code;
- a support bundle path that redacts Secret data, tokens, private keys, and
  provider configuration.

Argo CD should reconcile the test application from the pull request revision.
The test runner should wait on the complete workflow—Application health,
Crossplane conditions, provider conditions, generated Secrets, and the actual
user-facing operation—rather than treating `Synced` or pod readiness as
success.

### Full staging-like path

After the disposable SSO and provisioning cohorts are reliable, a larger
staging profile can exercise shared networking, storage, observability,
backup, and application consumers. This profile should remain separate from
production selectors and should not require production credentials or data.

## SSO User lifecycle contract

The first end-to-end test should cover
[`Operations/SSO/User`](../Operations/SSO/User/README.md), because it crosses
Crossplane, Terraform, Authentik, database providers, object storage, Secrets,
and deletion policy.

For a minimal User claim, the test should:

1. Create a claim with an explicit stable username.
2. Wait for the claim and composite to become ready.
3. Verify the base Authentik Workspace is ready and exposes the expected
   username, password, and LDAP bind details through the connection Secret.
4. Verify the actual Authentik identity operation, not only resource status.
5. When enabled, verify PostgreSQL role/database access and S3 credential or
   bucket access through the real client protocol.
6. Reconcile without changing identity inputs and confirm that usernames,
   passwords, bind DNs, external identities, grants, and generated connection
   data remain stable.
7. Update an unrelated claim field and repeat the stability checks.
8. Temporarily make the base prerequisite unavailable or not ready and confirm
   that existing downstream resources remain rendered rather than being
   removed from the desired set.
9. Delete the claim and verify the documented retention contract for the claim,
   composite, generated Secrets, external Authentik identity, database role,
   database, grants, buckets, and S3 credentials.

Credential values must stay in process memory or a protected test channel.
Reports should contain key names, hashes or fingerprints where useful, and
resource names—not passwords, tokens, private keys, or complete connection
URIs.

Deletion behavior must be specified before the test is made normative. An
orphaned external resource is not the same as a retained Kubernetes Secret,
and recreating a claim is not automatically expected to reuse credentials.
The test must encode those choices explicitly.

## Reports and latency data

Each integration run should publish:

- JUnit XML for the pull-request check;
- redacted Kubernetes events, conditions, controller logs, and rendered
  resource metadata on failure;
- a structured JSON timing report;
- the test-cluster version and all pinned dependency revisions;
- a pull-request summary linking to the detailed artifacts.

The timing report should initially be informational. Useful measurements
include cluster bootstrap, Argo CD reconciliation, claim creation to ready,
base Workspace readiness, connection Secret publication, downstream resource
readiness, and deletion completion. After enough stable runs exist, compare
against a stored baseline and add regression thresholds to selected p95
measurements rather than failing on normal single-run variance.

No report should publish secret values, raw provider configuration, private
cluster credentials, or unrestricted kubeconfig files.

## Delivery phases

1. **Runtime contract:** define the staging service DNS, provider, secret,
   tenant, reset, and persistence contracts for LDAP, PostgreSQL, S3, and
   Crossplane.
2. **Contracts and fixtures:** define lifecycle, readiness, preservation, and
   deletion expectations for SSO and cluster claims; add mocked observed-state
   fixtures.
3. **Fast validation:** add reusable render/schema/composition test commands and
   publish JUnit output without requiring a cluster.
4. **Shared-runtime integration:** run the User lifecycle test against the
   resettable staging services, first manually and then from a repeatable
   runner.
5. **vCluster integration:** run isolated control-plane and application tests
   without requiring VM separation.
6. **KubeVirt readiness:** manually prove the KubeVirt/BMPS cluster lifecycle,
   then add timeout, ownership, cleanup, and redacted diagnostics.
7. **Provisioning integration:** test cluster claim through node registration,
   then add upgrade and failure-recovery cases.
8. **PR automation:** add repository workflows only after the runtime target is
   repeatable and cleanup is trustworthy.
9. **Staging promotion:** add broader platform tests and latency baselines only
   after the isolated cohorts are repeatable.

The implementation should be added incrementally. A failed or abandoned
provisioning attempt must not trigger unidentified physical retries or broad
fleet reconciliation; virtual-cluster cleanup and production provisioning
remain separate safety domains.

## Proposed ownership and entry points

| Concern | Repository owner | Future test entry point |
| --- | --- | --- |
| PR render and schema checks | Component stack plus `docs/TESTING.md` | repository CI workflow |
| SSO lifecycle | [`Operations/SSO/User`](../Operations/SSO/User/) | `tests/e2e/sso-user/` |
| Virtual cluster provisioning | [`Operations/Clusters`](../Operations/Clusters/) and [`Operations/Provisioning`](../Operations/Provisioning/) | ephemeral cluster profile |
| Deployment reconciliation | [`Apps/`](../Apps/) and Argo CD | PR revision ApplicationSet or test Application |
| Reports and timing history | CI/project automation | JUnit, JSON, and PR summary artifacts |

