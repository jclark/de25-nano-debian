#!/bin/sh
# Make the APT archive that GitHub Pages serves, from the packages of a release. The workflow
# .github/workflows/apt-archive.yml runs it when a release is published; see packages/README.md.
#
# Usage: packages/apt-archive.sh [--sign] DEBDIR OUTDIR
#   DEBDIR  the packages: every .deb in it, arm64 or all
#   OUTDIR  made again from nothing:
#             pool/main/*.deb
#             dists/trixie/main/binary-arm64/Packages, Packages.gz, Packages.xz
#             dists/trixie/Release, and with --sign InRelease and Release.gpg
#             de25-nano-archive.asc   the public key, if packages/archive-keyring has it
#             index.html              how to use the archive, and the packages in it
#             */index.html            what each directory holds: Pages lists none itself
#   --sign  sign Release with the one secret key that gpg has ($GNUPGHOME), then check both
#           signatures against packages/archive-keyring/de25-nano-archive.asc, or the file
#           named by PUBLIC_KEY
# Needs apt-ftparchive (Debian and Ubuntu: package apt-utils), and gpg and gpgv for --sign.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "packages/apt-archive.sh: $*" >&2; exit 1; }
sign=no
[ "${1:-}" = --sign ] && { sign=yes; shift; }
[ $# -eq 2 ] || { sed -n '2,17p' "$0"; exit 2; }
debs=$(cd "$1" && pwd); out=$2
suite=trixie
url=https://jclark.github.io/de25-nano-debian/
key=${PUBLIC_KEY:-$top/packages/archive-keyring/de25-nano-archive.asc}
command -v apt-ftparchive >/dev/null || fail "no apt-ftparchive (package apt-utils)"

rm -rf "$out"
mkdir -p "$out/pool/main" "$out/dists/$suite/main/binary-arm64"
out=$(cd "$out" && pwd)
n=0
for f in "$debs"/*.deb; do
    [ -f "$f" ] || continue
    a=$(dpkg-deb -f "$f" Architecture)
    case $a in arm64|all) ;; *) fail "${f##*/} is for $a, not arm64" ;; esac
    cp "$f" "$out/pool/main/"
    n=$((n + 1))
done
[ $n -gt 0 ] || fail "no .deb files in $debs"

# A release's packages are signed and served together, so they must be the whole set: the
# packages every board needs, and whatever one of this project's packages depends on in
# another, with the version it names.
have=$(mktemp); trap 'rm -f "$have"' EXIT
for f in "$out"/pool/main/*.deb; do
    echo "$(dpkg-deb -f "$f" Package) $(dpkg-deb -f "$f" Version)"
    dpkg-deb -f "$f" Provides | tr ',' '\n' | sed -n 's/^ *\([^ (]\{1,\}\).*/\1 -/p'
done > "$have"
for p in de25-nano-archive-keyring linux-image-de25-nano de25-nano-fpga-tools de25-nano-u-boot \
         'de25-nano-hps-image-*' 'de25-nano-core-*'; do
    found=no
    while read -r name v; do case $name in $p) [ "$v" = - ] || found=yes ;; esac; done < "$have"
    [ $found = yes ] || fail "no package $p among the .deb files: not a whole release"
done
for f in "$out"/pool/main/*.deb; do
    for dep in $(dpkg-deb -f "$f" Depends | tr -d ' ' | tr ',' ' '); do
        dep=${dep%%|*}; name=${dep%%(*}
        case $name in de25-nano-*|linux-image-*) ;; *) continue ;; esac
        rel=; case $dep in *'('*) rel=${dep#*(}; rel=${rel%)} ;; esac
        op=$(echo "$rel" | sed 's/[^<>=].*//'); ver=${rel#"$op"}
        ok=no
        while read -r pn v; do
            [ "$pn" = "$name" ] || continue
            if [ -z "$rel" ]; then ok=yes
            elif [ "$v" != - ]; then
                case $op in '<<') o=lt ;; '>>') o=gt ;; *) o=$op ;; esac
                if dpkg --compare-versions "$v" "$o" "$ver"; then ok=yes; fi
            fi
        done < "$have"
        [ $ok = yes ] || fail "$(dpkg-deb -f "$f" Package) depends on $dep, which is not among the .deb files"
    done
done

