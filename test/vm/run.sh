#!/usr/bin/env bash
# Boots the shipped TrueNAS 25.10.8 kernel under KVM with a Debian userspace
# packed as the initramfs, then runs ./init: NFS server and client on
# loopback, livepatch loaded/unloaded under traffic. Serial log: console.log.
#
# Needs docker, /dev/kvm and qemu-system-x86_64 (falls back to nix).
# Expects the NAS's kernel and modules under ./shipped:
#   shipped/boot/vmlinuz-<release>, shipped/boot/config-<release>,
#   shipped/lib/modules/<release>/
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

readonly R="6.12.113-production+truenas"
readonly VM_TIMEOUT_S=900
readonly KO="${KO:-../../dist/livepatch-nfs2root.ko}"

[[ -f "shipped/boot/vmlinuz-$R" ]] || { echo "missing shipped/boot/vmlinuz-$R" >&2; exit 1; }

docker build -q -t nfs2root-rootfs:bookworm -f Rootfs.Containerfile . >/dev/null

mkdir -p klp
cp "$KO" klp/livepatch-nfs2root.ko
cp ../../klp-load.sh ../../klp-unload.sh klp/

# Pack as root inside a container so ownership in the cpio is root:root.
docker run --rm -v "$PWD":/vm -e R="$R" -e HOST_UID="$(id -u)" nfs2root-rootfs:bookworm bash -euc '
  root=/tmp/root
  mkdir -p "$root"
  tar -C / --exclude=./proc --exclude=./sys --exclude=./dev --exclude=./vm --exclude=./tmp/root \
      --one-file-system -cf - . | tar -C "$root" -xf -
  mkdir -p "$root"/{proc,sys,dev,run,tmp} "$root/lib/modules" "$root/boot" "$root/opt/klp"
  cp -a "/vm/shipped/lib/modules/$R" "$root/lib/modules/"
  cp "/vm/shipped/boot/config-$R" "$root/boot/"
  cp /vm/klp/* "$root/opt/klp/"
  install -m 0755 /vm/init "$root/init"
  depmod -b "$root" "$R"
  (cd "$root" && find . -print0 | cpio --null -o -H newc --quiet) | gzip -1 > /vm/initramfs.cpio.gz
  chown "$HOST_UID" /vm/initramfs.cpio.gz
'
ls -la initramfs.cpio.gz

qemu=(qemu-system-x86_64)
command -v qemu-system-x86_64 >/dev/null || qemu=(nix shell nixpkgs#qemu_kvm -c qemu-system-x86_64)

timeout "$VM_TIMEOUT_S" "${qemu[@]}" \
  -enable-kvm -cpu host -smp 4 -m 6144 -no-reboot -nographic \
  -kernel "shipped/boot/vmlinuz-$R" -initrd initramfs.cpio.gz \
  -append "console=ttyS0 rdinit=/init panic=-1 loglevel=4" \
  -nic none | tee console.log
