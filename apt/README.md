# The APT archive

The archive is served by GitHub Pages at `https://jclark.github.io/de25-nano-debian/`,
with suite `trixie` and component `main`.
SD card images ship with `de25-nano-archive-keyring`,
which configures this APT source and its signing key.
Boards update with `sudo apt update && sudo apt full-upgrade`.

## What is in it

The archive contains exactly the `.deb` files listed in [`packages`](packages), one per line:

```
de25-nano-u-boot   0.6   jclark/de25-nano-debian   v0.3.1   de25-nano-u-boot_0.6_arm64.deb   91c0...
```

Columns are package name, version, GitHub repository, release tag, asset filename and SHA-256 checksum.
The `.deb` files live as normal GitHub release assets,
either in this repository or in another repository such as a derived board design.
Nothing else enters the archive.
Always edit the list using `apt/add` and `apt/remove`.
Pushing a change to `main` republishes the archive and makes it live for all boards.

`apt/check` enforces these rules:

- Each package appears at most once: the archive serves a single version of each package.
- Every referenced release is published, rather than a draft or pre-release, and immutable,
  and its asset SHA-256 on GitHub matches the listed checksum.
- All packages required by every board are present,
  along with exactly one kernel package matching the version `linux-image-de25-nano` depends on,
  and, when `linux-headers-de25-nano` is listed, exactly the headers package it depends on,
  which must be the listed kernel's.
  Out-of-tree module packages from derived repositories target a specific kernel,
  so a kernel bump is listed together with its matching module packages.
- Every dependency on one of this project's packages is satisfied within the list.
  No `Breaks` or `Conflicts` clashes with a listed package, and no two packages ship the same file.
  An `apt` dry run for arm64 `trixie` against Debian's archive must be able to install
  every listed package that nothing else depends on,
  both all together and each alone.
- Across the full git history of `packages`, versions never decrease.
  A given `(package, version)` pair keeps the same SHA-256 forever,
  so a version can never reappear with different contents.
  A package stays with the same source repository unless a commit message includes
  `apt: move <package> to <repository>`.

Because `apt` never downgrades automatically, a bad package must be superseded by a higher version,
either with a fix or with the previous contents bumped to a new version.
Removing a package from `packages` only prevents new installations.

## The commands

| Command | Description |
|---|---|
| `apt/add [-R REPOSITORY] TAG...` | Add the `.deb` assets from the given release tags, from this repository unless `-R` is specified: adds new packages, updates existing ones and drops any kernel package no longer depended on. Fails atomically if any version goes backwards or reuses a version with different contents. |
| `apt/remove PACKAGE...` | Remove packages from `packages`. |
| `apt/check` | Validate `packages`. With `--candidate DIR`, checks how the list would look with the `.deb` files in `DIR` before publishing a release; `make release` runs this. |
| `apt/build [--sign] DIR` | Build the APT archive directory from `packages`; run by the deploy workflow. |
| `apt/test.sh` | Run the test suite against a local mock of GitHub. |

`apt/add` and `apt/remove` only update `apt/packages` in the working tree if `apt/check` passes.
You commit and push the change yourself.
Downloaded `.deb` files are cached by SHA-256 in `work/apt-cache/`.
Running these commands requires an authenticated `gh`, `git`, `dpkg-deb` or Docker,
plus Docker and network access for the `apt` dry run.

`not-listed` records releases of this repository whose `.deb` files are intentionally omitted from the archive
because they predate it.
`make release` refuses to proceed if any published release is neither listed in `packages` nor named in `not-listed`.

## The workflow

`.github/workflows/apt-archive.yml` runs on any push to `main` touching `apt/`, the keyring or the workflow file.
It can also be triggered manually with `gh workflow run apt-archive.yml`.
Regardless of which commit triggered it, the job checks out the current tip of `main`,
runs `apt/check`, builds the signed archive with `apt/build --sign` and deploys it to GitHub Pages,
unless `main` has moved on in the meantime so the newer run deploys instead.
Any failure leaves the live archive untouched.
An empty `packages` list deploys nothing.

Each `.deb` is fetched from its GitHub release, falling back to the live archive if the release asset is gone,
and verified against its listed SHA-256 in either case.
Pool filenames are derived from package metadata (`<package>_<version>_<arch>.deb`)
rather than the release asset name.
Asset names have no `~` or `+`, which GitHub renames.
The pool also retains unindexed `.deb` files from the immediately preceding list.
Because GitHub Pages caches the index for up to ten minutes, boards holding an older index can still fetch their files.
If a board hits a "Hash Sum mismatch" during that window, re-running `apt update` resolves it.

## The key

The archive is signed by a key whose public half lives at `packages/archive-keyring/de25-nano-archive.asc`
and is installed on boards by `de25-nano-archive-keyring`.
The maintainer keeps the primary key offline, never in this repository or on GitHub.
The workflow only holds a passphrase-free signing subkey in the `APT_SIGNING_KEY` repository secret.
`apt/build` verifies generated signatures against both the public key in the repository
and the one inside the listed keyring package.
Extending the subkey's expiry or rotating it requires the offline primary key:
export the updated public key into `packages/archive-keyring/`, bump `KEYRING_VERSION`,
release and list the new keyring package before the old subkey expires,
then update the `APT_SIGNING_KEY` secret.

## Another repository's packages

A downstream repository, such as a board design with its own SoC settings, core and software,
publishes its `.deb` files in its own public, immutable GitHub releases using unique `de25-nano-*` package names.
For example, a design named `tic` with its own SoC settings might publish
`de25-nano-hps-image-tic` alongside the base HPS image,
`de25-nano-core-tic`, its user-space software
and a metapackage `de25-nano-tic` pulling them all in with `sudo apt install de25-nano-tic`.
Its packages declare versioned dependencies on whatever base packages they require.
In particular, its HPS image, whose SPL must suit the base `u-boot.itb`,
specifies which versions of `de25-nano-u-boot` it works with.
To publish those packages in the archive, run `apt/add -R <repository> <tag>` here, then commit and push.