cd "$out"
p=dists/$suite/main/binary-arm64/Packages
apt-ftparchive packages pool/main > "$p"
gzip -9n -k "$p"
xz -9 -k "$p"
apt-ftparchive \
    -o APT::FTPArchive::Release::Origin=de25-nano-debian \
    -o APT::FTPArchive::Release::Label=de25-nano-debian \
    -o APT::FTPArchive::Release::Suite=$suite \
    -o APT::FTPArchive::Release::Codename=$suite \
    -o APT::FTPArchive::Release::Architectures=arm64 \
    -o APT::FTPArchive::Release::Components=main \
    -o "APT::FTPArchive::Release::Description=Packages for the Terasic DE25-Nano, from https://github.com/jclark/de25-nano-debian" \
    release "dists/$suite" > Release.tmp
mv Release.tmp "dists/$suite/Release"

if [ $sign = yes ]; then
    [ -f "$key" ] || fail "no public key $key to check the signature against"
    nsec=$(gpg --batch --list-secret-keys --with-colons | grep -c '^sec:' || :)
    [ "$nsec" = 1 ] || fail "gpg has $nsec secret keys, not one"
    r=dists/$suite/Release
    gpg --batch --yes --clearsign -o "dists/$suite/InRelease" "$r"
    gpg --batch --yes --armor --detach-sign -o "dists/$suite/Release.gpg" "$r"
    tmp=$(mktemp -d); trap 'rm -rf "$tmp" "$have"' EXIT
    gpg --batch --dearmor < "$key" > "$tmp/key.gpg"
    gpgv --keyring "$tmp/key.gpg" "dists/$suite/InRelease" 2>&1 ||
        fail "InRelease is not signed by $key"
    gpgv --keyring "$tmp/key.gpg" "dists/$suite/Release.gpg" "$r" 2>&1 ||
        fail "Release.gpg is not signed by $key"
fi

[ -f "$key" ] && cp "$key" de25-nano-archive.asc
cat > index.html <<EOF
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>APT archive for the DE25-Nano</title>
<h1>APT archive for the DE25-Nano</h1>
<p>The packages of <a href="https://github.com/jclark/de25-nano-debian">de25-nano-debian</a>,
for Debian $suite on a Terasic DE25-Nano: the kernel, U-Boot, the HPS image, the base core
and <code>de25-fpga</code>.</p>
<p>A card made from a release has this archive set up already. On a board set up from an
earlier release, install the package <code>de25-nano-archive-keyring</code> from the
<a href="https://github.com/jclark/de25-nano-debian/releases">releases page</a>, then:</p>
<pre>sudo apt update
sudo apt install linux-image-de25-nano
sudo apt full-upgrade</pre>
<p>The source: <code>$url $suite main</code>, signed with
<a href="de25-nano-archive.asc">this key</a>.</p>
<h2>The packages</h2>
<table>
<tr><th>Package</th><th>Version</th><th>Size</th></tr>
$(awk '
    function row() {
        size = z >= 1e6 ? sprintf("%.1f MB", z / 1e6) : sprintf("%d KB", int((z + 999) / 1000))
        printf "<tr><td><a href=\"%s\">%s</a></td><td>%s</td><td>%s</td></tr>\n", f, p, v, size
    }
    /^Package: / { p = $2 } /^Version: / { v = $2 } /^Filename: / { f = $2 } /^Size: / { z = $2 }
    /^$/ && p != "" { row(); p = "" }
    END { if (p != "") row() }' "$p")
</table>
<p>All the files: <a href="dists/">dists/</a>, <a href="pool/">pool/</a>.</p>
</html>
EOF
# GitHub Pages lists no directory by itself: each one gets an index.html naming what is in
# it. They are written after Release, so it does not name them.
find . -mindepth 1 -type d | sort | while read -r d; do
    d=${d#./}
    {
        printf '<!doctype html>\n<html lang="en">\n<meta charset="utf-8">\n'
        printf '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
        printf '<title>%s/</title>\n<h1>%s/</h1>\n<ul>\n<li><a href="../">../</a></li>\n' "$d" "$d"
        for e in "$d"/*; do
            e=${e##*/}
            case $e in index.html|index.html.tmp) continue ;; esac
            if [ -d "$d/$e" ]; then
                printf '<li><a href="%s/">%s/</a></li>\n' "$e" "$e"
            else
                printf '<li><a href="%s">%s</a> (%s bytes)</li>\n' "$e" "$e" "$(stat -c %s "$d/$e")"
            fi
        done
        printf '</ul>\n</html>\n'
    } > "$d/index.html.tmp"
    mv "$d/index.html.tmp" "$d/index.html"
done
echo "packages/apt-archive.sh: $n packages, $(du -sh . | cut -f1) in $out"
grep -E '^(Package|Version):' "$p" | paste - - | sed 's/^/    /'
