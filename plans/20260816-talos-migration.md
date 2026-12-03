# Talos migration

# Overview

The cluster moves from ansible-managed k3s to Talos on `kubernetes/apollo`, with three NUC11 control-plane nodes and hcc8 as a worker, adding the wiped hcc3 and hcc4 in Wave 2; the unsupported Odroid HC2 nodes hcc and hcc2 retire, while hcc-tablet1 has already left the live cluster. Apps are rebuilt and cut over one at a time from verified backups, while `kubernetes/main` and hcc3 remain available through the recovery window.

# Functionality

Each hosted app gets a short maintenance window at its own cutover point. Home Assistant, Mealie, Paperless, and the apps backed by the shared Postgres cluster go fully offline while their final backup and restore or import runs; Node-RED is rebuilt empty after Home Assistant. A data source is never writable during transfer.

Ingress hostnames and Tailscale names do not change. The old cluster releases each name before the new cluster claims it. Afterward, Flux remains the normal operating path; routine work does not use SSH or hand-applied manifests.

At the end of Wave 1, every app runs on Apollo. The operator selected a single-node recovery environment on hcc3 for approximately one week, following hcc4's removal. The [downsizing runbook](20261003-main-single-node-recovery.md) consolidates storage and contracts etcd before powering hcc3 off. At the end of Wave 2, Apollo has three control-plane nodes and three workers, `kubernetes/main` is gone, and the ansible and k3s tooling can be removed.

# Design

## Migration principles

