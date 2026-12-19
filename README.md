# RHD-RPI-Changes

# Raspberry Pi Lite operations guide
## Buster · Bookworm · Trixie | SSH administration

Use this guide on an already-installed Raspberry Pi OS Lite system. Start with sections 1 and 2. Then apply only the sections that address a measured problem or an unwanted feature. Run each shell block on the Pi as your ordinary SSH user unless it says **client**. A planned reboot disconnects both SSH sessions. Reconnect before running the next block.

| Check | Buster (10) | Bookworm (12) | Trixie (13) |
|---|---|---|---|
| Usual network owner | dhcpcd and wpa_supplicant | NetworkManager | NetworkManager |
| Usual firmware configuration | /boot/config.txt | /boot/firmware/config.txt | /boot/firmware/config.txt |
| Usual swap manager | dphys-swapfile | dphys-swapfile | rpi-swap, typically zram with backing storage |
| Which procedure to use | Follow the installed manager and active interface on all three releases. Custom and upgraded images can differ. | Same | Same |

Buster is a legacy deployment. Debian's ordinary Buster LTS coverage ended in June 2024. Plan migration to a supported, board-compatible image. Keep a working Buster image and matching packages if a legacy application requires it. [Debian release lifecycle](https://www.debian.org/releases/buster/)

## 1. Preserve remote access and record the baseline

1. Take a restorable SD/SSD image or verify an existing backup before changing boot settings or removing packages. Keep a spare boot medium for unattended systems. A package list alone cannot restore application data.
2. Record the actual SSH server address and check your route to the client. If the connection uses a VPN, tunnel, jump host, custom port or firewall, preserve that entire path. If you use a DHCP address, reserve it in the router or confirm you can rediscover it after reboot.
3. Open a **second SSH login from your client**, using the same credentials and port but the numeric address. Leave the first session open. A working old session alone does not prove that new logins work.

```bash
cat /etc/os-release
tr -d '\0' </proc/device-tree/model; echo
uname -r
printf 'SSH client IP, client port, server IP, server port: %s\n' "$SSH_CONNECTION"
ip -br addr
ip route
ip route get "${SSH_CONNECTION%% *}"
systemctl is-active ssh.service ssh.socket NetworkManager dhcpcd systemd-networkd
sudo ss -lntup
findmnt /; lsblk -f
df -h / /var
free -h
sudo swapon --show
```

An inactive or missing alternative in the service list is expected. For IPv6 use the address shown for the current SSH connection. On the **client**, substitute your current username, port and Pi address for the example values.

```bash
ssh -p 22 youruser@192.0.2.10
```

Save an inventory. The final line prints the directory to use for comparisons after reboot.

```bash
audit="$HOME/pi-audit-$(date +%Y%m%d-%H%M%S)"
mkdir -m 700 "$audit"
dpkg-query -W -f='${db:Status-Abbrev}\t${binary:Package}\t${Version}\n' > "$audit/packages.tsv"
apt-mark showmanual > "$audit/manual-packages.txt"
systemctl list-unit-files --no-pager > "$audit/unit-files.txt"
systemctl list-units --all --no-pager > "$audit/units.txt"
systemctl list-timers --all --no-pager > "$audit/timers.txt"
sudo ss -lntup > "$audit/listeners.txt"
printf 'Inventory: %s\n' "$audit"
```

## 2. Remove only what the appliance does not use

### Find what actually consumes resources

