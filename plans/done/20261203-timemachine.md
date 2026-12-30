# Time Machine

Serve a Time Machine destination over SMB from Apollo for the household MacBooks.

**Abandoned on 2026-12-29.** The operator chose to keep Mac backups off the cluster. The manifests were
removed before the app was resumed. hcc5's SSD joined Longhorn instead, alongside a matching SSD in hcc6.

## Decisions

- **Disk.** One of the Odroids' 1TB SATA SSDs replaces hcc5's unused HDD now and holds only Time Machine
  data. The operator approved reusing it on 2026-12-03. Single-node recovery had already passed, and every
  replica it held was consolidated onto hcc3. The other SSD still replaces hcc6's HDD for Longhorn in Wave 2.
- **One copy, no Longhorn.** Time Machine is already a backup, so the data lives on one disk. A Talos user
  volume, `timemachine`, is TPM-encrypted like the Longhorn volumes and mounted at `/var/mnt/timemachine`.
  A static `local` PV with node affinity to hcc5 exposes it. Backups pause while hcc5 is down.
- **No offsite copy.** No VolSync. Sending terabytes of sparsebundle to R2 costs more than it protects.
- **Image.** [`mbentley/timemachine`](https://github.com/mbentley/docker-timemachine)'s SMB variant, pinned
  by the `smb` tag's digest. Its entrypoint writes `smb.conf` with `vfs_fruit` and creates the Samba user, then
  runs the given command. The pod runs only `smbd`. The bundled Avahi, D-Bus, and NetBIOS daemons are skipped
  because Bonjour cannot reach the Macs from the HCC VLAN.
- **Discovery.** None. Each Mac points at `smb://timemachine@timemachine.${SECRET_DOMAIN}/TimeMachine` with
  `tmutil`. A fixed DNS name is less fragile than an mDNS name, which is what Time Machine records when the
  share is found through Bonjour.
- **Access.** LAN only, on LoadBalancer `192.168.21.103`, TCP 445. Default already reaches HCC.
- **Identity.** Samba needs root to switch to the backup user, so the pod runs as root with capabilities
  limited to `CHOWN`, `DAC_OVERRIDE`, `FOWNER`, `NET_BIND_SERVICE`, `SETGID`, and `SETUID`. The root
  filesystem stays writable because the entrypoint writes `/etc`. Data belongs to UID/GID 568.
- **Capacity.** `fruit:time machine max size` is `850 G`, below the SSD's 931GiB, so Time Machine prunes
  old snapshots before the filesystem fills. Every Mac on the share counts against the cap.

Sources: [mbentley's k3s example](https://github.com/mbentley/docker-timemachine/blob/master/timemachine-k3s.yaml)
and [bafulton/homelab](https://github.com/bafulton/homelab/tree/main/kubernetes/infra/time-machine),
a Talos cluster that keeps Time Machine on a dedicated drive behind a static PV.

## Committed with placeholders

The manifests merge before the hardware is ready. Two gates keep them inert:

- The Talos volume selects the SSD by serial. The placeholder `<TIMEMACHINE_SSD_SERIAL>` matches no disk, so
  applying hcc5's config does nothing until it is replaced.
- The `timemachine` Flux Kustomization has `suspend: true`. The PV and PVC reconcile, but no pod starts.

## Operator preparation

Create item `timemachine` in `hcc-apollo` with field `PASSWORD`. Samba's user is `timemachine`.

## Steps

1. Merge this PR. Flux creates the PV and PVC; the app stays suspended.
2. Drain hcc5, power it off, and swap the HDD for the SSD. Uncordon it once Ready, and wait for Longhorn
   replicas to return to healthy.
3. Find the SSD with `talosctl -n 192.168.21.5 get disks`. Confirm it is the 1TB SATA SSD, not the NVMe.
   Wipe it with `talosctl -n 192.168.21.5 wipe disk <device>`, since the old Longhorn partition leaves no
   free space for the user volume.
4. Replace the placeholder in
   [`node/hcc5/10-timemachine.yaml`](../kubernetes/apollo/bootstrap/talos/node/hcc5/10-timemachine.yaml)
   with the serial, run `task talos:render CLUSTER=apollo node=hcc5`, and apply with
   `task talos:apply CLUSTER=apollo node=hcc5`.
5. Verify with `get volumestatus u-timemachine -o yaml` that the volume is ready, LUKS2-encrypted, and
   bound to STATE, and with `get mountstatus` that `/var/mnt/timemachine` is mounted. The PV has no check
   of its own; if the directory exists without the volume behind it, the pod writes to EPHEMERAL.
6. Remove `suspend: true` from [`ks.yaml`](../kubernetes/apollo/apps/default/timemachine/ks.yaml) in a
   follow-up PR.
7. Check the pod's logs for `xattr test successful` and the detected filesystem `xfs`. If `smbd` fails for
   lack of a capability, add that one capability rather than the whole set.
8. On each Mac: `sudo tmutil setdestination -a -p smb://timemachine@timemachine.${SECRET_DOMAIN}/TimeMachine`,
   then start a backup and confirm it completes. Exclude Docker data, caches, and VM images first.

## Execution record

- [x] PR merged; PV and PVC Bound; app suspended.
- [x] SSD installed in hcc5; hcc5 Ready with its Longhorn replicas rebuilt elsewhere.
- Abandoned before the disk was wiped or the serial committed. The Talos volume was never applied and
  the app never ran. Pruning is disabled on the empty PV and PVC, so they are deleted by hand after merge.
