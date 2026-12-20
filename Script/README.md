# Raspberry Pi Lite setup and troubleshooting

Use this interactive Bash script over SSH or a local console on Raspberry Pi OS Lite Buster (10), Bookworm (12), or Trixie (13). The ZIP includes the script, this README and the full operations guide. Start with a restorable boot-medium backup, the Pi’s numeric management address, and a second working SSH login. Keep the extracted files in a directory that will survive reboot.

## Run it

On the Pi, from the directory containing the downloaded archive:

```bash
# Extract the three files into a new directory. If unzip is unavailable,
# extract on your computer and copy the three files to the Pi instead.
mkdir -p "$HOME/pi-lite-toolkit"
unzip Raspberry-Pi-Lite-Toolkit.zip -d "$HOME/pi-lite-toolkit"
cd "$HOME/pi-lite-toolkit"

# Display usage.
bash pi-lite.sh -h

# Collect diagnostics only. The audit log is written under root's home.
sudo bash pi-lite.sh -t

# Start a configuration session. Each optional feature requires an affirmative answer.
sudo bash pi-lite.sh -a
```

| Flag | Action |
|---|---|
| `-h`, `--help` | Print usage without requiring root or changing the host. |
| `-t` | Inspect the OS, network, storage, memory, swap, temperatures, throttling where supported, timers, watchdog and journal. Sample MMC writes. Append to the audit log. An unfinished configuration checkpoint stays available. |
| `-a` | Identify the release and board, list interfaces and IPs, ask for confirmation, then begin a new interactive run. Refuses to replace an unfinished run. |
| `-r` | Identify the machine again and manually continue its saved run. If waiting for reboot, check the Linux boot ID first. |

Configuration needs an interactive terminal. From Windows PowerShell or another SSH client, log into the Pi first, or use `ssh -t` for an interactive remote command. Run the same copy of the script throughout an unfinished run: its saved step numbers correspond to this version. The script installs no startup unit, cron job, login hook or scheduled task to launch itself. A watchdog, service restart policy or Wi-Fi event hook that you explicitly enable performs its own configured function.

## First screen and network discovery

The script reads /etc/os-release, verifies the release and board model, then examines every interface in /sys/class/net. It reports physical Wi-Fi and Ethernet, loopback and other/virtual interfaces. It includes disconnected adapters, multiple addresses, IPv4 and IPv6 prefixes, and routes. A disconnected Ethernet interface can legitimately have no IP. Virtual bridges or VLANs may hold the management IP instead of the physical adapter. SSH endpoint details appear if the SSH_CONNECTION variable was inherited through sudo.

Illustrative output (actual timestamps, interface names and addresses will differ):

```text
2026-12-19T14:21:00-05:00 INFO  run=- step=0:inventory reboot=0 Active image: bookworm; board: Raspberry Pi 3 Model B Rev 1.2
... INFO  ... Interface eth0 (wired, down); addresses with prefixes follow
eth0             DOWN
... INFO  ... Interface wlan0 (Wi-Fi, up); addresses with prefixes follow
wlan0            UP             192.0.2.20/24 2001:db8::20/64
Continue on Raspberry Pi 3 Model B Rev 1.2 running bookworm? [y/N]
```

Press Enter or answer `n` to decline a yes/no prompt. Type `y` or `yes` to accept it. Answer value prompts with a single line. Do not enter passwords or private keys; prompts and answers are logged. Network discovery preserves the current DHCP/static addresses. The IP prompt in the IPv6 step verifies your existing IPv4 management path.

## Configuration prompts in execution order

The step numbers below are the numbers in the log and checkpoint. The script runs inventory and final acceptance on every configuration run. All other steps start with a yes/no question. Decline any change already handled by another tool.

