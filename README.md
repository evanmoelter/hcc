# Home Compute Cluster (hcc)

> [!WARNING]
> **Migration in progress; this README is under construction.** The cluster is moving from ansible-managed k3s to Talos. Apollo hosts Mealie, Authentik, WebFinger, Paperless with scanner SFTP, TeslaMate, Grafana, Home Assistant, and Node-RED. The old cluster under `kubernetes/main` is retained for recovery. Sections marked as placeholders get filled in as the migration proceeds. Where this README and [plans/20260816-talos-migration.md](./plans/20260816-talos-migration.md) disagree, the plan wins.

Kubernetes cluster(s) running the household's services on bare metal in the basement: home automation, recipes, documents, and car telemetry. Flux reconciles everything from this repository using the guiding principles of GitOps.

## Migration status


|              | `kubernetes/main`                     | `kubernetes/apollo` |
| ------------ | ------------------------------------- | ------------------- |
| Distribution | k3s on Debian, ansible-managed         | Talos               |
| Status       | single-node recovery on hcc3          | Cilium, Multus, Flux, Spegel, Reloader, bootstrap metrics, metrics-server, kube-ops-view, ESO, Connect, cert-manager, Longhorn, snapshot-controller, VolSync, CNPG, Barman Cloud, Dragonfly, Envoy Gateway, DNS, cloudflared, Tailscale, echo-server, Mealie, Authentik, WebFinger, Paperless, scanner SFTP, TeslaMate, Grafana, Home Assistant, and Node-RED |
| Fate         | deleted in Wave 2                      | the cluster         |


Apps cut over one at a time from verified backups. `kubernetes/main` stays intact through the recovery window. [plans/20260816-talos-migration.md](./plans/20260816-talos-migration.md) holds the full design: node topology, storage, networking, and per-app data migration.

