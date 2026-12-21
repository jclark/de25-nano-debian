#!/bin/sh
# Test apt/add, apt/remove, apt/check and apt/build off GitHub: against a directory standing
# in for it (DE25_APT_FAKE_GITHUB, see apt/lib.sh), in a scratch git repository, with the
# packages last built here (out/packages, out/kernel) and small ones made up for a second
# repository. Signs with a key made for the test.
#
# Usage: apt/test.sh [--resolve]     --resolve: apt's dry run too (Docker and the network)
# Needs the packages built (make packages), git, dpkg-deb, apt-ftparchive and gpg.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
resolve=--no-resolve; [ "${1:-}" = --resolve ] && resolve=
t=$(mktemp -d); [ -n "${KEEP:-}" ] && echo "scratch: $t" || trap 'rm -rf "$t"' EXIT
n=0
ok() { n=$((n + 1)); echo "ok $n: $1"; }
bad() { echo "FAILED: $1" >&2; [ ! -s "$t/out" ] || sed 's/^/    /' "$t/out" >&2; exit 1; }
run() { what=$1; shift; "$@" > "$t/out" 2>&1 || bad "$what"; ok "$what"; }
refuse() { what=$1; pat=$2; shift 2; if "$@" > "$t/out" 2>&1; then bad "$what (it was not refused)"; fi
           grep -q -- "$pat" "$t/out" || bad "$what (wanted: $pat)"; ok "$what"; }

