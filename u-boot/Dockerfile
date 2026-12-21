# Build environment for TF-A and U-Boot for the DE25-Nano: Debian 13 (trixie) on amd64, with
# trixie's arm64 cross-compiler (gcc 14), the compiler the kernel is built with too.
# u-boot/build.sh builds it with --pull, so it follows trixie's updates.
# crossbuild-essential-arm64: the cross-compiler (gcc-aarch64-linux-gnu)
# build-essential: the compiler for the build tools U-Boot runs on the build machine
# make bison flex bc: U-Boot's and TF-A's builds
# python3-dev python3-setuptools swig libssl-dev: U-Boot's build tools (binman, pylibfdt, mkimage)
# device-tree-compiler: TF-A's build; U-Boot uses its own
# git ca-certificates: the builds read their source's git state
FROM debian:trixie
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      crossbuild-essential-arm64 build-essential \
      make bison flex bc \
      python3-dev python3-setuptools swig libssl-dev \
      device-tree-compiler \
      git ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ENV ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
