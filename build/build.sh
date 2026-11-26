#!/usr/bin/env bash
# Runs inside the nfs2root-klp container with the repository mounted at /work:
#   linux/            truenas/linux checkout at tag TS-25.10.8
#   shipped/config    /boot/config-6.12.113-production+truenas from the NAS
#   module/           livepatch source
# Produces out/livepatch-nfs2root.ko, out/SHA256SUMS and the reference
# nfsd.ko / Module.symvers from a full build of the same tree.
set -euo pipefail

readonly TARGET_RELEASE="6.12.113-production+truenas"
readonly SRC=/work/src
readonly OUT=/work/out
readonly JOBS="$(nproc)"
export EXTRAVERSION=-production

[[ -f /work/shipped/config ]] || { echo "missing /work/shipped/config" >&2; exit 1; }
mkdir -p "$OUT"

rsync -a --delete --exclude .git /work/linux/ "$SRC"/
cd "$SRC"

# CONFIG_SYSTEM_TRUSTED_KEYS points here; mkdebian stages it the same way.
mkdir -p debian/certs
cp scripts/package/truenas/debian-uefi-certs.pem debian/certs/

cp /work/shipped/config .config
make -s olddefconfig
make -s syncconfig
cmp -s .config /work/shipped/config || { echo ".config drifted from the shipped config" >&2; exit 1; }

release="$(make -s kernelrelease)"
[[ "$release" == "$TARGET_RELEASE" ]] || { echo "kernelrelease $release != $TARGET_RELEASE" >&2; exit 1; }

echo ">> full build (Module.symvers for modversions, reference modules)"
make -s -j"$JOBS" vmlinux modules
cp Module.symvers "$OUT/Module.symvers.ref"
cp fs/nfsd/nfsd.ko "$OUT/nfsd.ref.ko"
cp net/sunrpc/sunrpc.ko "$OUT/sunrpc.ref.ko"

echo ">> livepatch module"
rsync -a --delete /work/module/ "$OUT/module-build"/
make -s -C "$SRC" M="$OUT/module-build" modules
cp "$OUT/module-build/livepatch-nfs2root.ko" "$OUT/"
(cd "$OUT" && sha256sum livepatch-nfs2root.ko > SHA256SUMS)
modinfo "$OUT/livepatch-nfs2root.ko"
