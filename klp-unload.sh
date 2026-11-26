#!/usr/bin/env bash
# Revert and remove the CVE-2026-99362 livepatch.
set -euo pipefail

readonly MOD_NAME="livepatch_nfs2root"
readonly SYSFS="/sys/kernel/livepatch/$MOD_NAME"
readonly TIMEOUT_S=120
readonly RMMOD_RETRIES=10

if [[ -d "$SYSFS" ]]; then
  [[ "$(cat "$SYSFS/enabled")" == 1 ]] && echo 0 > "$SYSFS/enabled"

  # The sysfs dir disappears once the unpatch transition completes; the
  # kernel signals stragglers itself. Never write 'force'.
  for ((i = 0; i < TIMEOUT_S; i++)); do
    [[ -d "$SYSFS" ]] || break
    sleep 1
  done
  if [[ -d "$SYSFS" ]]; then
    echo "unpatch transition did not finish; tasks still on the patched code:" >&2
    for t in /proc/[0-9]*/task/[0-9]*; do
      [[ "$(cat "$t/patch_state" 2>/dev/null)" == 1 ]] && echo "  $(basename "$t") $(cat "$t/comm" 2>/dev/null)" >&2
    done
    exit 1
  fi
fi

[[ -d "/sys/module/$MOD_NAME" ]] || { echo "not loaded"; exit 0; }

# The patch drops its module reference just after its sysfs dir goes away.
for ((i = 0; i < RMMOD_RETRIES; i++)); do
  rmmod "$MOD_NAME" 2>/dev/null && { echo "reverted and removed"; exit 0; }
  sleep 1
done
echo "patch reverted but rmmod $MOD_NAME failed; retry later" >&2
exit 1
