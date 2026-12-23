# Proxmox Server

- **Hostname:** pve
- **IP:** 192.168.1.199
- **Web UI:** https://192.168.1.199:8006
- **OS:** Proxmox VE (Debian 12 bookworm)
- **Kernel:** 6.8.12-20-pve
- **Hardware:** Supermicro X10SRA
- **CPU:** Intel Xeon E5-2690 v4 @ 2.60GHz (14 cores / 28 threads)
- **RAM:** 94 GiB (+8 GiB swap), ZFS ARC capped at 8 GiB, `vm.swappiness=10`

## Virtual Machines

As of 2026-12-23 (`qm list` / `qm config`). Balloon = minimum RAM the host may reclaim down to.

| VMID | Name | IP | RAM | Balloon min | Disks | Status | Purpose |
|------|------|----|-----|-------------|-------|--------|---------|
| 100 | jumphost | — | 8 GiB | — | 64G | stopped | Jump host |
| 101 | wireguard | 192.168.1.101 | 2 GiB | — | 10G | stopped | VPN (WireGuard) |
| 103 | cctv | 192.168.1.103 | 8 GiB | — | ct 64G + data 1T | running | CCTV / Surveillance |
| 104 | home-assistant | 192.168.1.20 | 8 GiB | — | 32G | running | Home Assistant |
| 110 | mediastack | 192.168.1.110 | 12 GiB | — | ct 64G | running | Media services |
| 120 | aiplatform | 192.168.1.120 | 20 GiB | — | ssd 256G | running | AI platform (GPU) |
| 121 | nextcloud-dpsg | 192.168.1.121 | 8 GiB | 6 GiB | ct 32G + ssd 2T | running | Nextcloud (DPSG) |
| 122 | nextcloud-wueblu | 192.168.1.122 | 8 GiB | 6 GiB | ct 32G + ssd 2T | running | Nextcloud (Wueblu) |
| 123 | nextcloud-test | 192.168.1.123 | 4 GiB | — | ct 64G + data 512G | running | Nextcloud (test) |
| 124 | nextcloud-vogt | 192.168.1.124 | 8 GiB | 6 GiB | ct 32G + data 4T | running | Nextcloud (Vogt) |

## Containers (LXC)

| CTID | Name | IP | Disk | Status | Purpose |
|------|------|----|------|--------|---------|
| 200 | nginxproxymanager | 192.168.1.200 | 4G | running | Reverse proxy (Nginx Proxy Manager) |
| 201 | data | 192.168.1.201 | 8G | running | Data services |
| 203 | plex | 192.168.1.203 | 64G | running | Plex Media Server |
| 204 | adguard | 192.168.1.204 | 2G | running | DNS ad blocking (AdGuard Home) |
| 206 | sabnzbd | 192.168.1.206 | 8G | running | Usenet downloader (SABnzbd) |
| 207 | minecraft | — | 16G | stopped | Minecraft server |
| 210 | pretix | 192.168.1.210 | 16G | running | Ticketing (Pretix) |
| 211 | limesurvey | 192.168.1.211 | 8G | running | Surveys (LimeSurvey) |
| 212 | dpsg-dolibarr | — | 16G | stopped | ERP (Dolibarr, DPSG) |
| 213 | vogt-lime | — | 8G | stopped | LimeSurvey (Vogt) |
| 214 | minecraft-dpsg | 192.168.1.214 | 8G | running | Minecraft server (DPSG) |

## Physical Disks

| Device | Size | Type | Purpose |
|--------|------|------|---------|
| sda | 3.6T | HDD | ZFS pool |
| sdb | 3.6T | HDD | ZFS pool |
| sdc | 3.6T | HDD | ZFS pool |
| sdd | 3.6T | HDD | ZFS pool |
| sde | 930.5G | SSD | Boot (LVM: pve-root 96G, pve-swap 8G, pve-data 794G) |
| sdf | 238.5G | SSD | ZFS pool |
| sdg | 238.5G | SSD | ZFS pool |
| sdh | 238.5G | SSD | ZFS pool |
| sdi | 3.6T | HDD | ZFS pool |
| sdj | 238.5G | SSD | ZFS pool |
| sdk | 7.3T | USB | Backup (/mnt/pve/usbBackup) |
| nvme0n1 | 1.8T | NVMe | LVM (win_vm) |
| nvme1n1 | 1.8T | NVMe | ZFS pool |
| nvme2n1 | 1.8T | NVMe | ZFS pool |
| nvme3n1 | 1.8T | NVMe | ZFS pool |
| nvme4n1 | 1.8T | NVMe | ZFS pool |

## ZFS Pools

`zpool list` (2026-12-23): ct 476G, 30 % used · data 18.2T raw, 36 % · ssd 7.27T raw, 24 %.

