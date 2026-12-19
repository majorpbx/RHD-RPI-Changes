# RHD-RPI-Changes [Yes, AI was used to speed up the process of creation.]

I'll be going through these changes on the various Pi's I own and make changes and comments where necessary.

# Raspberry Pi Lite Troubleshooting & Configuration Guide
**Buster · Bookworm · Trixie | SSH administration**

Use this guide on an already-installed Raspberry Pi OS Lite system. Start with sections 1 and 2. Then apply only the sections that address a measured problem or an unwanted feature. Run each shell block on the Pi as your ordinary SSH user unless it says **client**. A planned reboot disconnects both SSH sessions. Reconnect before running the next block.

| Check | Buster (10) | Bookworm (12) | Trixie (13) |
|---|---|---|---|
| Usual network owner | dhcpcd and wpa_supplicant | NetworkManager | NetworkManager |
| Usual firmware configuration | /boot/config.txt | /boot/firmware/config.txt | /boot/firmware/config.txt |
| Usual swap manager | dphys-swapfile | dphys-swapfile | rpi-swap, typically zram with backing storage |
| Typical /tmp on Debian base | Root filesystem unless separately mounted | Root filesystem unless separately mounted | Normally tmpfs; verify on the Pi |

**How to use the procedures.** Start with section 1. Each release note applies to the steps, configuration edits, verification and rollback that follow it. “All three” means Buster, Bookworm and Trixie. If an upgraded or customized image uses a different manager, follow the branch for the manager you actually found. Run command blocks in order within your chosen branch. Run an alternative or rollback block only when you choose that outcome. Shell comments beginning with # can be copied along with the commands. Configuration examples belong in the named file or editor. Variables set in one SSH session must be set again after reconnecting. A simulation flag such as apt-get -s previews changes.

