# Documentation index

Use the relevant reference for current configuration, integration instructions, and verification evidence.
[Plans](../plans/) cover proposed changes and migration work; [completed plans](../plans/done/) retain
their execution records.

| Topic | Reference |
|---|---|
| Credentials and configuration reloads | [Secrets](secrets.md): ESO, 1Password setup, application integration, and Reloader. |
| SSO and login discovery | [Identity](identity.md): Authentik, proxy trust, database credentials, and Tailscale WebFinger. |
| Automation flows | [Node-RED](node-red.md): credentials, persistent state, Projects, and Home Assistant integration. |
| YNAB transaction sync | [Splittie](splittie.md): manual previews, backlog sweeps, database backups, and enabling the schedule. |
| Vehicle telemetry | [TeslaMate](teslamate.md): database credentials, Grafana dashboards, collection checks, and cutover record. |
| Document management and scanner ingestion | [Paperless](paperless.md): access, library/consume backups, stalled-upload alerts, and runtime constraints. |
| Home automation | [Home Assistant](home-assistant.md): access, config/history, IPv4 IoT scheduling, and deferred Matter/Thread. |
| Persistent files and backups | [Storage](storage.md): Longhorn, capacity, snapshots, R2 backup separation, and node registration. [VolSync lifecycle usage](../kubernetes/apollo/components/volsync/README.md) covers PVC creation, restore, backup, and cleanup. |
| PostgreSQL and Redis-compatible services | [Databases](databases.md): Postgres components, initialization and recovery, credentials, backups, upgrade recovery points, and Dragonfly integration. |
| HTTP ingress and proxy trust | [Gateway](gateway.md): LAN and external routing, listener isolation, forwarded headers, and verification. |
| DNS and public tunnel | [DNS](dns.md): split-horizon records, ownership, tunnel setup, and external testing. |
| TLS certificates | [Certificates](certificates.md): issuers, credentials, wildcard issuance, and checks. |
| Tailnet access | [Tailscale](tailscale.md): operator identity, OAuth setup, Ingress security, and verification. |
| Addressing, LoadBalancers, and IoT | [Networking](networking.md): VLANs, IP allocation, firewall rules, Multus, and node eligibility. |
| Metrics, alerts, and dashboards | [Monitoring](monitoring.md): Prometheus, Grafana management decision, public-path checks, Pushover, and cluster/Flux dashboards. |
| Node boot and disk protection | [Talos security](talos-security.md): Secure Boot, TPM encryption, recovery, and node conversion. |
| PR reviews | [Code review](code-review.md): requesting Claude Code and Codex reviews, security limits, and setup. |
| Manifest policies | [Linting](linting.md): policy definitions, exceptions, tests, and validation scope. |
| Explorer provider evaluations | [In-cluster evaluation](k8s-explorer-evaluation.md): corpus preparation, provider Jobs, approvals, artifacts, and cleanup. |

[Repository conventions](../AGENTS.md#patterns) and [validation commands](../AGENTS.md#validating-changes)
live in AGENTS.md. The [app-onboarding skill](../.agents/skills/add-apollo-app/SKILL.md) provides the
new-app workflow; [community discovery](../.agents/skills/community-discovery/SKILL.md) provides reusable research.
