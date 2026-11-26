# truenas-nfs2root-klp

An unofficial kernel livepatch for **CVE-2026-99362 (NFS2ROOT)**, a pre-auth heap overflow in the Linux
NFS server. It is for **TrueNAS 25.10.8** (kernel `6.12.113-production+truenas`) and is applied without a
reboot or an NFS restart, until iXsystems ships a fixed kernel.

> [!WARNING]
> Not affiliated with or supported by iXsystems. It works only on the exact TrueNAS 25.10.8 kernel and
> modules it was verified against; `klp-load.sh` refuses anything else. Loading it taints the kernel.
> Remove it once you upgrade to a release with the fix.

## Should I use it?

Use it only if all of these are true:

- `cat /etc/version` prints `25.10.8`
- `cat /proc/fs/nfsd/versions` shows `+4.1` or `+4.2`
- you cannot disable NFSv4.1/4.2, restrict tcp/2049, or wait for the vendor update
- Secure Boot is off (`cat /sys/kernel/security/lockdown` shows `[none]`)

It replaces `xdr_restrict_buflen()` in `sunrpc` with the original body plus the check from the upstream fix
`35ff1a7a7e38` (6.12.y backport
[`1a5a227bca6a`](https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/commit/?id=1a5a227bca6a)).
`nfsd4_sequence()` is that function's only caller, so an oversized SEQUENCE reply
now fails with `NFS4ERR_REP_TOO_BIG` exactly as on a patched kernel. Verification record:
[`evidence/VERIFY.md`](evidence/VERIFY.md).

## Install

On the NAS, as root, download the runtime files into one directory on the boot pool and check the module:

```bash
mkdir -p /root/nfs2root-klp && cd /root/nfs2root-klp
base=https://raw.githubusercontent.com/ChanningHe/truenas-nfs2root-klp/main
curl -fsSL --remote-name-all "$base/klp-load.sh" "$base/klp-unload.sh" \
     "$base/dist/livepatch-nfs2root.ko" "$base/dist/SHA256SUMS"
sha256sum -c SHA256SUMS && chmod 0750 klp-load.sh klp-unload.sh
```

`SHA256SUMS` must report `livepatch-nfs2root.ko: OK`
(`c407ef49c981aaba6af1e681f096bf4b71e21ad3133cc3d20e3dad7e812945da`); `klp-load.sh` checks the same hash
again before loading.

## Quick start

```bash
/root/nfs2root-klp/klp-load.sh
```

```text
[klp-load] inserted; waiting for transition
[klp-load] active: sunrpc/xdr_restrict_buflen patched
```

The script checks the kernel release, the kernel config hash and the build IDs of the running `nfsd` and
`sunrpc` modules before it calls `insmod`. Confirm it is active (expect `1 0 1`):

```bash
cat /sys/kernel/livepatch/livepatch_nfs2root/{enabled,transition} /sys/kernel/livepatch/livepatch_nfs2root/sunrpc/patched
```

## Usage

Roll back (reverts the patch, then removes the module):

```bash
/root/nfs2root-klp/klp-unload.sh
```

Reload at every boot until you upgrade (PREINIT, plus POSTINIT as a fallback; a second run is a no-op, and
after an upgrade the script exits without loading):

```bash
midclt call initshutdownscript.create '{"type":"COMMAND","command":"/root/nfs2root-klp/klp-load.sh","when":"PREINIT","enabled":true,"timeout":150,"comment":"CVE-2026-99362 livepatch"}'
midclt call initshutdownscript.create '{"type":"COMMAND","command":"/root/nfs2root-klp/klp-load.sh","when":"POSTINIT","enabled":true,"timeout":150,"comment":"CVE-2026-99362 livepatch fallback"}'
```

Blocked requests are logged, rate-limited. Normal clients never trigger it:

```bash
dmesg | grep nfs2root
```

## Build from source

Needs an x86-64 Linux host with Docker; the container provides the exact TrueNAS toolchain
(gcc `12.2.0-14+deb12u1`, Debian bookworm).

```bash
git clone https://github.com/ChanningHe/truenas-nfs2root-klp.git && cd truenas-nfs2root-klp
git clone --depth 1 --branch TS-25.10.8 https://github.com/truenas/linux.git linux
mkdir -p shipped && scp root@<nas>:/boot/config-6.12.113-production+truenas shipped/config
docker build -t nfs2root-klp:bookworm build/
docker run --rm --user "$(id -u):$(id -g)" -v "$PWD":/work nfs2root-klp:bookworm /work/build/build.sh
```

The module lands in `out/`. `test/vm/run.sh` boots the NAS's own kernel and modules under KVM and runs the
NFS and load/unload tests from [`evidence/vm-console.log`](evidence/vm-console.log).

## License

GPL-2.0, see [`LICENSE`](LICENSE). Contains code from the Linux kernel.
