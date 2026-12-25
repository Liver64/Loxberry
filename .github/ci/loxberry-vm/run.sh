#!/usr/bin/env bash
# Build and test a fresh DietPi/LoxBerry VM. Never expose a port publicly.
set -euo pipefail
core=$(realpath "$1")
work=$(realpath -m "$2")
results=$(realpath -m "$3")
harness=$(cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$work" "$results"
cd "$work"
image_name=DietPi_VM-x86_64-Trixie.img.xz
image_base=https://dietpi.com/downloads/images
installer_commit=29666d946a95f4f43a7f729e3f3e724197986ad4
key="$work/ci_ed25519"
vm_pid="$work/qemu.pid"
loopdev=''
mountpoint="$work/image-mount"
ssh_opts=(-i "$key" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
ssh_vm() { ssh "${ssh_opts[@]}" -p 2222 root@127.0.0.1 "$@"; }
scp_vm() { scp "${ssh_opts[@]}" -P 2222 "$@"; }

cleanup() {
    local rc=$?
    trap - EXIT
    set +e
    if mountpoint -q "$mountpoint"; then sudo umount "$mountpoint"; fi
    if [[ -n "$loopdev" ]]; then sudo losetup -d "$loopdev"; fi
    if [[ -f "$vm_pid" ]]; then
        timeout 25 ssh "${ssh_opts[@]}" -p 2222 root@127.0.0.1 \
            'journalctl -b --no-pager -u loxberry -u apache2 -u mosquitto; echo "--- failing services ---"; systemctl --failed --no-pager' \
            > "$results/services.log" 2>&1
        timeout 20 ssh "${ssh_opts[@]}" -p 2222 root@127.0.0.1 \
            'cat /root/loxberry-ci/install.log 2>/dev/null || true' > "$results/installer.log" 2>&1
        timeout 20 ssh "${ssh_opts[@]}" -p 2222 root@127.0.0.1 \
            'for log in /var/lib/dietpi/logs/dietpi-firstrun-setup.log /var/tmp/dietpi/logs/dietpi-firstrun-setup.log; do if test -f "$log"; then cat "$log"; break; fi; done' \
            > "$results/dietpi.log" 2>&1
        if [[ $rc != 0 && -S "$work/monitor.sock" ]]; then
            printf 'screendump %s\n' "$results/vm-screen.ppm" | timeout 3 socat - UNIX-CONNECT:"$work/monitor.sock" >/dev/null 2>&1
        fi
        kill "$(cat "$vm_pid")" 2>/dev/null
    fi
    rm -f "$key" "$key.pub"
    exit "$rc"
}
trap cleanup EXIT

printf 'DietPi image: %s\nInstaller commit: %s\n' "$image_name" "$installer_commit" | tee "$results/build.txt"
printf 'Core repository: %s\n' "$(git -C "$core" remote get-url origin)" | tee -a "$results/build.txt"
git -C "$core" rev-parse HEAD | tee expected-sha | tee -a "$results/build.txt"
git -C "$core" update-ref refs/heads/ci-source HEAD
git -C "$core" bundle create "$work/source.bundle" ci-source
curl -fLSs --retry 3 "https://raw.githubusercontent.com/LoxBerry-Project/Loxberry_Installer/$installer_commit/install_trixie_v4.sh" -o installer.sh
curl -fLSs --retry 3 "$image_base/$image_name" -o "$image_name"
curl -fLSs --retry 3 "$image_base/$image_name.sha256" -o "$image_name.sha256"
sha256sum --check "$image_name.sha256" | tee -a "$results/build.txt"
xz -d "$image_name"
image=${image_name%.xz}

# Configure the image before boot: DietPi ships an editable configuration
# partition. Also support the configuration located in the root filesystem.
ssh-keygen -q -t ed25519 -N '' -f "$key"
mkdir -p "$mountpoint"
loopdev=$(sudo losetup --find --show --partscan "$image")
sudo udevadm settle
mapfile -t partitions < <(lsblk -lnpo NAME,TYPE "$loopdev" | awk '$2=="part" {print $1}')
configured=0
for partition in "${partitions[@]}"; do
    if ! sudo mount -o nodev,nosuid,noexec "$partition" "$mountpoint" 2>/dev/null; then continue; fi
    for config in "$mountpoint/dietpi.txt" "$mountpoint/boot/dietpi.txt"; do
        if sudo test -f "$config"; then
            sudo python3 "$harness/configure-dietpi.py" "$config" "$key.pub"
            configured=1
        fi
    done
    sudo umount "$mountpoint"
done
[[ $configured == 1 ]] || { echo 'No DietPi configuration found in image' >&2; exit 1; }
sudo losetup -d "$loopdev"
loopdev=''
# Leave sparse disk capacity for all LoxBerry packages and automatic expansion.
qemu-img resize -f raw "$image" 24G

# KVM is optional on GitHub runners. Use software emulation if unavailable.
acceleration=(-accel tcg,thread=multi -cpu max)
if [[ -c /dev/kvm ]]; then
    sudo setfacl -m "u:$USER:rw" /dev/kvm || true
    if [[ -r /dev/kvm && -w /dev/kvm ]]; then acceleration=(-accel kvm -cpu host); fi
fi
boot_vm() {
    qemu-system-x86_64 "$@" -machine pc -m 4096 -smp 2 \
        -drive "file=$work/$image,format=raw,if=virtio" \
        -netdev 'user,id=net0,ipv6=off,hostfwd=tcp:127.0.0.1:2222-:22,hostfwd=tcp:127.0.0.1:8080-:80' \
        -device virtio-net-pci,netdev=net0 -display none \
        -serial "file:$results/serial.log" -monitor "unix:$work/monitor.sock,server,nowait" \
        -pidfile "$vm_pid" -daemonize
}
if ! boot_vm "${acceleration[@]}"; then
    rm -f "$vm_pid" "$work/monitor.sock"
    echo 'Retrying QEMU using software emulation'
    boot_vm -accel tcg,thread=multi -cpu max
    acceleration=(-accel tcg,thread=multi -cpu max)
fi
printf 'QEMU acceleration: %s\n' "${acceleration[*]}" | tee -a "$results/build.txt"

wait_for() {
    local seconds=$1 description=$2; shift 2
    local deadline=$((SECONDS + seconds))
    printf 'Waiting for %s (max %ss)\n' "$description" "$seconds"
    local status
    while :; do
        if "$@"; then return 0; else status=$?; fi
        # 1 means still waiting; higher codes report a definitive error.
        if (( status > 1 )); then return "$status"; fi
        if (( SECONDS >= deadline )); then echo "Timed out waiting for $description" >&2; return 1; fi
        sleep 10
    done
}
dietpi_ready() {
    local stage
    stage=$(ssh_vm 'if test -f /tmp/.dietpi-login_firstrun_setup_err; then echo failed; else cat /boot/dietpi/.install_stage 2>/dev/null; fi' 2>/dev/null) || return 1
    case "$stage" in
        2) return 0 ;;
        failed) echo 'DietPi first boot reported an error; see dietpi.log' >&2; return 2 ;;
        *) return 1 ;;
    esac
}
wait_for 1800 'DietPi first boot' dietpi_ready
# The virtual gateway ping does not establish Internet reachability. Verify
# that DNS, routing, TLS and downloads actually work from the guest.
echo 'Checking external HTTPS from DietPi guest'
ssh_vm 'curl -fLSs --connect-timeout 10 --max-time 40 --retry 2 -o /dev/null https://deb.debian.org/debian/dists/trixie/Release'
ssh_vm 'mkdir -p /root/loxberry-ci'
scp_vm source.bundle expected-sha installer.sh "$harness/guest-install.sh" "$harness/guest-smoke.sh" root@127.0.0.1:/root/loxberry-ci/
ssh_vm 'systemd-run --unit=loxberry-ci-install /bin/bash /root/loxberry-ci/guest-install.sh'
install_finished() { ssh_vm 'test -f /root/loxberry-ci/install.status' >/dev/null 2>&1; }
wait_for 3300 'LoxBerry installer' install_finished
ssh_vm 'cat /root/loxberry-ci/install.log' | tee "$results/installer.log"
ssh_vm 'test "$(cat /root/loxberry-ci/install.status)" = 0'

# Ensure the full boot path is exercised, not just services started by install.
old_boot=$(ssh_vm 'cat /proc/sys/kernel/random/boot_id')
ssh_vm 'systemctl reboot' || true
new_boot_ready() {
    local current
    current=$(ssh_vm 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null) || return 1
    [[ -n "$current" && "$current" != "$old_boot" ]]
}
wait_for 600 'LoxBerry reboot' new_boot_ready
ssh_vm 'bash /root/loxberry-ci/guest-smoke.sh' 2>&1 | tee "$results/smoke.log"
curl --fail --silent --show-error --max-time 30 http://127.0.0.1:8080/ -o "$work/http-host.html"
grep -qi 'loxberry' "$work/http-host.html"
echo 'Running Playwright browser tests against the live VM'
PLAYWRIGHT_RESULTS_DIR="$results/playwright" \
    LOXBERRY_TEST_URL='http://127.0.0.1:8080' \
    npm --prefix "$harness/playwright" test
echo 'PASS: full LoxBerry integration VM and browser tests' | tee -a "$results/build.txt"