- Rebuild manifests under `kubernetes/apollo` instead of moving directories. Review each app and its `app-template` chart for compatible upgrades while copying it; take upgrades that can be verified without obscuring migration failures.
- For workloads without an app-specific Helm chart, prefer a compatible image from [`home-operations/containers`](https://github.com/home-operations/containers) and pin it by digest. Use an upstream image next, and retain an image from `ghcr.io/evanmoelter` only when neither provides the required behavior.
- Prepare each cutover as a two-PR Graphite stack: the old-cluster disable on the bottom and the Apollo rebuild on top. Both pass review and CI before the maintenance window.
- Disable old copies without deleting their manifests, PVCs, databases, or secrets. Nothing leaves `kubernetes/main` until Wave 2.
- Allow only one serving copy and one backup writer per app. The clusters never share active IPs, DNS records, tailnet names, restic write paths, or Barman server names.
- Prefer short downtime to importing from a writable source. Every cutover stops the app before its final backup.
- Use current stable Talos and Kubernetes releases. VolSync and CNPG migration do not require matching Kubernetes versions.
- Name clusters from Greek mythology in alphabetical order. Names are neither changed nor reused, so this cluster remains Apollo.

The old cluster stays at `kubernetes/main`. Renaming a live Flux root adds risk and spends a permanent name on a cluster with weeks left to live.

## Node topology

| Node | Today | After migration | Wave |
|---|---|---|---|
| hcc | removed from k3s; powered off with k3s disabled | retired; disks retained pending release | 2 |
| hcc2 | removed from k3s; powered off with k3s disabled | retired; disks retained pending release | 2 |
| hcc-tablet1 | removed from Kubernetes, etcd, Longhorn, and Ansible inventory | wipe disk before disposal or repurposing | n/a |
| hcc5, hcc6, hcc7 | new NUC11s | Talos control-plane | 1 |
| hcc8 | Apollo worker | Talos worker | 1 |
| hcc3 | retained k3s controller; old HA's required node | wiped after recovery window; Talos worker | 2 |
| hcc4 | removed from k3s; powered off with k3s disabled | wiped; Talos worker | 2 |

```mermaid
flowchart LR
    subgraph old["kubernetes/main: single-node recovery"]
        hcc3o["hcc3"]
    end
    retired["hcc, hcc2<br/>removed from k3s; powered off"]
    hcc4o["hcc4<br/>removed from k3s; powered off"]
    subgraph apollo["kubernetes/apollo"]
        cp["hcc5, hcc6, hcc7<br/>control-plane"]
        hcc8["hcc8 worker"]
        workers["hcc3, hcc4<br/>Wave 2 workers"]
    end
    hcc3o == wipe and rejoin ==> workers
    hcc4o == wipe and rejoin ==> workers
```

## Storage

| Node | Disks | Longhorn |
|---|---|---|
| hcc5 | 256GB NVMe, 1TB SATA SSD | NVMe; the SSD holds [Time Machine](20261203-timemachine.md) |
| hcc6 | 256GB NVMe, 1TB WD10SPSX HDD | NVMe only |
| hcc7 | 256GB NVMe, 256GB SATA SSD | both |
| hcc8 | 256GB NVMe | NVMe |
| hcc3, hcc4 | existing drives, about 360Gi schedulable each | both after Wave 2 |

All flash disks use one untagged Longhorn pool. SATA SSD and NVMe latency is close enough after Longhorn's engine hop and synchronous replica writes. The HDDs stay out because Longhorn does not account for disk speed and could place a database replica on roughly 150-IOPS storage. Current workloads use about 12GB and do not need the capacity.

Reduce `paperless-library` from 100Gi to 50Gi when recreating it. It holds about 3.4GB and can expand later, cutting Wave 1 reservation from roughly 363Gi to 265Gi.

Talos storage requirements:

- Cap EPHEMERAL at install time and provision a `longhorn` user volume on NVMe. Otherwise EPHEMERAL fills the disk and correction requires reinstalling the node.
- Mount it at `/var/mnt/longhorn` and set Longhorn's `defaultDataPath` there; Talos cannot use `/storage01`.
- Give hcc7 a second user volume at `/var/mnt/longhorn-sata`.
- Add kubelet mounts with `rshared` propagation and the `iscsi-tools` and `util-linux-tools` extensions.

Keep `defaultReplicaCount: 3`. Apollo started on hcc5 through hcc7; hcc8 joined on 2026-10-03 after a switch
port became available. Its disk registration gives Longhorn another node for replica placement and rebuilds.
Two replicas remain available per app through a separate StorageClass when offsite restore is acceptable.
Upgrade or reset one node at a time and wait for Longhorn rebuilds.
[docs/storage.md](../docs/storage.md) records Longhorn configuration and node registration.

The four-node fleet provides about 790Gi after the EPHEMERAL cap, above the 265Gi reservation.
Verify actual schedulable capacity before each app migration.
A three-replica volume needs a sufficiently large eligible disk on each of three distinct nodes; hcc7's two
disks do not combine into one replica's capacity. After the fleet expands, hcc8 need not hold every volume.

### hcc8 bring-up record — 2026-10-03

The operator made the switch port available. Read-only checks found hcc8 in maintenance mode at its
reserved address with Secure Boot enabled, a 2.5 Gb/s link, and the expected 256 GB NVMe. Its detected
interface MAC was added to `topf.yaml`; the worker render passed Talos validation.

After operator approval, `task talos:apply CLUSTER=apollo node=hcc8` installed the existing Apollo image
and joined Kubernetes. The operator removed the USB installer and approved a second reboot. hcc8 returned
Ready with Secure Boot enabled and STATE, EPHEMERAL, and `u-longhorn` unlocked through TPM. EPHEMERAL is
capped at 60 GiB; the Longhorn XFS partition is 189,325,639,680 bytes (about 176 GiB), mounted at
`/var/mnt/longhorn` with shared propagation in kubelet's mount namespace. All nine system pods on hcc8 were
Ready afterward, and all 11 attached Longhorn volumes remained healthy.

Longhorn reported the node Ready with its package, kernel-module, and mount-propagation checks passing.
Its disk list was empty before Git registration. The prepared disk manifest is now included in the
Longhorn config build; Flux must reconcile it before this node contributes replica capacity. Apollo schema
validation, all 948 policy checks, 20 policy unit tests, and all 142 Flux render checks passed.

## Cluster structure and tooling

Apollo uses `bootstrap/`, `flux/`, `apps/`, and `components/`, its own Flux source and root Kustomization, and independent node, pod, service, VIP, and load-balancer addressing on a dedicated HCC VLAN.

While both trees exist:

- Make the root `Taskfile.yaml` Kubernetes directory a per-cluster variable.
- Add Apollo to `flux-diff.yaml` and `kubernetes-validation.yaml` when the tree is created.
- Re-encrypt `cluster-secrets.sops.yaml` with the existing age key.
- Change only the tree serving an app. Disabled copies in `kubernetes/main` stay frozen.

Use Kubernetes 1.32 as the removed-API baseline, not the stale 1.29 system-upgrade pin. The old `system-upgrade/k3s` Kustomization is live, and its Plan is pinned below the running version, so verify that it is inert rather than a pending downgrade. Generate Apollo against current stable releases; `.private/bootstrap-121456` is a structural reference only.

Use `topf` for machine configuration. Hand-author `topf.yaml` and strategic-merge patches under `all/`, `control-plane/`, `worker/`, and `node/<host>/`; merge order runs from broad to specific and lexically within a directory. `topf` supports `$patch: delete` and templated `.yaml.tpl` patches, but not JSON patches. Create `.taskfiles/Talos/Taskfile.yaml` to call `topf apply`, `upgrade`, `render`, and `reset`. Keep the repo's Task and YAML conventions instead of adopting upstream's Just and TOML tooling.

`topf upgrade` handles Talos OS upgrades. Kubernetes upgrades use `talosctl upgrade-k8s` directly because `topf` does not wrap them. Talos cannot use system-upgrade-controller: its privileged upgrade pod expects a writable host filesystem and a shell.

### Shared components

Apollo replaces `kubernetes/main/templates/` with `kubernetes/apollo/components/`, holding Kustomize `Component` resources rather than plain bases. A component attaches through the consuming Flux `Kustomization`'s `spec.components` and can patch what it composes with, so shared configuration is written once instead of retyped per app.

Components compose into the consuming `spec.path`; they cannot patch their owning Flux Kustomization
or an app release in another build. Dependencies and readiness checks stay on the owning Kustomizations.

| Component | Provides |
|---|---|
| `volsync` | Preflight, restore wiring for app-defined PVCs, and backup lifecycles; [usage](../kubernetes/apollo/components/volsync/) |
| `postgres` | Per-app database, backup credentials, archive, and schedule; [usage and recovery lifecycle](../docs/databases.md) |

The Postgres component and its explicit initialization opt-in are implemented. Per-app cutovers must
supply compatible images and credentials, verify restored data and the first Apollo backup, then remove
one-time bootstrap configuration. Mealie completed the first live recovery from the old Barman archive; its
[execution record](./done/20260918-mealie-migration.md) includes the verification evidence and limits.

### Explicit reconciliation policies

Apollo resources declare Helm failure handling, Kustomization deletion policy, and Namespace pruning
metadata locally. CRD declarations stay chart-specific. Conftest requires relevant fields and guards
against deletion with disabled pruning, with an explained exception available on the owning resource.
Namespaces remain ordinary resources with explicit Pod Security and pruning metadata; no shared namespace
component is needed.

This replaces the proposed root defaults: parent patches override app-local fields and make exceptions
harder to read. Existing root decryption and substitution wiring stays in place. Source lint catches
missing declarations, kubeconform validates schemas, and the rendered Flux diff shows effective changes.
[docs/linting.md](../docs/linting.md) documents how to run the checks and links to their definitions. The original defaults
proposal and the replacement's execution record are preserved in
[plans/done/08-helmrelease-defaults.md](./done/08-helmrelease-defaults.md).

### Talos and Cilium invariants

Keep KubePrism enabled while writing the `all/` patches. Configure Cilium with `k8sServiceHost: 127.0.0.1`, `k8sServicePort: 7445`, and `kubeProxyReplacement: true` so it can reach the API through KubePrism before its own datapath is ready. Set `cni.exclusive: false` for Multus and `gatewayAPI.enabled: false` so Cilium does not compete with Envoy Gateway.

Talos uses `/etc/cri/conf.d/hosts` instead of k3s's embedded containerd and CNI paths, which is the one Helm value Spegel needs overridden on Talos. `plans/done/05a-spegel.md` records what shipped.

Spegel needs containerd to keep unpacked layers, so `all/70-cri.yaml` writes `discard_unpacked_layers = false` into `/etc/cri/conf.d/20-customization.part`. It has to be on the node before Spegel starts, which is why it lands with the machine config rather than with Spegel itself. Reference repos also set `enable_unprivileged_ports` and `enable_unprivileged_icmp` here; containerd 2.0 changed both defaults to true, so on Talos 1.13.9 they are redundant and Apollo leaves them out.

Talos 1.13.9 has no `FilesystemTrimConfig` or `FilesystemScrubConfig`; both are newer documents, and `talosctl validate` rejects them. Add periodic trim and scrub when Apollo moves to a release that registers them.

Carry over upstream's QUIC socket-buffer and ARP cache tuning. Preserve its bootstrap order, with Spegel between CoreDNS and cert-manager, but leave CoreDNS Talos-managed. Revisit that choice only if custom configuration requires it, as described in `plans/05b-coredns-helm.md`. Verify whether the target release still needs kubelet-csr-approver; current upstream no longer lists it.

## Foundational bootstrap

Phase A is installed by hand. Phase B is reconciled by Flux with `wait: true`, one service at a time.

```mermaid
flowchart TD
    subgraph A["Phase A: manual"]
        talos["Talos and etcd"] --> cilium["Cilium"] --> dns["CoreDNS"] --> flux["Flux"]
    end
    subgraph B["Phase B: Flux"]
        spegel["Spegel"] --> metrics["Metrics"] --> eso["ESO and 1Password"]
        eso --> cert["cert-manager"] --> envoy["Envoy Gateway"]
        eso --> longhorn["Longhorn"] --> snapshots["snapshot-controller"] --> volsync["VolSync"]
        metrics --> cnpg["CNPG operator"] --> barman["Barman Cloud plugin"]
        cert --> barman
        envoy --> externaldns["Cloudflare and UniFi external-dns"] --> cloudflared["cloudflared"]
        multus["Multus"]
        tailscale["Tailscale operator"]
    end
    flux --> spegel
```

| Component | Decision and migration work |
|---|---|
| Ingress | Replace ingress-nginx with internal and external Envoy Gateways. Rewrite internal and external Ingresses as `HTTPRoute`s. Raw `LoadBalancer` services stay unchanged. Complete `plans/04-envoy-gateway.md` for Apollo before Wave 1. |
| CoreDNS | Keep Talos-managed. Use the UniFi answer and Gateway LAN IP for in-cluster names rather than adding a CoreDNS rewrite. |
| Spegel and metrics | Add Spegel and kube-prometheus-stack early. Add Thanos later only if long retention, object-storage-backed metrics, or cross-cluster queries become requirements. |
| Secrets | Add ESO and 1Password Connect for new app secrets. Keep SOPS and age for Talos and bootstrap secrets. |
| Storage backup | Install snapshot-controller and `longhorn-snapclass` before VolSync. Decide separately whether Longhorn needs a cluster-level S3 target. |
| CNPG | Install the operator and the Barman Cloud plugin; CNPG deprecated the in-tree `barmanObjectStore` in 1.26. The plugin needs cert-manager and must sit in the operator's namespace, so it lands after both. Split the old shared cluster into per-app clusters during migration; `plans/11-cnpg-database-split.md` holds the detailed comparison and the plugin configuration. |
| Tailscale | Keep its Ingress objects. Give Apollo's operator a distinct hostname and OAuth client. |
| cloudflared | Create a new tunnel, credentials, and `external-apollo.${SECRET_DOMAIN}` alias. |
| DNS | Replace pihole and k8s-gateway with a second external-dns instance using the UniFi webhook. |
| Flux webhook | Create a distinct receiver hostname and token, plus a second GitHub webhook. |
| Node management | Replace kube-vip with Talos's native VIP. Remove ansible, SSH, and system-upgrade-controller in Wave 2. |
| Longhorn taints | Drop the Odroid-specific `dedicated=storage` taint and matching toleration. |
| Other | Keep Dragonfly, cert-manager, Authentik, Multus, Cilium, reloader, and metrics-server. Do not carry OpenEBS scaffold cruft forward. |

Bootstrap metrics are deployed and their active scrape targets were verified healthy on 2026-09-09;
[docs/monitoring.md](../docs/monitoring.md) records the configuration and follow-up work. ESO and 1Password
Connect provide secrets from the dedicated `hcc-apollo` vault, using SOPS for bootstrap credentials.
[docs/secrets.md](../docs/secrets.md) records the setup and app integration. Cert-manager's controller,
issuers, and production wildcard certificate are defined under Apollo; [docs/certificates.md](../docs/certificates.md)
records credential setup and issuance checks. Envoy Gateway and echo-server provide the ingress foundation;
[docs/gateway.md](../docs/gateway.md) records its configuration and successful LAN verification.
Cloudflare and UniFi external-dns and Apollo's locally managed tunnel are defined for dual-route testing;
[docs/dns.md](../docs/dns.md) records ownership, Terraform and credential setup, and pending deployment checks.
Public-path reachability and tunnel-only isolation passed on 2026-09-17, including operator-confirmed off-LAN
access. External-only XFF client-IP detection passed normal and forged-XFF origin checks; Cloudflare rejected
forged CF-Connecting-IP requests before the origin, so that case remains unexercised. Echo stays public
throughout the migration for further testing. Longhorn is defined on the parallel storage path;
[docs/storage.md](../docs/storage.md) records disk assignments and deployment verification.
Snapshot-controller, its separately reconciled `longhorn-snapclass`, and the VolSync controller are defined
after Longhorn; [docs/storage.md](../docs/storage.md) records configuration and pending snapshot/backup/restore
verification. The reusable VolSync components and disposable R2 restore proof are defined;
[component usage](../kubernetes/apollo/components/volsync/) records the preflight gate, credentials,
and verification procedure. Verify the live proof and supply per-app credentials before the first PVC-backed rebuild.
Reloader and opt-ins for DNS, cloudflared, and 1Password Connect are defined;
[docs/secrets.md](../docs/secrets.md#configuration-reloads) records the app pattern and pending reload verification.
Tailscale's operator and `echo-apollo` test Ingress are defined with Apollo-specific tags and OAuth credentials;
[docs/tailscale.md](../docs/tailscale.md) records setup and successful echo HTTPS verification. API access and subnet routing
remain outside this step.

Metrics-server and kube-ops-view are defined for Apollo, with distinct LAN and Tailscale dashboard names;
[docs/monitoring.md](../docs/monitoring.md#cluster-dashboard) records access and pending verification.
The Flux Operator UI is exposed read-only on the LAN and Tailscale;
[docs/monitoring.md](../docs/monitoring.md#flux-dashboard) records access and the read-only policy.

Multus and the shared IoT attachment are defined for Apollo, with Talos VLAN patches for hcc5, hcc6,
and hcc7. [docs/networking.md](../docs/networking.md#multus) records consumer integration and deployment
verification. The operator confirmed all three UniFi trunks and applied the Talos configuration on
2026-09-17; read-only checks verified VLAN 2 links up and healthy nodes and services. Concurrent IPv4
probes passed all eight checks on hcc5, hcc6, and hcc7 on 2026-10-03, confirming the deployed Multus path,
Lutron TCP/mDNS, and primary-network connectivity. [The execution record](./done/20261003-iot-verification.md)
preserves results, verified probe cleanup, and the approved sequential Talos label applies. All three
nodes are Ready with `network.home.arpa/iot-ipv4: "true"`. Matter/Thread and the full
`network.home.arpa/iot` label remain gated on future IPv6/Thread testing.

The CNPG operator, Barman Cloud plugin, and reusable Postgres component are implemented;
[docs/databases.md](../docs/databases.md) records integration, verification, and consumer setup.
Per-app database deployment and backup/restore verification remain part of app migration.

The Dragonfly operator is implemented using its upstream chart, with Prometheus monitoring;
[docs/databases.md](../docs/databases.md#dragonfly) records consumer integration and pending deployment verification.
The operator decision is per-app instances with passwords supplied through ESO. Add Paperless's fresh
memory-only instance during its migration, after draining pending work on the old instance. Authentik removed
Redis in 2025.10 and needs no Dragonfly instance. Keep the old shared service running until Paperless migrates.

## Networking and external state

### HCC VLAN

VLAN 6, `192.168.20.0/22`, with Apollo in `192.168.21.0/24`. [docs/networking.md](../docs/networking.md) holds the address plan and the reasoning behind it.

- Allow the trusted network to reach the HCC VLAN.
- Isolate the HCC and IoT VLANs in both directions by default.
- Temporarily allow Apollo to reach `192.168.6.21:5432` for the authentik, Paperless, and TeslaMate imports. Remove the rule after all three migrate.
- Allow Apollo to reach only the UCG Fiber Integration API needed by external-dns.
- Give Home Assistant and Matter Server an IoT path through Multus on each eligible node. Extend the existing hcc6 Talos VLAN patch to hcc5 and hcc7, trunk VLAN 2 to their switch ports, and use the common `bond0.2` parent in the NAD. Label nodes eligible only after verifying that path; workers can join the eligible set later. [docs/networking.md](../docs/networking.md#home-assistant-and-the-iot-vlan) records the network and Thread decisions.

A separate Longhorn replication VLAN and BGP load-balancer announcements remain out of scope.

### DNS and ingress

Apollo gets its own Cloudflare tunnel. Reusing the old tunnel would distribute traffic across both clusters.
Terraform owns the tunnel and its permanent `external-apollo.${SECRET_DOMAIN}` alias, referencing the generated
tunnel UUID directly. External-dns owns app hostnames and excludes the fixed alias. Use the alias as cloudflared's
`originServerName` and target external routes at it; the existing wildcard certificate covers it.
[docs/dns.md](../docs/dns.md) records this ownership split and credential handoff.

Use separate `envoy-internal` and `envoy-external` Gateways. cloudflared sends `*.${SECRET_DOMAIN}` to one origin, so a shared Gateway would make every internal app public as soon as it received an `HTTPRoute`; separate Gateways make that impossible. Configure both external-dns instances with a Gateway API source such as `gateway-httproute`, replacing the current `sources: ["crd", "ingress"]` and `--ingress-class=external` model. Scope them by the route's parent Gateway.

Internal records move to the UCG Fiber through the [UniFi external-dns webhook](https://github.com/kashalls/external-dns-unifi-webhook). It requires ExternalDNS 0.21.0 or newer, UniFi OS 5.x or newer, Network 10.3.58 or newer, and an API key from Settings > Control Plane > Integrations. It supports ownership TXT records but not wildcards. Pihole and k8s-gateway do not move; ad blocking is separate.

| Instance | Watches | Produces |
|---|---|---|
| external-dns, Cloudflare | external Gateway | proxied CNAME to `external-apollo.${SECRET_DOMAIN}` |
| external-dns, UniFi | internal Gateway, plus annotated LoadBalancer Services | A record to the internal Gateway or Service address |

**Working decision (2026-09-16): use dual routes.** Public apps get separate internal and external
HTTPRoutes with the same hostname and backend. LAN DNS points to `envoy-internal`; public DNS reaches
`envoy-external` through the tunnel. Internal-only apps get only an internal route. Tailscale remains
a separate Ingress.

This is a soft decision: the separate paths make future policy differences explicit, and both Gateways
already exist. Revisit the choice with the operator if route duplication, DNS coordination, or policy
maintenance causes significant pain. A single external route with split-horizon DNS remains the alternative;
there is no need to preserve dual routes at the cost of substantial complexity.

| | Dual-route working choice | Single-route alternative |
|---|---|---|
| Routes per dual-exposed host | one per Gateway | one on external Gateway |
| UniFi scope | internal Gateway only | both Gateways |
| LAN path | internal Gateway LAN IP | external Gateway LAN IP |
| Policy | separate listeners | shared listener |

Keep common policies defined once so the two paths do not drift. Policies with identical settings can
target both Gateways or both app routes. Where client-IP trust differs, use one complete ClientTrafficPolicy
per Gateway and apply common fields through a shared Kustomize patch; overlapping ClientTrafficPolicies
do not merge automatically. Keep the internal Gateway's forwarded-client-IP trust disabled and establish
source-bound cloudflared trust on the external Gateway. The operator chose tunnel-only external ingress;
an ingress NetworkPolicy restricts its HTTPS listener to cloudflared while preserving Prometheus access.
Its enforcement passed live checks on 2026-09-17, and external-only pod-CIDR trust is configured.

Prove the chosen shape on echo-server before any stateful app moves, including DNS, TLS, client-IP handling,
and forged-header checks on both paths. Separate echo routes, UniFi's internal-Gateway filter, and per-Gateway
client policies with shared TLS settings are defined. LAN dual-route and DNS checks passed on 2026-09-17 UTC,
as did tunnel requests forced to public DNS addresses. External isolation and independent off-LAN testing
also passed. Normal and forged-XFF requests identified the real public client after the trust change deployed.
Cloudflare rejected forged CF-Connecting-IP requests before they reached Envoy; external-origin handling of
that header remains untested. [docs/gateway.md](../docs/gateway.md) records the checks and their limits.
Keep echo's public route and DNS records until the cluster migration is complete so further testing remains possible.

LAN traffic reaches an app with the real client address. Tunnel traffic arrives from cloudflared with Cloudflare's forwarded headers. Account for both paths in Authentik's trusted-proxy configuration and the Home Assistant proxy CIDRs.

Set Apollo's Cloudflare external-dns to `txtOwnerId: apollo` and `policy: upsert-only` before its first reconciliation. This prevents either cluster from deleting the other's records. Leave the old instance unchanged so removing an old Ingress releases its name. Return Apollo to `policy: sync` in Wave 2. Give UniFi its own owner ID.

Use cert-manager's staging issuer during repeated bootstrap attempts and avoid simultaneous wildcard renewals across clusters.

[docs/gateway.md](../docs/gateway.md) records the foundation: `externalTrafficPolicy: Cluster` with Cilium's
existing DSR preserves LAN source addresses while remaining compatible with L2 announcements. Only the
external Gateway trusts forwarded client addresses, following verified tunnel isolation.
[plans/04-envoy-gateway.md](./04-envoy-gateway.md) tracks app proxy-trust checks and echo cleanup after the
cluster migration is complete.

### Backup paths and identities

Apollo reads old backups but writes new ones:

| Resource | Apollo handling |
|---|---|
| VolSync | Hydrate from `s3://tf-hcc-volsync/<app>`; write to `s3://tf-hcc-apollo-volsync/<app>` |
| CNPG | Recover through a read-only `ObjectStore` naming the existing bucket, path, and server name; write to `s3://tf-hcc-apollo-cnpg/<app>/` as `<app>-pg-apollo-v1` |
| Cloudflare | Use owner `apollo`, a new tunnel alias, and upsert-only in Wave 1 |
| Tailscale | Use a distinct operator identity; release and reclaim each app hostname |
| Flux webhook | Use a distinct receiver hostname and token |

Suspend each old `ReplicationSource` after its final sync. Two writers or pruners against one restic repository can damage the rollback copy.

[docs/storage.md](../docs/storage.md#r2-backup-separation) records the bucket layout, Terraform ownership,
and credential scoping. Provision the Apollo buckets and their scoped credentials before enabling backups.

## App migration

The repository's [add-apollo-app skill](../.agents/skills/add-apollo-app/SKILL.md) handles net-new apps,
including community research and Apollo integration. Existing-app migrations continue to follow the
cutover process below; the skill does not replace their per-app preparation or verification gates.

Public-path monitoring is configured through Gatus and Pushover. The check explicitly uses public DNS
to avoid the LAN route. Deployment and outage/recovery notification delivery passed verification on
2026-09-18 UTC; a second outage confirmed that LAN echo remains reachable while the public check fails.
[docs/monitoring.md](../docs/monitoring.md#deployment-and-alert-delivery-gate) records the evidence and operator setup.
The operator chose in-cluster monitoring for this step; independent monitoring for whole-cluster and
home-internet outages remains follow-up work. Move the probe to a retained public endpoint before retiring
public echo at the end of the migration.

### Standard cutover

For each app, draft a two-PR Graphite stack before scheduling the maintenance window. The bottom PR disables the old copy. The top PR contains the reviewed Apollo rebuild, including its restore configuration, Apollo-specific backup path, final route, and any Tailscale Ingress. Get both PRs through review and CI while the old app still serves traffic.

The bottom PR sets the old workload to zero replicas and disables all its Ingresses, including the internal Ingress so `k8s-gateway` stops advertising the old address. It keeps the app directory, ingress configuration, PVC, secrets, and database for rollback. Do this rather than suspending its Flux `Kustomization`: suspension stops reconciliation but leaves applied workloads and Ingresses in place, so the app keeps serving and retains its DNS and tailnet names.

During the cutover:

1. Merge the bottom disable PR and wait for Flux to stop the old workload and release its DNS and tailnet names.
2. Trigger and verify the final VolSync sync and, where applicable, an on-demand CNPG `Backup`. Suspend the old `ReplicationSource` afterward.
3. Merge the already-reviewed Apollo PR. Its PVC or database restores through the method below before the workload becomes ready.
4. Confirm DNS, TLS, authentication, logs, and application behavior. Check the restored data, not only pod health, before moving to the next app.

Do not use a temporary `.new` hostname. It adds routes, certificates, and cleanup for downtime reduction that this migration does not need.

### Data migration methods

| Apps | Data | Method |
|---|---|---|
| Node-RED | no configured data | fresh deployment; no restore |
| Home Assistant | config PVC plus `home-assistant-pg` | VolSync plus Barman recovery from R2 |
| Mealie | data PVC plus `mealie-pg` | VolSync plus Barman recovery from R2 |
| Paperless | library PVC plus database in shared `cnpg-cluster` | VolSync plus logical CNPG import |
| authentik | database in shared `cnpg-cluster` | logical CNPG import |
| TeslaMate | database in shared `cnpg-cluster` | logical CNPG import; update Grafana with it |

VolSync-backed PVCs use the [VolSync lifecycle components](../kubernetes/apollo/components/volsync/).
A preflight Job must confirm an existing backup before the permanent storage Kustomization creates its
`${APP}-bootstrap-${VOLSYNC_RESTORE_ID}` destination and applies the app-defined PVC with an explicit reference.
Remove temporary restore machinery after verification, preserving the bound PVC and its reference.
Future recovery requires a new ID and explicit setup; new apps declare a PVC without restore configuration.
Backup jobs remain separate from app readiness.

`mealie-pg` and `home-assistant-pg` already hold one app each on PostgreSQL 18.1. The `postgres` component defaults to `bootstrap.recovery`, so neither needs the switch that copied manifests used to need; what each needs is a source `ObjectStore` naming the old cluster's `mealie-pg-v1` or `home-assistant-pg-v1` server name, referenced from `externalClusters[].plugin`. Both back up weekly, so take an on-demand backup after disabling the app. Confirm Home Assistant recorder history after restore.

Paperless, TeslaMate, and Authentik have imported their databases from shared `cnpg-cluster` into
dedicated Apollo clusters. TeslaMate retains PostgreSQL 16; Paperless and Authentik use PostgreSQL 18.
These imports use CNPG `bootstrap.initdb.import` with the microservice `pg_dump` method, connecting to
`192.168.6.21` after stopping the source app. Physical Barman recovery cannot select one database from
a shared instance. See `plans/11-cnpg-database-split.md` for the full database comparison.

### App review and order

| App | Required review |
|---|---|
| Home Assistant | Migrate without Matter/Thread until Apple TV is available; require verified IPv4/mDNS on hcc6 and an alternative; allow any eligible node without USB; parameterize trusted proxy CIDRs; recover the database instead of using initdb |
| Paperless | Assign its SFTP load-balancer IP from Apollo's pool; request 50Gi for the library PVC |
| Mealie | Completed: LAN/public Gateway routes and database recovery. Separate Tailscale access was removed at the operator’s request. |
| Authentik | Apply the Gateway pattern proven on echo-server; keep the same internal and external hostname |
| External apps | Replace the old tunnel target with `external-apollo.${SECRET_DOMAIN}` |
| All apps | Convert internal and external Ingresses to `HTTPRoute`; retain Tailscale Ingresses |
| App-template and raw-manifest workloads | Check `home-operations/containers` for a compatible replacement, especially for images currently built under `ghcr.io/evanmoelter`; verify user IDs, paths, arguments, and security context before switching |
| TeslaMate | Operator confirmed the old SQL dump is obsolete; retain old manifests through Wave 2 |

Home Assistant moves in Wave 1 after IPv4/mDNS is verified on hcc6 and at least one alternative node.
The operator deferred Matter/Thread until an Apple TV is purchased; a read-only check found zero paired
Matter nodes and no Matter entities in HA. Apollo initially runs HA and its editor without Matter or a
Matter PVC, using the separate `network.home.arpa/iot-ipv4` eligibility label. Preserve the old Matter PVC.
The [per-app migration record](done/20261003-home-assistant-migration.md) records the verified cutover, backups,
cleanup, and credential retirement. The operator declined a forced-node HA test and removed the hcc6
preference; HA can use any node carrying the IPv4 Multus eligibility label.
The following combined HA/Matter design applies when Matter is added after IPv6/Thread verification.
Use required node affinity for a verified IoT capability label, without a hostname preference. Keep HA and Matter Server together as one replica with a `Recreate` deployment strategy and persistent
config and Matter state, so their IoT address and Matter identity survive a move. Rescheduling includes downtime
for pod startup and Longhorn volume attachment;
do not start a replacement until the old instance is confirmed stopped or its node fenced.

Start with the Apple TV border router and no USB dependency. If USB/OTBR is added later, give it a separate
workload and Flux lifecycle, hard affinity to the radio's node, its own IoT address, and membership in Apple's
Thread network. HA must not mount the radio, require OTBR readiness, or depend on OTBR's Flux Kustomization.
The radio's location is at most a placement preference for HA; network eligibility remains mandatory.

All logical imports are complete. Decide whether `postgres-lb` and its firewall path are still needed
for external database access or rollback before retiring them; retain both until that decision is made.

Migrate in this order:

1. Mealie — completed the hybrid PVC/database and old-archive Barman recovery. OIDC retains the
   existing Authentik hostname, now served by Apollo.
2. authentik, before Paperless. Its configuration is database-backed; the operator confirmed there are
   no additional files or outposts to migrate. The operator chose to retain 2025.10.3 during migration,
   import into PostgreSQL 18, and preserve WebFinger. The
   [cutover record](done/20260919-authentik-migration.md) records the two-PR stack and verification gates.
3. Paperless, after VolSync and Barman recovery have been exercised. The
   [cutover record](done/20260930-paperless-migration.md) records migration on 2.20.15, with LAN/Tailscale
   access and scanner SFTP; the separate 3.x upgrade follows verified migration.
4. TeslaMate and Grafana together. The [cutover record](20261002-teslamate-migration.md) records
   verified historical-data migration on TeslaMate 1.33.0 into an updated PostgreSQL 16 cluster,
   working Grafana access, and a completed Apollo backup. Temporary import configuration is retired;
   a separate Apollo upgrade still needs to repair the existing Owner API failure and verify live recording.
   Grafana retains LAN/Tailscale anonymous access.
5. Home Assistant, after IPv4/mDNS is verified on hcc6 and at least one alternative node. Matter/Thread
   is deferred until the Apple TV is available; it does not block this migration.
6. Node-RED — fresh deployment completed after Home Assistant, with verified editor access and a first
   Apollo backup. The [cutover record](done/20261003-node-red-migration.md) preserves LAN/Tailscale
   verification, backup evidence, and retained rollback resources. Flows and Home Assistant integration
   remain future configuration of the fresh instance.

The operator selected Mealie first on 2026-09-18 because it is not currently used.
[Mealie's completed cutover record](./done/20260918-mealie-migration.md) preserves preparation, recovery,
verification, cleanup, and migration-token revocation. LAN/public access is retained; the operator dropped
separate Tailscale access after its login redirected to the canonical hostname. Apollo hosts Authentik
and WebFinger, and the [sequential Authentik upgrades](done/20260930-authentik-upgrades.md) have deployed.
The operator confirmed Authentik's migration data and access verification gates passed on 2026-09-30,
so Paperless preparation and cutover can proceed. Authentik's import cleanup is verified; temporary
credential retirement remains outstanding in its archived cutover record.

## Execution waves

### Wave 1

1. Create the HCC VLAN and Apollo repo tree. Build hcc5 through hcc7 as control-plane; add hcc8 as worker when a switch port is available.
2. Bootstrap Talos, etcd, Cilium, Talos-managed CoreDNS, and Flux.
3. Reconcile Phase B in dependency order. Use echo-server to verify the dual-route Gateway pattern across the external, LAN, certificate, and tailnet paths.
4. Rebuild stateful apps one at a time using the standard cutover and app order above.

The operator approved removing hcc4 on 2026-10-03, then selected hcc3 as a single-node recovery environment.
hcc and hcc2 were subsequently evacuated and removed from etcd, Kubernetes, and Longhorn in that order,
leaving hcc3 as the sole member. Both Odroids are powered off with k3s disabled and their disks intact.
The [downsizing execution record](20261003-main-single-node-recovery.md#execution-record) tracks the
single-node checks and recovery window. The old HA deployment requires hcc3.

Wave 1 ends with all migrated apps on Apollo and their disabled copies retained in main. Keep hcc3 and
the Odroid disks intact until the independent single-node restart and data-access checks pass.

On 2026-10-03, read-only checks confirmed hcc-tablet1 was absent from Kubernetes nodes, Longhorn nodes,
and the actual etcd member list. Etcd contained only hcc, hcc2, hcc3, and hcc4; all four Kubernetes nodes
were Ready. The stale tablet entry was removed from Ansible inventory. No live removal was needed;
the tablet's disk still needs wiping before disposal or repurposing.

The authorized hcc4 removal completed on 2026-10-03:

- Saved etcd snapshot `pre-hcc4-removal-20261003-hcc3-1791042484` on hcc3 before changing membership.
- Cordoned hcc4 and requested Longhorn node eviction. All ten replicas moved to retained nodes,
  including four single-replica VolSync cache volumes; hcc4 had no replicas or backing images before drain.
- Drained workloads with disruption budgets enforced. Disabled and stopped k3s on hcc4, powered it off,
  and deleted its Kubernetes node. K3s removed the etcd member; Longhorn removed its empty node record.
- Verified exactly three voting etcd members (hcc, hcc2, hcc3), three Ready Kubernetes nodes, a healthy
  API VIP, healthy retained replicas and active volumes, and ready application/platform pods.
- Three old `cilium-test` pods remain Pending because their affinity and host-port requirements need
  a second general-purpose node. These test fixtures were left unchanged.
- Removed hcc4 from Ansible inventory. No disks were wiped. Node-RED's desired replicas changed to zero
  during evacuation outside this operation.

### Wave 2

1. Confirm every app and its backups are verified on Apollo, then execute the [single-node recovery runbook](20261003-main-single-node-recovery.md): consolidate replicas, drain and remove the Odroids, and prove hcc3 can recover independently.
2. Power off hcc3 with its disks intact for approximately one week. The operator explicitly ends the recovery window before hcc3 is wiped; Odroid disk reuse requires the successful recovery check and separate approval.
3. Wipe hcc4, install Talos, and join it as a worker. Convert hcc3 only after its recovery window ends.
4. Wipe the remaining 1TB SSD from the Odroids and install it in hcc6 in place of its unused HDD. Wait for Longhorn rebuilds. hcc5 already received the other SSD for [Time Machine](20261203-timemachine.md).
5. Verify the Multus parent link, VLAN trunk, and IPv6 discovery on each worker intended to host Home Assistant before adding its IoT capability label. Confirm HA can move between eligible nodes without USB hardware.
6. Return Apollo's Cloudflare external-dns to `policy: sync`.
7. Delete `kubernetes/main`, `ansible/`, system-upgrade-controller, its k3s Plan, and taskfiles used only by ansible or k3s.
8. Revoke the old Cloudflare tunnel credentials and Tailscale OAuth client. Wipe every retired or repurposed disk.
9. Once the migration is complete, remove echo's external route and public DNS records, retaining LAN and
   Tailscale access. Keep public echo available until then for further testing.

# Security

Apollo's Secure Boot and TPM encryption conversion is complete. Configuration, recovery policy,
verification results, and the conversion runbook are in [docs/talos-security.md](../docs/talos-security.md).

- Talos removes SSH. Node administration uses the mTLS-authenticated Talos API.
- The HCC VLAN blocks direct access from IoT devices. Only Home Assistant receives a deliberate IoT interface, and Apollo receives only the management and temporary database access described above.
- Exactly one cluster writes each restic repository, Barman server name, DNS ownership set, and database WAL stream.
- The old cluster remains in scope for access control until Wave 2 because it still holds current app data and secrets.
- Keep `age.key` in 1Password; it is required to decrypt existing secrets and seed Apollo.
- Wipe hcc, hcc2, hcc-tablet1, hcc3, and hcc4 disks before disposal or repurposing. Revoke old tunnel and OAuth credentials after teardown.

## Backup gate

Longhorn has no cluster-level backup target, but the intact old cluster remains available if a restore fails. Before Wave 1, trust the backup status reported by the old cluster rather than testing every restore in advance:

- [ ] Confirm the old cluster reports recent successful VolSync backups for Home Assistant, Mealie, and Paperless.
- [ ] Confirm it reports recent successful backups for `cnpg-cluster`, `mealie-pg`, and `home-assistant-pg`.

# Pre-migration checklist

Network and hardware:

- [ ] Create the HCC VLAN, addressing, and firewall rules described above.
- [ ] Generate the UniFi API key, allow Apollo to reach the Integration API, and prove record creation. UniFi OS 5.1.19 and Network 10.5.67 already satisfy the webhook requirements.
- [ ] Open the temporary path to `192.168.6.21:5432`.
- [ ] Provision VLAN 2 trunks and the common Talos `bond0.2` link on hcc6, hcc5, and hcc7; deploy Multus and its NAD, then label only nodes with a verified IoT path.
- [ ] Put the Thread-capable Apple TV on VLAN 2 and verify Matter Server's local IPv6 connectivity, Thread routes, and multicast discovery from each eligible node.

Cluster bootstrap:

- [x] Complete the follow-on TPM + Secure Boot encryption attempt and record the outcome before app migration.
- [ ] Generate the Talos schematic with `iscsi-tools` and `util-linux-tools` against current releases.
- [ ] Author `topf.yaml` and scoped patches; adapt the Talos Taskfile.
- [ ] Keep KubePrism enabled and carry the required KubePrism, kube-proxy replacement, Multus, and Envoy settings into Cilium.
- [ ] Make the root Kubernetes directory task variable cluster-specific and add Apollo to Flux diff and kubeconform validation.
- [ ] Verify whether kubelet-csr-approver is required.
- [ ] Cap EPHEMERAL, mount Longhorn user volumes with `rshared`, set the data path, and keep both HDDs out of Longhorn.

Platform:

- [ ] Verify production wildcard issuance; create the Cloudflare tunnel, alias, and credentials.
- [ ] Configure Cloudflare external-dns with owner `apollo`, upsert-only policy, and external-Gateway scope. Give UniFi its own owner and internal-Gateway scope, retaining its annotated Service source.
- [ ] Switch both external-dns instances to a Gateway API source such as `gateway-httproute`.
- [ ] Prove UniFi record creation, both Gateways, the Flux webhook, and the distinct Tailscale identity.
- [x] Record dual-route as the working choice, revisitable if significant pain points emerge.
- [ ] Implement and verify dual routes on echo-server before the first app migration.
- [ ] Complete `plans/04-envoy-gateway.md` for Apollo's IPs, VLAN, cloudflared integration, raw load-balancer services, and Tailscale Ingresses.
- [ ] Deploy Phase B in dependency order, including ESO, metrics, Spegel, snapshot-controller, and `longhorn-snapclass`.
- [x] Create the `volsync` and `postgres` components before the first app rebuild; keep Namespace configuration explicit.
- [x] Declare reconciliation policies in Apollo resources and validate with Conftest, including explained exceptions for intentional deletion with disabled pruning.
- [x] Install the Barman Cloud plugin in the CNPG operator's namespace, after cert-manager.
- [x] Revisit the draft `plans/05a-spegel.md` against current Talos and Spegel releases, including Talos's `/etc/cri/conf.d/hosts` path.
- [ ] Provision Apollo's separate VolSync and CNPG buckets, scope each backup credential to its bucket, and configure per-app paths before any new backup runs.
- [x] Confirm hcc-tablet1 is absent from Kubernetes, etcd, and Longhorn; remove its Ansible inventory entry.

Per app:

- [x] Before the first household-app cutover, add public-path monitoring and verify alert delivery for tunnel
  outages. Recheck the Gateway policy's cloudflared and Prometheus selectors after chart upgrades or naming
  changes, including changes to `cleanPrometheusOperatorObjectNames`.
- [ ] Prepare and review the two-PR cutover stack: old-cluster disable on the bottom, Apollo rebuild on top.
- [ ] Review the app and its `app-template` chart for compatible upgrades before finalizing the Apollo PR.
- [ ] For apps without their own chart, prefer a digest-pinned `home-operations/containers` image where compatible and retire the corresponding personal image.
- [ ] Merge the stack in cutover order, including a verified final backup and suspension of the old `ReplicationSource` between the two PRs.
- [x] Recover Mealie from a fresh on-demand Barman backup and verify restored data and Apollo backups.
- [x] Use Barman recovery for Home Assistant with a fresh on-demand backup; verify recorder history after restore.
- [x] Prove on Mealie, before any other database moves, that the plugin recovers from an archive the old cluster wrote with the in-tree integration. Recovery-job completion, source data comparisons, and app checks passed; direct selection of the final backup ID could not be verified after the bootstrap pod was removed.
- [ ] Put every CNPG cluster and its `ObjectStore` in the app namespace, and check the supported PostgreSQL major and required extensions before import.
- [ ] Remove the `postgres/init` component reference once a net-new database's first backup lands.
- [ ] Apply the app review table, including Home Assistant network settings and Paperless sizing.
- [x] Set HA scheduling to any IPv4 Multus-eligible node without a hostname preference. The operator declined
  a forced-node test; future Matter/Thread verification remains separate.
- [x] Verify external OIDC login to Mealie after Authentik moves.

Wave 2:

- [x] Evacuate and remove hcc4, leaving hcc, hcc2, and hcc3 as the rollback cluster.
- [x] Complete the single-node recovery runbook, including volume coverage, etcd contraction, and independent restart.
- [ ] Retain hcc3 for approximately one week and obtain operator approval before wiping it.
- [ ] Add hcc3 and hcc4, transplant the wiped SSDs, and wait for each Longhorn rebuild.
- [ ] Remove the temporary database firewall rule and return external-dns to sync policy.
- [ ] Confirm nothing uses old DNS or pihole, then delete the old repo tree and tooling.
- [ ] Revoke old credentials and wipe old disks.
- [ ] After the migration is complete, remove echo's public route and DNS records while retaining LAN and Tailscale access.

# Rollback

Rollback remains available through the agreed recovery window because the old manifests, PVCs, and databases stay intact.

For one app, first remove its Apollo route so the name is released, then revert the old disable commit. Restore the old database service reference for authentik, Paperless, or TeslaMate and delete the partial new per-app cluster. For Mealie or Home Assistant, delete the partial recovered cluster; the old per-app database was never modified. Any writes made on Apollo after cutover are lost, so verify each migration promptly.

Recovery now uses hcc3 alone; the Odroids are no longer etcd members. Follow the
[single-node recovery procedure](20261003-main-single-node-recovery.md#recovery-and-release)
for selective data recovery. It has no node or local-storage redundancy. Keep its
disks, the main tree, and required credentials intact until the operator ends the recovery window.

# Open questions

- Should ad blocking return through UniFi or a non-primary pihole?
- Future work: consider a dedicated Longhorn replication VLAN after the migration stabilizes.
- Future work: revisit `kopiur` as a VolSync replacement once Apollo is stable. Three of the four reference repos have already retired VolSync for it, but it is pre-1.0 and every Wave 1 restore depends on the backup path, so the migration stays on VolSync and restic.
