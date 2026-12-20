#!/bin/bash
# Interactive companion to Raspberry-Pi-Lite-Operations-Guide.md.
set -Eeuo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
umask 077

usage() {
    cat <<'EOF'
Usage: sudo bash pi-lite.sh -t | -a | -r
  -t  Troubleshoot and log only (no configuration changes).
  -a  Start an interactive configuration run.
  -r  Manually resume an unfinished run, including after reboot.
  -h  Show help. No privileges required.
EOF
}

steps=(inventory cleanup timer thermal application panic watchdog journal coredumps wifi ipv6 storage swap scratch metadata overlay verify)
step=0 reboot_no=0 phase=idle previous_boot=- run=- release=unknown
log() {
    local line
    printf -v line '%s %-5s run=%s step=%s:%s reboot=%s %s' "$(date --iso-8601=seconds)" "$1" "$run" "$step" "${steps[step]:-startup}" "$reboot_no" "$2"
    printf '%s\n' "$line" >>"$logfile" || { echo "Cannot append to $logfile" >&2; exit 1; }
    printf '%s\n' "$line"
}
fatal() { log ERROR "$*"; exit 1; }
on_error() { local rc=$1 line=$2; trap - ERR; log FAIL "Command failed at script line $line (status $rc). Review output above."; exit "$rc"; }
ask() {
    printf '%s ' "$1" >/dev/tty
    IFS= read -r answer </dev/tty || fatal 'Input closed; rerun manually.'
    local quoted; printf -v quoted %q "$answer"
    log INPUT "$1 Answer: $quoted"
}
yes() { ask "$1 [y/N]"; [[ $answer == [yY] || $answer == [yY][eE][sS] ]]; }
# Record output as well as status. Failed mandatory commands stop at this step.
execute() {
    log INFO "Running: $*"
    if "$@" 2>&1 | tee -a "$logfile"; then log PASS "$1 completed"
    else log FAIL "$*"; fatal "Command failed: $*"; fi
}
probe() {
    log INFO "Inspect: $*"
    if "$@" 2>&1 | tee -a "$logfile"; then log PASS "$1 inspected"
    else log WARN "Check unavailable or returned a nonzero status: $*"; fi
}
detect_release() {
    local VERSION_CODENAME='' VERSION_ID='' ID=''
    # /etc/os-release is the distribution's root-owned shell assignment file.
    . "$1"
    case "$VERSION_ID:${VERSION_CODENAME:-}" in
        10:buster|10:) release=buster ;; 12:bookworm|12:) release=bookworm ;;
        13:trixie|13:) release=trixie ;; *) return 1 ;;
    esac
    [[ $ID == debian || $ID == raspbian ]]
}
network() {
    local path dev type state
    wifi_devices=()
    for path in /sys/class/net/*; do
        dev=${path##*/}
        if [[ -d $path/wireless || -d $path/phy80211 ]]; then
            type=Wi-Fi; wifi_devices+=("$dev")
        elif [[ -e $path/device && $(<"$path/type") == 1 ]]; then type=wired
        elif [[ $dev == lo ]]; then type=loopback
        else type=virtual/other; fi
        state=$(<"$path/operstate")
        log INFO "Interface $dev ($type, $state); addresses with prefixes follow"
        execute ip -brief address show dev "$dev"
    done
    probe ip -4 route
    probe ip -6 route
    if [[ -n ${SSH_CONNECTION:-} ]]; then
        log INFO "SSH endpoints (client IP/port, server IP/port): $SSH_CONNECTION"
        probe ip route get "${SSH_CONNECTION%% *}"
    fi
}
diagnose() {
    network
    probe uname -r
    probe systemctl --failed --no-pager
    probe systemctl list-timers --all --no-pager
    probe ss -lntup
    probe lsblk -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINT
    probe findmnt -T /
    probe df -h / /var
    probe free -h
    probe swapon --show
    probe vmstat 1 3
    local dev stat before after
    for stat in /sys/block/mmcblk*/stat; do
        [[ -r $stat ]] || continue
        dev=${stat%/stat}
        before=$(awk '{print $7}' "$stat"); sleep 2; after=$(awk '{print $7}' "$stat")
        log INFO "${dev##*/}: $((after-before)) host-written 512-byte sectors during 2-second sample"
    done
    probe sysctl kernel.panic
    probe systemctl show -p RuntimeWatchdogUSec
    probe journalctl --list-boots --no-pager
    probe journalctl -b -p warning -n 30 --no-pager
    if command -v vcgencmd >/dev/null; then
        probe vcgencmd measure_temp; probe vcgencmd get_throttled
    else probe cat /sys/class/thermal/thermal_zone0/temp; fi
    local w
    for w in "${wifi_devices[@]}"; do probe iw dev "$w" get power_save; done
}
checkpoint() {
    local tmp
    tmp=$(mktemp "$base/.state.XXXXXX")
    printf '%s\n' "$run $release $step $phase $reboot_no $previous_boot" >"$tmp"
    mv -fT "$tmp" "$state"
    sync -f "$base"
}
load_state() {
    local saved
    read -r run saved step phase reboot_no previous_boot <"$state"
    [[ $run =~ ^[0-9]+-[0-9]+$ && $saved == "$release" && $step =~ ^(0|[1-9][0-9]?)$ && $step -lt ${#steps[@]} && $reboot_no =~ ^[0-9]+$ ]] || fatal 'Invalid checkpoint or changed OS.'
    case "$phase" in ready|edit|pending|checking) ;; *) fatal 'Invalid checkpoint phase.';; esac
}
# Files under the per-run directory are data only; never sourced as shell.
save_value() { local tmp; tmp=$(mktemp "$work/.value.XXXXXX"); printf '%s\n' "$2" >"$tmp"; mv -fT "$tmp" "$work/$1"; }
value() { cat "$work/$1"; }
backup() {
    local dst="$work/original$1"
    mkdir -p "$(dirname "$dst")"
    if [[ ! -e $dst && ! -e $dst.absent ]]; then
        if [[ -e $1 ]]; then cp -a -- "$1" "$dst"; else touch "$dst.absent"; fi
    fi
}
# Replace an ordinary config file on its own filesystem, retaining owner and mode.
put() {
    local path=$1 dir tmp
    [[ ! -L $path ]] || fatal "Refusing to replace symlink $path"
    backup "$path"
    dir=$(dirname "$path")
    if [[ ! -d $dir ]]; then install -d -m 0755 "$dir"; fi
    tmp=$(mktemp "$dir/.pi-lite.XXXXXX")
    cat >"$tmp"
    if [[ -e $path ]]; then chmod --reference="$path" "$tmp"; chown --reference="$path" "$tmp"
    else chmod 0644 "$tmp"; fi
    if [[ -f $path ]] && cmp -s "$path" "$tmp"; then rm "$tmp"; log PASS "Already matches: $path"
    else mv -fT -- "$tmp" "$path"; log PASS "Installed $path"; fi
}
bootdir() {
    if mountpoint -q /boot/firmware; then boot=/boot/firmware
    elif mountpoint -q /boot; then boot=/boot
    else fatal 'Cannot identify mounted Pi firmware partition.'; fi
}
skip() { log SKIP "$*"; }
inventory() {
    diagnose
    execute systemctl list-unit-files --no-pager
    execute apt-mark showmanual
    execute dpkg-query -W '-f=${db:Status-Abbrev} ${binary:Package} ${Version}\n'
}
cleanup() {
    local opt unit pkg
    for opt in avahi-daemon bluetooth triggerhappy cups cups-browsed ModemManager smbd nmbd nfs-server rpcbind; do
        case $opt in bluetooth) pkg=bluez;; ModemManager) pkg=modemmanager;; smbd|nmbd) pkg=samba;; nfs-server) pkg=nfs-kernel-server;; *) pkg=$opt;; esac
        local -a units=()
        for unit in "$opt.socket" "$opt.path" "$opt.service"; do
            if [[ $(systemctl show -p LoadState --value "$unit") == loaded ]]; then units+=("$unit"); fi
        done
        (("${#units[@]}")) || continue
        probe systemctl is-enabled "${units[@]}"
        if ! yes "Disable $opt and its listed activators? Confirm the workload and SSH do not depend on it."; then skip "$opt"; continue; fi
        if [[ $opt == avahi-daemon ]]; then
            yes 'Did you open a second SSH login by numeric IP?' || { skip 'Avahi retained'; continue; }
        fi
        execute systemctl disable --now "${units[@]}"
        if yes "Also preview removal of package $pkg?"; then
            execute apt-get -s remove "$pkg"
            if yes 'Accept this entire removal plan and launch APT for final confirmation?'; then execute apt-get remove "$pkg"; fi
        fi
    done
    if yes 'Preview removal of automatically installed, unused packages?'; then
        execute apt-get -s autoremove
        if yes 'Launch APT autoremove after reviewing every package above?'; then execute apt-get autoremove; fi
    fi
    if yes 'Clear downloaded APT package archives (including possible reinstall copies)?'; then execute apt-get clean; fi
}
timer() {
    local name schedule
    probe systemctl list-timers --all --no-pager
    ask 'Existing optional calendar timer name (for example man-db.timer):'; name=$answer
    [[ $name =~ ^[a-zA-Z0-9_@.-]+\.timer$ && $name != -* ]] || fatal 'Invalid timer name.'
    execute systemctl cat "$name"
    ask 'New systemd calendar expression (example: *-*-* 03:30:00):'; schedule=$answer
    [[ -n $schedule && $schedule != -* && $schedule != *\\* && $schedule != *$'\r'* ]] || fatal 'Invalid calendar expression.'
    execute systemd-analyze calendar "$schedule"
    yes 'Replace calendar triggers for this timer?' || { skip timer; return; }
    put "/etc/systemd/system/$name.d/95-pi-lite.conf" <<EOF
[Timer]
OnCalendar=
OnCalendar=$schedule
EOF
    execute systemctl daemon-reload
    execute systemctl restart "$name"
    execute systemctl list-timers --all "$name" --no-pager
}
thermal() {
    if command -v vcgencmd >/dev/null; then execute vcgencmd measure_temp; execute vcgencmd get_throttled; else probe cat /sys/class/thermal/thermal_zone0/temp; fi
    probe ps -eo pid,comm,%cpu --sort=-%cpu
    log INFO 'Compare readings under normal load. For throttling inspect airflow, cooler and supply; use guide section 3.'
}
application() {
    local unit
    ask 'Existing long-running application unit (such as collector.service):'; unit=$answer
    [[ $unit =~ ^[a-zA-Z0-9_@.-]+\.service$ && $unit != -* ]] || fatal 'Invalid service name.'
    execute systemctl cat "$unit"
    yes "Set $unit to restart ten seconds after failures?" || { skip application; return; }
    put "/etc/systemd/system/$unit.d/95-pi-lite.conf" <<'EOF'
[Unit]
StartLimitIntervalSec=300
StartLimitBurst=5
[Service]
Restart=on-failure
RestartSec=10s
EOF
    execute systemctl daemon-reload
    execute systemctl show "$unit" -p Restart -p RestartUSec -p StartLimitBurst
}
panic() {
    ask 'Seconds before reboot after kernel panic [10]:'
    local delay=${answer:-10}
    [[ $delay =~ ^[1-9][0-9]{0,3}$ ]] || fatal 'Enter 1 to 9999 seconds.'
    put /etc/sysctl.d/95-pi-lite-panic.conf <<<"kernel.panic = $delay"
    execute sysctl -p /etc/sysctl.d/95-pi-lite-panic.conf
    [[ $(sysctl -n kernel.panic) == "$delay" ]] || fatal 'Effective panic timeout differs.'
}
watchdog() {
    local owner
    for owner in watchdog.service wd_keepalive.service; do
        if systemctl is-active --quiet "$owner"; then fatal "Existing owner $owner; retain or migrate deliberately."; fi
    done
    probe ls -l /sys/class/watchdog
    yes 'Confirm hardware watchdog0 is intended, no competing owner, and the Pi can be recovered locally?' || { skip watchdog; return; }
    if [[ ! -e /dev/watchdog0 ]]; then
        bootdir
        local cfg=$boot/config.txt
        [[ -s $cfg ]] || fatal "Missing $cfg"
        yes "Append an unconditional watchdog enable to verified active $cfg?" || { skip watchdog; return; }
        if ! grep -Fqx '# pi-lite hardware watchdog' "$cfg"; then
            { cat "$cfg"; printf '\n[all]\n# pi-lite hardware watchdog\ndtparam=watchdog=on\n'; } >"$work/config.new"
            put "$cfg" <"$work/config.new"
        fi
    fi
    put /etc/systemd/system.conf.d/95-pi-lite-watchdog.conf <<'EOF'
[Manager]
RuntimeWatchdogSec=10s
EOF
    needs_boot=1
}
journal() {
    ask 'Journal mode: persistent or volatile?'
    local mode=$answer limit key
    case $mode in persistent) key=SystemMaxUse;; volatile) key=RuntimeMaxUse;; *) fatal 'Choose persistent or volatile.';; esac
    ask 'Maximum journal size in MiB [32]:'; limit=${answer:-32}
    [[ $limit =~ ^[1-9][0-9]{0,4}$ ]] || fatal 'Invalid journal limit.'
    put /etc/systemd/journald.conf.d/99-pi-lite.conf <<EOF