| Step | Prompts and action | Expected result or check |
|---|---|---|
| 0 · Inventory | Confirm the detected release and board. Capture diagnostics, unit enable states, manually installed packages and package versions. | The baseline is in actions.log. A missing optional probe is marked WARN. |
| 1 · Cleanup | For each installed candidate, decide whether to disable it. Avahi requires confirmation of numeric-IP SSH. Package removal, autoremove and clearing downloaded archives are separate decisions. | Read the service state and APT simulation before confirming. Check SMB/NFS and modem dependencies on other hosts. Package removal can remove additional packages listed by APT. Buster may require saved packages to undo it. |
| 2 · Timer | Enter an existing optional timer, e.g. man-db.timer, and a calendar expression, e.g. *-*-* 03:30:00. Review the unit and systemd's date interpretation. | The timer restarts with the saved calendar override; its next actual firing is listed. Existing delay and non-calendar triggers can also apply. |
| 3 · Thermal | Choose whether to inspect temperature, throttle flags and CPU usage. | Compare measurements under the same workload before and after changing cooling or fixing a supply problem. The script leaves thermal protection enabled. |
| 4 · Application | Enter the exact long-running service name, e.g. collector.service, review the unit and confirm. | The service manager reports restart-on-failure, a ten-second delay and a five-start limit in five minutes. |
| 5 · Panic | Enter a delay from 1 to 9,999 seconds, default 10. | The effective kernel.panic value is checked immediately; this setting applies after an actual kernel panic. |
| 6 · Watchdog | Confirm watchdog0 is the intended hardware and local recovery is possible. If absent, confirm the active config.txt before adding a device-tree setting. | Manual reboot. Verification checks for the hardware device and an open watchdog descriptor owned by PID 1. Existing watchdog daemons block this step. |
| 7 · Journal | Choose persistent or volatile, then the size cap in MiB (default 32). | A tagged test record must appear in the chosen journal directory. A volatile journal loses current-boot history on reboot; remote capture or SSD storage can preserve evidence. |
| 8 · Core dumps | Confirm suppression only when systemd-coredump is the active handler. | Future full core images are disabled through a handler drop-in. Use this when the storage saving outweighs the loss of debugging evidence. |
| 9 · Wi-Fi | Choose separately for every detected Wi-Fi card. Approve installing iw if required. | The output prints the previous and new power-saving state. With NetworkManager, the active profile UUID is detected. With dhcpcd, a per-interface event hook is installed. An unassociated NetworkManager adapter can be skipped until connected. |
| 10 · IPv6 | From another client terminal establish a new login with `ssh -4 youruser@PI_IPV4`. Enter that Pi address, confirm DNS/workload access over IPv4 and the boot filename. | The script checks the address is local, preserves the single boot argument line, and requests a manual reboot. The next run checks the argument and absence of IPv6 addresses. |
| 11 · Data disk | Enter the UUID of an already formatted, backed-up external ext4 filesystem. Confirm /srv/pi-data. Optionally enter the existing writer service that should require this mount. | The script mounts and verifies the UUID and can add a service dependency. Database backup, migration, application paths and replay of queued data depend on your application. Use guide section 8.7 before deleting any old data. |
| 12 · Swap | Choose mechanism and, where prompted, capacity in MiB. For dphys disk swap, a mounted /srv/pi-data can host the file. Confirm peak RAM for RAM-only or no-swap operation. | Manual reboot. On resume, active swap type, requested size where applicable and expected backing storage are checked. Review extra swap providers before choosing none or RAM-only. |
| 13 · RAM scratch | Enter the MiB limit (default 32) for /mnt/pi-scratch. | Adds a bounded tmpfs mount if the path is empty. The job must use this directory to benefit. Files disappear on reboot and can page to disk with disk-backed swap. |
| 14 · Metadata | Choose whether to add noatime to the existing ext4 root entry. | Skips non-ext4 roots or an already configured entry. A new change requires manual reboot and a live mount-option check. |
| 15 · Overlay | Requires a separate persistent filesystem covering root's pi-lite directory. Confirm backups and off-card durable state. In raspi-config select Overlay File System and boot write protection, finish, and decline its reboot prompt. | The script checkpoints before opening the interactive tool. Reboot manually and use -r. It verifies overlay root and a read-only boot mount. Run the guide’s persistence test for your application data. |
| 16 · Acceptance | Open a fresh SSH login and test the real application. Answer yes only after it works, e.g. new UPS readings arrive in the database. | Diagnostics are logged and the checkpoint is archived. A failed acceptance leaves the run available for manual resume. |

### Release differences

| Feature | Buster | Bookworm | Trixie |
|---|---|---|---|
| Usual Wi-Fi owner | dhcpcd exit hook | NetworkManager profile | NetworkManager profile |
| Stock firmware files | /boot | /boot/firmware | /boot/firmware |
| Usual swap owner | dphys-swapfile | dphys-swapfile | rpi-swap |
| Swap choices | Disk file, zram-tools or none | Same as Buster | swapfile, zram+file, zram or none |
| System-wide /tmp | Often on root | Often on root | Commonly already tmpfs. The script uses a separate scratch mount on all releases. |
| Overlay menu | May be in Advanced Options | Usually Performance Options | Usually Performance Options |