```bash
systemctl get-default
systemctl --failed
systemctl list-units --type=service --state=running --no-pager
systemctl list-sockets --all --no-pager
systemctl list-timers --all --no-pager
systemctl list-units --type=path --all --no-pager
ps -eo pid,comm,%cpu,%mem,rss --sort=-rss | head -21
top -b -n 1 | head -30
dpkg-query -W -f='${Installed-Size}\t${binary:Package}\n' | sort -nr | head -30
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

Example for Avahi **only after confirming numeric-IP SSH and no discovery dependency**. Use the same inspection sequence for each candidate, checking its own activators.

```bash
systemctl status avahi-daemon.service avahi-daemon.socket --no-pager
systemctl is-enabled avahi-daemon.service avahi-daemon.socket
systemctl show avahi-daemon.service -p TriggeredBy -p Triggers
systemctl list-dependencies --reverse avahi-daemon.service
apt-cache rdepends --installed avahi-daemon
```

Reverse dependencies are a starting point. Custom scripts and other machines can use the service without declaring a package dependency. Stop the activators and service together for a reversible trial. Verify a new SSH login and exercise the Pi's real workload.

```bash
sudo systemctl stop avahi-daemon.socket avahi-daemon.service
systemctl is-active avahi-daemon.socket avahi-daemon.service
```

If the trial succeeds, persist it. A disabled service may still be activated by another unit or D-Bus. Investigate an unexpected restart before considering stronger measures. For rollback, restore the enabled and running states you recorded. The rollback below assumes both units were enabled and active.

```bash
sudo systemctl disable avahi-daemon.socket avahi-daemon.service
```

```bash
sudo systemctl enable --now avahi-daemon.socket avahi-daemon.service
```

If you also need the disk space, preview the removal. Inspect **every** package in the removal list, including metapackages. Stop if the plan includes anything you need. Check that a reinstall candidate is available and back up relevant configuration before proceeding, especially on Buster.

```bash
apt-cache policy avahi-daemon
sudo apt-get -s remove avahi-daemon
```

```bash
sudo apt-get remove avahi-daemon
sudo apt-get -s autoremove
```

Run the next command only if you accept the entire simulated autoremove list. Mark an incorrectly auto-installed package that you directly depend on as manual using `sudo apt-mark manual PACKAGE` with its actual name, then simulate again. Prefer remove initially. Purge also deletes packaged configuration. Avoid wildcard purges.

```bash
sudo apt-get autoremove
less /var/log/apt/history.log
```

Rollback the example with `sudo apt-get install avahi-daemon`. Reinstall any other required packages listed in the removal transaction and restore their prior unit states. For cache-only cleanup, `sudo apt-get clean` frees downloaded archives. Keep those archives if they are your Buster reinstall source.

### Review automatic jobs individually

```bash
systemctl list-timers --all --no-pager
systemctl --user list-timers --all --no-pager
systemctl --user list-units --type=service --state=running
crontab -l
sudo crontab -l
sudo ls -la /etc/cron.d /etc/cron.*ly
sudo cat /etc/crontab
sudo ls -l /etc/rc.local /etc/anacrontab 2>/dev/null
```

A missing crontab is normal. User commands cover the logged-in account. Inspect service accounts separately if they schedule work. Look for backup jobs, @reboot entries, custom units and duplicate schedulers. If two schedulers run one collector, establish which one owns it before disabling the duplicate.

Inspect a timer and the job it triggers, for example:

```bash
systemctl cat apt-daily.timer apt-daily.service
sudo journalctl -u apt-daily.service --since '7 days ago' --no-pager
```

Keep security updates, clock synchronization, log rotation, tmpfiles cleanup, certificate renewal on hosts serving TLS, and fstrim on suitable SSDs. If an optional timer conflicts with peak load, reschedule it. Example for an installed mandb timer named **man-db.timer**. First inspect its own schedule and randomized delay. Choose a quiet hour in the Pi's local time zone.

```bash
timedatectl
systemctl cat man-db.timer
systemd-analyze calendar '*-*-* 03:30:00'
sudo systemctl edit man-db.timer
```

Enter the following **unit configuration** in the editor. The empty assignment clears inherited calendar expressions. Keep any existing administrator settings. Persistent timers can catch up after downtime.

```ini
[Timer]
OnCalendar=
OnCalendar=*-*-* 03:30:00
RandomizedDelaySec=10m
```

```bash
sudo systemctl daemon-reload
sudo systemctl restart man-db.timer
systemctl list-timers --all man-db.timer
```

To undo, remove only the settings you added with `sudo systemctl edit man-db.timer`, then reload and restart the timer. For a cron job owned by your account, save `crontab -l` before using `crontab -e`. Comment out one unwanted line and restore it to undo. Edit root's jobs with `sudo crontab -e`. Leave the cron daemon running for remaining jobs.

## 3. Reduce thermal throttling

1. Measure during the real workload. In a second SSH window run the monitor below. Use Ctrl+C to stop. If vcgencmd is missing, use the sysfs fallback. Check the board model from section 1. A Pi 3 Model B V1.2 and a 3 B+ have different thermal behavior.
2. Identify persistent CPU consumers with top. Reduce redundant polling, overlap between scheduled jobs, and excessive worker counts. Check load again under the same input. Lowering process priority alone may still let a job consume a whole idle core.
3. Shut down with `sudo poweroff`, wait for shutdown and disconnect power before changing cooling. Clear the intake and exhaust, provide airflow through the enclosure, and fit a board-compatible heatsink or cooler with its specified thermal interface. For sustained load in an enclosed Pi 3B, moving air over the heatsink can matter more than a larger passive sink. Verify the fan runs under load if it is temperature-controlled.
4. Check the supply and cable if undervoltage flags appear. Use a supply rated for that Pi plus its peripherals. Remove custom overclock/overvoltage settings if present. Inspect the active config and included files first. Back up the actual file before editing it. Preserve temperature protections. Raising the thermal limit can hide a cooling problem.
5. Repeat the **same workload for the same duration** and compare stabilized temperature, current flags and workload throughput. Historical flags persist until reboot. Use a fresh boot when comparing their appearance.

```bash
sudo watch -n 2 'vcgencmd measure_temp; vcgencmd get_throttled; vcgencmd measure_clock arm'
```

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

Measure under normal and peak load. In vmstat, watch repeated si/so activity in the interval rows alongside responsiveness. A little used swap with idle swap I/O can be normal. Continuous paging on microSD can cause long SSH stalls and storage wear. Reduce the workload or use suitable SSD storage for sustained paging. Extra swap chiefly helps short peaks.

```bash
free -h
sudo swapon --show
vmstat 2 6
df -h /var
findmnt -T /var
dpkg-query -W -f='${db:Status-Abbrev} ${binary:Package}\n' dphys-swapfile rpi-swap 2>/dev/null
systemctl list-units --type=swap --all
grep -Ev '^[[:space:]]*(#|$)' /etc/fstab
```

Use one branch. Check actual free space on the swap file's filesystem. Allow space for the intended file, logs, updates and application growth. The 2 GiB examples assume your current swap is smaller and the filesystem has headroom. On a read-only or overlay-root appliance, confirm changes persist on the writable underlying filesystem before proceeding. If another manager or a dedicated swap partition owns swap, keep that arrangement until you deliberately plan a migration. Avoid live swapoff over SSH on a memory-constrained Pi.

For a system where SD wear is the priority, section 8.4 covers SSD-backed and RAM-only alternatives.

### A. Buster or Bookworm with dphys-swapfile

Verify the service is enabled at boot, inspect the configured path and size cap, and back up its configuration. The backup command preserves the first backup on reruns.

```bash
systemctl is-enabled dphys-swapfile.service
sudo cat /etc/dphys-swapfile
sudo cp -an /etc/dphys-swapfile /etc/dphys-swapfile.pre-lite-guide
sudoedit /etc/dphys-swapfile
```

Set one active assignment for each of the following **configuration lines**. These values are MiB. Set a higher cap as well if deliberately choosing a larger size. If the service is disabled, confirm it is intended to own swap before enabling it with `sudo systemctl enable dphys-swapfile.service`.

```ini
CONF_SWAPSIZE=2048
CONF_MAXSWAP=2048
```

Use a planned reboot to resize at startup. Reconnect and verify the file and effective size.

```bash
sudo reboot
```

```bash
sudo swapon --show --bytes
free -h
sudo journalctl -b -u dphys-swapfile.service --no-pager
```

Rollback: restore the saved file with `sudo cp -a /etc/dphys-swapfile.pre-lite-guide /etc/dphys-swapfile` and reboot. [dphys-swapfile manual](https://manpages.debian.org/bookworm/dphys-swapfile/dphys-swapfile.8.en.html)

### B. Trixie with rpi-swap

Identify the active mechanism and existing overrides. With zram+file, /dev/zram0 is the swap device and the backing file accepts writeback. Its size does not add directly to the displayed swap total.

```bash
sudo cat /etc/rpi/swap.conf
ls -l /etc/rpi/swap.conf.d/ 2>/dev/null
systemctl list-units --type=swap --all
zramctl
```

Choose **one** example. They use the same new local drop-in name. If that file already exists, inspect and back it up before replacing it. A later-sorting override can take precedence.

**Keep compressed swap with file writeback.** This example requests 2 GiB of logical zram capacity and a 2 GiB backing file. The RAM used by zram grows with compressed contents. On small boards the achievable capacity depends on the data's compressibility. Keep the disk-space guard in effect.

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

**Use a traditional 2 GiB disk swap file.** Choose this when you specifically need disk-backed swap exposed directly to Linux.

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
sudo reboot
```

