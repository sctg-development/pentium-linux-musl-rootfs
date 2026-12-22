#!/bin/sh
# Install the host packages needed to build and test the image on Ubuntu 26.04.
# Run as root. The single list shared by the CI and by Dockerfile.build, so that
# a local build and a CI build use the same host tools.
#
#   kernel:   bc bison flex gcc libelf-dev libssl-dev
#   image:    dosfstools e2fsprogs fakeroot fdisk mtools syslinux syslinux-common
#   boot test: qemu-system-x86 openssh-client python3
set -eu
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  bc bison bzip2 ca-certificates cpio curl dosfstools e2fsprogs fakeroot fdisk file flex gcc \
  libc6-dev libelf-dev libssl-dev make mtools openssh-client patch perl python3 qemu-system-x86 \
  rsync syslinux syslinux-common xz-utils
