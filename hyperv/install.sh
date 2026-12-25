#!/usr/bin/env bash
# Run ONLY in the official minimal ISO inside the blank Generation 2 trial.
# No disk argument, no overwrite mode, no resume after partial installation.
set -euo pipefail
fail() { printf '%s\n' "$*" >&2; exit 1; }

check_blank_guest() {
    [[ $EUID = 0 && -d /sys/firmware/efi && $(systemd-detect-virt --vm) = microsoft ]] ||
        fail 'Expected root on a Hyper-V UEFI guest.'
    [[ $(findmnt -n -o FSTYPE --mountpoint /iso) = iso9660 ]] ||
        fail 'Expected a NixOS live ISO mounted at /iso.'
    local disks signatures mounts
    mounts=$(findmnt -nr -o TARGET)
    if [[ -e /mnt/nix ]] || grep -qE '^/mnt(/|$)' <<< "$mounts"; then
        fail '/mnt must be unused.'
    fi
    disks=$(lsblk -dnro NAME,TYPE | awk '$2=="disk" && $1 !~ /^zram[0-9]+$/ { print $1 }')
    [[ $disks = sda && $(lsblk -nro NAME /dev/sda) = sda ]] ||
        fail 'Expected a single disk with no partitions or child devices.'
    [[ $(xargs < /sys/block/sda/device/vendor) = Msft &&
       $(xargs < /sys/block/sda/device/model) = "Virtual Disk" &&
       $(blockdev --getsize64 /dev/sda) = 137438953472 &&
       $(blockdev --getro /dev/sda) = 0 ]] ||
        fail 'Expected exactly the 128 GiB Microsoft virtual disk.'
    signatures=$(wipefs --no-act --noheadings --output TYPE /dev/sda)
    mounts=$(lsblk -nro MOUNTPOINTS /dev/sda)
    [[ -z $signatures && -z $mounts ]] ||
        fail 'Disk already in use. Never erase signatures.'
}

rev=${1:-}
[[ $# = 1 && $rev =~ ^[0-9a-f]{40}$ ]] || fail 'Supply the verified Git commit.'
for tool in blockdev lsblk wipefs findmnt sfdisk mkfs.fat mkfs.ext4 nix nixos-install ssh-keygen udevadm; do
    command -v "$tool" >/dev/null || fail "Missing $tool"
done
check_blank_guest
read -r algorithm data _ <<< "$(tr -d '\r' < /home/nixos/id_ecdsa.pub)"
[[ $algorithm = ecdsa-sha2-nistp256 && $data =~ ^[A-Za-z0-9+/]+=*$ ]] || fail 'Invalid key.'
key="$algorithm $data"
fingerprint=$(ssh-keygen -lf - <<< "$key" | awk '{print $2}')
[[ $fingerprint = SHA256:* ]] || fail 'Cannot read the key.'
echo "Check this Windows client fingerprint against id_ecdsa.pub: $fingerprint"
echo 'Type INSTALL TRIAL to format ONLY the fresh 128 GiB VM disk.'
read -r answer
[[ $answer = 'INSTALL TRIAL' ]] || fail 'Cancelled.'
check_blank_guest
sfdisk /dev/sda <<'TABLE'
label: gpt
size=1GiB, type=U
type=L
TABLE
udevadm settle
mkfs.fat -F 32 -n HVESP /dev/sda1
mkfs.ext4 -L HVTRIAL /dev/sda2
# mount asks udev for the type, and udev may not have rescanned these yet. Name it.
mount -t ext4 /dev/sda2 /mnt
mkdir -p /mnt/boot
mount -t vfat -o umask=0077 /dev/sda1 /mnt/boot

# Keep the build and its temporary files on the VHDX, away from the live ISO's RAM overlay.
export TMPDIR
TMPDIR=$(mktemp -d -p /mnt)
system=$(nix --extra-experimental-features 'nix-command flakes' build \
    --store /mnt --no-link --print-out-paths --no-write-lock-file \
    --max-jobs 2 --cores 4 "github:dhilipsiva/NixOS/$rev#hyperv-trial")
[[ $system = /nix/store/*-nixos-system-nixos-trial-* && -x /mnt$system/init ]] || fail 'Unexpected build output.'
nixos-install --no-channel-copy --no-root-passwd --system "$system"
home=/mnt/home/dhilipsiva
install -d -m 700 -o 1000 -g 100 "$home" "$home/.ssh" "$home/.codex" "$home/.claude"
ln -s /etc/hyperv-trial "$home/.codex/AGENTS.md"
ln -s /etc/hyperv-trial "$home/.claude/CLAUDE.md"
install -m 600 -o 1000 -g 100 /dev/stdin "$home/.ssh/authorized_keys" <<< "$key"
install -d -m 755 /mnt/etc/ssh
host=/mnt/etc/ssh/ssh_host_ed25519_key
[[ ! -e $host ]] || fail 'Unexpected pre-existing host identity.'
ssh-keygen -q -t ed25519 -N '' -C nixos-trial -f "$host"
sync
echo 'Record this new trial host fingerprint in Windows before powering off:'
ssh-keygen -lf "$host.pub"
echo 'Installation complete. Run sudo systemctl poweroff in the ISO.'