VM disks on `ssd` are thin-provisioned (`pvesm set ssd --sparse 1`, `refreservation=none` on the
existing zvols). Before that, the thick zvols reserved their full size and Proxmox showed the pool as
94.5 % full although only 24 % was allocated. The NC data disks on `ssd` (121, 122) have `discard=on`;
run `fstrim -av` in the guests after large deletions. `zfs-auto-snapshot` is active on the whole
`ssd` pool, including VM 120.

### ct — Container Storage (Mirror)

| Pool | Layout | Size | Mountpoint |
|------|--------|------|------------|
| ct | 2x mirror (4x SanDisk 256G SSD) | 476G | /ct |

```
mirror-0: SanDisk SDSSDH3 256G (×2)
mirror-1: SanDisk SDSSDH3 256G (×2)
```

Last scrub: 2026-03-08 — 0 errors

### data — HDD Data Pool (RAIDZ1)

| Pool | Layout | Size | Mountpoint |
|------|--------|------|------------|
| data | raidz1 (5x WD Red 4T) | 18.2T raw | /data |

```
raidz1-0: 5x WDC WD40EFZX 4TB
```

Last scrub: 2026-03-08 — 0 errors

### ssd — NVMe Storage (RAIDZ1)

| Pool | Layout | Size | Mountpoint |
|------|--------|------|------------|
| ssd | raidz1 (4x WD Red SN700 2T NVMe) | 7.27T raw | /ssd |

```
raidz1-0: 4x WD Red SN700 2TB NVMe
```

Last scrub: 2026-03-08 — 0 errors

## Network Bridges

| Bridge | IP | Subnet | Port | Purpose |
|--------|----|--------|------|---------|
| vmbr0 | 192.168.1.199 | /23 | eno1 | Main LAN (gateway 192.168.0.1) |
| vmbr1 | 172.16.0.5 | /24 | eno2 | Secondary network |

## GPU

- **NVIDIA Tesla P40** (24 GiB GDDR5X VRAM)
- PCI passthrough to aiplatform (VM 120)
- TDP: 250W
- VM 120 uses CPU type `host` (the Context Chat embedding server needs AVX2)
- With the current Ollama build, models with an embedding length above 4096 crash on this card — see [services/ai_plattform/SETUP-GUIDE.md](../services/ai_plattform/SETUP-GUIDE.md#model-choice-on-the-tesla-p40)

## Backup Jobs

| Schedule | VMs/CTs | Target | Retention | Notes |
|----------|---------|--------|-----------|-------|
| Daily 4:30 | 121, 122, 123, 124 (Nextcloud) | localBackup | last=3, daily=1, weekly=1, monthly=1 | zstd, fleecing enabled |
| Daily 3:00 | 121, 122, 123, 124 (Nextcloud) | usbBackup | last=3, daily=1, monthly=1 | zstd, offsite copy |
| Sun 2:00 | 101, 103, 104, 105, 110, 120 (Core VMs) | localBackup | default | zstd |
| Sun 1:00 | 200, 210, 214 (Containers) | localBackup | default | zstd |

## Notes

- USB backup drive (7.3T) mounted at /mnt/pve/usbBackup, 304G used
- Boot drive 32% used (29G/94G)
- Memory tuning (2026-12-23): running VMs had 92 GiB assigned on a 94 GiB host plus an uncapped
  ZFS ARC (`c_max` 93 GiB), so the host swapped 7.5 GiB and IO pressure was ~11 %. Fix: ARC capped at
  8 GiB (`/etc/modprobe.d/zfs.conf: options zfs zfs_arc_max=8589934592`, then `update-initramfs -u -k all`),
  `vm.swappiness=10` (`/etc/sysctl.d/90-swappiness.conf`), cctv 16→8 GiB, aiplatform 24→20 GiB,
  nextcloud-test 8→4 GiB, ballooning (min 6 GiB) on 121/122/124. Afterwards: swap 0, ~14 GiB free.
  KSM is active and shares ~5 GiB between the similar Nextcloud VMs.
- RAM/balloon/discard changes only take effect after a stop/start from Proxmox (`qm reboot <id>`),
  not a reboot inside the guest.
- Autoballooning starts above 80 % host RAM usage and shrinks VMs down to their balloon minimum —
  4 GiB was too little for the AIO VMs (3.2 GiB in use, no swap in the guests), hence 6 GiB.
- Firewall: disabled
- Nextcloud VMs backed up both locally and to USB (redundant)
- Containers 201 (data), 203 (plex), 204 (adguard), 206 (sabnzbd), 211 (limesurvey) are NOT backed up
- Stopped VMs/CTs (207, 212, 213) are NOT backed up