[Release notes for Trixie temporary storage](https://www.debian.org/releases/trixie/release-notes/issues.en.html) · [Bookworm logging changes](https://www.debian.org/releases/bookworm/arm64/release-notes/ch-information.en.html) · [Raspberry Pi Bookworm networking changes](https://pip.raspberrypi.com/categories/685-app-notes-guides-whitepapers/documents/RP-006519-WP/Transitioning-from-Bullseye-to-Bookworm.pdf)

Buster is a legacy deployment. Debian's ordinary Buster LTS coverage ended in June 2024. Plan migration to a supported, board-compatible image. Keep a working Buster image and matching packages if a legacy application requires it. [Debian release lifecycle](https://www.debian.org/releases/buster/)

## 1. Preserve remote access and record the baseline

**Release applicability.** All three use the same SSH and storage checks. On stock Buster look for dhcpcd; on Bookworm and Trixie look for NetworkManager. Record the active SSH service or socket on the actual Pi.

1. Take a restorable SD/SSD image or verify an existing backup before changing boot settings or removing packages. Keep a spare boot medium for unattended systems. A package list alone cannot restore application data.
2. Record the actual SSH server address and check your route to the client. If the connection uses a VPN, tunnel, jump host, custom port or firewall, preserve that entire path. If you use a DHCP address, reserve it in the router or confirm you can rediscover it after reboot.
3. Open a **second SSH login from your client**, using the same credentials and port but the numeric address. Leave the first session open. A working old session alone does not prove that new logins work.

```bash
# Identify the OS release and codename.
cat /etc/os-release
# Print the board model without its terminating NUL; echo supplies a newline.
tr -d '\0' </proc/device-tree/model; echo
# Print the running kernel release.
uname -r
# Show both endpoints and ports for this SSH session.
printf 'SSH client IP, client port, server IP, server port: %s\n' "$SSH_CONNECTION"
# List addresses and interfaces in brief form.
ip -br addr
# Show the IPv4 routing table.
ip route
# Look up the return route to this SSH client.
ip route get "${SSH_CONNECTION%% *}"
# Identify active SSH and network-management units.
systemctl is-active ssh.service ssh.socket NetworkManager dhcpcd systemd-networkd
# List listening TCP/UDP sockets, numeric ports and owning processes.
sudo ss -lntup
# Identify the root mount and list filesystems on attached devices.
findmnt /; lsblk -f
# Check free disk space on root and /var.
df -h / /var
# Show available RAM and total swap.
free -h
# List active swap devices, files and priorities.
sudo swapon --show
```

An inactive or missing alternative in the service list is expected. For IPv6 use the address shown for the current SSH connection. On the **client**, substitute your current username, port and Pi address for the example values.

```bash
# From the client, open a second login using the numeric address and actual port.
ssh -p 22 youruser@192.0.2.10
```

Save an inventory. The final line prints the directory to use for comparisons after reboot.

```bash
# Build a dated inventory directory name.
audit="$HOME/pi-audit-$(date +%Y%m%d-%H%M%S)"
# Create it with access limited to your account.
mkdir -m 700 "$audit"
# Save package names, status and installed versions.
dpkg-query -W -f='${db:Status-Abbrev}\t${binary:Package}\t${Version}\n' > "$audit/packages.tsv"
# Save packages marked as manually installed.
apt-mark showmanual > "$audit/manual-packages.txt"
# Save installed unit files and their enable states.
systemctl list-unit-files --no-pager > "$audit/unit-files.txt"
# Save loaded units and runtime states.
systemctl list-units --all --no-pager > "$audit/units.txt"
# Save scheduled timers, including inactive ones.
systemctl list-timers --all --no-pager > "$audit/timers.txt"
# Save listening ports and owning processes.
sudo ss -lntup > "$audit/listeners.txt"
# Print the directory to retain for rollback comparisons.
printf 'Inventory: %s\n' "$audit"
```

## 2. Remove only what the appliance does not use

**Release applicability.** All three use APT and systemd. Each cleanup example is conditional on finding that package, unit and workload on your Pi.

### Find what actually consumes resources

**Release applicability.** All three use these process and unit inventories. An empty socket, path or timer list for a candidate means that activation method was not found.

```bash
# Identify the default boot target.
systemctl get-default
# List failed units that existed before cleanup.
systemctl --failed
# List currently running system services.
systemctl list-units --type=service --state=running --no-pager
# List socket-activated services.
systemctl list-sockets --all --no-pager
# List timers and their next runs.
systemctl list-timers --all --no-pager
# List filesystem path triggers.
systemctl list-units --type=path --all --no-pager
# Show the 20 processes with the most resident RAM.
ps -eo pid,comm,%cpu,%mem,rss --sort=-rss | head -21
# Capture one process/load snapshot.
top -b -n 1 | head -30
# Rank the 30 largest installed-size entries in KiB.
dpkg-query -W -f='${Installed-Size}\t${binary:Package}\n' | sort -nr | head -30
# Show the ordered dependencies that held up boot.
systemd-analyze critical-chain
```

RSS and Installed-Size use KiB here. A large package can cost disk space while consuming zero CPU at idle. A timer's associated service can complete between samples. Check its journal before attributing a spike to it. A target named graphical.target can exist on Lite with no display manager running. Changing targets solely for the name offers little benefit.

| Candidate, when installed | Disable or remove only if… | What to retain or inspect |
|---|---|---|
| avahi-daemon | Nobody uses hostname.local, mDNS or DNS-SD discovery | Prove a second login by IP. Check both the socket and service. |
| bluetooth, hciuart, bluez | No Bluetooth keyboard, BLE sensors, serial link or provisioning uses them | Inventory USB and onboard radios. Keep Wi-Fi firmware on combo-radio boards. |
| cups, cups-browsed | The Pi never prints or serves printers | Inspect cups.service, cups.socket and cups.path. |
| ModemManager | There is no cellular modem, fallback uplink or managed WWAN device | Check the current route and any backup route. |
| triggerhappy | No hardware key/button launches a local action | Check /etc/triggerhappy/triggers.d and any socket. |
| smbd, nmbd, nfs-server, rpcbind | No local clients, shares, NFS mounts or network root depend on them | Inspect findmnt, /etc/fstab, exports and backups. |
| VNC server, Raspberry Pi Connect, web servers | No remote shell fallback, dashboard, API or reverse proxy uses them | Check user services as well as system services. |
| Compilers, headers, samples, documentation | Storage is scarce and no build, DKMS driver or maintenance workflow needs them | Remove specific packages. Preserve tools required by the deployed application. |

Keep the active SSH service or socket, networking, DNS, DHCP, Wi-Fi authentication, firewall, storage and mount services, udev, D-Bus, logging, time synchronization, package maintenance, kernel, bootloader and firmware. Preserve the appliance's own jobs. For example, a NUT UPS monitor, chrony/PTP grandmaster or power collector may run perfectly headless and still be central to the Pi's purpose. Keep a local getty for recovery. Skip missing candidates.

### Trial one change before removing its package

**Release applicability.** All three use the same Avahi trial and rollback. Buster may require a matching archive or cached package to reinstall; verify availability before removing it on any release.

Example for Avahi **only after confirming numeric-IP SSH and no discovery dependency**. Use the same inspection sequence for each candidate, checking its own activators.

```bash
# Inspect the service and socket status.
systemctl status avahi-daemon.service avahi-daemon.socket --no-pager
# Record whether each starts automatically.
systemctl is-enabled avahi-daemon.service avahi-daemon.socket
# Inspect activation relationships.
systemctl show avahi-daemon.service -p TriggeredBy -p Triggers
# List systemd units depending on Avahi.
systemctl list-dependencies --reverse avahi-daemon.service
# List installed packages declaring reverse dependencies.
apt-cache rdepends --installed avahi-daemon
```

Reverse dependencies are a starting point. Custom scripts and other machines can use the service without declaring a package dependency. Stop the activators and service together for a reversible trial. Verify a new SSH login and exercise the Pi's real workload.

```bash
# Stop both activation socket and daemon for the trial.
sudo systemctl stop avahi-daemon.socket avahi-daemon.service
# Confirm both are inactive.
systemctl is-active avahi-daemon.socket avahi-daemon.service
```

If the trial succeeds, persist it. The following two blocks are alternatives: disable to keep the change, or enable to undo it. A disabled service may still be activated by another unit or D-Bus. Investigate an unexpected restart before considering stronger measures. For rollback, restore the enabled and running states you recorded. The rollback below assumes both units were enabled and active.

```bash
# Keep the successful trial across boots by disabling both units.
sudo systemctl disable avahi-daemon.socket avahi-daemon.service
```

```bash
# Rollback only: enable both units and start them now if that matches the recorded state.
sudo systemctl enable --now avahi-daemon.socket avahi-daemon.service
```

If you also need the disk space, preview the removal. Inspect **every** package in the removal list, including metapackages. Stop if the plan includes anything you need. Check that a reinstall candidate is available and back up relevant configuration before proceeding, especially on Buster.

```bash
# Check for an available reinstall candidate.
apt-cache policy avahi-daemon
# Simulate package removal and inspect the complete plan.
sudo apt-get -s remove avahi-daemon
```

```bash
# Remove the reviewed package while keeping its packaged configuration.
sudo apt-get remove avahi-daemon
# Preview dependencies APT now considers removable.
sudo apt-get -s autoremove
```

Run the next command only if you accept the entire simulated autoremove list. Mark an incorrectly auto-installed package that you directly depend on as manual using `sudo apt-mark manual PACKAGE` with its actual name, then simulate again. Prefer remove initially. Purge also deletes packaged configuration. Avoid wildcard purges.

```bash
# Apply the reviewed autoremove transaction.
sudo apt-get autoremove
# Read the package transaction history; press q to exit.
less /var/log/apt/history.log
```

Rollback the example with `sudo apt-get install avahi-daemon`. Reinstall any other required packages listed in the removal transaction and restore their prior unit states. For cache-only cleanup, `sudo apt-get clean` frees downloaded archives. Keep those archives if they are your Buster reinstall source.

### Review automatic jobs individually

**Release applicability.** All three can run cron, system timers and per-user timers. Which one owns a job depends on the installed package version; inspect each before editing.

```bash
# List system timers.
systemctl list-timers --all --no-pager
# List this account’s timers.
systemctl --user list-timers --all --no-pager
# Find services running under this account.
systemctl --user list-units --type=service --state=running
# Read this user's cron entries.
crontab -l
# Read root's cron entries.
sudo crontab -l
# List packaged cron schedules.
sudo ls -la /etc/cron.d /etc/cron.*ly
# Read the system crontab and its account fields.
sudo cat /etc/crontab
# Check for legacy startup and missed-job scheduling files.
sudo ls -l /etc/rc.local /etc/anacrontab 2>/dev/null
```

A missing crontab is normal. User commands cover the logged-in account. Inspect service accounts separately if they schedule work. Look for backup jobs, @reboot entries, custom units and duplicate schedulers. If two schedulers run one collector, establish which one owns it before disabling the duplicate.

Inspect a timer and the job it triggers, for example:

```bash
# Read the APT timer and the service it starts.
systemctl cat apt-daily.timer apt-daily.service
# Read that service’s log for the last week.
sudo journalctl -u apt-daily.service --since '7 days ago' --no-pager
```

Keep security updates, clock synchronization, log rotation, tmpfiles cleanup, certificate renewal on hosts serving TLS, and fstrim on suitable SSDs. If an optional timer conflicts with peak load, reschedule it. Example for an installed mandb timer named **man-db.timer**. First inspect its own schedule and randomized delay. Choose a quiet hour in the Pi's local time zone.

```bash
# Check the time zone used by the scheduler.
timedatectl
# Inspect existing dates, delay and catch-up behavior.
systemctl cat man-db.timer
# Validate and display the next matching local time.
systemd-analyze calendar '*-*-* 03:30:00'
# Open a persistent timer override for editing.
sudo systemctl edit man-db.timer
```

Enter the following **unit configuration** in the editor. The empty assignment clears inherited calendar expressions. Keep any existing administrator settings. Persistent timers can catch up after downtime.

The [Timer] section clears inherited calendar times, schedules 03:30 daily and allows up to ten minutes of randomized delay.

```ini
[Timer]
OnCalendar=
OnCalendar=*-*-* 03:30:00
RandomizedDelaySec=10m
```

```bash
# Reload unit definitions.
sudo systemctl daemon-reload
# Rearm the timer using the new schedule.
sudo systemctl restart man-db.timer
# Confirm the next actual run time.
systemctl list-timers --all man-db.timer
```

To undo, inspect the drop-in path with `systemctl cat man-db.timer`. If you created an override containing only these three settings, remove that file with `sudo rm /etc/systemd/system/man-db.timer.d/override.conf` after confirming the path. If it contains other settings, use `sudoedit /etc/systemd/system/man-db.timer.d/override.conf` to remove just the added lines. Repeat the reload, restart and timer-list commands above to verify the original schedule. For a cron job owned by your account, save `crontab -l` before using `crontab -e`. Comment out one unwanted line and restore it to undo. Edit root's jobs with `sudo crontab -e`. Leave the cron daemon running for remaining jobs.

## 3. Reduce thermal throttling

**Release applicability.** All three use the same measurements and cooling steps for a given board. Model, firmware and cooler determine thermal behavior. For firmware edits use /boot/config.txt on stock Buster and /boot/firmware/config.txt on stock Bookworm or Trixie.

1. Measure during the real workload. In a second SSH window run the monitor below. Use Ctrl+C to stop. If vcgencmd is missing, use the sysfs fallback. Check the board model from section 1. A Pi 3 Model B V1.2 and a 3 B+ have different thermal behavior.
2. Identify persistent CPU consumers with top. Reduce redundant polling, overlap between scheduled jobs, and excessive worker counts. Check load again under the same input. Lowering process priority alone may still let a job consume a whole idle core.
3. Shut down with `sudo poweroff`, wait for shutdown and disconnect power before changing cooling. Clear the intake and exhaust, provide airflow through the enclosure, and fit a board-compatible heatsink or cooler with its specified thermal interface. For sustained load in an enclosed Pi 3B, moving air over the heatsink can matter more than a larger passive sink. Verify the fan runs under load if it is temperature-controlled.
4. Check the supply and cable if undervoltage flags appear. Use a supply rated for that Pi plus its peripherals. Remove custom overclock/overvoltage settings if present. Inspect the active config and included files first. Back up the actual file before editing it. Preserve temperature protections. Raising the thermal limit can hide a cooling problem.
5. Repeat the **same workload for the same duration** and compare stabilized temperature, current flags and workload throughput. Historical flags persist until reboot. Use a fresh boot when comparing their appearance.

```bash
# Every two seconds, show SoC temperature, throttle flags and the current Arm clock; Ctrl+C ends monitoring.
sudo watch -n 2 'vcgencmd measure_temp; vcgencmd get_throttled; vcgencmd measure_clock arm'
```

The loop reads each available thermal sensor name, skips unreadable values and divides millidegrees by 1,000. Then top ranks live processes by CPU use; press q to exit.

```bash
for z in /sys/class/thermal/thermal_zone*; do
    [ -r "$z/temp" ] || continue
    printf '%s ' "$(cat "$z/type")"
    awk '{printf "%.1f C\n", $1/1000}' "$z/temp"
done
top -o %CPU
```

| Condition reported by get_throttled | Active bit mask | Seen since boot |
|---|---|---|
| Undervoltage | 0x1 | 0x10000 |
| Arm frequency capped | 0x2 | 0x20000 |
| Throttling | 0x4 | 0x40000 |
| Soft temperature limit (where supported) | 0x8 | 0x80000 |

Bits combine. For example, 0x50000 records past undervoltage and throttling with neither currently active. Correlate flags with temperature and power. Frequency also falls normally at idle. [Pi thermal management](https://www.raspberrypi.com/documentation/computers/raspberry-pi.html) · [vcgencmd reference](https://www.raspberrypi.com/documentation/computers/os.html#vcgencmd)

## 4. Increase swap without losing the SSH session to memory pressure

**Release applicability.** Buster and Bookworm normally use branch A. Trixie normally uses branch B. Use the inspection below to confirm before editing.

Measure under normal and peak load. In vmstat, watch repeated si/so activity in the interval rows alongside responsiveness. A little used swap with idle swap I/O can be normal. Continuous paging on microSD can cause long SSH stalls and storage wear. Reduce the workload or use suitable SSD storage for sustained paging. Extra swap chiefly helps short peaks.

```bash
# Check available RAM.
free -h
# Identify current swap and its owner from the path.
sudo swapon --show
# Take six samples two seconds apart; use interval rows to assess paging.
vmstat 2 6
# Check the space available for a swap file.
df -h /var
# Identify the filesystem containing /var.
findmnt -T /var
# Show installation status for both candidate swap managers.
dpkg-query -W -f='${db:Status-Abbrev} ${binary:Package}\n' dphys-swapfile rpi-swap 2>/dev/null
# List loaded swap units.
systemctl list-units --type=swap --all
# Show active fstab entries so you can identify separately configured swap.
grep -Ev '^[[:space:]]*(#|$)' /etc/fstab
```

Use one branch. Check actual free space on the swap file's filesystem. Allow space for the intended file, logs, updates and application growth. The 2 GiB examples assume your current swap is smaller and the filesystem has headroom. On a read-only or overlay-root appliance, confirm changes persist on the writable underlying filesystem before proceeding. If another manager or a dedicated swap partition owns swap, keep that arrangement until you deliberately plan a migration. Avoid live swapoff over SSH on a memory-constrained Pi.

For a system where SD wear is the priority, section 8.4 covers SSD-backed and RAM-only alternatives.

### A. Buster or Bookworm with dphys-swapfile

**Release applicability.** Buster and Bookworm follow these same steps when dphys-swapfile is enabled. On stock Trixie skip to branch B.

Verify the service is enabled at boot, inspect the configured path and size cap, and back up its configuration. The backup command preserves the first backup on reruns.

```bash
# Check whether dphys starts at boot.
systemctl is-enabled dphys-swapfile.service
# Review its current size, cap and path.
sudo cat /etc/dphys-swapfile
# Keep a first-copy backup of the configuration.
sudo cp -an /etc/dphys-swapfile /etc/dphys-swapfile.pre-lite-guide
# Open the file to set size and cap.
sudoedit /etc/dphys-swapfile
```

Set one active assignment for each of the following **configuration lines**. These values are MiB. Set a higher cap as well if deliberately choosing a larger size. If the service is disabled, confirm it is intended to own swap before enabling it with `sudo systemctl enable dphys-swapfile.service`.

CONF_SWAPSIZE requests 2,048 MiB and CONF_MAXSWAP sets the allowed maximum to the same value.

```ini
CONF_SWAPSIZE=2048
CONF_MAXSWAP=2048
```

Use a planned reboot to resize at startup. Reconnect and verify the file and effective size.

```bash
# Reboot to create and activate the new swap size at startup; reconnect over SSH.
sudo reboot
```

```bash
# Check effective swap capacity in bytes.
sudo swapon --show --bytes
# Check how much swap Linux reports.
free -h
# Read this boot’s setup messages for failures or size limits.
sudo journalctl -b -u dphys-swapfile.service --no-pager
```

Rollback: restore the saved file with `sudo cp -a /etc/dphys-swapfile.pre-lite-guide /etc/dphys-swapfile` and reboot. [dphys-swapfile manual](https://manpages.debian.org/bookworm/dphys-swapfile/dphys-swapfile.8.en.html)

### B. Trixie with rpi-swap

**Release applicability.** Trixie with rpi-swap uses this drop-in. Stock Buster and Bookworm use branch A and will not read this file.

Identify the active mechanism and existing overrides. With zram+file, /dev/zram0 is the swap device and the backing file accepts writeback. Its size does not add directly to the displayed swap total.

```bash
# Read rpi-swap defaults and local settings.
sudo cat /etc/rpi/swap.conf
# List installed override files.
ls -l /etc/rpi/swap.conf.d/ 2>/dev/null
# Identify the swap unit currently in use.
systemctl list-units --type=swap --all
# Inspect compressed RAM devices.
zramctl
```

Choose **one** example. They use the same new local drop-in name. If that file already exists, inspect and back it up before replacing it. A later-sorting override can take precedence.

**Option 1 — Keep compressed swap with file writeback.** This example requests 2 GiB of logical zram capacity and a 2 GiB backing file. The RAM used by zram grows with compressed contents. On small boards the achievable capacity depends on the data's compressibility. Keep the disk-space guard in effect.

Create the override directory, then write the configuration through tee. Mechanism selects compressed swap with file writeback. FixedSizeMiB requests the size and MaxSizeMiB sets the cap separately for zram and the backing file.

```bash
sudo install -d -m 0755 /etc/rpi/swap.conf.d
sudo tee /etc/rpi/swap.conf.d/90-lite-capacity.conf >/dev/null <<'EOF'
[Main]
Mechanism=zram+file
[Zram]
FixedSizeMiB=2048
MaxSizeMiB=2048
[File]
FixedSizeMiB=2048
MaxSizeMiB=2048
EOF
```

**Option 2 — Use a traditional 2 GiB disk swap file.** Choose this when you specifically need disk-backed swap exposed directly to Linux.

Create the override directory, then write the alternative file through tee. Mechanism selects direct disk swap. FixedSizeMiB requests 2 GiB and MaxSizeMiB sets the file-size cap.

```bash
sudo install -d -m 0755 /etc/rpi/swap.conf.d
sudo tee /etc/rpi/swap.conf.d/90-lite-capacity.conf >/dev/null <<'EOF'
[Main]
Mechanism=swapfile
[File]
FixedSizeMiB=2048
MaxSizeMiB=2048
EOF
```

```bash
# Reboot to apply the chosen rpi-swap configuration; reconnect over SSH.
sudo reboot
```

After reconnecting, expect /dev/zram0 for the first choice or a file (normally /var/swap) for the second. If smaller than expected, check available storage, MaxDiskPercent, other overrides and boot messages.

```bash
# Verify the active swap type and exact capacity.
sudo swapon --show --bytes
# Check the total available to Linux.
free -h
# Check whether a zram device exists.
zramctl
# Inspect the apparent backing-file size at the default path.
sudo ls -lh /var/swap
# Find swap setup messages and errors from this boot.
sudo journalctl -b --no-pager | grep -Ei 'rpi-swap|swapfile|zram'
```

Rollback: remove only the new override with `sudo rm /etc/rpi/swap.conf.d/90-lite-capacity.conf` or restore its prior contents if it existed. Reboot and check swapon again. [Raspberry Pi swap manager](https://github.com/raspberrypi/rpi-swap) · [Maintainer's swap-file example](https://forums.raspberrypi.com/viewtopic.php?t=392530)

## 5. Recover automatically at the right level

**Release applicability.** All three support service restarts, panic recovery and a systemd runtime watchdog. The board, firmware and installed watchdog driver determine device and early-boot support.

| Failure | Recovery mechanism | Coverage limit |
|---|---|---|
| A long-running collector exits with an error | systemd restarts that service | A process that stays alive while stuck needs an application health check. |
| Kernel panic | Kernel reboots after a delay | Requires the panic path to execute. |
| Running kernel or PID 1 freezes | Hardware watchdog resets the Pi if servicing stops | A Wi-Fi outage or stuck application may leave the watchdog serviced. |
| Boot stalls before PID 1 arms the watchdog | Supported bootloader/firmware watchdog or external supervisor | Board and firmware dependent. Test with a spare boot medium. |
| Clean halt/poweroff, power loss, or repeated failed boots | Independent power control, UPS or site intervention | A powered-off OS cannot execute a restart job. |

### 5.1 Restart a failed application

**Release applicability.** All three use the same systemd service override. Select the real service name and retain its existing activation method.

For an existing long-running service, substitute its real unit name. Inspect its unit and existing overrides. Skip this for one-shot jobs and intentional clean exits. If a foreground process exits successfully on a failure, correct its exit status or deliberately choose a different restart policy.

```bash
# Prompt for the existing application unit name.
read -r -p 'Existing long-running unit (including .service): ' appunit
# Display its current definition, then open its local override if the lookup succeeds.
systemctl cat "$appunit" && sudo systemctl edit "$appunit"
```

Add the following **unit settings**, preserving existing overrides. The start limit prevents rapid restart loops.

[Unit] allows five starts in a 300-second window. [Service] restarts the process after a failure and waits ten seconds between attempts.

```ini
[Unit]
StartLimitIntervalSec=300
StartLimitBurst=5

[Service]
Restart=on-failure
RestartSec=10s
```

```bash
# Reload the edited unit definition.
sudo systemctl daemon-reload
# Verify the restart policy, wait time and burst limit.
systemctl show "$appunit" -p Restart -p RestartUSec -p StartLimitBurst
# Check how the unit starts at boot.
systemctl is-enabled "$appunit"
# Inspect the last 40 messages for application errors.
sudo journalctl -u "$appunit" -n 40 --no-pager
```

For an application intended to start at boot, enable its installable unit with `sudo systemctl enable "$appunit"`. A static unit can start through a dependency or activation unit. A normal systemctl stop is intentional and suppresses restart. If rate-limited, correct the fault, run `sudo systemctl reset-failed "$appunit"` and `sudo systemctl start "$appunit"`. Undo by removing only the settings you added and reloading systemd.

### 5.2 Reboot after a kernel panic

**Release applicability.** All three use the same kernel.panic sysctl and drop-in. Check its effective value after reboot on each host.

Record the current value first. A positive value requests a reboot that many seconds after a panic. This example allows ten seconds. An OOM kill, dropped SSH link or ordinary hung task does not by itself invoke the panic handler.

```bash
# Record the current panic timeout.
sysctl kernel.panic
# Write a persistent ten-second panic timeout.
printf '%s\n' 'kernel.panic = 10' | sudo tee /etc/sysctl.d/90-lite-panic.conf
# Load only that settings file now.
sudo sysctl -p /etc/sysctl.d/90-lite-panic.conf
# Verify the live kernel value.
sysctl kernel.panic
```

Use a new drop-in name or preserve existing contents. Verify again after reboot. To undo, remove your new file and reboot to reapply the prior boot policy. Preserve normal OOM and lockup handling unless testing a specific fault on a recoverable system. [Linux kernel panic setting](https://docs.kernel.org/admin-guide/sysctl/kernel.html#panic)

### 5.3 Arm a hardware watchdog for runtime freezes

**Release applicability.** All three can use a supported hardware watchdog. For device-tree edits, stock Buster uses /boot/config.txt; Bookworm and Trixie use /boot/firmware/config.txt. Check actual ownership and device state on every release.

Use a **single watchdog owner**. If an existing watchdog daemon or unit already handles the device, inspect it and keep that arrangement unless deliberately migrating. A watchdog can reset a Pi under severe scheduler or storage stalls. Schedule the change when boot media or independent power control is accessible.

List watchdog nodes and driver entries. The loop prints each readable device identity. The last three commands check for other watchdog owners, query systemd’s requested timeout and show recent watchdog messages from this boot.

```bash
ls -l /dev/watchdog* /sys/class/watchdog/ 2>/dev/null
for f in /sys/class/watchdog/watchdog*/identity; do
    [ -r "$f" ] && cat "$f"
done
systemctl status watchdog.service wd_keepalive.service --no-pager
systemctl show -p RuntimeWatchdogUSec
sudo journalctl -b --no-pager | grep -i watchdog | tail -30
```

If a hardware device already exists, skip firmware edits. If absent, identify the mounted boot filesystem using the release table and the commands below. A placeholder config on the root filesystem may not control boot.

Find the mounted firmware partition, assign its config.txt path to cfg, then locate watchdog settings, model filters and include directives in that file.

```bash
findmnt /boot/firmware || findmnt /boot
cfg=
if mountpoint -q /boot/firmware; then
    cfg=/boot/firmware/config.txt
elif mountpoint -q /boot; then
    cfg=/boot/config.txt
fi
if [ -z "$cfg" ]; then echo "Stop here: locate the mounted boot partition."; fi
[ -n "$cfg" ] && sudo grep -nEi 'watchdog|^\[|^include' "$cfg"
```

On a board/firmware supporting the Pi watchdog device-tree parameter, back up the active file and enable it under an unconditional [all] section. Resolve conflicting watchdog settings in included files. This path arms the runtime watchdog after Linux starts.

```bash
# Preserve the first backup of the active boot configuration.
sudo cp -an "$cfg" "$cfg.pre-lite-guide"
# Open it to enable the watchdog hardware.
sudoedit "$cfg"
```

[all] applies the setting across model filters; dtparam requests the board's watchdog device.

```ini
[all]
dtparam=watchdog=on
```

If you changed firmware configuration, run `sudo reboot`, reconnect, and repeat the device checks. Continue only if the hardware device is present. Identify the driver, particularly on boards with multiple watchdogs. The steps below assume /dev/watchdog0 is the desired hardware watchdog. If it differs, consult the installed systemd-system.conf manual for WatchdogDevice support and select the correct device before arming it.

With systemd as sole owner, create the following new manager drop-in. Ten seconds is a starting request within the range of common Broadcom watchdogs. The driver may round the timeout. Reboot in a maintenance window to activate and verify through the normal startup path.

```bash
# Create the directory for systemd manager overrides.
sudo install -d -m 0755 /etc/systemd/system.conf.d
# Write the ten-second hardware-watchdog request.
printf '[Manager]\nRuntimeWatchdogSec=10s\n' | sudo tee /etc/systemd/system.conf.d/90-lite-watchdog.conf
# Reboot to let PID 1 open the device during normal startup.
sudo reboot
```

Read the requested timeout and driver messages. The loop prints available identity, armed state, timeout and remaining time. The last command checks whether PID 1 actually has a watchdog device open.

```bash
systemctl show -p RuntimeWatchdogUSec
sudo journalctl -b --no-pager | grep -i watchdog | head -40
for f in identity state timeout timeleft; do
    p="/sys/class/watchdog/watchdog0/$f"
    [ ! -r "$p" ] || cat "$p"
done
sudo ls -l /proc/1/fd | grep watchdog
```

Look for PID 1 reporting use of the hardware watchdog, an active device or open PID 1 file descriptor, and the actual timeout in seconds. A requested timeout alone does not prove that the device armed. Some drivers omit state or timeleft. A clean reboot validates boot and SSH, while a true hang test requires a supervised spare and a recovery path. Never intentionally hang your only remote host.

Rollback: remove your new manager drop-in, undo only your firmware change if you made one, and perform a clean reboot. Recheck state and ownership after startup. For early boot coverage on supported, updated Pi 4/5 firmware, the bootloader's BOOT_WATCHDOG_TIMEOUT and firmware's kernel_watchdog_timeout can bridge stages before systemd starts. First establish reliable runtime recovery. Follow the board's current bootloader documentation before changing EEPROM settings, especially with slow USB or network boot. [systemd watchdog settings](https://manpages.debian.org/buster/systemd/systemd-system.conf.5.en.html) · [Raspberry Pi boot watchdog](https://www.raspberrypi.com/documentation/computers/config_txt.html#kernel_watchdog_timeout)

### 5.4 Recover from a halt or power interruption

**Release applicability.** All three use the same clean shutdown and reboot commands. Recovery from power loss depends on the board, UPS and external controller.

For planned maintenance that should return the host to service, use `sudo reboot`. Reserve `sudo poweroff` for occasions when you intend it to stay down. For unattended recovery from a genuine halt, use a separately powered, independently reachable managed outlet, UPS with controllable output, or external hardware supervisor. A Pi cannot reach an outlet through its own failed network stack.

Commission that path in person: record normal boot time, cleanly power down, wait for shutdown to complete, cycle the Pi's supply through the independent controller, then confirm a fresh SSH login and application start. Check the UPS restores its output after mains returns. For an external automatic controller, require repeated failures across a window longer than boot time, provide a maintenance inhibit for intentional shutdown, and cap retries before alerting. A single missed ping can be a Wi-Fi outage. Repeated hard power cuts can corrupt a writable filesystem.

### 5.5 Keep evidence across boots

**Release applicability.** All three support persistent journald storage. Buster often also has text syslogs. On Bookworm and Trixie check for rsyslog explicitly. The optional last utility can be absent; journalctl is the common boot-history check.

If you need previous-boot logs while minimizing SD writes, use durable off-card storage or a verified remote log receiver as described in section 8.3.

```bash
# List boots retained in the journal.
sudo journalctl --list-boots
# Show the last 100 kernel messages from the preceding boot.
sudo journalctl -b -1 -k -n 100 --no-pager
# If installed, show up to 20 login, shutdown and reboot accounting entries.
command -v last >/dev/null && last -x | head -20
```

If prior boots are unavailable and you need local crash history, enable bounded persistent logging on writable storage. Adjust the example space budget for your card. Preserve pre-existing configuration if a named drop-in already exists.

```bash
# Create the journal override directory.
sudo install -d -m 0755 /etc/systemd/journald.conf.d
# Enable persistent storage with a 64 MiB journal budget.
printf '[Journal]\nStorage=persistent\nSystemMaxUse=64M\n' | sudo tee /etc/systemd/journald.conf.d/90-lite-history.conf
# Create the persistent journal directory.
sudo mkdir -p /var/log/journal
# Apply the system-defined ownership and permissions.
sudo systemd-tmpfiles --create --prefix /var/log/journal
# Restart journald to read its settings.
sudo systemctl restart systemd-journald
# Flush available runtime entries to persistent storage.
sudo journalctl --flush
# Report the space occupied by journal files.
sudo journalctl --disk-usage
```

After the next normal reboot, repeat the previous-boot checks. A hard reset can lose the final messages even with persistent logging. To undo this policy, remove the new drop-in and restart journald. With Storage=auto the existing journal directory still enables persistence. Set Storage=volatile explicitly if RAM-only logging is your goal.

## 6. Disable Wi-Fi power saving and keep SSH reachable

**Release applicability.** All three use iw for the live radio setting. Use branch A for the usual Bookworm/Trixie stack, branch B for the usual Buster stack.

Skip this on wired-only hosts. If Wi-Fi carries SSH, use an existing session and a second login by IP, preferably with a tested Ethernet fallback. Installing iw is needed only if the command is missing and the release has a working package source.

```bash
# Locate iw or install it when missing.
command -v iw || sudo apt-get install iw
# List Wi-Fi radios and interface names.
iw dev
# Check which candidate network manager is active.
systemctl is-active NetworkManager dhcpcd
```

Choose the connected managed interface from iw dev. Replace wlan0 below if needed. Save its original live setting. If the driver returns “Operation not supported,” stop here and check the adapter/driver documentation.

```bash
# Set the interface for the remaining commands.
wifi=wlan0
# Check association with an access point.
iw dev "$wifi" link
# Record the current power-saving state.
sudo iw dev "$wifi" get power_save
# Disable power saving on the live interface.
sudo iw dev "$wifi" set power_save off
# Verify the driver reports power saving off.
sudo iw dev "$wifi" get power_save
```

Expect **Power save: off**. This live change requires no deliberate disconnect. Choose the persistence branch that actually manages this interface.

### A. NetworkManager-managed Wi-Fi (usual on Bookworm and Trixie)

**Release applicability.** Bookworm and Trixie normally use these NetworkManager profile commands. Use them on Buster only if NetworkManager manages the interface.

Identify the active Wi-Fi profile by UUID, avoiding confusion with duplicate SSIDs or a VPN profile. Confirm the device, type and profile before writing. A blank UUID or missing appropriate profile means stop and recheck the manager.

```bash
# Identify the Wi-Fi device and owner.
nmcli device status
# List active connections and their UUIDs.
nmcli -f NAME,UUID,TYPE,DEVICE connection show --active
# Enter the UUID matching the wireless interface.
read -r -p 'UUID of the active Wi-Fi profile: ' uuid
# Check its type and record its original power-saving value.
nmcli -f connection.id,connection.type,802-11-wireless.powersave connection show uuid "$uuid"
```

Record the original numeric value for rollback. NetworkManager uses 2 for disabled, 3 for enabled, 1 for ignore and 0 for the configured default. Save the profile. The live iw change above handles the current connection. Let NetworkManager apply the saved setting at the next normal activation or scheduled reboot.

```bash
# Save the disabled setting in the chosen Wi-Fi profile.
sudo nmcli connection modify uuid "$uuid" 802-11-wireless.powersave 2
# Read the saved profile value back.
nmcli -g 802-11-wireless.powersave connection show uuid "$uuid"
# Independently verify the live driver setting.
sudo iw dev "$wifi" get power_save
```

Repeat for any other profile that must stay awake. To undo, substitute the recorded number in `sudo nmcli connection modify uuid "$uuid" 802-11-wireless.powersave 0` and restore the recorded live setting using iw. [NetworkManager Wi-Fi profile settings](https://www.networkmanager.dev/docs/api/latest/settings-802-11-wireless.html)

### B. Legacy dhcpcd/wpa_supplicant Wi-Fi (usual on Buster)

**Release applicability.** Buster normally uses this dhcpcd hook. On Bookworm or Trixie use it only if you explicitly switched that interface to dhcpcd.

Use a dhcpcd hook if dhcpcd manages this Wi-Fi interface. Its exit hook runs on interface events, including after the interface comes back. Inspect and preserve any existing hook. Do not use this branch alongside the NetworkManager procedure.

Locate iw, copy the original hook if one exists, and open the hook file for editing. The backup preserves its original contents on reruns.

```bash
command -v iw
if sudo test -e /etc/dhcpcd.exit-hook; then
    sudo cp -an /etc/dhcpcd.exit-hook /etc/dhcpcd.exit-hook.pre-lite-guide
fi
sudoedit /etc/dhcpcd.exit-hook
```

Append this **shell fragment** once, before any unconditional return or exit. Replace wlan0 with the actual interface. Replace /sbin/iw if command -v iw above shows a different executable path. dhcpcd sources this file, so avoid adding an exit command.

The case matches the selected interface and specified link or address events. iw switches the radio setting off; logger records a failure if the driver rejects the request.

```sh
# Keep this Pi's Wi-Fi awake on link and address events.
case "${interface:-}:${reason:-}" in
    wlan0:CARRIER|wlan0:BOUND|wlan0:RENEW|wlan0:REBIND|wlan0:REBOOT|wlan0:STATIC|wlan0:IPV4LL|wlan0:ROUTERADVERT)
        /sbin/iw dev "$interface" set power_save off ||
            logger -t wifi-power-save "Could not disable power saving on $interface"
        ;;
esac
```

```bash
# Parse the hook as shell code to detect syntax errors without executing it.
sudo sh -n /etc/dhcpcd.exit-hook
```

The earlier iw command already set the live value. Leave the network service running. After the next normal reboot or reassociation, verify with the commands below. To undo, remove only the added fragment and restore the original live setting (use `sudo iw dev wlan0 set power_save on` if it was on). [dhcpcd hook manual](https://manpages.debian.org/buster/dhcpcd5/dhcpcd-run-hooks.8.en.html)

## 7. Disable IPv6 for an IPv4-only deployment (optional)

**Release applicability.** All three accept the same kernel parameter. Only the mounted boot path normally differs. The checks apply to both wired and wireless SSH.

Use this procedure when the Pi and its required services can operate entirely over IPv4. It applies to Ethernet and Wi-Fi, including the loopback interface. The kernel boot option disables IPv6 sockets, so services that bind only to ::1 or to the IPv6 wildcard address :: may fail to start. This procedure works with both dhcpcd and NetworkManager. [Linux kernel IPv6 parameters](https://docs.kernel.org/networking/ipv6.html)

### 7.1 Prove IPv4 works before touching the boot configuration

**Release applicability.** All three use ssh -4 from the client. On Buster inspect the dhcpcd-provided resolver; on Bookworm/Trixie inspect NetworkManager DNS when it owns the link.

On the Pi, identify its IPv4 address and review routes, DNS servers and IPv6 listeners.

```bash
# Find the Pi’s IPv4 addresses.
ip -br -4 address
# Check IPv4 routes.
ip -4 route
# Identify configured DNS servers or the local resolver stub.
cat /etc/resolv.conf
# Find listening TCP/UDP services using IPv6 sockets.
sudo ss -6 -lntup
```

If resolv.conf lists a local stub resolver, check its upstream servers with `resolvectl status` where available, or `nmcli device show` on NetworkManager. Confirm an IPv4-reachable DNS server and IPv4 connectivity to required VPN, monitoring, storage and application endpoints. Investigate any required listener bound to :: or ::1. Configure the service to listen on the appropriate IPv4 address and test it first.

From a **second terminal on the SSH client**, substitute the Pi's numeric IPv4 address, account and port. Keep your usual jump-host or VPN options if needed.

```bash
# From the client, force an IPv4 SSH login to the numeric Pi address.
ssh -4 -p 22 youruser@192.0.2.10
```

Continue from this new login only after it succeeds. If the Pi depends on an IPv6-only management or application path, keep IPv6 enabled until an IPv4 path is working.

### 7.2 Add the kernel option for the next boot

**Release applicability.** Stock Buster reads /boot/cmdline.txt. Stock Bookworm and Trixie read /boot/firmware/cmdline.txt. All three require the boot arguments on one line.

The usual file is /boot/cmdline.txt on Buster and /boot/firmware/cmdline.txt on Bookworm and Trixie. The following block selects the mounted boot partition on stock images, makes a dated backup on that partition and opens the existing file. If neither partition is mounted or your firmware selects a custom command-line file, locate the active file before editing. [Raspberry Pi boot command line](https://www.raspberrypi.com/documentation/computers/configuration.html#configure-the-kernel-command-line)

Clear the path variable and select the mounted boot partition. If cmdline.txt exists and has contents, construct and print a dated backup path, copy the original, then open it. Otherwise stop without editing.

```bash
cmdline=
if mountpoint -q /boot/firmware; then
    cmdline=/boot/firmware/cmdline.txt
elif mountpoint -q /boot; then
    cmdline=/boot/cmdline.txt
fi
if [ -n "$cmdline" ] && [ -s "$cmdline" ]; then
    backup="$cmdline.before-ipv6-$(date +%Y%m%d-%H%M%S)"
    printf 'Boot file: %s\nBackup: %s\n' "$cmdline" "$backup"
    sudo cp -- "$cmdline" "$backup" && sudoedit "$cmdline"
else
    echo 'Active boot command-line file not found. Stop here.'
fi
```

In the editor, append one space and **`ipv6.disable=1`** to the existing line. If an ipv6.disable option already exists, change its value so there is exactly one. Preserve every other boot argument, particularly root= and rootwait. Keep all arguments on one physical line. Save and close the editor.

In the same SSH session, review the change. The diff should show only the IPv6 option changing. The second command must print PASS. Correct any unexpected changes before rebooting.

```bash
# Compare backup and edited file line by line; a difference is expected.
sudo diff -u -- "$backup" "$cmdline"
# Require a single line with exactly one ipv6.disable option set to 1.
awk '{for(i=1;i<=NF;i++){if($i=="ipv6.disable=1") good++; if($i ~ /^ipv6[.]disable=/) total++}} END {ok=(NR==1 && good==1 && total==1); print ok ? "PASS" : "STOP: check boot arguments"; exit !ok}' "$cmdline"
```

```bash
# Apply the reviewed boot argument during a normal reboot.
sudo reboot
```

### 7.3 Verify after reboot and restore if necessary

**Release applicability.** All three expose the live command line in /proc/cmdline. For rollback edit the boot file selected in 7.2 for that installation.

Reconnect with the same client-side ssh -4 command. On the Pi, verify the boot option is present and IPv6 is inactive.

```bash
# Check for the exact argument passed to the running kernel.
tr ' ' '\n' </proc/cmdline | grep -Fx 'ipv6.disable=1'
# Check for remaining IPv6 addresses, including loopback.
ip -6 address show
# Check for remaining IPv6 routes.
ip -6 route show
# Verify that IPv4 addresses are present.
ip -4 address show
# Check for services that failed on the IPv4-only host.
systemctl --failed
```

Expect the first command to print ipv6.disable=1. IPv6 checks should show no addresses or routes, including no ::1 address. Some builds report that the address family is unsupported. Confirm the IPv4 address, then test DNS and the actual application from a client. For example, verify that the monitoring dashboard can still reach the collector by its configured hostname and that fresh samples arrive.

**Rollback over SSH:** Open the same active file with `sudoedit /boot/cmdline.txt` (Buster) or `sudoedit /boot/firmware/cmdline.txt` (Bookworm/Trixie). Remove the added argument, or restore its original value if you changed an existing one. Keep the remaining arguments together on one line and run `sudo reboot`. After reconnecting, use `cat /proc/cmdline` and `ip -6 address show dev lo` to check the restored settings. With normal IPv6 defaults, lo should have ::1/128.

**If SSH is unreachable:** Use a local console to perform the same rollback. If the board cannot boot or no console is available, power it down safely if possible, mount its boot partition on another computer, and edit cmdline.txt at the partition root. If this was the only boot change since the backup, you can instead copy the dated backup over cmdline.txt. Safely eject the medium, return it to the Pi, boot and verify SSH.

## 8. Reduce writes to the SD card

**Release applicability.** All three support the measurement and storage strategies below. Swap ownership, temporary-directory defaults and overlay setup have separate notes at their steps.

**Choose the outcome first.** On a collector, move measurements, queues and crash evidence to durable storage before making anything volatile. On a stateless appliance, a RAM-backed root overlay can eliminate routine root-filesystem writes. On a general-purpose Pi, measuring the busiest writer and moving that one workload may achieve most of the benefit with fewer changes. These are alternatives; applying every setting can defeat another goal in this guide.

| Desired outcome | Start here | What survives loss of power |
|---|---|---|
| Keep all measurements and diagnostic history | Move the database, logs or whole root to SSD; optionally send logs to another machine | Data successfully committed to the durable destination |
| Keep the SD writable, with fewer writes | Reduce application writes, use noatime where appropriate, put scratch data in RAM, take swap off the card | Normal persistent files; buffered data depends on the application's commit policy |
| Protect a fixed-purpose image | RAM-backed overlay, read-only boot partition, no SD-backed swap, separate durable data mount | Base image and writes committed to the separate data mount |
| Eliminate all runtime writes to the physical SD | Boot and run entirely from supported alternative storage, then remove the SD while powered off | Data on the alternative storage |

### 8.1 Measure the card rather than guessing from directory sizes

**Release applicability.** All three expose whole-device counters in sysfs. The physical card name and the availability of optional diagnostic packages vary by host.

Identify the physical card first. USB readers can appear as sdX, onboard slots often as mmcblk0, and Compute Modules can have eMMC. Match size, device tree and mountpoints. A Pi can boot from SD while its root or database already lives elsewhere.

```bash
# Identify disks, device types, partitions and mounts.
lsblk -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINT,MODEL
# Identify the root filesystem.
findmnt -T /
# Identify the destination of local log writes.
findmnt -T /var/log
# Check whether temporary files use RAM or disk.
findmnt -T /tmp
# Identify active swap destinations.
sudo swapon --show
```

Set **card** below to the verified whole-device name, without /dev/. Run once at idle and once during a representative collection, backup or update window. For intermittent jobs repeat over their full interval. Save results on your SSH client. Field 7 of the whole-device stat counts 512-byte sectors written. This measures host writes; the SD controller's internal flash writes and wear are usually invisible.

Select the whole card, interval and sysfs counter. Read the sectors-written counter, wait and read again. The calculation converts the difference to MiB and average KiB/s, rejecting a counter reset. A missing device path prints a diagnostic.

```bash
card=mmcblk0
interval=60
statfile="/sys/block/$card/stat"
if [ -r "$statfile" ]; then
    before=$(awk '{print $7}' "$statfile")
    sleep "$interval"
    after=$(awk '{print $7}' "$statfile")
    awk -v a="$before" -v b="$after" -v t="$interval" 'BEGIN {
        if (b<a) {print "Counter reset; repeat measurement"; exit 1}
        printf "%.2f MiB written in %d seconds (%.1f KiB/s)\n",(b-a)/2048,t,(b-a)/(2*t)
    }'
else
    echo 'Check the whole-device name with lsblk.'
fi
```

Find candidate writers during the same workload. Run optional tools only if installed; pidstat is in sysstat. Installing a diagnostic package itself writes to the card and may add collection jobs. Kernel journal threads can reflect writes initiated earlier by an application. A recently modified file or a large directory is a lead, not a byte counter.

```bash
# If installed, sample per-process I/O every two seconds.
command -v pidstat >/dev/null && pidstat -d 2 10
# If installed, sample active I/O writers five times.
command -v iotop >/dev/null && sudo iotop -b -o -n 5
# List up to 80 recently changed files under the three common write locations.
sudo find /var/log /var/lib /var/cache -xdev -type f -mmin -10 -printf '%TY-%Tm-%Td %TH:%TM %p\n' | tail -80
# Check how much space the journal occupies.
sudo journalctl --disk-usage
# Identify scheduled jobs that may explain bursts.
systemctl list-timers --all --no-pager
```

For one identified process, set its numeric PID below and compare two samples. write_bytes counts storage I/O attributed to that process across devices. Compare it with the card counter and the location of its output files. [Kernel I/O statistics](https://docs.kernel.org/admin-guide/iostats.html)

Enter a numeric PID. If valid, read its process I/O counters twice, ten seconds apart; compare write_bytes to estimate activity during that interval.

```bash
read -r -p 'Numeric PID to inspect: ' writer
if [[ "$writer" =~ ^[0-9]+$ ]]; then
    sudo cat "/proc/$writer/io"
    sleep 10
    sudo cat "/proc/$writer/io"
fi
```

### 8.2 Eliminate unnecessary application writes at the source

**Release applicability.** All three use the same application-level changes. Select settings for the installed application version and test the application's own persistence guarantees.

| Frequent writer | Change that reduces writes | Check what you give up |
|---|---|---|
| Shelly/NUT or other polling collectors | Separate polling from persistence. Keep alert polling frequent, batch inserts in one transaction, record state transitions plus a periodic heartbeat, or send samples directly to the SQL server. | Decide how many seconds of samples may be lost. If gaps are unacceptable, use a durable SSD queue, a size limit, retry and duplicate handling. Test network loss and replay. |
| SQLite, RRD, metrics stores and local databases | Put the database, WAL/journal, index, temporary files and spool on SSD. Batch transactions, aggregate older samples and remove redundant indexes. | Preserve the database's durability settings and create a consistent backup. Copying a live SQLite main file alone may miss committed WAL data. |
| Web/API services and reverse proxies | Reduce successful health-check access logging, repeated debug traces, disk sessions and on-disk response caches. Log errors and state changes. | Keep required audit records. Use RAM only for sessions/cache that can be recreated. |
| Containers, builds and downloads | Put container data-root, writable volumes, build trees, package/build caches, torrents and download staging on SSD. Cap and rotate container logs or send them remotely. | Moving the image layer alone leaves writable volumes and logs behind. Confirm actual storage paths after restart. |
| Monitoring agents, shell jobs and custom scripts | Batch status updates, write changed content only, avoid repeatedly touching lock/status files on SD, keep transient PID/socket files under /run and remove redundant jobs. | Preserve locks and single-instance behavior. Retain a durable checkpoint when a reboot must resume work. |
| Camera, audio and packet recordings | Stream to the destination, shorten retention, use event-triggered capture, or point recording directly at SSD. | Check throughput, recording gaps and what happens if the destination fills or disconnects. |

Shorter retention reduces occupied space. The incoming write rate falls only when fewer bytes are generated or they land off-card. A larger log rotation interval alone still writes each original message.

### 8.3 Choose where logs and crash evidence live

**Release applicability.** All three accept the journald settings below. Check Buster in particular for duplicate text logs; on Bookworm and Trixie rsyslog may be absent. Apply coredump settings only when the active handler is systemd-coredump.

**For freeze investigations:** keep section 5.5's persistent journal on an SSD, or forward logs to a separate receiver and verify receipt before switching the local journal to RAM. A network outage can lose remote messages; a buffered forwarder can also write its queue locally. Point any durable forwarding queue at SSD. For a simple diagnostic capture, run this on the **SSH client**. Replace the destination with your normal Pi login. The file is written on the client and the capture lasts for this session. The Pi account needs journal read access.

```bash
# From the client, stream journal messages over SSH into a local file until Ctrl+C.
ssh youruser@192.0.2.10 'journalctl -f --no-pager -o short-iso' > pi-live-journal.log
```

**For a RAM-only local journal:** check free memory and existing settings. The following new file sorts after section 5.5's 90-lite-history.conf. If the filename exists, back it up before editing. A 16 MiB cap is an example for a small Pi. The live journal starts fresh after each reboot.

```bash
# Check the RAM available for volatile logging.
free -h
# Create the local journal configuration directory.
sudo install -d -m 0755 /etc/systemd/journald.conf.d
# Select runtime storage with a 16 MiB cap.
printf '[Journal]\nStorage=volatile\nRuntimeMaxUse=16M\n' | sudo tee /etc/systemd/journald.conf.d/95-lite-volatile.conf
# Apply the journal change.
sudo systemctl restart systemd-journald
# Send one identifiable test message.
logger -t sd-write-test 'checking active journal destination'
# Verify journald received it.
sudo journalctl -t sd-write-test -n 1 --no-pager
# Verify the message is in the runtime journal directory.
sudo journalctl --directory="/run/log/journal/$(cat /etc/machine-id)" -t sd-write-test -n 1 --no-pager
```

Confirm the test message appears in the runtime journal. Old on-disk journals can remain readable. Roll back by removing only this new file, restarting journald and running `sudo journalctl --flush` if the restored policy is persistent. For persistent logging, set a size limit as in 5.5, reduce noisy sources first, and tune rate limits only if losing repeated messages is acceptable. Log2Ram-style periodic syncing is another compromise: RAM buffers the logs between checkpoints, each sync still writes, and a crash loses the unsynced interval. Check available RAM and whether the tool copies whole files.

**Trace other log paths.** rsyslog, auditd, application loggers, login accounting, Docker and crash dumps can write independently of journald. Inspect actual destinations before changing them. For a managed syslog receiver, use its supported authenticated transport and verify a uniquely tagged test message on that receiver. Preserve authentication and audit history where required. Avoid globally masking /var/log with tmpfs on a running machine; open file descriptors can continue writing to hidden files.

```bash
# Find out whether rsyslog or auditd is active.
systemctl is-active rsyslog auditd
# List traditional logs and sizes.
sudo ls -lh /var/log
# Measure space occupied by common crash directories.
sudo du -sh /var/lib/systemd/coredump /var/crash 2>/dev/null
# Locate file and network output rules in installed rsyslog configuration.
sudo grep -RhE '(/var/log/|omfile|omfwd|imjournal)' /etc/rsyslog.conf /etc/rsyslog.d 2>/dev/null
```

For recurring large core dumps, fix the crashing service and decide whether to keep dumps on SSD. For an individual systemd service you can set `LimitCORE=0` under [Service] via section 5.1's override workflow; piped kernel core handlers may still receive dumps. If systemd-coredump is installed and **no application on this host requires full dumps**, use the system-wide settings below. Undo by removing the new drop-in. Preserve existing settings if the file exists. [Journal storage options](https://www.freedesktop.org/software/systemd/man/251/journald.conf.html) · [Core dump settings](https://www.freedesktop.org/software/systemd/man/latest/coredump.conf.html)

```bash
# Identify the kernel’s active core-dump handler.
cat /proc/sys/kernel/core_pattern
# Create the systemd-coredump override directory.
sudo install -d -m 0755 /etc/systemd/coredump.conf.d
# Disable full dump storage and processing by that handler.
printf '[Coredump]\nStorage=none\nProcessSizeMax=0\n' | sudo tee /etc/systemd/coredump.conf.d/95-lite-no-dumps.conf
```

### 8.4 Take swap writes off the SD card

**Release applicability.** Buster and Bookworm with dphys use the legacy branch. Trixie with rpi-swap uses its native mechanism. On custom images first identify every active swap provider.

**Choose this section or section 4's on-card capacity examples according to your goal.** A larger swap file reserves space. Actual wear comes from paging or zram writeback. Check `vmstat 2 6`, `free -h` and `sudo swapon --show` under load. If swap stays idle, first address larger measured writers.

| Image and manager | Choices |
|---|---|
| Buster/Bookworm, dphys-swapfile | Move CONF_SWAPFILE to a mounted SSD, replace SD swap with zram, or disable disk swap at the next boot if RAM is sufficient. |
| Trixie, rpi-swap | Choose zram for compressed RAM without a backing file, none for no managed swap, or move the [File] Path to durable external storage for disk-backed capacity. |
| Custom image | Inspect /etc/fstab, swap units, zramctl and kernel command line. An independent swap partition remains active even when another manager is disabled. |

**Trixie RAM-only swap.** This new drop-in overrides the earlier section 4 mechanism while retaining any explicit zram size. Inspect that size and ensure it fits the workload. To select no managed swap, use Mechanism=none instead. Apply via a planned reboot.

```bash
# Create rpi-swap's local override directory.
sudo install -d -m 0755 /etc/rpi/swap.conf.d
# Select RAM-only compressed swap.
printf '[Main]\nMechanism=zram\n' | sudo tee /etc/rpi/swap.conf.d/95-lite-sd-writes.conf
# Reboot to apply the new swap mechanism.
sudo reboot
```

After reconnecting:

```bash
# List all swap devices and files.
sudo swapon --show
# Check compressed RAM capacity and usage.
zramctl
# Print the backing device of each zram device where the driver exposes it.
for f in /sys/block/zram*/backing_dev; do [ ! -r "$f" ] || cat "$f"; done
```

Expect only the intended zram swap and no attached backing device for RAM-only operation. Check any additional listed swaps individually. Remove the new drop-in and reboot to restore the prior mechanism. [Raspberry Pi swap manager](https://github.com/raspberrypi/rpi-swap)

**Buster/Bookworm zram.** For a system currently using dphys-swapfile, check package availability on the configured release, confirm there is no other zram manager, and install zram-tools. The package may start immediately. Verify zram is active **before** disabling dphys at next boot. Check memory use at peak. Avoid live swapoff over SSH.

```bash
# Verify a release-compatible package candidate exists.
apt-cache policy zram-tools
# Install the compressed RAM swap manager.
sudo apt-get install zram-tools
# Check the manager’s service status.
systemctl status zramswap.service --no-pager
# Confirm an active zram swap device before disabling disk swap.
sudo swapon --show
```

If the package exposes zramswap.service but it is inactive, use `sudo systemctl enable --now zramswap.service` and recheck. Proceed only after /dev/zram* appears in swapon. Record dphys's original enable state. The following disables its next boot start; the current disk swap can stay active until reboot.

```bash
# Record the original enable state.
systemctl is-enabled dphys-swapfile.service
# Disable dphys on the next boot while leaving current swap available.
sudo systemctl disable dphys-swapfile.service
# Reboot and reconnect to verify active swap devices.
sudo reboot
```

Verify `sudo swapon --show` again after reconnecting. For **no swap**, omit the zram installation and disable dphys only after demonstrating enough RAM for peak workload, updates and tmpfs usage. Watch for OOM kills. To undo the change on a previously enabled dphys system, run `sudo systemctl enable dphys-swapfile.service`; if you added zramswap solely for this change, run `sudo systemctl disable zramswap.service`, reboot and verify restored disk swap. [Debian zram tools](https://manpages.debian.org/bookworm/zram-tools/zramswap.1.en.html)

**Other choices.** On a permanently attached, reliably mounted ext4 SSD, dphys can use `CONF_SWAPFILE=/srv/pi-data/swap`; use section 4's configuration workflow and ensure the manager waits for that mount (section 8.7). For Trixie's generated swap setup, verify the mount precedes backing-file creation on your installed release before selecting a custom Path. If unavailable early, prefer zram-only or an independently managed SSD swap partition. Lowering vm.swappiness on disk swap can reduce paging for some workloads but can increase file-cache churn or memory pressure; measure both. Do not carry a low disk-swap value blindly into zram. Kernel zswap is a compressed cache backed by real swap and can evict to the card. [Kernel zswap documentation](https://docs.kernel.org/admin-guide/mm/zswap.html)

### 8.5 Move temporary files and caches to RAM

**Release applicability.** Buster and Bookworm commonly have /tmp on root. Debian Trixie defaults to tmpfs; verify the Pi image with findmnt. The dedicated scratch procedure works on all three.

Use /run for ephemeral service state. For a systemd service, `RuntimeDirectory=your-service` under [Service] creates /run/your-service with the service's ownership. Point the application's runtime files there. Keep durable checkpoints elsewhere. First check the live filesystem: some images already mount /tmp as tmpfs.

```bash
# Identify the runtime filesystem.
findmnt -T /run
# Identify the filesystem actually serving /tmp.
findmnt -T /tmp
# Check where persistent temporary files reside.
findmnt -T /var/tmp
# Check RAM headroom before adding tmpfs.
free -h
# Check current space limits for runtime and temporary files.
df -h /run /tmp
```

**Dedicated scratch mount.** Prefer an empty, application-specific directory. This example creates a 32 MiB shared scratch area with sticky permissions. For private or sensitive data use a dedicated service directory with restricted permissions instead. The cap is a ceiling; tmpfs grows with use. Pick a size that leaves RAM for the kernel, SSH and the workload. Tmpfs can page to SD if SD-backed swap remains active. [Kernel tmpfs documentation](https://docs.kernel.org/filesystems/tmpfs.html)

```bash
# Create the proposed mountpoint.
sudo install -d -m 0755 /mnt/pi-scratch
# Check it is empty before mounting over it.
sudo ls -la /mnt/pi-scratch
# Preserve the original fstab.
sudo cp -an /etc/fstab /etc/fstab.pre-sd-writes
# Open the mount table to add the scratch entry once.
sudoedit /etc/fstab
```

If the directory is empty, add this **fstab entry** once. Preserve existing entries.

The entry mounts tmpfs at /mnt/pi-scratch, limits it to 32 MiB and uses sticky shared permissions. nosuid and nodev suppress set-ID behavior and device nodes. The final zeros skip dump and filesystem checking.

```fstab
tmpfs /mnt/pi-scratch tmpfs rw,nosuid,nodev,mode=1777,size=32M 0 0
```

```bash
# Validate fstab, reload mount definitions, then mount only the scratch area if both checks pass.
sudo findmnt --verify && sudo systemctl daemon-reload && sudo mount /mnt/pi-scratch
# Confirm the scratch path resolves to tmpfs.
findmnt -T /mnt/pi-scratch
# Confirm its capacity.
df -h /mnt/pi-scratch
```

Point a job's scratch setting there or run the job with TMPDIR=/mnt/pi-scratch if it honors TMPDIR. Verify real output is durable. On rollback, stop users of the mount, save any needed files, run `sudo umount /mnt/pi-scratch`, remove its fstab entry, and run `sudo systemctl daemon-reload`.

**System-wide /tmp.** If it is currently on SD and heavy use justifies the change, use the same fstab pattern with /tmp as the target and a workload-tested size. Check the installed tmp.mount unit and existing fstab first; configure only one owner. Apply at a planned reboot to avoid hiding live files. Keep mode=1777. Builds, package tools and applications can exceed a small cap. Leave /var/tmp persistent for programs that expect files to survive a reboot. Other RAM candidates include rebuildable thumbnail, compiler and HTTP caches, lock files and transient download staging. A cold cache can increase network traffic and CPU time. Keep /var/lib/dpkg, SSH host keys, credentials, database directories and unsent queues on durable storage.

### 8.6 Reduce filesystem metadata and background maintenance writes

**Release applicability.** All three use the same ext4/fstab procedures. Cron and timer ownership varies by package version. Inspect the actual scheduler and filesystem before applying a change.

**Access times.** Check `findmnt -no SOURCE,FSTYPE,OPTIONS /` before changing anything. Raspberry Pi images may already use noatime. On writable ext4, relatime limits access-time updates; noatime eliminates them, including directory access times. Confirm that mail or cleanup software does not require access times. Back up /etc/fstab, run `sudoedit /etc/fstab`, and add noatime to the existing root mount's comma-separated options. Preserve identifiers and fsck fields. Remove a conflicting explicit atime policy. Run `sudo findmnt --verify`, reboot and recheck the live options. Undo by restoring the original options. lazytime is an alternative for workloads that need timestamps but can tolerate delayed on-disk updates.

**Journal and writeback.** For an ext4 scratch volume on stable power, a longer commit interval such as commit=30 can batch metadata commits. Use the same fstab, validation and reboot procedure on that ext4 mount and measure the result. A crash can lose more recent work. Applications that call fsync still force writes. Kernel dirty-page/writeback tuning is global and can turn small writes into long stalls on a low-memory Pi. Keep the defaults on an SSH-only collector unless you have measured the problem and tested the failure behavior. Preserve ext4 journaling, flush/barrier support and database durability. Frequent forced sync commands add traffic and distort measurements. [ext4 mount options](https://docs.kernel.org/admin-guide/ext4.html)

| Background source | Action where applicable |
|---|---|
| APT lists, downloads, upgrades and caches | Keep security updates. Consolidate duplicate update jobs, use a LAN package proxy or redirect download archives to SSD. A proxy saves downloads; it does not eliminate local package installation writes. Avoid needless clean/redownload cycles. For read-only appliances use maintenance windows in 8.8. |
| locate/plocate, man-db, apt-file and content indexes | Check section 2's timer inventory. Exclude large changing data trees from indexes, or disable only an unused indexer's timer and cron equivalent if present. Repeat a search later to verify acceptable results. |
| sysstat, atop, collectd, monitoring history | Lengthen sampling intervals, cap history, write archives to SSD, or disable an unused recorder. Keep on-demand diagnostic tools available. |
| fake-hwclock, timesyncd, chrony, DHCP and network state | Inspect actual writers. A functioning RTC and synchronized clock may allow fewer fake-clock saves. A Pi without a backed-up RTC can boot with stale time; keep time synchronization and needed leases. Use installed manuals before changing release-specific timers. |
| systemd timers with Persistent=true, cron/anacron and service state | Some timestamps implement missed-run recovery. Move a busy workload or change its schedule before sacrificing that behavior. Keep scheduled backups and renewals running. |
| Shell history, editors, language runtimes | For a disposable Bash session, `unset HISTFILE` stops the normal history save for that session. Redirect compiler caches, Python bytecode caches and editor scratch to RAM/SSD when they are measured writers. Preserve recovery files for important edits. |
| Backups, synchronization and file scans | Send archives directly off-card, use incremental backups, exclude rebuildable caches and avoid staging a full archive on SD first. Ensure the backup still includes configuration and application state. |
| Filesystem tools and media selection | Keep free space, clean shutdowns, a stable supply and appropriate endurance-rated media. These help reliability; they do not establish a lower host-write rate. F2FS is a reformat/migration choice for supported data volumes; benchmark the real workload first. Retain normal filesystem checks and avoid treating discard/TRIM as a write counter or universal SD wear fix. |

### 8.7 Keep durable, write-heavy data off-card

**Release applicability.** All three use the same ext4 mount and service dependency settings. USB/NVMe boot capability depends on board and firmware; Buster must also support the board you boot.

Use a separately powered or adequately powered USB SSD, supported NVMe, a remote database, or an appropriate network share. For your **Pi 3 Model B V1.2**, an already-mounted USB SSD for data lets you retain the existing SD boot path without changing boot firmware. For an application requiring local database locking, use local SSD or a database server's network protocol. Verify filesystem and locking requirements before placing database files directly on NFS/SMB.

**Example using an existing ext4 data partition.** Start with a backed-up, already formatted disk. This example never formats a device. Run the following and identify the external partition by UUID, size and model.

```bash
# Identify the external partition and filesystem UUID.
lsblk -o NAME,TYPE,SIZE,FSTYPE,UUID,MOUNTPOINT,MODEL
# Read device identifiers directly.
sudo blkid
# Create the proposed mountpoint.
sudo install -d -m 0755 /srv/pi-data
# Confirm it is empty before mounting over it.
sudo ls -la /srv/pi-data
# Preserve the original mount table.
sudo cp -an /etc/fstab /etc/fstab.pre-sd-writes
# Open it to add the verified external partition.
sudoedit /etc/fstab
```

For an empty mountpoint, add one **fstab entry**, substituting the actual UUID. The example lets the OS come up for SSH if the data disk is missing. The application must separately require the mount so it cannot silently fill the underlying SD directory.

Replace the sample UUID with the actual partition UUID. Mount it as ext4 with no access-time updates. nofail allows boot without it, device-timeout limits the wait, and the final fields disable dump and request a non-root filesystem check.

```fstab
UUID=REPLACE_WITH_EXT4_UUID /srv/pi-data ext4 defaults,noatime,nofail,x-systemd.device-timeout=15s 0 2
```

```bash
# Validate the mount table, reload definitions and mount the SSD if successful.
sudo findmnt --verify && sudo systemctl daemon-reload && sudo mount /srv/pi-data
# Confirm an exact mount exists at the requested path.
findmnt --mountpoint /srv/pi-data
# Show free space at the data destination.
df -h /srv/pi-data
```

Confirm the **exact mountpoint and source UUID** before copying anything. For one service, use its supported backup/export and relocation procedure. Typical order: back up, stop all writers, copy the complete data tree with ownership and permissions, change the application's data path, add its mount dependency, then start and verify. For a normal ext4 file tree the copy can be done with `sudo rsync -aHAX --numeric-ids /actual/source/ /srv/pi-data/appdata/` after substituting real paths and confirming the destination is mounted. Keep the old tree until acceptance. A service that requires its original pathname can use a bind mount from SSD; make the service depend on that exact bind mount as well.

For the service that writes the data, run `sudo systemctl edit YOUR.service` with its actual unit name and add:

RequiresMountsFor orders the service after the required mount. ConditionPathIsMountPoint skips the service if that directory is only part of the underlying root.

```ini
[Unit]
RequiresMountsFor=/srv/pi-data
ConditionPathIsMountPoint=/srv/pi-data
```

Run `sudo systemctl daemon-reload`, then start the service and confirm it writes fresh records to the SSD. On a subsequent reboot, verify both the mount and the service. In a supervised test, a missing SSD should leave SSH reachable and the dependent service stopped or skipped. For cron jobs/scripts outside systemd, require `mountpoint -q /srv/pi-data || exit 1` before each job. On rollback, stop writers, reconcile data created after migration, restore the old paths and dependencies, then unmount. For a full root migration, deploy a compatible OS to a spare SSD with Raspberry Pi Imager, restore configuration/data and test the board's supported boot path. Keep the original SD intact until you verify SSH, root, swap and application storage. [Raspberry Pi boot and storage documentation](https://www.raspberrypi.com/documentation/computers/raspberry-pi.html)

### 8.8 Read-only root, boot protection and maintenance

**Release applicability.** All three can use the overlay procedure if the installed raspi-config provides it. Check Advanced Options on older Buster and Performance Options on Bookworm/Trixie. Stock boot mounts are /boot on Buster and /boot/firmware on Bookworm/Trixie.

For maximum reduction on an SD-booted appliance, use a read-only lower root with a RAM overlay, protect the boot partition and take all swap/writeback off-card. A read-only boot partition alone usually saves few writes; a writable root still receives logs and data. A root overlay does not cover independent writable mounts, raw writers or swap. Volatile overlay changes, including passwords, SSH keys, updates and queued samples, disappear after reboot.

1. Finish SSH provisioning, hostname, package updates and application configuration on the writable base. Back up the image. Configure any persistent SSD mount, remote receiver and RAM-only swap first. Test both SSH and the real workload through a reboot.
2. Run `sudo raspi-config` from SSH. Select **Overlay File System** (typically under **Performance Options**; older Buster menus may place it under **Advanced Options**). Enable the overlay and choose boot-partition write protection. Follow any staged reboot prompts. If the installed Buster tool lacks the option, use a release-compatible tool/image or use the SSD and targeted reductions above. A generic root ro boot flag alone does not supply writable runtime paths.
3. Reconnect and inspect mounts and swap. Root should show overlay, its lower filesystem should be read-only, and the active boot mount should show ro. Inspect any additional partitions on the SD individually.

```bash
# Inspect the root type and flags.
findmnt -no TARGET,SOURCE,FSTYPE,OPTIONS /
# List common overlay, disk, boot and RAM filesystems.
findmnt -t overlay,ext4,vfat,tmpfs
# Check the mount and flags of the boot partition.
findmnt /boot/firmware || findmnt /boot
# Identify all mounted partitions on the card.
lsblk -o NAME,TYPE,FSTYPE,MOUNTPOINT
# Check for remaining SD-backed swap.
sudo swapon --show
# Check available RAM for the overlay.
free -h
# Check free capacity seen by the writable root.
df -h /
```

4. Test the lifecycle using a disposable marker on the overlaid root. The command prints a unique path. Record the path on your SSH client, then reboot.

```bash
# Create a uniquely named test file and record its printed path.
sudo mktemp /etc/pi-overlay-test.XXXXXX
# Reboot to discard the RAM overlay; reconnect and check the marker.
sudo reboot
```

5. After reconnecting, run `sudo ls /etc/pi-overlay-test.*` or check the exact recorded path. The test file should be absent. If it remains, remove only the marker you created and inspect the mount setup. Separately verify that a test application record on the designated SSD or remote database **did** survive. Repeat section 8.1's whole-card counter measurement under normal load. A zero result describes the sampled interval.
6. **Maintenance or rollback:** use `sudo raspi-config` to turn off boot write protection and the overlay, following any required intermediate reboots. Verify a writable, non-overlay root and writable boot mount before updating packages, firmware, passwords or keys. Reboot, verify those changes persisted, then re-enable protection if desired. Run unattended updates only in the writable maintenance workflow. A short overlay test cannot predict RAM exhaustion; monitor free RAM and overlay usage over the appliance's expected uptime.

A fully read-only root without an overlay is also possible for a purpose-built image: provide /run and other required writable state on RAM or external mounts and test every service through boot, rotation and updates. Building a fresh SSD-only or network-boot image on supported hardware avoids ongoing SD wear entirely when no card is present. [Official Raspberry Pi overlay workflow](https://www.raspberrypi.com/tutorials/how-to-use-a-raspberry-pi-in-kiosk-mode/)

### 8.9 Verify the reduction and recovery behavior

**Release applicability.** All three use the same before/after comparison. Verify swap and temporary storage against the mechanism you selected for that image.

Repeat the same whole-card measurement from 8.1 at idle and under peak workload. Include a full timer cycle for periodic writers. Compare MiB per interval, free memory, swap activity and application throughput. Verify after a clean reboot that SSD mounts are active before their writers, SSH works, required historical logs can be retrieved and the newest committed readings survived. For a RAM-only or read-only configuration, also confirm temporary data clears and configuration survives as intended. Keep these results with the client-side baseline so the measurement itself does not become another SD writer.

## 9. Acceptance check after a planned reboot

**Release applicability.** All three use this final check. Compare effective settings with your baseline: dhcpcd or NetworkManager, disk swap or zram, and the boot/data mounts for that release.

Reconnect **from the client** by the same address and port, then open a second fresh login. On the Pi run:

```bash
# Print boot time to confirm a fresh boot.
uptime -s
# Check for failed system units.
systemctl --failed
# Verify expected interface addresses.
ip -br addr
# Compare listening processes and ports with the baseline.
sudo ss -lntup
# Verify the intended swap devices and files.
sudo swapon --show
# Check RAM and swap totals.
free -h
# Verify the selected kernel panic timeout.
sysctl kernel.panic
# Verify systemd’s requested watchdog interval.
systemctl show -p RuntimeWatchdogUSec
# List available boot history.
sudo journalctl --list-boots
# Show up to 60 recent warnings and more severe messages for this boot.
sudo journalctl -b -p warning --no-pager | tail -60
```

On Wi-Fi, substitute the actual interface and confirm the live result after reconnecting.

```bash
# Confirm association with the access point.
iw dev wlan0 link
# Confirm the live Wi-Fi power-saving state.
sudo iw dev wlan0 get power_save
```

Finally, run the actual appliance workload. For a collector, confirm **fresh records arrive from each configured device**. For a time server or UPS monitor, query a client and verify fresh data. Compare listeners and timers with section 1, measure temperature at equivalent load, and check for sustained paging. If a change fails acceptance, reverse that individual change and repeat its check before continuing.
