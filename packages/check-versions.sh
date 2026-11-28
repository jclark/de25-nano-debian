#!/bin/sh
# Check that every package whose sources have changed since the previous release has a
# higher version in packages/VERSIONS than it had there. packages/release.sh runs it first.
#
# Usage: packages/check-versions.sh [TAG]
#   TAG  the previous release (default: the newest v* tag that HEAD contains, other than
#        the one being made, VERSION in the environment)
#
# The sources are compared with the working tree, so changes not yet committed count too.
# Also KERNEL_REVISION in kernel/build.sh, against what is under kernel/. Not checked: the HPS
# image, whose version is raised for the SoC settings, the SPL or the Quartus version, not
# for every change under fpga/ (packages/README.md, "Versions"); linux-image-de25-nano,
# whose version comes from the kernel package's.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd)
cd "$top"
fail() { echo "packages/check-versions.sh: $*" >&2; exit 1; }
[ $# -le 1 ] || { sed -n '2,13p' "$0"; exit 2; }
if [ $# -eq 1 ]; then
    prev=$1
    git rev-parse -q --verify "refs/tags/$prev" >/dev/null || fail "no tag $prev"
else
    prev=$(git tag --list 'v[0-9]*' --sort=-v:refname --merged HEAD | grep -vx "${VERSION:-}" | head -n 1 || :)
    [ -n "$prev" ] || { echo "packages/check-versions.sh: no earlier release: nothing to check"; exit 0; }
fi
bad=0

# check VARIABLE PATH...: the version named VARIABLE, for a package made from PATH... and,
# unless FILE is set to another file than packages/VERSIONS, what all of them are made from.
check() {
    var=$1; shift
    file=${FILE:-packages/VERSIONS}
    new=$(sed -n "s/^$var=//p" "$file")
    was=$(git show "$prev:$file" 2>/dev/null | sed -n "s/^$var=//p")
    [ -n "$new" ] || fail "no $var in $file"
    if [ -z "$was" ]; then
        echo "$var=$new: new since $prev"
        return 0
    fi
    # What every package is made from, besides its own files; pages are not sources.
    [ -n "${FILE:-}" ] || set -- "$@" packages/inner.sh packages/build.sh LICENSE
    set -- "$@" ':(exclude,glob)**/README.md'
    changed=$({ git diff --name-only "$prev" -- "$@"; git ls-files --others --exclude-standard -- "$@"; } | sort -u)
    if dpkg --compare-versions "$new" lt "$was"; then
        echo "$var=$new: lower than $was in $prev" >&2; bad=1
    elif [ -n "$changed" ] && ! dpkg --compare-versions "$new" gt "$was"; then
        echo "$var=$new: as in $prev, but its sources have changed since:" >&2
        printf '%s\n' "$changed" | sed -e 's/^/    /' -e '10q' >&2
        [ "$(printf '%s\n' "$changed" | wc -l)" -le 10 ] || echo "    ..." >&2
        bad=1
    elif [ -n "$changed" ]; then
        echo "$var=$new: raised from $was in $prev; its sources have changed"
    else
        echo "$var=$new: sources unchanged since $prev"
    fi
}
check TOOLS_VERSION packages/fpga-tools ':(exclude)packages/fpga-tools/test.sh'
check UBOOT_VERSION u-boot packages/boot
check CORE_BASE_VERSION fpga ':(exclude)fpga/example' packages/mkdeb-core
check KEYRING_VERSION packages/archive-keyring
# The kernel package: a new commit of its source gives it a new name; a change here, without
# one, needs a higher KERNEL_REVISION (kernel/build.sh).
FILE=kernel/build.sh check KERNEL_REVISION kernel
[ $bad = 0 ] || fail "raise the versions above, in packages/VERSIONS or kernel/build.sh (packages/README.md, \"Versions\")"
