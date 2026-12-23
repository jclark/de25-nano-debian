# Build environment for the DE25-Nano kernel: Debian 13 (trixie) on amd64, with trixie's arm64
# cross-compiler (gcc 14, the compiler a board has for building modules) and what the kernel's
# own Debian packaging (make bindeb-pkg) needs. kernel/build.sh builds it with --pull, so it
# follows trixie's updates.
FROM debian:trixie
# build-essential: the compiler for the kernel's build tools, which run on the build machine
# crossbuild-essential-arm64: Debian's cross-compiler for arm64 (gcc-aarch64-linux-gnu) with the
#   C library for arm64 (libc6-dev:arm64): the kernel needs only the compiler; the build
#   programs in the headers package, compiled again for arm64, need the C library too
# bc bison flex kmod libdw-dev libelf-dev libssl-dev python3 rsync: what the kernel's
#   packaging names as build dependencies
# libssl-dev:arm64: what it names for the headers package, whose build programs are compiled
#   again for arm64
# debhelper dpkg-dev: dpkg-buildpackage and the debhelper commands the packaging uses
# cpio perl xz-utils: used by parts of the kernel build
# file: kernel/build.sh checks that the programs in the headers package are arm64
# git ca-certificates: the kernel build reads the source's git state for the release name
RUN dpkg --add-architecture arm64 && apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      build-essential crossbuild-essential-arm64 \
      bc bison flex kmod libdw-dev libelf-dev libssl-dev python3 rsync \
      libssl-dev:arm64 \
      debhelper dpkg-dev \
      cpio perl xz-utils \
      file \
      git ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ENV ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
