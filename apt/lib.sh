# What apt/add, apt/remove, apt/check and apt/build share. Sourced by them, with $top (the
# repository) and $prog (the command's name, for messages) set. See apt/README.md.

list=$top/apt/packages
this_repo=jclark/de25-nano-debian
archive_url=https://jclark.github.io/de25-nano-debian
cache=${DE25_APT_CACHE:-$top/work/apt-cache}
mkdir -p "$cache"

fail() { echo "$prog: $*" >&2; exit 1; }
say() { echo "$prog: $*" >&2; }

# ---- The list. A line: package version repository tag asset sha256. "#" starts a comment.
entries() { sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$1"; }
header='# The APT archive, https://jclark.github.io/de25-nano-debian/ (suite trixie, component
# main): exactly the .deb files listed here. One line each: package, version, the repository
# and release tag it is an asset of, the asset name, its SHA-256. Kept by apt/add and
# apt/remove (apt/README.md); a push to main that changes it changes every board.'
write_list() {  # write_list FILE: the header, then the entries on stdin, sorted
    { echo "$header"; sort -k1,1 | awk '{ printf "%-36s %-34s %-26s %-8s %s %s\n", $1, $2, $3, $4, $5, $6 }'; } > "$1"
}

# ---- A name for a .deb as an asset: GitHub renames assets with some characters in their
# names, and Debian versions have ~ and +. The archive names its files from the packages'
# own fields, whatever the asset is called.
asset_name() { echo "$1" | tr '~+:' '...'; }

# ---- GitHub. DE25_APT_FAKE_GITHUB names a directory that stands in for it (apt/test.sh):
#   <dir>/<owner>/<repo>/<tag>/state     "draft prerelease immutable", each true or false
#   <dir>/<owner>/<repo>/<tag>/<asset>   the release's assets
fake=${DE25_APT_FAKE_GITHUB:-}
release_state() {   # release_state REPO TAG: "published", "draft", "prerelease" or "missing",
                    # then "immutable" or "mutable"
    if [ -n "$fake" ]; then
        [ -f "$fake/$1/$2/state" ] || { echo "missing mutable"; return 0; }
        set -- $(cat "$fake/$1/$2/state")
    else
        s=$(gh api "repos/$1/releases/tags/$2" --jq '"\(.draft) \(.prerelease) \(.immutable)"' 2>/dev/null < /dev/null) ||
            { echo "missing mutable"; return 0; }
        set -- $s
    fi
    if [ "$1" = true ]; then printf draft; elif [ "$2" = true ]; then printf prerelease; else printf published; fi
    if [ "$3" = true ]; then echo " immutable"; else echo " mutable"; fi
}
release_assets() {  # release_assets REPO TAG: "name sha256" for each asset
    if [ -n "$fake" ]; then
        for f in "$fake/$1/$2"/*; do
            [ "${f##*/}" = state ] || echo "${f##*/} $(sha256sum < "$f" | cut -d' ' -f1)"
        done
    else
        gh api "repos/$1/releases/tags/$2" --jq '.assets[] | "\(.name) \(.digest // "none")"' < /dev/null |
            sed 's/ sha256:/ /'
    fi
}
releases_published() {  # releases_published REPO: the tags of its published releases
    if [ -n "$fake" ]; then
        for d in "$fake/$1"/*/; do
            [ -f "$d/state" ] || continue
            set -- $(cat "$d/state")
            [ "$1" = false ] && [ "$2" = false ] && basename "$d"
        done; return 0
    fi
    gh api "repos/$1/releases" --paginate --jq '.[] | select(.draft | not) | select(.prerelease | not) | .tag_name' < /dev/null
}
asset_download() {  # asset_download REPO TAG ASSET DIR: into DIR
    if [ -n "$fake" ]; then
        cp "$fake/$1/$2/$3" "$4/"
    else
        gh release download "$2" -R "$1" -p "$3" -D "$4" --clobber < /dev/null
    fi
}

# ---- The files, kept by content in the cache: $cache/<sha256>.deb.
sha_of() { sha256sum < "$1" | cut -d' ' -f1; }
fetch() {   # fetch REPO TAG ASSET SHA256: the file's path in the cache, downloaded if need be
    c=$cache/$4.deb
    if [ -f "$c" ] && [ "$(sha_of "$c")" = "$4" ]; then echo "$c"; return 0; fi
    d=$(mktemp -d "$cache/dl.XXXXXX")
    if ! asset_download "$1" "$2" "$3" "$d" >/dev/null 2>&1 || [ ! -f "$d/$3" ]; then
        rm -rf "$d"; return 1
    fi
    if [ "$(sha_of "$d/$3")" != "$4" ]; then rm -rf "$d"; fail "$1 $2 $3 is not the file listed (SHA-256 differs)"; fi
    mv "$d/$3" "$c"; rm -rf "$d"
    echo "$c"
}

# ---- dpkg-deb, here or in the packaging container (as Task P does).
if command -v dpkg-deb >/dev/null; then
    debx() { dpkg-deb "$@"; }
else
    debx() {
        docker build -q --platform "linux/$(uname -m | sed -e s/x86_64/amd64/ -e s/aarch64/arm64/)" -t de25-nano-sdimage "$top/sdimage" >/dev/null
        docker run --rm --platform "linux/$(uname -m | sed -e s/x86_64/amd64/ -e s/aarch64/arm64/)" --user "$(id -u):$(id -g)" -w "$PWD" \
            -v "$top":"$top" -v "$cache":"$cache" -v /tmp:/tmp de25-nano-sdimage dpkg-deb "$@" < /dev/null
    }
fi
field() { debx -f "$1" "$2"; }      # field DEB FIELD
if command -v dpkg >/dev/null; then
    vercmp() { dpkg --compare-versions "$@"; }
else
    vercmp() { docker run --rm --platform "linux/$(uname -m | sed -e s/x86_64/amd64/ -e s/aarch64/arm64/)" debian:trixie dpkg --compare-versions "$@" < /dev/null; }
fi
is_kernel() { case $1 in linux-image-de25-nano) return 1 ;; linux-image-*) return 0 ;; *) return 1 ;; esac; }

# ---- Adding files to a list (apt/add, and apt/check --candidate).
# merge LIST ADD: LIST with the files ADD names added, as entries on stdout (unsorted). ADD
# has a line "repository tag asset sha256 file" for each; the files are put in the cache.
# For each: the same package, version and SHA-256 already listed: unchanged. The same package
# and version with another SHA-256: refused. A newer version listed: refused. An older one:
# replaced. Then a kernel package that the listed linux-image-de25-nano does not depend on is
# dropped. What changed goes to stderr. MOVE, in the environment: package names that may
# change repository.
merge() {
    m=$(mktemp)
    entries "$1" > "$m"
    while read -r r t a s f; do
        [ "$(sha_of "$f")" = "$s" ] || { rm -f "$m"; fail "$f is not the file meant (SHA-256 differs)"; }
        [ -f "$cache/$s.deb" ] || cp "$f" "$cache/$s.deb"
        p=$(field "$f" Package); v=$(field "$f" Version)
        old=$(awk -v p="$p" '$1 == p' "$m")
        if [ -z "$old" ]; then
            say "add $p $v ($r $t)"
        else
            ov=$(echo "$old" | awk '{print $2}'); orp=$(echo "$old" | awk '{print $3}'); os=$(echo "$old" | awk '{print $6}')
            if [ "$orp" != "$r" ] && [ "$r" != candidate ]; then
                case " ${MOVE:-} " in
                *" $p "*) say "move $p from $orp to $r" ;;
                *) rm -f "$m"; fail "$p is listed from $orp, not $r (to move it on purpose: --move $p)" ;;
                esac
            fi
            if vercmp "$ov" eq "$v"; then
                [ "$os" = "$s" ] || { rm -f "$m"; fail "$p $v is listed already with other contents: raise its version"; }
                say "unchanged $p $v"
                continue
            elif vercmp "$ov" gt "$v"; then
                rm -f "$m"; fail "$p $ov is listed, newer than $v: the archive does not go back"
            fi
            say "replace $p $ov with $v ($r $t)"
            awk -v p="$p" '$1 != p' "$m" > "$m.n"; mv "$m.n" "$m"
        fi
        echo "$p $v $r $t $a $s" >> "$m"
    done < "$2"
    # The kernel: only the one linux-image-de25-nano depends on; its headers: only those
    # linux-headers-de25-nano depends on.
    for kind in image headers; do
        ms=$(awk -v n="linux-$kind-de25-nano" '$1 == n { print $6 }' "$m")
        [ -n "$ms" ] || continue
        # A metapackage listed before, and not in this machine's cache: from its release.
        if [ ! -f "$cache/$ms.deb" ]; then
            set -- $(awk -v n="linux-$kind-de25-nano" '$1 == n { print $3, $4, $5, $6 }' "$m")
            fetch "$1" "$2" "$3" "$4" >/dev/null || { rm -f "$m"; fail "cannot download $3 from $1 $2"; }
        fi
        k=$(dep_of "$cache/$ms.deb" "linux-$kind" | cut -d' ' -f1)
        awk -v k="$k" -v t="linux-$kind-" -v n="linux-$kind-de25-nano" '
            index($1, t) == 1 && $1 != n && $1 != k { print "'"$prog"': drop " $1 " " $2 ": " n " no longer depends on it" }' "$m" >&2
        awk -v k="$k" -v t="linux-$kind-" -v n="linux-$kind-de25-nano" '!(index($1, t) == 1 && $1 != n && $1 != k)' "$m" > "$m.n"
        mv "$m.n" "$m"
    done
    cat "$m"
    rm -f "$m"
}
# kernel_of DEB: the kernel package linux-image-de25-nano depends on, "name version"
kernel_of() { dep_of "$1" linux-image; }
# dep_of DEB PREFIX: the package named PREFIX-... that DEB depends on with "=", "name version"
# (linux-headers: the headers package linux-headers-de25-nano depends on)
dep_of() {
    field "$1" Depends | tr ',' '\n' | sed -n "s/^ *\($2-[^ ]*\) *(= *\([^)]*\)).*/\1 \2/p" | head -n 1
}
