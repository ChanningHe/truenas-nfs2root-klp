# Verification record

Target: TrueNAS 25.10.8, kernel `6.12.113-production+truenas`, built with
gcc `Debian 12.2.0-14+deb12u1` and GNU ld 2.40. Lockdown `[none]`, Secure Boot
disabled. CPU of the test and production hosts: AMD EPYC 7C13 (no IBT).

## Static

| Check | Result |
|---|---|
| Source | `truenas/linux` tag `TS-25.10.8` (d586e6d98d58); vulnerable `fs/nfsd/nfs4state.c:4464` present, fix absent |
| Config | rebuilt `.config` byte-identical (`cmp`) to the NAS `/boot/config-6.12.113-production+truenas`, sha256 `1654a1c51e2d0620…` |
| vermagic | `6.12.113-production+truenas SMP preempt mod_unload modversions` |
| nfsd.ko | rebuilt `.text` byte-identical to the shipped module; all 519 `__versions` CRCs identical; shipped build-id `301227ca76c3fd03337b22966e1900c7aea68e1a` |
| sunrpc.ko | rebuilt `.text`, `.rodata`, `__mcount_loc` byte-identical to the shipped module; import CRCs identical; `xdr_restrict_buflen` at the same offset; shipped build-id `a38fd48fc40c254dfcab157d8c203f24ff02b5ca` |
| Livepatch imports | `klp_enable_patch`, `___ratelimit`, `_printk`, `__x86_return_thunk`, `__fentry__`, `module_layout`; the last four CRCs match shipped imports, all six come from the reproducible `Module.symvers` |
| Callers of `xdr_restrict_buflen` | in-tree: only `nfsd4_sequence()`; on the NAS, of 3911 modules (and every loaded module) only `nfsd.ko` imports it |
| Traceability | `xdr_restrict_buflen [sunrpc]` in `/proc/kallsyms` and `available_filter_functions`; one symbol, no `.constprop`/`.isra` clones, no inlined copies in sunrpc |
| Struct layout | `layout.built.txt` (pahole); matches the offsets in `disasm.txt` |
| Replacement code | `disasm.txt`: original body identical to the shipped `xdr_restrict_buflen`, preflight adds 44 (or 60) bytes as upstream |

## Review

Independent review against the upstream fix, the kernel source at the tag and
the built binaries: no critical or high findings. Medium findings (sysfs
`signal` attribute removed in 5.1, `patched` check, boot-time window, binary
pinning) and low findings were fixed in `klp-load.sh` / `klp-unload.sh` before
the runtime test.

## Runtime (`vm-console.log`)

Shipped kernel and modules booted under KVM, NFS server and client on loopback:
29 checks passed, 0 failed.

- NFS v3, 4.0, 4.1, 4.2 write/fsync/remount/read/sha256 and 200-file metadata burst, unpatched and patched
- load under live v4.2 traffic: transition done in 1.3 s, `sunrpc/patched=1`, `xdr_restrict_buflen` routed to `klp_ftrace_handler`
- `livepatch_xdr_restrict_buflen` hit 2290 times during v4.1/v4.2 I/O (kprobe event)
- unload under traffic (1.5 s), module removed, reload, final I/O on all versions
- no WARN/BUG/Oops in dmesg; taint `45056` = O + E + K

## Not covered

- No request that exercises the overflow was sent; the fix's effect rests on
  the review's equivalence to upstream and on the hook executing on the
  SEQUENCE path.
- IBT-enforcing CPUs (the target hardware has none).
- Load order during a real TrueNAS boot (PREINIT/POSTINIT).

## Rejected approach

kpatch-build v0.9.11 refuses `CONFIG_X86_KERNEL_IBT` (dynup/kpatch#1411) and
fails on `CONFIG_CALL_PADDING` (`kpatch_bundle_symbols: symbol jhash at offset
16`); the proposed fix (dynup/kpatch#1487) was not merged and kpatch is in
maintenance mode. No kpatch output is used.
