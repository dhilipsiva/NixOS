#!/usr/bin/env bash
# Exercise just the read-only checks with simulated sysfs and block devices.
# Only sfdisk --no-act below sees a file, a sparse image in the build directory.
set -euo pipefail
src=$1
base=$(mktemp -d)
cd "$base"
mkdir efi
echo 'Msft' > vendor
echo 'Virtual Disk' > model
# shellcheck disable=SC2016
sed -n '/^fail() /p; /^check_blank_guest() {/,/^}/p' "$src" |
    sed 's|/sys/firmware/efi|efi|g; s|/sys/block/sda/device/||g; s|/mnt/nix|unused|g; s|\$EUID|0|g' > checks
# shellcheck disable=SC1091
source ./checks
systemd-detect-virt() { echo "$virt"; }
findmnt() { if [[ $* == *FSTYPE* ]]; then echo "$iso"; else echo "$targets"; fi; }
blockdev() { if [[ $1 = --getsize64 ]]; then echo "$bytes"; else echo 0; fi; }
lsblk() {
    case $* in
        *NAME,TYPE*) printf '%b\n' "$inventory" ;;
        *MOUNTPOINTS*) echo "$mounted" ;;
        *) printf '%b\n' "$names" ;;
    esac
}
wipefs() { echo "$signature"; }
virt=microsoft iso=iso9660 targets=/ bytes=137438953472 inventory='sda disk\nsr0 rom' names=sda signature='' mounted=''
check_blank_guest
for bad in 'virt=kvm' 'iso=ext4' 'targets=/mnt/boot' 'bytes=4096805658624' \
    'inventory=nvme0n1 disk' 'inventory=sda disk\nsdb disk' 'names=sda\nsda1' 'signature=gpt' 'mounted=/' ; do
    if (export "${bad?}"; check_blank_guest) 2>/dev/null; then echo "Accepted $bad"; exit 1; fi
done
echo 'Physical disk' > model
if (check_blank_guest) 2>/dev/null; then exit 1; fi

truncate -s 128G blank
sed -n "/^sfdisk .*<<'TABLE'/,/^TABLE$/p" "$src" | sed '1d;$d' > layout
sfdisk --no-act blank < layout > plan
grep -q 'EFI System' plan
grep -q 'Linux filesystem' plan

# A mount without a type fails on the ISO while udev is still catching up.
grep -qx 'mount -t ext4 /dev/sda2 /mnt' "$src"
grep -qx 'mount -t vfat -o umask=0077 /dev/sda1 /mnt/boot' "$src"