After reconnecting, expect /dev/zram0 for the first choice or a file (normally /var/swap) for the second. If smaller than expected, check available storage, MaxDiskPercent, other overrides and boot messages.

```bash
sudo swapon --show --bytes
free -h
zramctl
sudo ls -lh /var/swap
sudo journalctl -b --no-pager | grep -Ei 'rpi-swap|swapfile|zram'
```

Rollback: remove only the new override with `sudo rm /etc/rpi/swap.conf.d/90-lite-capacity.conf` or restore its prior contents if it existed. Reboot and check swapon again. [Raspberry Pi swap manager](https://github.com/raspberrypi/rpi-swap) · [Maintainer's swap-file example](https://forums.raspberrypi.com/viewtopic.php?t=392530)

## 5. Recover automatically at the right level

| Failure | Recovery mechanism | Coverage limit |
|---|---|---|
| A long-running collector exits with an error | systemd restarts that service | A process that stays alive while stuck needs an application health check. |
| Kernel panic | Kernel reboots after a delay | Requires the panic path to execute. |
| Running kernel or PID 1 freezes | Hardware watchdog resets the Pi if servicing stops | A Wi-Fi outage or stuck application may leave the watchdog serviced. |
| Boot stalls before PID 1 arms the watchdog | Supported bootloader/firmware watchdog or external supervisor | Board and firmware dependent. Test with a spare boot medium. |
| Clean halt/poweroff, power loss, or repeated failed boots | Independent power control, UPS or site intervention | A powered-off OS cannot execute a restart job. |

### 5.1 Restart a failed application

For an existing long-running service, substitute its real unit name. Inspect its unit and existing overrides. Skip this for one-shot jobs and intentional clean exits. If a foreground process exits successfully on a failure, correct its exit status or deliberately choose a different restart policy.

```bash
read -r -p 'Existing long-running unit (including .service): ' appunit
systemctl cat "$appunit" && sudo systemctl edit "$appunit"
```

Add the following **unit settings**, preserving existing overrides. The start limit prevents rapid restart loops.

```ini
[Unit]
StartLimitIntervalSec=300
StartLimitBurst=5

[Service]
Restart=on-failure
RestartSec=10s
```

```bash
sudo systemctl daemon-reload
systemctl show "$appunit" -p Restart -p RestartUSec -p StartLimitBurst
systemctl is-enabled "$appunit"
sudo journalctl -u "$appunit" -n 40 --no-pager
```

For an application intended to start at boot, enable its installable unit with `sudo systemctl enable "$appunit"`. A static unit can start through a dependency or activation unit. A normal systemctl stop is intentional and suppresses restart. If rate-limited, correct the fault, run `sudo systemctl reset-failed "$appunit"` and `sudo systemctl start "$appunit"`. Undo by removing only the settings you added and reloading systemd.

### 5.2 Reboot after a kernel panic

Record the current value first. A positive value requests a reboot that many seconds after a panic. This example allows ten seconds. An OOM kill, dropped SSH link or ordinary hung task does not by itself invoke the panic handler.

```bash
sysctl kernel.panic
printf '%s\n' 'kernel.panic = 10' | sudo tee /etc/sysctl.d/90-lite-panic.conf
sudo sysctl -p /etc/sysctl.d/90-lite-panic.conf
sysctl kernel.panic
```

Use a new drop-in name or preserve existing contents. Verify again after reboot. To undo, remove your new file and reboot to reapply the prior boot policy. Preserve normal OOM and lockup handling unless testing a specific fault on a recoverable system. [Linux kernel panic setting](https://docs.kernel.org/admin-guide/sysctl/kernel.html#panic)

### 5.3 Arm a hardware watchdog for runtime freezes

Use a **single watchdog owner**. If an existing watchdog daemon or unit already handles the device, inspect it and keep that arrangement unless deliberately migrating. A watchdog can reset a Pi under severe scheduler or storage stalls. Schedule the change when boot media or independent power control is accessible.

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

```bash
findmnt /boot/firmware || findmnt /boot
if mountpoint -q /boot/firmware; then cfg=/boot/firmware/config.txt; else cfg=/boot/config.txt; fi
sudo grep -nEi 'watchdog|^\[|^include' "$cfg"
```

On a board/firmware supporting the Pi watchdog device-tree parameter, back up the active file and enable it under an unconditional [all] section. Resolve conflicting watchdog settings in included files. This path arms the runtime watchdog after Linux starts.

```bash
sudo cp -an "$cfg" "$cfg.pre-lite-guide"
sudoedit "$cfg"
```

```ini
[all]
dtparam=watchdog=on
```

If you changed firmware configuration, run `sudo reboot`, reconnect, and repeat the device checks. Continue only if the hardware device is present. Identify the driver, particularly on boards with multiple watchdogs. The steps below assume /dev/watchdog0 is the desired hardware watchdog. If it differs, consult the installed systemd-system.conf manual for WatchdogDevice support and select the correct device before arming it.

With systemd as sole owner, create the following new manager drop-in. Ten seconds is a starting request within the range of common Broadcom watchdogs. The driver may round the timeout. Reboot in a maintenance window to activate and verify through the normal startup path.

```bash
sudo install -d -m 0755 /etc/systemd/system.conf.d
printf '[Manager]\nRuntimeWatchdogSec=10s\n' | sudo tee /etc/systemd/system.conf.d/90-lite-watchdog.conf
sudo reboot
```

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

For planned maintenance that should return the host to service, use `sudo reboot`. Reserve `sudo poweroff` for occasions when you intend it to stay down. For unattended recovery from a genuine halt, use a separately powered, independently reachable managed outlet, UPS with controllable output, or external hardware supervisor. A Pi cannot reach an outlet through its own failed network stack.

Commission that path in person: record normal boot time, cleanly power down, wait for shutdown to complete, cycle the Pi's supply through the independent controller, then confirm a fresh SSH login and application start. Check the UPS restores its output after mains returns. For an external automatic controller, require repeated failures across a window longer than boot time, provide a maintenance inhibit for intentional shutdown, and cap retries before alerting. A single missed ping can be a Wi-Fi outage. Repeated hard power cuts can corrupt a writable filesystem.

### 5.5 Keep evidence across boots

If you need previous-boot logs while minimizing SD writes, use durable off-card storage or a verified remote log receiver as described in section 8.3.

```bash
sudo journalctl --list-boots
sudo journalctl -b -1 -k -n 100 --no-pager
last -x | head -20
```

If prior boots are unavailable and you need local crash history, enable bounded persistent logging on writable storage. Adjust the example space budget for your card. Preserve pre-existing configuration if a named drop-in already exists.

```bash
sudo install -d -m 0755 /etc/systemd/journald.conf.d
printf '[Journal]\nStorage=persistent\nSystemMaxUse=64M\n' | sudo tee /etc/systemd/journald.conf.d/90-lite-history.conf
sudo mkdir -p /var/log/journal
sudo systemd-tmpfiles --create --prefix /var/log/journal
sudo systemctl restart systemd-journald
sudo journalctl --flush
sudo journalctl --disk-usage
```

After the next normal reboot, repeat the previous-boot checks. A hard reset can lose the final messages even with persistent logging. To undo this policy, remove the new drop-in and restart journald. With Storage=auto the existing journal directory still enables persistence. Set Storage=volatile explicitly if RAM-only logging is your goal.

## 6. Disable Wi-Fi power saving and keep SSH reachable

Skip this on wired-only hosts. If Wi-Fi carries SSH, use an existing session and a second login by IP, preferably with a tested Ethernet fallback. Installing iw is needed only if the command is missing and the release has a working package source.

```bash
command -v iw || sudo apt-get install iw
iw dev
systemctl is-active NetworkManager dhcpcd
```

Choose the connected managed interface from iw dev. Replace wlan0 below if needed. Save its original live setting. If the driver returns “Operation not supported,” stop here and check the adapter/driver documentation.

```bash
wifi=wlan0
iw dev "$wifi" link
sudo iw dev "$wifi" get power_save
sudo iw dev "$wifi" set power_save off
sudo iw dev "$wifi" get power_save
```

Expect **Power save: off**. This live change requires no deliberate disconnect. Choose the persistence branch that actually manages this interface.

### A. NetworkManager-managed Wi-Fi (usual on Bookworm and Trixie)

Identify the active Wi-Fi profile by UUID, avoiding confusion with duplicate SSIDs or a VPN profile. Confirm the device, type and profile before writing. A blank UUID or missing appropriate profile means stop and recheck the manager.

```bash
nmcli device status
nmcli -f NAME,UUID,TYPE,DEVICE connection show --active
read -r -p 'UUID of the active Wi-Fi profile: ' uuid
nmcli -f connection.id,connection.type,802-11-wireless.powersave connection show uuid "$uuid"
```

Record the original numeric value for rollback. NetworkManager uses 2 for disabled, 3 for enabled, 1 for ignore and 0 for the configured default. Save the profile. The live iw change above handles the current connection. Let NetworkManager apply the saved setting at the next normal activation or scheduled reboot.

```bash
sudo nmcli connection modify uuid "$uuid" 802-11-wireless.powersave 2
nmcli -g 802-11-wireless.powersave connection show uuid "$uuid"
sudo iw dev "$wifi" get power_save
```

Repeat for any other profile that must stay awake. To undo, substitute the recorded number in `sudo nmcli connection modify uuid "$uuid" 802-11-wireless.powersave 0` and restore the recorded live setting using iw. [NetworkManager Wi-Fi profile settings](https://www.networkmanager.dev/docs/api/latest/settings-802-11-wireless.html)

### B. Legacy dhcpcd/wpa_supplicant Wi-Fi (usual on Buster)

Use a dhcpcd hook if dhcpcd manages this Wi-Fi interface. Its exit hook runs on interface events, including after the interface comes back. Inspect and preserve any existing hook. Do not use this branch alongside the NetworkManager procedure.

```bash
command -v iw
if sudo test -e /etc/dhcpcd.exit-hook; then
    sudo cp -an /etc/dhcpcd.exit-hook /etc/dhcpcd.exit-hook.pre-lite-guide
fi
sudoedit /etc/dhcpcd.exit-hook
```

Append this **shell fragment** once, before any unconditional return or exit. Replace wlan0 with the actual interface. Replace /sbin/iw if command -v iw above shows a different executable path. dhcpcd sources this file, so avoid adding an exit command.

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
sudo sh -n /etc/dhcpcd.exit-hook
```

The earlier iw command already set the live value. Leave the network service running. After the next normal reboot or reassociation, verify with the commands below. To undo, remove only the added fragment and restore the original live setting (use `sudo iw dev wlan0 set power_save on` if it was on). [dhcpcd hook manual](https://manpages.debian.org/buster/dhcpcd5/dhcpcd-run-hooks.8.en.html)

## 7. Disable IPv6 for an IPv4-only deployment (optional)

Use this procedure when the Pi and its required services can operate entirely over IPv4. It applies to Ethernet and Wi-Fi, including the loopback interface. The kernel boot option disables IPv6 sockets, so services that bind only to ::1 or to the IPv6 wildcard address :: may fail to start. This procedure works with both dhcpcd and NetworkManager. [Linux kernel IPv6 parameters](https://docs.kernel.org/networking/ipv6.html)

### 7.1 Prove IPv4 works before touching the boot configuration

On the Pi, identify its IPv4 address and review routes, DNS servers and IPv6 listeners.

```bash
ip -br -4 address
ip -4 route
cat /etc/resolv.conf
sudo ss -6 -lntup
```

If resolv.conf lists a local stub resolver, check its upstream servers with `resolvectl status` where available, or `nmcli device show` on NetworkManager. Confirm an IPv4-reachable DNS server and IPv4 connectivity to required VPN, monitoring, storage and application endpoints. Investigate any required listener bound to :: or ::1. Configure the service to listen on the appropriate IPv4 address and test it first.

From a **second terminal on the SSH client**, substitute the Pi's numeric IPv4 address, account and port. Keep your usual jump-host or VPN options if needed.

```bash
ssh -4 -p 22 youruser@192.0.2.10
```

Continue from this new login only after it succeeds. If the Pi depends on an IPv6-only management or application path, keep IPv6 enabled until an IPv4 path is working.

### 7.2 Add the kernel option for the next boot

The usual file is /boot/cmdline.txt on Buster and /boot/firmware/cmdline.txt on Bookworm and Trixie. The following block selects the mounted boot partition on stock images, makes a dated backup on that partition and opens the existing file. If neither partition is mounted or your firmware selects a custom command-line file, locate the active file before editing. [Raspberry Pi boot command line](https://www.raspberrypi.com/documentation/computers/configuration.html#configure-the-kernel-command-line)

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
sudo diff -u -- "$backup" "$cmdline"
awk '{for(i=1;i<=NF;i++){if($i=="ipv6.disable=1") good++; if($i ~ /^ipv6[.]disable=/) total++}} END {ok=(NR==1 && good==1 && total==1); print ok ? "PASS" : "STOP: check boot arguments"; exit !ok}' "$cmdline"
```

```bash
sudo reboot
```

### 7.3 Verify after reboot and restore if necessary

Reconnect with the same client-side ssh -4 command. On the Pi, verify the boot option is present and IPv6 is inactive.

```bash
tr ' ' '\n' </proc/cmdline | grep -Fx 'ipv6.disable=1'
ip -6 address show
ip -6 route show
ip -4 address show
systemctl --failed
```

Expect the first command to print ipv6.disable=1. IPv6 checks should show no addresses or routes, including no ::1 address. Some builds report that the address family is unsupported. Confirm the IPv4 address, then test DNS and the actual application from a client. For example, verify that the monitoring dashboard can still reach the collector by its configured hostname and that fresh samples arrive.

**Rollback over SSH:** Open the same active file with `sudoedit /boot/cmdline.txt` (Buster) or `sudoedit /boot/firmware/cmdline.txt` (Bookworm/Trixie). Remove the added argument, or restore its original value if you changed an existing one. Keep the remaining arguments together on one line and run `sudo reboot`. After reconnecting, use `cat /proc/cmdline` and `ip -6 address show dev lo` to check the restored settings. With normal IPv6 defaults, lo should have ::1/128.

**If SSH is unreachable:** Use a local console to perform the same rollback. If the board cannot boot or no console is available, power it down safely if possible, mount its boot partition on another computer, and edit cmdline.txt at the partition root. If this was the only boot change since the backup, you can instead copy the dated backup over cmdline.txt. Safely eject the medium, return it to the Pi, boot and verify SSH.

## 8. Reduce writes to the SD card

**Choose the outcome first.** On a collector, move measurements, queues and crash evidence to durable storage before making anything volatile. On a stateless appliance, a RAM-backed root overlay can eliminate routine root-filesystem writes. On a general-purpose Pi, measuring the busiest writer and moving that one workload may achieve most of the benefit with fewer changes. These are alternatives; applying every setting can defeat another goal in this guide.

| Desired outcome | Start here | What survives loss of power |
|---|---|---|
| Keep all measurements and diagnostic history | Move the database, logs or whole root to SSD; optionally send logs to another machine | Data successfully committed to the durable destination |
| Keep the SD writable, with fewer writes | Reduce application writes, use noatime where appropriate, put scratch data in RAM, take swap off the card | Normal persistent files; buffered data depends on the application's commit policy |
| Protect a fixed-purpose image | RAM-backed overlay, read-only boot partition, no SD-backed swap, separate durable data mount | Base image and writes committed to the separate data mount |
| Eliminate all runtime writes to the physical SD | Boot and run entirely from supported alternative storage, then remove the SD while powered off | Data on the alternative storage |

### 8.1 Measure the card rather than guessing from directory sizes

Identify the physical card first. USB readers can appear as sdX, onboard slots often as mmcblk0, and Compute Modules can have eMMC. Match size, device tree and mountpoints. A Pi can boot from SD while its root or database already lives elsewhere.

```bash
lsblk -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINT,MODEL
findmnt -T /
findmnt -T /var/log
findmnt -T /tmp
sudo swapon --show
```

Set **card** below to the verified whole-device name, without /dev/. Run once at idle and once during a representative collection, backup or update window. For intermittent jobs repeat over their full interval. Save results on your SSH client. Field 7 of the whole-device stat counts 512-byte sectors written. This measures host writes; the SD controller's internal flash writes and wear are usually invisible.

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
command -v pidstat >/dev/null && pidstat -d 2 10
command -v iotop >/dev/null && sudo iotop -b -o -n 5
sudo find /var/log /var/lib /var/cache -xdev -type f -mmin -10 -printf '%TY-%Tm-%Td %TH:%TM %p\n' | tail -80
sudo journalctl --disk-usage
systemctl list-timers --all --no-pager
```

For one identified process, set its numeric PID below and compare two samples. write_bytes counts storage I/O attributed to that process across devices. Compare it with the card counter and the location of its output files. [Kernel I/O statistics](https://docs.kernel.org/admin-guide/iostats.html)

```bash
read -r -p 'Numeric PID to inspect: ' writer
if [[ "$writer" =~ ^[0-9]+$ ]]; then
    sudo cat "/proc/$writer/io"
    sleep 10
    sudo cat "/proc/$writer/io"
fi
```

### 8.2 Eliminate unnecessary application writes at the source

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

**For freeze investigations:** keep section 5.5's persistent journal on an SSD, or forward logs to a separate receiver and verify receipt before switching the local journal to RAM. A network outage can lose remote messages; a buffered forwarder can also write its queue locally. Point any durable forwarding queue at SSD. For a simple diagnostic capture, run this on the **SSH client**. Replace the destination with your normal Pi login. The file is written on the client and the capture lasts for this session. The Pi account needs journal read access.

```bash
ssh youruser@192.0.2.10 'journalctl -f --no-pager -o short-iso' > pi-live-journal.log
```

**For a RAM-only local journal:** check free memory and existing settings. The following new file sorts after section 5.5's 90-lite-history.conf. If the filename exists, preserve it first. A 16 MiB cap is an example for a small Pi. The live journal starts fresh after each reboot.

```bash
free -h
sudo install -d -m 0755 /etc/systemd/journald.conf.d
printf '[Journal]\nStorage=volatile\nRuntimeMaxUse=16M\n' | sudo tee /etc/systemd/journald.conf.d/95-lite-volatile.conf
sudo systemctl restart systemd-journald
logger -t sd-write-test 'checking active journal destination'
sudo journalctl -t sd-write-test -n 1 --no-pager
sudo journalctl --directory=/run/log/journal -t sd-write-test -n 1 --no-pager
```

Confirm the test message appears in the runtime journal. Old on-disk journals can remain readable. Roll back by removing only this new file, restarting journald and running `sudo journalctl --flush` if the restored policy is persistent. For persistent logging, set a size limit as in 5.5, reduce noisy sources first, and tune rate limits only if losing repeated messages is acceptable. Log2Ram-style periodic syncing is another compromise: RAM buffers the logs between checkpoints, each sync still writes, and a crash loses the unsynced interval. Check available RAM and whether the tool copies whole files.

**Trace other log paths.** rsyslog, auditd, application loggers, login accounting, Docker and crash dumps can write independently of journald. Inspect actual destinations before changing them. For a managed syslog receiver, use its supported authenticated transport and verify a uniquely tagged test message on that receiver. Preserve authentication and audit history where required. Avoid globally masking /var/log with tmpfs on a running machine; open file descriptors can continue writing to hidden files.

```bash
systemctl is-active rsyslog auditd
sudo ls -lh /var/log
sudo du -sh /var/lib/systemd/coredump /var/crash 2>/dev/null
sudo grep -RhE '(/var/log/|omfile|omfwd|imjournal)' /etc/rsyslog.conf /etc/rsyslog.d 2>/dev/null
```

For recurring large core dumps, fix the crashing service and decide whether to keep dumps on SSD. For an individual systemd service you can set `LimitCORE=0` under [Service] via section 5.1's override workflow; piped kernel core handlers may still receive dumps. If systemd-coredump is installed and **no application on this host requires full dumps**, use the system-wide settings below. Undo by removing the new drop-in. Preserve existing settings if the file exists. [Journal storage options](https://www.freedesktop.org/software/systemd/man/251/journald.conf.html) · [Core dump settings](https://www.freedesktop.org/software/systemd/man/latest/coredump.conf.html)

```bash
cat /proc/sys/kernel/core_pattern
sudo install -d -m 0755 /etc/systemd/coredump.conf.d
printf '[Coredump]\nStorage=none\nProcessSizeMax=0\n' | sudo tee /etc/systemd/coredump.conf.d/95-lite-no-dumps.conf
```

### 8.4 Take swap writes off the SD card

**Choose this section or section 4's on-card capacity examples according to your goal.** A larger swap file reserves space. Actual wear comes from paging or zram writeback. Check `vmstat 2 6`, `free -h` and `sudo swapon --show` under load. If swap stays idle, first address larger measured writers.

| Image and manager | Choices |
|---|---|
| Buster/Bookworm, dphys-swapfile | Move CONF_SWAPFILE to a mounted SSD, replace SD swap with zram, or disable disk swap at the next boot if RAM is sufficient. |
| Trixie, rpi-swap | Choose zram for compressed RAM without a backing file, none for no managed swap, or move the [File] Path to durable external storage for disk-backed capacity. |
| Custom image | Inspect /etc/fstab, swap units, zramctl and kernel command line. An independent swap partition remains active even when another manager is disabled. |

**Trixie RAM-only swap.** This new drop-in overrides the earlier section 4 mechanism while retaining any explicit zram size. Inspect that size and ensure it fits the workload. To select no managed swap, use Mechanism=none instead. Apply via a planned reboot.

```bash
sudo install -d -m 0755 /etc/rpi/swap.conf.d
printf '[Main]\nMechanism=zram\n' | sudo tee /etc/rpi/swap.conf.d/95-lite-sd-writes.conf
sudo reboot
```

After reconnecting:

```bash
sudo swapon --show
zramctl
for f in /sys/block/zram*/backing_dev; do [ ! -r "$f" ] || cat "$f"; done
```

Expect only the intended zram swap and no attached backing device for RAM-only operation. Check any additional listed swaps individually. Remove the new drop-in and reboot to restore the prior mechanism. [Raspberry Pi swap manager](https://github.com/raspberrypi/rpi-swap)

**Buster/Bookworm zram.** For a system currently using dphys-swapfile, check package availability on the configured release, confirm there is no other zram manager, and install zram-tools. The package may start immediately. Verify zram is active **before** disabling dphys at next boot. Check memory use at peak. Avoid live swapoff over SSH.

```bash
apt-cache policy zram-tools
sudo apt-get install zram-tools
systemctl status zramswap.service --no-pager
sudo swapon --show
```

If the package exposes zramswap.service but it is inactive, use `sudo systemctl enable --now zramswap.service` and recheck. Proceed only after /dev/zram* appears in swapon. Record dphys's original enable state. The following disables its next boot start; the current disk swap can stay active until reboot.

```bash
systemctl is-enabled dphys-swapfile.service
sudo systemctl disable dphys-swapfile.service
sudo reboot
```

Verify `sudo swapon --show` again after reconnecting. For **no swap**, omit the zram installation and disable dphys only after demonstrating enough RAM for peak workload, updates and tmpfs usage. Watch for OOM kills. To undo the change on a previously enabled dphys system, run `sudo systemctl enable dphys-swapfile.service`; if you added zramswap solely for this change, run `sudo systemctl disable zramswap.service`, reboot and verify restored disk swap. [Debian zram tools](https://manpages.debian.org/bookworm/zram-tools/zramswap.1.en.html)

**Other choices.** On a permanently attached, reliably mounted ext4 SSD, dphys can use `CONF_SWAPFILE=/srv/pi-data/swap`; use section 4's configuration workflow and ensure the manager waits for that mount (section 8.7). For Trixie's generated swap setup, verify the mount precedes backing-file creation on your installed release before selecting a custom Path. If unavailable early, prefer zram-only or an independently managed SSD swap partition. Lowering vm.swappiness on disk swap can reduce paging for some workloads but can increase file-cache churn or memory pressure; measure both. Do not carry a low disk-swap value blindly into zram. Kernel zswap is a compressed cache backed by real swap and can evict to the card. [Kernel zswap documentation](https://docs.kernel.org/admin-guide/mm/zswap.html)

### 8.5 Move temporary files and caches to RAM

Use /run for ephemeral service state. For a systemd service, `RuntimeDirectory=your-service` under [Service] creates /run/your-service with the service's ownership. Point the application's runtime files there. Keep durable checkpoints elsewhere. First check the live filesystem: some images already mount /tmp as tmpfs.

```bash
findmnt -T /run
findmnt -T /tmp
findmnt -T /var/tmp
free -h
df -h /run /tmp
```

**Dedicated scratch mount.** Prefer an empty, application-specific directory. This example creates a 32 MiB shared scratch area with sticky permissions. For private or sensitive data use a dedicated service directory with restricted permissions instead. The cap is a ceiling; tmpfs grows with use. Pick a size that leaves RAM for the kernel, SSH and the workload. Tmpfs can page to SD if SD-backed swap remains active. [Kernel tmpfs documentation](https://docs.kernel.org/filesystems/tmpfs.html)

```bash
sudo install -d -m 0755 /mnt/pi-scratch
sudo ls -la /mnt/pi-scratch
sudo cp -an /etc/fstab /etc/fstab.pre-sd-writes
sudoedit /etc/fstab
```

If the directory is empty, add this **fstab entry** once. Preserve existing entries.

```fstab
tmpfs /mnt/pi-scratch tmpfs rw,nosuid,nodev,mode=1777,size=32M 0 0
```

```bash
sudo findmnt --verify && sudo systemctl daemon-reload && sudo mount /mnt/pi-scratch
findmnt -T /mnt/pi-scratch
df -h /mnt/pi-scratch
```

Point a job's scratch setting there or run the job with TMPDIR=/mnt/pi-scratch if it honors TMPDIR. Verify real output is durable. On rollback, stop users of the mount, save any needed files, run `sudo umount /mnt/pi-scratch`, remove its fstab entry, and run `sudo systemctl daemon-reload`.

**System-wide /tmp.** If it is currently on SD and heavy use justifies the change, use the same fstab pattern with /tmp as the target and a workload-tested size. Check the installed tmp.mount unit and existing fstab first; configure only one owner. Apply at a planned reboot to avoid hiding live files. Keep mode=1777. Builds, package tools and applications can exceed a small cap. Leave /var/tmp persistent for programs that expect files to survive a reboot. Other RAM candidates include rebuildable thumbnail, compiler and HTTP caches, lock files and transient download staging. A cold cache can increase network traffic and CPU time. Keep /var/lib/dpkg, SSH host keys, credentials, database directories and unsent queues on durable storage.

### 8.6 Reduce filesystem metadata and background maintenance writes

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

Use a separately powered or adequately powered USB SSD, supported NVMe, a remote database, or an appropriate network share. For your **Pi 3 Model B V1.2**, an already-mounted USB SSD for data lets you retain the existing SD boot path without changing boot firmware. For an application requiring local database locking, use local SSD or a database server's network protocol. Verify filesystem and locking requirements before placing database files directly on NFS/SMB.

**Example using an existing ext4 data partition.** Start with a backed-up, already formatted disk. This example never formats a device. Run the following and identify the external partition by UUID, size and model.

```bash
lsblk -o NAME,TYPE,SIZE,FSTYPE,UUID,MOUNTPOINT,MODEL
sudo blkid
sudo install -d -m 0755 /srv/pi-data
sudo ls -la /srv/pi-data
sudo cp -an /etc/fstab /etc/fstab.pre-sd-writes
sudoedit /etc/fstab
```

For an empty mountpoint, add one **fstab entry**, substituting the actual UUID. The example lets the OS come up for SSH if the data disk is missing. The application must separately require the mount so it cannot silently fill the underlying SD directory.

```fstab
UUID=REPLACE_WITH_EXT4_UUID /srv/pi-data ext4 defaults,noatime,nofail,x-systemd.device-timeout=15s 0 2
```

```bash
sudo findmnt --verify && sudo systemctl daemon-reload && sudo mount /srv/pi-data
findmnt --mountpoint /srv/pi-data
df -h /srv/pi-data
```

Confirm the **exact mountpoint and source UUID** before copying anything. For one service, use its supported backup/export and relocation procedure. Typical order: back up, stop all writers, copy the complete data tree with ownership and permissions, change the application's data path, add its mount dependency, then start and verify. For a normal ext4 file tree the copy can be done with `sudo rsync -aHAX --numeric-ids /actual/source/ /srv/pi-data/appdata/` after substituting real paths and confirming the destination is mounted. Keep the old tree until acceptance. A service that requires its original pathname can use a bind mount from SSD; make the service depend on that exact bind mount as well.

For the service that writes the data, run `sudo systemctl edit YOUR.service` with its actual unit name and add:

```ini
[Unit]
RequiresMountsFor=/srv/pi-data
ConditionPathIsMountPoint=/srv/pi-data
```

Run `sudo systemctl daemon-reload`, then start the service and confirm it writes fresh records to the SSD. On a subsequent reboot, verify both the mount and the service. In a supervised test, a missing SSD should leave SSH reachable and the dependent service stopped or skipped. For cron jobs/scripts outside systemd, require `mountpoint -q /srv/pi-data || exit 1` before each job. On rollback, stop writers, reconcile data created after migration, restore the old paths and dependencies, then unmount. For a full root migration, deploy a compatible OS to a spare SSD with Raspberry Pi Imager, restore configuration/data and test the board's supported boot path. Keep the original SD intact until you verify SSH, root, swap and application storage. [Raspberry Pi boot and storage documentation](https://www.raspberrypi.com/documentation/computers/raspberry-pi.html)

### 8.8 Read-only root, boot protection and maintenance

For maximum reduction on an SD-booted appliance, use a read-only lower root with a RAM overlay, protect the boot partition and take all swap/writeback off-card. A read-only boot partition alone usually saves few writes; a writable root still receives logs and data. A root overlay does not cover independent writable mounts, raw writers or swap. Volatile overlay changes, including passwords, SSH keys, updates and queued samples, disappear after reboot.

1. Finish SSH provisioning, hostname, package updates and application configuration on the writable base. Back up the image. Configure any persistent SSD mount, remote receiver and RAM-only swap first. Test both SSH and the real workload through a reboot.
2. Run `sudo raspi-config` from SSH. Select **Overlay File System** (typically under **Performance Options**; older Buster menus may place it under **Advanced Options**). Enable the overlay and choose boot-partition write protection. Follow any staged reboot prompts. If the installed Buster tool lacks the option, use a release-compatible tool/image or use the SSD and targeted reductions above. A generic root ro boot flag alone does not supply writable runtime paths.
3. Reconnect and inspect mounts and swap. Root should show overlay, its lower filesystem should be read-only, and the active boot mount should show ro. Inspect any additional partitions on the SD individually.

```bash
findmnt -no TARGET,SOURCE,FSTYPE,OPTIONS /
findmnt -t overlay,ext4,vfat,tmpfs
findmnt /boot/firmware || findmnt /boot
lsblk -o NAME,TYPE,FSTYPE,MOUNTPOINT
sudo swapon --show
free -h
df -h /
```

4. Test the lifecycle using a disposable marker on the overlaid root. The command prints a unique path. Record the path on your SSH client, then reboot.

```bash
sudo mktemp /etc/pi-overlay-test.XXXXXX
sudo reboot
```

5. After reconnecting, run `sudo ls /etc/pi-overlay-test.*` or check the exact recorded path. The test file should be absent. If it remains, remove only the marker you created and inspect the mount setup. Separately verify that a test application record on the designated SSD or remote database **did** survive. Repeat section 8.1's whole-card counter measurement under normal load. A zero result describes the sampled interval.
6. **Maintenance or rollback:** use `sudo raspi-config` to turn off boot write protection and the overlay, following any required intermediate reboots. Verify a writable, non-overlay root and writable boot mount before updating packages, firmware, passwords or keys. Reboot, verify those changes persisted, then re-enable protection if desired. Run unattended updates only in the writable maintenance workflow. A short overlay test cannot predict RAM exhaustion; monitor free RAM and overlay usage over the appliance's expected uptime.

A fully read-only root without an overlay is also possible for a purpose-built image: provide /run and other required writable state on RAM or external mounts and test every service through boot, rotation and updates. Building a fresh SSD-only or network-boot image on supported hardware avoids ongoing SD wear entirely when no card is present. [Official Raspberry Pi overlay workflow](https://www.raspberrypi.com/tutorials/how-to-use-a-raspberry-pi-in-kiosk-mode/)

### 8.9 Verify the reduction and recovery behavior

Repeat the same whole-card measurement from 8.1 at idle and under peak workload. Include a full timer cycle for periodic writers. Compare MiB per interval, free memory, swap activity and application throughput. Verify after a clean reboot that SSD mounts are active before their writers, SSH works, required historical logs can be retrieved and the newest committed readings survived. For a RAM-only or read-only configuration, also confirm temporary data clears and configuration survives as intended. Keep these results with the client-side baseline so the measurement itself does not become another SD writer.

## 9. Acceptance check after a planned reboot

Reconnect **from the client** by the same address and port, then open a second fresh login. On the Pi run:

```bash
uptime -s
systemctl --failed
ip -br addr
sudo ss -lntup
sudo swapon --show
free -h
sysctl kernel.panic
systemctl show -p RuntimeWatchdogUSec
sudo journalctl --list-boots
sudo journalctl -b -p warning --no-pager | tail -60
```

On Wi-Fi, substitute the actual interface and confirm the live result after reconnecting.

```bash
iw dev wlan0 link
sudo iw dev wlan0 get power_save
```

Finally, run the actual appliance workload. For a collector, confirm **fresh records arrive from each configured device**. For a time server or UPS monitor, query a client and verify fresh data. Compare listeners and timers with section 1, measure temperature at equivalent load, and check for sustained paging. If a change fails acceptance, reverse that individual change and repeat its check before continuing.