[Journal]
Storage=$mode
$key=${limit}M
EOF
    if [[ $mode == persistent ]]; then execute mkdir -p /var/log/journal; execute systemd-tmpfiles --create --prefix /var/log/journal; fi
    execute systemctl restart systemd-journald
    if [[ $mode == persistent ]]; then execute journalctl --flush; fi
    execute journalctl --disk-usage
    local store=/run/log/journal marker="journal-check-$run-$(date +%s)"
    if [[ $mode == persistent ]]; then store=/var/log/journal; fi
    execute logger -t pi-lite "$marker"
    local i
    for i in 1 2 3 4 5; do
        if journalctl --directory="$store/$(cat /etc/machine-id)" -t pi-lite -n 10 --no-pager | grep -F -- "$marker" >/dev/null; then
            log PASS "Test entry present under $store"; return
        fi
        sleep 1
    done
    fatal "Could not verify marker in $store"
}
coredumps() {
    if [[ $(</proc/sys/kernel/core_pattern) != *systemd-coredump* ]]; then skip 'Active handler is not systemd-coredump'; return; fi
    yes 'Disable full system-wide crash dumps, keeping journal metadata?' || { skip coredumps; return; }
    put /etc/systemd/coredump.conf.d/95-pi-lite.conf <<'EOF'
[Coredump]
Storage=none
ProcessSizeMax=0
EOF
}
wifi() {
    network
    (("${#wifi_devices[@]}")) || { skip 'No wireless interface detected'; return; }
    command -v iw >/dev/null || { yes 'Install iw from configured APT sources?' || { skip wifi; return; }; execute apt-get install iw; }
    local w uuid hook tmp
    for w in "${wifi_devices[@]}"; do
        yes "Disable power saving on $w?" || { skip "$w"; continue; }
        [[ $w =~ ^[a-zA-Z0-9_.-]+$ ]] || fatal 'Unsupported Wi-Fi interface name.'
        execute iw dev "$w" get power_save
        if command -v nmcli >/dev/null && uuid=$(nmcli -g GENERAL.CON-UUID device show "$w") && [[ $uuid =~ ^[0-9a-fA-F-]{36}$ ]]; then
            probe nmcli -g 802-11-wireless.powersave connection show uuid "$uuid"
            execute nmcli connection modify uuid "$uuid" 802-11-wireless.powersave 2
        elif systemctl is-active --quiet dhcpcd; then
            hook=/etc/dhcpcd.exit-hook; tmp=$work/hook.new
            if [[ ! -f $hook ]] || ! grep -Fqx "# pi-lite wifi $w" "$hook"; then
                : >"$tmp"; if [[ -f $hook ]]; then cat "$hook" >"$tmp"; fi
                printf '\n# pi-lite wifi %s\nif [ "${interface:-}" = "%s" ]; then\n  case "${reason:-}" in\n    CARRIER|BOUND|RENEW|REBIND|REBOOT|STATIC|IPV4LL|ROUTERADVERT) %s dev "$interface" set power_save off || logger -t pi-lite "Wi-Fi power save change failed" ;;\n  esac\nfi\n' "$w" "$w" "$(command -v iw)" >>"$tmp"
                execute sh -n "$tmp"; put "$hook" <"$tmp"
            fi
        else skip "No active Wi-Fi profile or supported manager for $w"; continue; fi
        execute iw dev "$w" set power_save off
        execute iw dev "$w" get power_save
    done
}
ipv6() {
    network
    ask 'Numeric IPv4 address of this Pi used by your successful second SSH login:'
    local addr=$answer
    ip -o -4 addr show | awk '{split($4,a,"/");print a[1]}' | grep -Fx -- "$addr" >/dev/null || fatal 'Address is not assigned locally.'
    [[ $addr != 127.* ]] || fatal 'Loopback cannot verify remote reachability.'
    yes "Confirmed a fresh ssh -4 login to $addr AND IPv4 DNS/application access?" || { skip ipv6; return; }
    bootdir; local file=$boot/cmdline.txt
    yes "Confirm the firmware uses $file?" || { skip ipv6; return; }
    [[ -s $file ]] || fatal 'No active cmdline file found.'
    awk 'NR==1 && /[^[:space:]]/{valid=1} END{exit !(NR==1 && valid)}' "$file" || fatal 'Expected one nonempty boot argument line.'
    # Preserve original spacing and any quoted arguments.
    sed -E 's/(^|[[:blank:]])ipv6\.disable=[^[:space:]]+/\1/g;s/[[:space:]]+$//;s/$/ ipv6.disable=1/' "$file" >"$work/cmdline.new"
    put "$file" <"$work/cmdline.new"
    needs_boot=1
}
swap() {
    local mode size available manager external=0 capacity_dir=/var
    probe swapon --show
    if dpkg-query -W -f='${db:Status-Abbrev}' rpi-swap 2>/dev/null | grep -q '^ii'; then manager=rpi
    elif [[ -f /etc/dphys-swapfile ]] && { systemctl is-enabled --quiet dphys-swapfile || [[ -f $work/dphys-originally-enabled ]]; }; then manager=dphys; touch "$work/dphys-originally-enabled"
    else fatal 'No supported active swap configuration found; inspect guide section 4.'; fi
    log INFO "Detected swap manager: $manager"
    if [[ $manager == rpi ]]; then ask 'Choose swapfile, zram, zram+file, or none:'
    else ask 'Choose swapfile, zram (via zram-tools), or none:'; fi
    mode=$answer
    case $mode in swapfile|none|zram) ;; zram+file) [[ $manager == rpi ]] || fatal 'Requires rpi-swap.';; *) fatal 'Invalid swap choice.';; esac
    if [[ $mode == none || $mode == zram ]]; then
        yes 'Have you verified peak RAM headroom for this change?' || { skip swap; return; }
    fi
    if [[ $mode != none && ! ($mode == zram && $manager == dphys) ]]; then
        ask 'Requested capacity in MiB [2048]:'; size=${answer:-2048}
        [[ $size =~ ^[1-9][0-9]{0,5}$ ]] || fatal 'Invalid size.'
        if [[ $mode != zram ]]; then
            if [[ $manager == dphys ]] && mountpoint -q /srv/pi-data; then
                if yes 'Use the already mounted /srv/pi-data SSD for the dphys swap file?'; then
                    [[ $(findmnt --mountpoint /srv/pi-data -no FSTYPE) == ext4 ]] || fatal 'Expected an ext4 data disk.'
                    capacity_dir=/srv/pi-data; external=1
                    if [[ -e /srv/pi-data/pi-lite.swap ]]; then
                        grep -Fqx 'CONF_SWAPFILE=/srv/pi-data/pi-lite.swap' /etc/dphys-swapfile || fatal 'Destination already exists and is not the configured swap file.'
                    fi
                fi
            fi
            available=$(df -Pm "$capacity_dir" | awk 'END{print $4}')
            ((available >= size + 128)) || fatal "Insufficient free space on $capacity_dir for requested size plus 128 MiB reserve."
            yes 'Confirm the configured swap path is on this filesystem with enough free space?' || { skip swap; return; }
        fi
    fi
    if [[ $manager == rpi ]]; then
        { printf '[Main]\nMechanism=%s\n' "$mode"
          if [[ $mode == zram* ]]; then printf '[Zram]\nFixedSizeMiB=%s\nMaxSizeMiB=%s\n' "$size" "$size"; fi
          if [[ $mode == *file ]]; then printf '[File]\nFixedSizeMiB=%s\nMaxSizeMiB=%s\n' "$size" "$size"; fi
        } >"$work/swap.new"
        put /etc/rpi/swap.conf.d/99-pi-lite.conf <"$work/swap.new"
    elif [[ $mode == swapfile ]]; then
        awk '!/^[[:space:]]*(CONF_SWAPSIZE|CONF_MAXSWAP)=/' /etc/dphys-swapfile >"$work/swap.new"
        printf '\nCONF_SWAPSIZE=%s\nCONF_MAXSWAP=%s\n' "$size" "$size" >>"$work/swap.new"
        if ((external)); then
            printf 'CONF_SWAPFILE=/srv/pi-data/pi-lite.swap\n' >>"$work/swap.new"
            put /etc/systemd/system/dphys-swapfile.service.d/95-pi-lite-storage.conf <<'EOF'
