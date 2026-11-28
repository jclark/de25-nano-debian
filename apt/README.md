# The APT archive

`https://jclark.github.io/de25-nano-debian/`, suite `trixie`, component `main`, served by
GitHub Pages. A card is set up to use it (package `de25-nano-archive-keyring`), so a board
is brought up to date with `sudo apt update && sudo apt full-upgrade`.

## What is in it

Exactly the `.deb` files listed in [`packages`](packages), one line each:

```
de25-nano-u-boot   0.6   jclark/de25-nano-debian   v0.3.1   de25-nano-u-boot_0.6_arm64.deb   91c0…
```

the package and its version, the repository and the release tag it is an asset of, the
asset's name, and its SHA-256. The `.deb` files live in ordinary GitHub releases: this
repository's, or another repository's (a board design built on this one, say). Nothing
else is in the archive. The list is changed only with `apt/add` and `apt/remove`, and a
push to `main` that changes it is what changes the archive, and with it every board.

The rules, which `apt/check` enforces:

- Each package is listed once: the archive holds one version of each.
- A listed release is published (not a draft or a pre-release) and immutable, so its assets
  cannot change, and GitHub's SHA-256 for the asset is the listed one.
- The packages every board needs are listed, and exactly one kernel package: the one
  `linux-image-de25-nano` depends on, at that version. (A module package from another
  repository is built for one kernel, so a new kernel is listed together with the module
  built for it.)
- Every dependency of a listed package on one of this project's packages is met by a listed
  one; no `Breaks` or `Conflicts` hits a listed one; no two packages ship the same file; and
  apt itself (a dry run, for arm64 trixie with Debian's archive) installs every listed
  package that nothing else depends on, all together and each alone.
- Over the whole history of the list: a package's version never goes below one listed
  before; a package and version has one SHA-256, ever, so a version once listed cannot come
  back with other contents; and a package comes from one repository, unless a commit says
  `apt: move <package> to <repository>`.

apt never downgrades, so a bad package is undone by a higher version: the fix, or the old
contents under a new version. Taking a package out of the list only stops new installs.

## The commands

| | |
|---|---|
| `apt/add [-R REPOSITORY] TAG…` | List the `.deb` files of those releases (of this repository unless `-R`): new packages are added, older versions replaced, the kernel package no longer depended on dropped. Refused, as a whole, if a version is lower than the listed one, or the same with other contents. |
| `apt/remove PACKAGE…` | Take packages out. |
| `apt/check` | Check the list (`--candidate DIR`: as it would be with the `.deb` files in `DIR`, before they are released; `make release` does that). |
| `apt/build [--sign] DIR` | Make the archive from the list: what the workflow deploys. |
| `apt/test.sh` | Test the commands against a stand-in for GitHub. |

`apt/add` and `apt/remove` change `apt/packages` only if `apt/check` passes on the result,
and only in the working tree: commit and push it yourself. Files are kept by their SHA-256 in
`work/apt-cache/`. They need `gh` (signed in), `git`, `dpkg-deb` (or Docker), and Docker and
the network for apt's dry run.

`not-listed` names this repository's releases whose `.deb` files are on purpose not in the
archive (those from before it was made this way). `make release` refuses while a published
release is neither listed nor named there.

## The workflow

`.github/workflows/apt-archive.yml` runs when a push to `main` changes anything here, the
keyring, or the workflow, and by hand (`gh workflow run apt-archive.yml`). It takes the tip
of `main`, whatever commit started it, runs `apt/check`, makes the archive with
`apt/build --sign`, and deploys it to Pages, unless `main` has moved on meanwhile (its own
run deploys that). Any failure leaves the live archive as it was. An empty list deploys
nothing.

Each file is taken from its release, or if the release no longer has it, from the live
archive; either way it must have the listed SHA-256. The pool names files from their own
fields (`<package>_<version>_<arch>.deb`), whatever the asset is called; asset names have no
`~` or `+`, which GitHub renames. The pool also keeps, unindexed, the files of the list
before this one: Pages is cached for up to ten minutes, and a board whose index is that old
still finds its files. (A board that gets "Hash Sum mismatch" in those minutes runs
`apt update` again.)

## The key

The archive is signed with a key whose public part is
`packages/archive-keyring/de25-nano-archive.asc`, and which the keyring package puts on
boards. Its main key is kept offline by the maintainer, not in this repository and not on
GitHub. The workflow has only a signing subkey, without a passphrase, in the repository
secret `APT_SIGNING_KEY`. `apt/build` checks the signatures against both the public key
here and the one in the listed keyring package. To extend the subkey's expiry date or
replace it, the main key is needed: export the public key again into
`packages/archive-keyring/`, raise `KEYRING_VERSION`, release and list the keyring package
before the old date passes, and set the secret again from the changed key.

## Another repository's packages

A repository building on this one (a board design with its own SoC settings, core and
software) releases its `.deb` files in its own releases, made immutable, with names
starting `de25-nano-` that no other repository uses: for example `de25-nano-hps-image-tic`
(its own SoC settings, so its own HPS image, beside the base one), `de25-nano-core-tic`, its
software, and `de25-nano-tic`, which depends on the rest, so that `sudo apt install
de25-nano-tic` brings in all of it. Its packages say what they need of the base packages,
with versions; its HPS image, whose SPL must suit the base `u-boot.itb`, says which versions
of `de25-nano-u-boot` it works with. Into the archive: `apt/add -R <repository> <tag>` here,
commit, push. Its releases must be public.