hcc, hcc2, and hcc4 have been evacuated, removed from k3s, and powered off. hcc3 holds all fourteen
retained volumes and is the sole etcd member. The
[single-node recovery record](./plans/20261003-main-single-node-recovery.md#execution-record) tracks
restart verification and the approximately one-week recovery window. Retained disks require explicit
operator approval before reuse.

[Documentation index](./docs/index.md) covers Apollo platform setup, app integrations, and operations.

Mealie’s migration is complete, with LAN/public access and verified PVC/database backups.
[The completed cutover record](./plans/done/20260918-mealie-migration.md) preserves recovery, cleanup,
and credential-revocation evidence.

Authentik and WebFinger use the [identity integration](./docs/identity.md). Their
[cutover record](./plans/done/20260919-authentik-migration.md) tracks the PostgreSQL import, login verification,
and cleanup gates, including unrecorded verification at archival. The [upgrade record](./plans/done/20260930-authentik-upgrades.md)
records the completed release sequence and pre-upgrade recovery points.

Paperless retains LAN and Tailscale access with scanner ingestion over SFTP, separate library and
consume backups, and Pushover notifications for stalled uploads. Its
[service notes](./docs/paperless.md) describe storage and runtime constraints; the
[cutover record](./plans/done/20260930-paperless-migration.md) tracks restore, import, and verification.

TeslaMate and Grafana use a [dedicated database and provisioned dashboards](./docs/teslamate.md).
The [cutover record](./plans/20261002-teslamate-migration.md) separates historical-data migration from
repairing the pre-existing vehicle-recording outage on Apollo.

Home Assistant retains LAN and Tailscale access, its config and recorder history, and IPv4 IoT discovery.
[Service notes](./docs/home-assistant.md) describe scheduling and deferred Matter/Thread; the
[cutover record](./plans/done/20261003-home-assistant-migration.md) tracks recovery and verification.

Node-RED preserves LAN and Tailscale access with a fresh flow store and independent backups.
Its [service notes](./docs/node-red.md) cover credentials and Home Assistant integration; the
[completed cutover record](./plans/done/20261003-node-red-migration.md) preserves editor and backup verification.

## Hardware

Apollo runs on four NUC11s: hcc5–hcc7 are control-plane nodes and hcc8 is a worker.
Each contributes NVMe storage to Longhorn; hcc5–hcc7 also contribute SATA SSDs. See
[networking](./docs/networking.md) for addresses and [storage](./docs/storage.md) for disk management.

## What runs here

Splittie runs [manually triggered YNAB sync jobs](./docs/splittie.md) on Apollo with a dedicated
PostgreSQL database and R2 backups. Its CronJob stays suspended during testing and backlog processing.

Apollo also runs temporary [embedding provider evaluations](./docs/k8s-explorer-evaluation.md)
for k8s-at-home-explorer through Flux, with retained reports and disposable evaluation databases.
The explorer service itself is not yet deployed.



## Day-2 operations

Tools are pinned in [mise.toml](./mise.toml) and environment variables in [.envrc](./.envrc). `mise install` and `direnv allow` set up a workstation.

```sh
task                                        # list every task
flux get kustomizations -A                  # what is reconciling, and what is not
flux get helmreleases -A
task flux:reconcile CLUSTER=main            # pull changes from git now, rather than waiting
task kubernetes:kubeconform CLUSTER=main    # validate manifests the way CI does
task kubernetes:resources CLUSTER=main      # gather cluster state for troubleshooting
task talos:render CLUSTER=apollo            # for Talos changes; renders machine configs
task talos:kubeconfig CLUSTER=apollo        # refresh Apollo's admin kubeconfig
task talos:talosconfig CLUSTER=apollo       # refresh Apollo's Talos API credentials
task postgres:switchover CLUSTER=apollo app=mealie  # move a database primary off a node before draining it
kubectx main | kubectx apollo               # switch clusters
k9s                                         # poke around
stern -n default <app>                      # tail logs
```

Every task that reads a cluster tree needs `CLUSTER`, naming a directory under `kubernetes/`. There is no default while two clusters exist. `kubectx` picks the cluster for bare `kubectl`; tasks ignore that and use `CLUSTER`. Apollo's kubeconfig is a short-lived admin certificate, so reissue it when it expires.

[Validation commands](./AGENTS.md#validating-changes) cover schema checks, policy lint, Flux rendering,
and Talos configuration rendering.

`topf` uses the cluster's secrets bundle directly; standalone `talosctl` commands need the client file
generated by `task talos:talosconfig`. The task writes a gitignored `bootstrap/talos/talosconfig` inside
the selected cluster tree with owner-only permissions. For Apollo, select it explicitly:

```sh
talosctl --talosconfig kubernetes/apollo/bootstrap/talos/talosconfig --context apollo --nodes 192.168.21.5 get links
```

> Recovery runbooks: placeholder. Filled in as each one is exercised.



## Bootstrapping

A new cluster is built in two stages. `task talos:apply CLUSTER=apollo` installs Talos on nodes in maintenance mode; `talosctl bootstrap` starts etcd on one of them. The cluster then has no CNI, so nothing schedules.

`task bootstrap:cluster CLUSTER=apollo` closes that gap. It installs Cilium and the Flux operator with helmfile, seeds the age key and cluster variables, and points Flux at this repository. Everything after that reconciles from git.



## Repository layout

```
kubernetes/main/       old cluster manifests: bootstrap/, flux/, apps/, templates/
kubernetes/apollo/     new cluster manifests: bootstrap/, flux/, apps/, components/
ansible/               node provisioning for the old cluster
terraform/             Cloudflare R2 buckets and tunnel
docs/                  reference docs for how things are, not how they will change
plans/                 design docs, written before the work
.taskfiles/            task definitions
scripts/               validation and helper scripts
```

## AI

I leverage coding agents heavily to help build and maintain this project since my time is very limited. I do try to review every line of code though.

[AGENTS.md](./AGENTS.md) covers AI best practices: the app layout, secrets handling, validation, and the failure modes this cluster has hit.

Use [$add-apollo-app](./.agents/skills/add-apollo-app/SKILL.md) to research and add a new Apollo app.
Use [$community-discovery](./.agents/skills/community-discovery/SKILL.md) independently for community
examples of apps or platform configuration. App migrations remain in the migration plan.

## Credits

I am so incredibly thankful to many contributors of the home automation / self-hosting / OSS community. You have my eternal gratitude.

This project started from [onedr0p/cluster-template](https://github.com/onedr0p/cluster-template) and has since diverged. The manifests here are edited directly rather than generated.
