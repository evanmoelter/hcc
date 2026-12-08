# Time Machine

Samba serves a Time Machine share to the household Macs at `timemachine.${SECRET_DOMAIN}` (`192.168.21.103`),
LAN only. The [rollout plan](../plans/20261203-timemachine.md) records the decisions and activation steps.

## Storage

The share lives on hcc5's 1TB SATA SSD, outside Longhorn. Talos encrypts it as the `timemachine` user volume,
selected by serial, and mounts it at `/var/mnt/timemachine`; a static `local` PV pins the pod to hcc5.
Talos propagates user volumes into the kubelet, so no kubelet `extraMounts` entry is needed.
There is one copy and no offsite backup: the share is itself a backup. Backups pause while hcc5 is down.

The PV does not check that the volume is mounted. If the directory exists without the volume behind it,
such as after a failed TPM unlock, the pod writes to EPHEMERAL. After replacing the disk or rebuilding hcc5,
confirm `/var/mnt/timemachine` in `talosctl get mountstatus` before the pod starts.

`fruit:time machine max size` caps the share at `850 G`, below the disk's size, so Time Machine prunes old
snapshots before the filesystem fills. Every Mac on the share counts against the same cap.

## Runtime

The [`mbentley/timemachine`](https://github.com/mbentley/docker-timemachine) entrypoint generates `smb.conf`
and the Samba user from environment variables, then the pod runs `smbd` alone. Its Avahi, D-Bus, and NetBIOS
daemons are skipped: Bonjour cannot cross from the HCC VLAN to the Macs.

Samba switches to the backup user, so the container runs as root with a reduced capability set and a writable
root filesystem. Data belongs to UID/GID 568. The password comes from the `timemachine` item's `PASSWORD` field.

## Connecting a Mac

Point the Mac at the share by name rather than browsing for it. `-p` prompts for the share's password:

```sh
sudo tmutil setdestination -a -p smb://timemachine@timemachine.${SECRET_DOMAIN}/TimeMachine
```

Exclude Docker data, caches, and VM images from Time Machine to stay within the cap.
