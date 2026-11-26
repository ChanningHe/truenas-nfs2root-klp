# Userspace for the test VM. The kernel and modules are the shipped
# TrueNAS 25.10.8 binaries, added when the initramfs is packed.
FROM debian:bookworm
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      nfs-kernel-server nfs-common rpcbind kmod procps iproute2 binutils \
      util-linux bsdutils coreutils findutils grep gawk cpio gzip \
 && rm -rf /var/lib/apt/lists/*
