#!/usr/bin/env bash
# Load the CVE-2026-99362 livepatch on TrueNAS 25.10.8.
# Usage: klp-load.sh [path/to/livepatch-nfs2root.ko]
#
# Refuses to load unless the running kernel and the shipped sunrpc/nfsd
# binaries are exactly the ones the patch was verified against: the module
# hardcodes svc_rqst/nfsd4_compound* offsets that modversions does not cover.
#
# May run before NFS starts (PREINIT): with sunrpc not yet loaded the patch
# is armed and klp applies it when sunrpc loads.
set -euo pipefail

readonly TARGET_RELEASE="6.12.113-production+truenas"
readonly KO_SHA256="c407ef49c981aaba6af1e681f096bf4b71e21ad3133cc3d20e3dad7e812945da"
readonly CONFIG_SHA256="1654a1c51e2d062012fedc7b47769ac8b6575fbd987ca22d6901c9cbff5f5fc7"
readonly NFSD_BUILD_ID="301227ca76c3fd03337b22966e1900c7aea68e1a"
readonly SUNRPC_BUILD_ID="a38fd48fc40c254dfcab157d8c203f24ff02b5ca"
readonly MOD_NAME="livepatch_nfs2root"
readonly TRANSITION_TIMEOUT_S=120
readonly KO="${1:-$(dirname "$(readlink -f "$0")")/livepatch-nfs2root.ko}"
readonly SYSFS="/sys/kernel/livepatch/$MOD_NAME"

log() { echo "[klp-load] $*"; logger -t klp-load -- "$*" 2>/dev/null || true; }
die() { log "ERROR: $*"; exit 1; }

# Build ID of a loaded module, or of the on-disk .ko when it is not loaded.
module_build_id() {
  local mod="$1" note="/sys/module/$1/notes/.note.gnu.build-id"
  if [[ -r "$note" ]]; then
    # Elf64_Nhdr (12 bytes) + "GNU\0" (4 bytes), then the 20-byte ID.
    od -An -tx1 -j16 -N20 "$note" | tr -d ' \n'
  else
    readelf -n "$(modinfo -n "$mod")" | awk '/Build ID:/ {print $3}'
  fi
}

if [[ "$(uname -r)" != "$TARGET_RELEASE" ]]; then
  log "running $(uname -r), patch is for $TARGET_RELEASE; nothing to do"
  exit 0
fi

[[ -f "$KO" ]] || die "module not found: $KO"
[[ -d /sys/kernel/livepatch ]] || die "kernel has no livepatch support"
grep -q '\[none\]' /sys/kernel/security/lockdown || die "kernel lockdown active; unsigned module cannot load"

[[ "$(sha256sum "$KO" | awk '{print $1}')" == "$KO_SHA256" ]] || die "checksum mismatch for $KO"
[[ "$(sha256sum "/boot/config-$TARGET_RELEASE" | awk '{print $1}')" == "$CONFIG_SHA256" ]] \
  || die "kernel config differs from the verified build"
[[ "$(module_build_id nfsd)" == "$NFSD_BUILD_ID" ]] || die "nfsd.ko is not the verified build"
[[ "$(module_build_id sunrpc)" == "$SUNRPC_BUILD_ID" ]] || die "sunrpc.ko is not the verified build"

if [[ -d "$SYSFS" ]]; then
  log "already loaded (enabled=$(cat "$SYSFS/enabled") patched=$(cat "$SYSFS/sunrpc/patched"))"
  exit 0
fi

insmod "$KO" || die "insmod failed; see dmesg"
log "inserted; waiting for transition"

for ((i = 0; i < TRANSITION_TIMEOUT_S; i++)); do
  [[ "$(cat "$SYSFS/transition")" == 0 ]] && break
  sleep 1
done

if [[ "$(cat "$SYSFS/transition")" != 0 ]]; then
  # The kernel signals stragglers itself every 15 retries. Never write 'force':
  # it skips the consistency check.
  log "transition not finished after ${TRANSITION_TIMEOUT_S}s; tasks still on the old code:"
  for t in /proc/[0-9]*/task/[0-9]*; do
    [[ "$(cat "$t/patch_state" 2>/dev/null)" == 0 ]] && log "  $(basename "$t") $(cat "$t/comm" 2>/dev/null)"
  done
  die "still in transition; run klp-unload.sh to revert"
fi

patched="$(cat "$SYSFS/sunrpc/patched")"
if [[ "$patched" == 1 ]]; then
  grep -q '^xdr_restrict_buflen ' /sys/kernel/tracing/enabled_functions 2>/dev/null \
    || log "warning: xdr_restrict_buflen not listed in tracing/enabled_functions"
  log "active: sunrpc/xdr_restrict_buflen patched"
elif [[ ! -d /sys/module/sunrpc ]]; then
  log "armed: sunrpc not loaded yet; patch applies when it loads"
else
  die "sunrpc is loaded but not patched"
fi