# The scratch repository: apt/ and the archive's public key, with git history.
r=$t/repo; mkdir -p "$r/packages" "$r/sdimage"
cp -r "$here/apt" "$r/"; cp -r "$here/packages/archive-keyring" "$r/packages/"; cp "$here/sdimage/Dockerfile" "$r/sdimage/"
# The tests make up their own releases: start from an empty list, whatever this repository lists.
sed -i '/^[^#]/d' "$r/apt/packages"
export GNUPGHOME=$t/gpg; mkdir -m 700 "$GNUPGHOME"
gpg --batch -q --passphrase '' --quick-gen-key "apt/test.sh key" ed25519 sign 1d 2>/dev/null
gpg --batch --armor --export > "$r/packages/archive-keyring/de25-nano-archive.asc"
git -C "$r" init -q; git -C "$r" -c user.name=t -c user.email=t@t add -A; git -C "$r" -c user.name=t -c user.email=t@t commit -qm start
commit() { git -C "$r" -c user.name=t -c user.email=t@t commit -qam "$1"; }
export DE25_APT_FAKE_GITHUB=$t/gh DE25_APT_CACHE=$t/cache
gh=$t/gh
release() {     # release REPO TAG STATE FILE...: a stand-in release, assets named as make release names them
    d=$gh/$1/$2; mkdir -p "$d"; echo "$3" > "$d/state"; shift 3
    for f in "$@"; do cp "$f" "$d/$(echo "${f##*/}" | tr '~+:' '...')"; done
}
repack() {      # repack DEB VERSION OUT [EXTRA-FILE]: the package with another version (and a file more)
    rm -rf "$t/rp"; dpkg-deb -R "$1" "$t/rp"
    sed -i "s/^Version: .*/Version: $2/" "$t/rp/DEBIAN/control"
    [ -z "${4:-}" ] || { mkdir -p "$t/rp/usr/share/doc/x"; echo "$4" > "$t/rp/usr/share/doc/x/$4"; }
    dpkg-deb --root-owner-group -b "$t/rp" "$3" >/dev/null
}
mkdeb() {       # mkdeb OUT PACKAGE VERSION "CONTROL LINES" [PATH]: a small package
    rm -rf "$t/mk"; mkdir -p "$t/mk/DEBIAN" "$t/mk/usr/share/doc/$2"
    printf 'Package: %s\nVersion: %s\nArchitecture: all\nMaintainer: t <t@t>\nDescription: test\n%s' "$2" "$3" "$4" > "$t/mk/DEBIAN/control"
    [ -z "$4" ] || echo >> "$t/mk/DEBIAN/control"
    echo x > "$t/mk/usr/share/doc/$2/copyright"
    [ -z "${5:-}" ] || { mkdir -p "$t/mk${5%/*}"; echo x > "$t/mk$5"; }
    dpkg-deb --root-owner-group -b "$t/mk" "$1" >/dev/null
}
A=$r/apt
me=jclark/de25-nano-debian

echo "# A first release"
. "$here/packages/VERSIONS"
o=$here/out/packages
set -- "$o/de25-nano-fpga-tools_${TOOLS_VERSION}_all.deb" "$o/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb" \
    "$o/de25-nano-hps-image-base_${HPS_IMAGE_VERSION}_arm64.deb" "$o/de25-nano-core-base_${CORE_BASE_VERSION}_arm64.deb" \
    "$o"/linux-image-de25-nano_*_arm64.deb "$(ls "$here"/out/kernel/linux-image-*_arm64.deb | head -n 1)"
mkdir -p "$t/kr"; (cd "$here" && sh packages/inner.sh keyring 0.1 "$r/packages/archive-keyring/de25-nano-archive.asc" "$t/kr" >/dev/null)
release $me v0.3 "false false false" "$@" "$t/kr/de25-nano-archive-keyring_0.1_all.deb"
refuse "a release that is not immutable is not listed" "not published and immutable\|only a published, immutable" sh "$A/add" v0.3
echo "false false true" > "$gh/$me/v0.3/state"
run "apt/add v0.3" sh "$A/add" v0.3
[ "$(grep -c '^[a-z]' "$r/apt/packages")" = 7 ] || bad "seven packages listed"; ok "seven packages listed"
grep -q '~\|+' "$r/apt/packages" && ! awk '!/^#/ { print $5 }' "$r/apt/packages" | grep -q '[~+]' || bad "asset names without ~ or +"
ok "asset names have no ~ or +, versions keep them"
run "apt/check" sh "$A/check" $resolve
commit "list v0.3"
run "apt/add v0.3 again changes nothing" sh "$A/add" v0.3
git -C "$r" diff --quiet || bad "the list changed"

echo "# A package release"
repack "$o/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb" 9.1 "$t/de25-nano-u-boot_9.1_arm64.deb"
release $me v0.3.1 "false false true" "$t/de25-nano-u-boot_9.1_arm64.deb"
run "apt/add v0.3.1" sh "$A/add" v0.3.1
grep -q '^de25-nano-u-boot  *9.1  *jclark/de25-nano-debian  *v0.3.1 ' "$r/apt/packages" || bad "U-Boot 9.1 from v0.3.1"
ok "U-Boot 9.1 replaces the listed one"
commit "list v0.3.1"
repack "$o/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb" 9.1 "$t/other/de25-nano-u-boot_9.1_arm64.deb" changed 2>/dev/null ||
    { mkdir -p "$t/other"; repack "$o/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb" 9.1 "$t/other/de25-nano-u-boot_9.1_arm64.deb" changed; }
release $me v0.3.2 "false false true" "$t/other/de25-nano-u-boot_9.1_arm64.deb"
refuse "the same version with other contents is refused" "other contents" sh "$A/add" v0.3.2
release $me v0.3.3 "false false true" "$o/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb"
refuse "an older version is refused" "does not go back" sh "$A/add" v0.3.3
release $me v0.3.4 "false true true" "$t/de25-nano-u-boot_9.1_arm64.deb"
refuse "a pre-release is not listed" "prerelease" sh "$A/add" v0.3.4
refuse "a package every board needs cannot be removed" "every board needs it" sh "$A/remove" de25-nano-u-boot
git -C "$r" diff --quiet || bad "a refused command changed the list"; ok "and none of them changed the list"

echo "# The history"
edit() { awk "$1" "$r/apt/packages" > "$t/l"; cp "$t/l" "$r/apt/packages"; }   # edit AWK: change the list by hand
other=$(sha256sum < "$t/other/de25-nano-u-boot_9.1_arm64.deb" | cut -d' ' -f1)
edit '$1 == "de25-nano-u-boot" { $6 = "'"$other"'" } { print }'
mv "$gh/$me/v0.3.1/de25-nano-u-boot_9.1_arm64.deb" "$t/keep.deb"; cp "$t/other/de25-nano-u-boot_9.1_arm64.deb" "$gh/$me/v0.3.1/"
refuse "a hand edit that changes a listed version's contents is caught" "other contents than it was listed with" sh "$A/check" --no-resolve
mv "$t/keep.deb" "$gh/$me/v0.3.1/de25-nano-u-boot_9.1_arm64.deb"; git -C "$r" checkout -q apt/packages
old=$(sha256sum < "$o/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb" | cut -d' ' -f1)
edit '$1 == "de25-nano-u-boot" { $2 = "'"$UBOOT_VERSION"'"; $4 = "v0.3"; $5 = "de25-nano-u-boot_'"$UBOOT_VERSION"'_arm64.deb"; $6 = "'"$old"'" } { print }'
refuse "a hand edit back to an older version is caught" "lower than" sh "$A/check" --no-resolve
git -C "$r" checkout -q apt/packages

echo "# Another repository"
tic=jclark/tic
mkdeb "$t/de25-nano-tic_1.0_all.deb" de25-nano-tic 1.0 "Depends: de25-nano-fpga-tools (>= ${TOOLS_VERSION}), de25-nano-u-boot (>= 9.1)"
release $tic v1.0 "false false true" "$t/de25-nano-tic_1.0_all.deb"
run "apt/add -R jclark/tic v1.0" sh "$A/add" -R $tic v1.0
commit "list tic v1.0"
mkdeb "$t/de25-nano-tic_1.1_all.deb" de25-nano-tic 1.1 "Depends: de25-nano-fpga-tools (>= 99)"
release $tic v1.1 "false false true" "$t/de25-nano-tic_1.1_all.deb"
refuse "a dependency no listed package meets is refused" "which no listed package satisfies" sh "$A/add" -R $tic v1.1
mkdeb "$t/de25-nano-tic_1.2_all.deb" de25-nano-tic 1.2 "Breaks: de25-nano-u-boot (<< 99)"
release $tic v1.2 "false false true" "$t/de25-nano-tic_1.2_all.deb"
refuse "a Breaks of a listed package is refused" "Breaks" sh "$A/add" -R $tic v1.2
mkdeb "$t/de25-nano-tic_1.3_all.deb" de25-nano-tic 1.3 "" /usr/sbin/de25-fpga
release $tic v1.3 "false false true" "$t/de25-nano-tic_1.3_all.deb"
refuse "a file another listed package ships is refused" "is in both" sh "$A/add" -R $tic v1.3
mkdeb "$t/de25-nano-fpga-tools_99_all.deb" de25-nano-fpga-tools 99 ""
release $tic v1.4 "false false true" "$t/de25-nano-fpga-tools_99_all.deb"
refuse "a package listed from another repository is refused" "is listed from jclark/de25-nano-debian" sh "$A/add" -R $tic v1.4
mkdeb "$t/de25-nano-tic_1.5_all.deb" de25-nano-tic 1.5 "Depends: no-such-debian-package"
release $tic v1.5 "false false true" "$t/de25-nano-tic_1.5_all.deb"
refuse "a dependency on something Debian does not have is caught by apt's dry run" "FAILED: .*de25-nano-tic" sh "$A/add" -R $tic v1.5
git -C "$r" diff --quiet || bad "a refused command changed the list"; ok "and none of them changed the list"
run "a package moved to another repository on purpose" sh "$A/add" -R $tic --move de25-nano-fpga-tools v1.4
git -C "$r" -c user.name=t -c user.email=t@t commit -qam "list tic v1.4"
refuse "is refused by the history without its line in the commit message" "but it was listed from" sh "$A/check" --no-resolve
git -C "$r" -c user.name=t -c user.email=t@t commit -q --amend -m "list tic v1.4

apt: move de25-nano-fpga-tools to jclark/tic"
run "and accepted with it" sh "$A/check" --no-resolve
git -C "$r" reset -q --hard HEAD~1

echo "# A new kernel"
mkdeb "$t/linux-image-9.9-de25-nano_1_arm64.deb" linux-image-9.9-de25-nano 1 ""
sed -i 's/^Architecture: all/Architecture: arm64/' "$t/mk/DEBIAN/control"; dpkg-deb --root-owner-group -b "$t/mk" "$t/linux-image-9.9-de25-nano_1_arm64.deb" >/dev/null
rm -rf "$t/rp"; dpkg-deb -R "$o"/linux-image-de25-nano_*_arm64.deb "$t/rp"
sed -i -e 's/^Version: .*/Version: 9.9+1/' -e 's/^Depends: [^,]*/Depends: linux-image-9.9-de25-nano (= 1)/' "$t/rp/DEBIAN/control"
dpkg-deb --root-owner-group -b "$t/rp" "$t/linux-image-de25-nano_9.9+1_arm64.deb" >/dev/null
release $me v0.4.1 "false false true" "$t/linux-image-9.9-de25-nano_1_arm64.deb" "$t/linux-image-de25-nano_9.9+1_arm64.deb"
run "apt/add of a new kernel" sh "$A/add" v0.4.1
grep -q 'drop linux-image-7' "$t/out" || bad "the old kernel was not dropped"
[ "$(awk '$1 ~ /^linux-image-/ && $1 != "linux-image-de25-nano"' "$r/apt/packages" | wc -l)" = 1 ] || bad "one kernel"
ok "and the old kernel is dropped"
commit "list v0.4.1"

echo "# Headers"
mkarm() {       # mkarm OUT PACKAGE VERSION "CONTROL LINES": a small arm64 package
    mkdeb "$@"
    sed -i 's/^Architecture: all/Architecture: arm64/' "$t/mk/DEBIAN/control"; dpkg-deb --root-owner-group -b "$t/mk" "$1" >/dev/null
}
mkarm "$t/linux-headers-9.9-de25-nano_1_arm64.deb" linux-headers-9.9-de25-nano 1 ""
mkarm "$t/linux-headers-de25-nano_9.9+1_arm64.deb" linux-headers-de25-nano 9.9+1 "Depends: linux-headers-9.9-de25-nano (= 1), gcc-14"
release $me v0.4.2 "false false true" "$t/linux-headers-9.9-de25-nano_1_arm64.deb" "$t/linux-headers-de25-nano_9.9+1_arm64.deb"
run "apt/add of the kernel's headers" sh "$A/add" v0.4.2
[ "$(awk '$1 ~ /^linux-headers-/' "$r/apt/packages" | wc -l)" = 2 ] || bad "the headers and their metapackage listed"
run "apt/check with the headers" sh "$A/check" $resolve
commit "list v0.4.2"
mkarm "$t/linux-headers-9.8-de25-nano_1_arm64.deb" linux-headers-9.8-de25-nano 1 ""
mkarm "$t/linux-headers-de25-nano_9.9+2_arm64.deb" linux-headers-de25-nano 9.9+2 "Depends: linux-headers-9.8-de25-nano (= 1)"
release $me v0.4.3 "false false true" "$t/linux-headers-9.8-de25-nano_1_arm64.deb" "$t/linux-headers-de25-nano_9.9+2_arm64.deb"
refuse "headers of another kernel than the listed one are refused" "not those of the kernel listed" sh "$A/add" v0.4.3
git -C "$r" diff --quiet || bad "the refused command changed the list"
mkarm "$t/linux-image-9.10-de25-nano_1_arm64.deb" linux-image-9.10-de25-nano 1 ""
rm -rf "$t/rp"; dpkg-deb -R "$t/linux-image-de25-nano_9.9+1_arm64.deb" "$t/rp"
sed -i -e 's/^Version: .*/Version: 9.10+1/' -e 's/^Depends: [^,]*/Depends: linux-image-9.10-de25-nano (= 1)/' "$t/rp/DEBIAN/control"
dpkg-deb --root-owner-group -b "$t/rp" "$t/linux-image-de25-nano_9.10+1_arm64.deb" >/dev/null
mkarm "$t/linux-headers-9.10-de25-nano_1_arm64.deb" linux-headers-9.10-de25-nano 1 ""
mkarm "$t/linux-headers-de25-nano_9.10+1_arm64.deb" linux-headers-de25-nano 9.10+1 "Depends: linux-headers-9.10-de25-nano (= 1), gcc-14"
release $me v0.4.4 "false false true" "$t/linux-image-9.10-de25-nano_1_arm64.deb" "$t/linux-image-de25-nano_9.10+1_arm64.deb" \
    "$t/linux-headers-9.10-de25-nano_1_arm64.deb" "$t/linux-headers-de25-nano_9.10+1_arm64.deb"
run "apt/add of a new kernel with its headers" sh "$A/add" v0.4.4
grep -q 'drop linux-headers-9.9-de25-nano' "$t/out" || bad "the old headers were not dropped"
[ "$(awk '$1 ~ /^linux-headers-/ && $1 != "linux-headers-de25-nano" { print $1 }' "$r/apt/packages")" = linux-headers-9.10-de25-nano ] || bad "the new headers listed"
ok "and the old headers are dropped"
commit "list v0.4.4"

echo "# The archive"
run "apt/build --sign" sh "$A/build" --sign "$t/site"
ls "$t/site/pool/main" | grep -q 'linux-image-de25-nano_9.10+1_arm64.deb' || bad "pool names from the packages' fields"
ok "the pool names files from their fields"
ls "$t/site/pool/main" | grep -q '^linux-image-9.9-de25-nano_' || bad "the previous list's kernel is kept in the pool"
grep -q '^Package: linux-image-9.9-de25-nano' "$t/site/dists/trixie/main/binary-arm64/Packages" && bad "the previous kernel is not in the index"
ok "the previous list's files are in the pool, not in the index"
gpgv --keyring "$(gpg --batch --dearmor < "$r/packages/archive-keyring/de25-nano-archive.asc" > "$t/k.gpg"; echo "$t/k.gpg")" \
    "$t/site/dists/trixie/InRelease" 2>/dev/null || bad "InRelease is signed"
ok "InRelease is signed with the archive's key"
echo "all $n tests passed"