[Unit]
RequiresMountsFor=/srv/pi-data
ConditionPathIsMountPoint=/srv/pi-data
EOF
            execute systemctl daemon-reload
        fi
        put /etc/dphys-swapfile <"$work/swap.new"
        execute systemctl enable dphys-swapfile.service
    else
        if [[ $mode == zram ]]; then
            execute apt-get install zram-tools
            execute systemctl enable --now zramswap.service
            swapon --show=NAME --noheadings | grep -E '/dev/zram' >/dev/null || fatal 'zram not active; keeping disk swap.'
        fi
        execute systemctl disable dphys-swapfile.service
    fi
    if ((external)); then save_value swap-path /srv/pi-data/pi-lite.swap; else save_value swap-path ''; fi
    save_value swap-mode "$mode"; save_value swap-size "${size:-0}"
    needs_boot=1
}
scratch() {
    local path=/mnt/pi-scratch size
    ask 'Limit for shared volatile /mnt/pi-scratch in MiB [32]:'; size=${answer:-32}
    [[ $size =~ ^[1-9][0-9]{0,4}$ ]] || fatal 'Invalid tmpfs limit.'
    if mountpoint -q "$path"; then log INFO 'Already mounted'; probe findmnt -T "$path"; return; fi
    execute install -d -m 0755 "$path"
    [[ -z $(ls -A "$path") ]] || fatal 'Scratch mountpoint must be empty.'
    if ! grep -Fqx '# pi-lite scratch' /etc/fstab; then
        if findmnt --fstab --mountpoint "$path" >/dev/null; then fatal 'Existing fstab entry: inspect before changing.'; fi
        cat /etc/fstab >"$work/fstab.new"
        printf '\n# pi-lite scratch\ntmpfs %s tmpfs rw,nosuid,nodev,mode=1777,size=%sM 0 0\n' "$path" "$size" >>"$work/fstab.new"
        execute findmnt --verify --tab-file "$work/fstab.new"
        put /etc/fstab <"$work/fstab.new"
    fi
    execute systemctl daemon-reload; execute mount "$path"; execute findmnt --mountpoint "$path"
}
metadata() {
    [[ $(findmnt -no FSTYPE /) == ext4 ]] || { skip 'Root is not ext4'; return; }
    if awk '$2=="/" && $4 ~ /(^|,)noatime(,|$)/{found=1} END{exit !found}' /etc/fstab; then skip 'noatime already configured'; return; fi
    awk '$2=="/" && $3=="ext4" && $1 !~ /^#/ {
        n=split($4,a,","); opts=""; for(i=1;i<=n;i++) if(a[i] !~ /^(atime|strictatime|relatime|noatime)$/) opts=opts a[i] ",";
        $4=opts "noatime"; changed++
    } {print} END{if(changed!=1) exit 1}' /etc/fstab >"$work/fstab.new" || fatal 'Expected exactly one ext4 root entry.'
    execute findmnt --verify --tab-file "$work/fstab.new"
    put /etc/fstab <"$work/fstab.new"; needs_boot=1
}
storage() {
    local uuid path=/srv/pi-data unit source
    probe lsblk -o NAME,TYPE,SIZE,FSTYPE,UUID,MOUNTPOINT,MODEL
    ask 'Filesystem UUID of the already formatted external ext4 data partition:'
    uuid=$answer
    [[ $uuid =~ ^[a-fA-F0-9-]{36}$ ]] || fatal 'Invalid ext4 UUID.'
    source=$(blkid -U "$uuid") || fatal 'Filesystem UUID not found.'
    [[ $(blkid -s TYPE -o value "$source") == ext4 ]] || fatal 'External filesystem must be ext4.'
    if mountpoint -q "$path"; then
        [[ $(findmnt -no UUID --mountpoint "$path") == "$uuid" ]] || fatal 'Different device already mounted there.'
    else
        if findmnt -S "$source" >/dev/null; then fatal 'That filesystem is mounted elsewhere.'; fi
        execute install -d -m 0755 "$path"
        [[ -z $(ls -A "$path") ]] || fatal 'Destination contains files.'
        if ! findmnt --fstab --mountpoint "$path" >/dev/null; then
            yes "Mount existing $source ($uuid) at $path now and at boot?" || { skip storage; return; }
            cat /etc/fstab >"$work/fstab.new"
            printf '\nUUID=%s %s ext4 defaults,noatime,nofail,x-systemd.device-timeout=15s 0 2\n' "$uuid" "$path" >>"$work/fstab.new"
            execute findmnt --verify --tab-file "$work/fstab.new"
            put /etc/fstab <"$work/fstab.new"
        fi
        [[ $(findmnt --fstab --mountpoint "$path" -no SOURCE) == "UUID=$uuid" ]] || fatal 'Existing fstab source differs.'
        execute systemctl daemon-reload; execute mount "$path"
    fi
    [[ $(findmnt --mountpoint "$path" -no UUID) == "$uuid" ]] || fatal 'Wrong filesystem mounted.'
    ask 'Existing writer service that should require this mount (Enter for none):'
    unit=$answer
    if [[ -n $unit ]]; then
        [[ $unit =~ ^[a-zA-Z0-9_@.-]+\.service$ && $unit != -* ]] || fatal 'Invalid unit name.'
        execute systemctl cat "$unit"
        put "/etc/systemd/system/$unit.d/95-pi-lite-storage.conf" <<EOF
[Unit]
RequiresMountsFor=$path
ConditionPathIsMountPoint=$path
EOF
        execute systemctl daemon-reload
    fi
    log INFO 'Mount ready. Follow section 8.7 to migrate application-specific data and reconcile any writes.'
}
overlay() {
    command -v raspi-config >/dev/null || fatal 'raspi-config missing.'
    local target
    target=$(findmnt -no TARGET -T "$base")
    if [[ $target == / || $(findmnt -no MAJ:MIN -T "$base") == "$(findmnt -no MAJ:MIN /)" ]]; then
        skip "Overlay requires a separate persistent mount covering $base before enabling it. See README."
        return
    fi
    yes 'Verified checkpoint storage mounts at boot, root is backed up, and durable application data and swap are off the SD?' || { skip overlay; return; }
    yes 'Open raspi-config? Enable Overlay File System and boot protection. Decline its reboot prompt.' || { skip overlay; return; }
    # Save first, since the interactive utility itself may offer to reboot.
    phase=pending; previous_boot=$bootid; checkpoint
    log INFO 'Opening interactive raspi-config. Select the overlay and boot write protection options.'
    raspi-config </dev/tty >/dev/tty 2>&1 || fatal 'raspi-config did not finish successfully; inspect its settings.'
    log PASS 'raspi-config exited; outcome will be checked after reboot.'
    needs_boot=1
}
verify() { diagnose; yes 'Did a fresh SSH login and actual workload test succeed?' || fatal 'Acceptance incomplete; correct the problem and resume.'; }
postboot() {
    case ${steps[step]} in
        overlay)
            [[ $(findmnt -no FSTYPE /) == overlay ]] || fatal 'Read-only overlay not active.'
            bootdir
            findmnt -no OPTIONS --mountpoint "$boot" | grep -E '(^|,)ro(,|$)' >/dev/null || fatal 'Boot partition is still writable.';;
        ipv6) grep -Eq '(^| )ipv6\.disable=1( |$)' /proc/cmdline && [[ -z $(ip -6 -o addr show) ]] || fatal 'IPv6 disable verification failed.';;
        watchdog) [[ -e /dev/watchdog0 ]] && ls -l /proc/1/fd | grep '/dev/watchdog' >/dev/null || fatal 'PID 1 has no open watchdog device.'; probe systemctl show -p RuntimeWatchdogUSec;;
        metadata) findmnt -no OPTIONS / | grep -E '(^|,)noatime(,|$)' >/dev/null || fatal 'noatime not effective.';;
        swap)
            execute swapon --show --bytes
            local mode size actual entries
            mode=$(value swap-mode); size=$(value swap-size)
            entries=$(swapon --bytes --noheadings --show=NAME,TYPE,SIZE)
            case $mode in
                none) [[ -z $entries ]] || fatal 'Other swap remains active.';;
                zram|zram+file)
                    actual=$(awk '$1 ~ /\/zram[0-9]+$/{print $3;exit}' <<<"$entries")
                    [[ -n $actual ]] || fatal 'No zram swap.'
                    if [[ $mode == zram ]]; then
                        [[ -z $(awk '$1 !~ /\/zram[0-9]+$/' <<<"$entries") ]] || fatal 'Unexpected disk-backed swap.'
                        local backing
                        for backing in /sys/block/zram*/backing_dev; do
                            [[ ! -r $backing || $(<"$backing") == none ]] || fatal 'Unexpected zram writeback device.'
                        done
                    else
                        local b=/sys/block/zram0/backing_dev
                        [[ -r $b && $(<"$b") != none ]] || fatal 'Expected zram writeback device.'
                    fi;;
                swapfile) actual=$(awk '$2=="file"{print $3;exit}' <<<"$entries"); [[ -n $actual ]] || fatal 'No active swap file.';;
            esac
            if [[ -n $(value swap-path) ]]; then
                mountpoint -q /srv/pi-data && awk -v p="$(value swap-path)" '$1==p{found=1} END{exit !found}' <<<"$entries" || fatal 'Expected swap file on the mounted data disk.'
            fi
            if ((size>0)); then (( actual >= size*1048576-65536 && actual <= size*1048576+65536 )) || fatal "Capacity differs from requested ${size} MiB."; fi;;
    esac
}
titles=('Inventory and baseline' 'Disable optional services / preview package removal' 'Reschedule an optional timer' 'Inspect heat and CPU load' 'Restart a failed application' 'Reboot after kernel panic' 'Enable runtime hardware watchdog' 'Set journal persistence and size' 'Suppress systemd full core dumps' 'Disable Wi-Fi power saving' 'Disable IPv6 host-wide' 'Mount an existing ext4 data disk' 'Change swap mode or capacity' 'Add bounded RAM scratch directory' 'Enable noatime on ext4 root' 'Enable read-only overlay via raspi-config' 'Final acceptance')
main() {
    [[ $# == 1 ]] || { usage; return 2; }
    case $1 in -h|--help) usage; return;; -a|-r|-t) ;; *) usage; return 2;; esac
    (( EUID == 0 )) || { echo 'Run with sudo; the audit log belongs to root.' >&2; return 2; }
    local root_home model bootid needs_boot
    root_home=$(getent passwd 0 | cut -d: -f6)
    [[ -d $root_home && $root_home == /* ]] || { echo 'Cannot resolve root home.' >&2; return 1; }
    base=$root_home/pi-lite; install -d -m 0700 "$base"
    logfile=$base/actions.log; touch "$logfile"; chmod 0600 "$logfile"
    exec 9>"$base/lock"; flock -n 9 || { echo 'Another pi-lite run holds the lock.' >&2; return 1; }
    trap 'on_error $? $LINENO' ERR
    trap 'fatal "Interrupted; launch manually to continue."' HUP INT TERM
    state=$base/checkpoint
    detect_release /etc/os-release || fatal 'Unsupported OS; expected Raspberry Pi OS Buster, Bookworm or Trixie.'
    model=$(tr -d '\0' </proc/device-tree/model)
    [[ $model == *"Raspberry Pi"* ]] || fatal "Unsupported board: $model"
    log INFO "Active image: $release; board: $model"
    if [[ $1 == -t ]]; then run=diagnostics-$(date +%s); diagnose; log PASS 'Troubleshooting finished; review WARN entries.'; return; fi
    [[ -t 0 ]] || fatal 'Interactive terminal required.'
    case $(findmnt -no FSTYPE -T "$base") in overlay|tmpfs|ramfs) fatal 'Checkpoint/log needs durable root-home storage; disable the overlay or mount durable storage here.';; esac
    bootid=$(</proc/sys/kernel/random/boot_id)
    if [[ $1 == -r ]]; then
        [[ -f $state ]] || fatal 'No pending configuration run.'
        load_state
    else
        [[ ! -e $state ]] || fatal 'Pending run exists; use -r.'
    fi
    if [[ $(findmnt -no FSTYPE /) == overlay ]]; then
        if [[ $1 != -r || ( ${steps[step]} != overlay && ${steps[step]} != verify ) ]]; then
            fatal 'Writable base required for setup. Disable the RAM overlay and reboot before applying changes.'
        fi
    fi
    network
    yes "Continue on $model running $release?" || { log SKIP 'Operator declined'; return; }
    if [[ $1 == -a ]]; then run=$(date +%s)-$$; phase=ready; mkdir -m 0700 "$base/$run"; checkpoint; fi
    work=$base/$run
    while ((step < ${#steps[@]})); do
        log INFO "${titles[step]} (phase=$phase)"
        if [[ $phase == pending || $phase == checking ]]; then
            if [[ $phase == pending ]]; then
                if [[ $bootid == "$previous_boot" ]]; then log WAIT 'Reboot manually with sudo reboot, reconnect and rerun -r.'; return; fi
                reboot_no=$((reboot_no+1)); phase=checking; checkpoint
                log PASS "Observed new boot $bootid after step ${steps[step]}"
            fi
            if [[ -f $work/recheck-$step ]]; then
                if yes 'Verification was interrupted or failed. Reopen this step to correct its configuration?'; then
                    phase=edit; checkpoint; rm -f "$work/recheck-$step"; continue
                fi
            fi
            touch "$work/recheck-$step"
            postboot
            rm -f "$work/recheck-$step"
        else
            if [[ $phase == edit ]]; then log WARN 'Retrying interrupted step. Inspect prior changes before proceeding.'; fi
            needs_boot=0
            if [[ ${steps[step]} == inventory || ${steps[step]} == verify ]] || yes "${titles[step]}?"; then
                phase=edit; previous_boot=$bootid; checkpoint
                "${steps[step]}"
            else
                if [[ $phase == edit ]]; then
                    yes 'Skip previously started step after manually verifying or restoring partial changes?' || fatal 'Step still pending.'
                fi
                skip "${titles[step]}"
            fi
            if (( needs_boot )); then
                phase=pending; previous_boot=$bootid; checkpoint
                log WAIT 'Configuration saved. Run sudo reboot, reconnect, then sudo bash pi-lite.sh -r.'
                return
            fi
        fi
        log PASS "Completed checkpoint for ${steps[step]}"
        if ((step+1 == ${#steps[@]})); then
            mv -T "$state" "$work/finished"; log PASS 'Run complete'; return
        fi
        step=$((step+1)); phase=ready; checkpoint
    done
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
