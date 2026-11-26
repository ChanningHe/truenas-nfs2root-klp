#!/usr/bin/env bash
# Print the struct layout the livepatch depends on.
# Usage: layout.sh <vmlinux-or-btf> <sunrpc.ko-or-btf> <nfsd.ko-or-btf>
# For raw BTF from /sys/kernel/btf pass the module BTF with --btf_base.
set -euo pipefail
readonly VMLINUX="$1" SUNRPC="$2" NFSD="$3"

show() {
  local src="$1" base="$2" cls="$3" fields="$4"
  local args=(-C "$cls" --suppress_aligned_attribute --suppress_packed)
  [[ -n "$base" ]] && args+=(--btf_base "$base")
  pahole "${args[@]}" "$src" | grep -E "^struct|/\* +size|$fields" | sed -E 's/ +/ /g'
}

show "$VMLINUX" "" svc_rqst '[ *](rq_res_stream|rq_argp|rq_resp);'
show "$VMLINUX" "" xdr_stream '[ *](buf|p|end);'
show "$VMLINUX" "" xdr_buf '[ *](buflen|len);'
show "$NFSD" "${BTF_BASE:-}" nfsd4_compoundres '[ *](xdr|opcnt);'
show "$NFSD" "${BTF_BASE:-}" nfsd4_compoundargs '[ *](opcnt|ops);'
show "$NFSD" "${BTF_BASE:-}" nfsd4_op '[ *]opnum;'