The script checks mounted boot partitions and installed managers. A customized image can differ from the release default. Buster requires a working, trusted package source for optional installations. Other host-specific guide decisions include cooling hardware, external power recovery, log-receiver setup, collector sampling/retention policies, moving a live database and migrating the entire boot disk. These require the hardware, storage or application procedure in the guide.

## Manual reboot and resume

When a change needs a reboot, the script exits after a WAIT record. It does not issue a reboot command. Multiple selected changes can require separate reboots so each can be verified before the next.

```bash
# In the current SSH session, reboot after the script prints WAIT.
sudo reboot

# Reconnect from your SSH client. Then on the Pi:
cd "$HOME/pi-lite-toolkit"
sudo bash pi-lite.sh -r
```

Before a reboot, repeating -r prints the waiting instruction. After a new boot, -r increments the **observed reboot count for this run**, logs the completed boot and verifies the pending step. Repeated verification attempts on that same boot keep the same count. If the board rebooted several times while unattended, one changed boot ID records one observed transition. The script cannot count intervening boots it never saw.

Example sequence with an illustrative run ID and timestamp:

```text
2026-12-19T14:30:10-05:00 WAIT  run=1797700000-2500 step=10:ipv6 reboot=0 Configuration saved. Run sudo reboot, reconnect, then sudo bash pi-lite.sh -r.
2026-12-19T14:34:02-05:00 PASS  run=1797700000-2500 step=10:ipv6 reboot=1 Observed new boot ... after step ipv6
2026-12-19T14:34:02-05:00 PASS  run=1797700000-2500 step=10:ipv6 reboot=1 Completed checkpoint for ipv6
```

## Logs, checkpoints and recovery

The root account's home comes from the account database. On a standard Pi the private working directory is **/root/pi-lite**. All invocations append to the same actions.log. Records include the Pi's local date/time with UTC offset, status, run ID, step number/name and observed reboot count. Raw command output follows the corresponding INFO record. INPUT records contain the operator's answers. PASS records successful actions, SKIP records decisions, WARN records unavailable diagnostics, and FAIL/ERROR indicate problems. A completed checkpoint can follow SKIP; SKIP means the feature was left unselected. The raspi-config screen is interactive; its invocation, exit and post-reboot checks are logged.

```bash
# Show recent actions, including those from the prior boot.
sudo tail -n 100 /root/pi-lite/actions.log

# Show the pending run ID, image, step, phase, reboot count and recorded boot ID.
sudo cat /root/pi-lite/checkpoint

# Show stored configuration backups and originals that were initially absent.
sudo find /root/pi-lite -path '*/original/*' -type f -print
```

- **Interrupted command or SSH disconnect:** run -r. An unfinished edit is offered again. Review the last log entries; APT, interacting with another service or an interrupted file change may already have had an effect. The tool uses first-copy backups for files it replaces. It does not automatically roll back packages or external service actions.
- **Post-reboot check failed:** inspect the error, use -t for diagnostics, then -r. You can recheck or reopen the step to repair it. Reopening a boot-dependent step can require another reboot. If SSH is unavailable after a boot-file change, use the local console or mount the boot partition on another machine; restore the corresponding original as described in the guide.
- **Restore a config file:** under /root/pi-lite/RUN/original the directory names match the original absolute path. A .absent marker means that file was newly created. Inspect the backup before restoring it, or remove only the newly created drop-in. Restore prior service enable states from the audit log; use the guide's reload, reboot and verification steps. Restore modified Wi-Fi profile settings using the numeric value recorded before the change.
- **Overlay or tmpfs under root's home:** configuration requires durable checkpoints. Before choosing overlay, place /root/pi-lite on a separately mounted, persistent filesystem that is available at boot, confirm with `findmnt -T /root/pi-lite`, and keep the script itself on persistent storage. When root is already overlaid, disable the overlay and reboot into the writable base before making base-image changes. Writes to an active RAM overlay may disappear after reboot.
- **Concurrent launches:** a filesystem lock permits one invocation at a time. Once a run completes, its checkpoint becomes RUN/finished. The next -a starts a separate run and retains the previous log and backups.
- **SD wear:** the audit log, checkpoints and backups intentionally write to root's home. If diagnosing write volume or using this script frequently, put that directory on persistent off-card storage.

## Validation

The script has been syntax-checked with Bash. Isolated tests used simulated Buster, Bookworm and Trixie metadata, wired/Wi-Fi adapters, IPv4/IPv6 addresses, changed boot IDs, failed verification and retry. File tests exercised backup preservation and single-line boot-argument edits. Physical watchdog, cooling, radio, bootloader and storage behavior still require testing on the target Pi.
