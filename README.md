# GES Caddy

Custom [Caddy](https://caddyserver.com/) builds used by GES Automation Technology.

This repository does **not** fork or vendor the Caddy source tree. Instead, it defines a repeatable build and publication workflow around upstream Caddy using `xcaddy` and the GES standard plugin set.

Docker Buildx compiles Caddy for each target platform and produces a reusable multi-platform container image and standalone binaries. GitHub Actions publishes successful builds from `main` when the build inputs change.

## Included modules

The current GES build includes:

- `github.com/caddy-dns/cloudflare`
- `github.com/WeidiDeng/caddy-cloudflare-ip`
- `github.com/fvbommel/caddy-combine-ip-ranges`
- `github.com/caddy-dns/route53`
- `github.com/porech/caddy-maxmind-geolocation`
- `github.com/caddyserver/ntlm-transport`

## Build model

All compilation happens inside Docker.

The build host does **not** need a native Go or `xcaddy` installation. Docker Buildx runs the official Caddy builder image on the host architecture and cross-compiles Caddy for the requested target OS and architecture.

The workflow produces two artifact classes:

- **image** — OCI/container image
- **binary** — standalone executable package

The scripts are the implementation layer. The Makefile is the normal front-end.

## Canonical release artifacts

A stable release produces:

```text
dist/
├── caddy-<VERSION>-linux-multiarch.oci.tar
├── caddy-<VERSION>-linux-amd64.tar.gz
├── caddy-<VERSION>-linux-arm64.tar.gz
└── caddy-<VERSION>-windows-amd64.zip
```

Archive contents are intentionally simple:

```text
Linux tar.gz:
  caddy

Windows zip:
  caddy.exe
```

The platform, architecture, and Caddy version are carried by the archive filename.

The published container image uses:

```text
ghcr.io/ges-automation/caddy:<VERSION>
ghcr.io/ges-automation/caddy:latest
```

Both `linux/amd64` and `linux/arm64` are contained in the same multi-platform image index.

## Stable version selection

The [Dockerfile](Dockerfile) pins the upstream Caddy release and all six Go modules. `CADDY_RELEASE` selects the Caddy source tag. `CADDY_BASE` selects the official builder and runtime minor-series tags so the build can pick up a Caddy patch release as soon as its source is available. Stable publication reads the source pin to select the local artifacts.

The build records the upstream commit for image metadata and checks the versions compiled into each binary. The Cloudflare IP module currently uses a Go pseudo-version because it has no tagged Go module release.

For example:

```text
Upstream release:  v2.11.9
Resolved commit:   0d98cae...
Artifact version:  2.11.9
```

## Dependency updates and CI

[Renovate](https://github.com/apps/renovate) checks the Caddy source and plugin versions through Go modules and tracks the official base images separately. It opens pull requests and enables GitHub auto-merge for Caddy, plugin, and base image updates. GitHub merges them after the required build check passes. Review GitHub Actions dependency updates manually.

Each successful run uploads a `caddy-artifacts` bundle with the multi-platform OCI image archive, all three standalone binary archives, and `SHA256SUMS`. The job also runs the Linux AMD64 binary and prints the installed modules. Download the bundle from **Artifacts** on the run summary. It is retained for seven days.

When the build inputs change on `main`, **Publish Caddy artifacts** verifies the downloaded checksums, pushes the exact OCI image to GHCR, and attaches the three standalone packages and their checksums to a GitHub Release. The release title uses the upstream version, for example `Caddy 2.11.9`. If that title is already in use, the workflow appends the short commit SHA. The release and versioned image use `r<workflow run number>` so a plugin update can ship separately from a Caddy update. The newest release also updates the GHCR `latest` tag. Pull requests and manually dispatched runs produce build artifacts only.

### GitHub setup

1. In **Settings → General**, enable **Allow auto-merge**. In **Settings → Rules → Rulesets**, require **Build and verify artifacts** on pull requests to `main`. When installing this workflow for the first time, wait for the setup pull request to pass that check before merging it.
2. In the existing Caddy package's **Package settings → Manage Actions access**, give `ges-automation/caddy` **Write** access if it is missing. The publish job authenticates with GitHub's temporary workflow token.
3. Install the [Mend Renovate GitHub App](https://github.com/apps/renovate) for the GES Automation organization. Under **Only select repositories**, choose `caddy`. If the app is already installed, add `caddy` to its existing repository access. An organization owner may need to approve the installation. The first Renovate update appears under **Pull requests** when an eligible update is available. The **Dependency Dashboard** is available when repository Issues are enabled.

## Development builds

Development builds accept an upstream Caddy:

- branch
- tag
- full 40-character commit SHA

Examples:

```bash
make image VERSION=master
make image VERSION=v2.11.4
make package VERSION=master
make package VERSION=master OS=linux ARCH=arm64
```

Development builds use the requested Caddy ref and the same plugin and base image settings as stable builds. The requested ref becomes the artifact version, normalized for safe Docker and filename use, with `-dev` appended.

Examples:

```text
caddy:master-dev
caddy:2.11.4-dev

caddy-master-dev-linux-amd64.tar.gz
caddy-master-dev-linux-arm64.tar.gz
caddy-master-dev-windows-amd64.zip
```

For a full SHA, the visible development identifier is shortened to seven characters.

Development image builds default to both:

```text
linux/amd64
linux/arm64
```

under one local multi-platform tag.

An individual architecture can be requested with `ARCH=`.

## Requirements

The build host requires:

- Git
- Docker Engine
- Docker Buildx
- `make`
- `tar`
- `zip`

Publication additionally requires:

- `skopeo` for GHCR image publication
- GitHub CLI (`gh`) for GitHub Release publication
- 1Password CLI (`op`) for credential retrieval and interactive sign-in when required

On Debian:

```bash
apt update
apt install -y git make tar zip skopeo gh
```

Docker and the 1Password CLI are installed separately.

## Authentication

Before publication, `publish.sh` verifies that the 1Password CLI is authenticated:

```bash
op whoami
```

If no active 1Password CLI session exists, the script starts an interactive sign-in:

```bash
eval "$(op signin)"
```

This matches the publication workflow used by the GES Dex build project.

### GitHub Container Registry

`GHCR_PAT_OP_REF` points to a **1Password item**, not to an individual field.

The item must contain:

```text
username
credential
```

Example:

```bash
export GHCR_PAT_OP_REF='op://Employee/GitHub - labbuild01 GHCR PAT'
```

The scripts internally read:

```text
<item>/username
<item>/credential
```

The credential must have the GitHub permissions required for GHCR publication.

### GitHub Releases

`GITHUB_PAT_OP_REF` may point to a separate 1Password item using the same field convention.

If it is not set, `GHCR_PAT_OP_REF` is reused.

Example:

```bash
export GITHUB_PAT_OP_REF='op://Employee/GitHub - labbuild01 Release PAT'
```

The token must have permission to create releases and upload release assets to this repository.

## Make workflow

The Makefile follows the standard repository action vocabulary. It exposes
only actions backed by a real Caddy workflow capability:

- `package` creates local distributable binary archives.
- `image` builds a local container image artifact.
- `image-push` publishes the canonical image to GHCR.
- `release` publishes canonical binary packages to GitHub Releases.

The project does not expose `build`, `test`, or `publish` targets because it
does not have distinct compile-only, test-suite, or local application-publish
operations. Packaging and image creation compile Caddy as part of producing
their respective local artifacts.

External publication is never part of the default target or a dependency of a
local target.

### Standalone binary packages

The safe default creates all canonical standalone binary packages locally:

```bash
make
# equivalent to: make package
```

Create selected packages:

```bash
make package OS=linux
make package OS=linux ARCH=amd64
make package OS=linux ARCH=arm64
make package OS=windows ARCH=amd64
```

### Container image

Build the canonical multi-platform OCI image archive locally:

```bash
make image
```

### Development artifacts

Set `VERSION` to an upstream Caddy branch, tag, or full commit SHA to create a
development artifact through the same standard local targets:

```bash
make package VERSION=master
make package VERSION=master OS=linux ARCH=arm64
make image VERSION=master
make image VERSION=master ARCH=arm64
```

### Manual publication

Push the already-built canonical image to GHCR:

```bash
make image-push
```

Publish all already-built canonical binary packages to GitHub Releases:

```bash
make release
```

Publish selected canonical packages:

```bash
make release OS=linux
make release OS=linux ARCH=arm64
make release OS=windows ARCH=amd64
```

`image-push` and `release` never rebuild artifacts. They reject `VERSION`
because development artifacts are local-only.

### Help

```bash
make help
```

### Clean local artifacts and build cache

```bash
make clean
```

This removes:

- the local `dist/` directory
- local development images matching `caddy:*-dev`
- local images matching `ghcr.io/ges-automation/caddy:*`
- the full Docker Buildx build cache via:

```bash
docker buildx prune --all --force
```

Upstream base images such as `caddy:<VERSION>` and `caddy:<VERSION>-builder` are intentionally left alone.

## Direct script usage

The shell scripts may also be used directly without Make.

### Build image

Stable:

```bash
./scripts/build.sh --target image
```

Development:

```bash
./scripts/build.sh \
  --target image \
  --dev \
  --version master
```

Development, single architecture:

```bash
./scripts/build.sh \
  --target image \
  --dev \
  --version master \
  --arch arm64
```

### Build binaries

All canonical binaries:

```bash
./scripts/build.sh --target binary
```

Specific platform:

```bash
./scripts/build.sh \
  --target binary \
  --os linux \
  --arch amd64
```

Development:

```bash
./scripts/build.sh \
  --target binary \
  --dev \
  --version master \
  --os windows \
  --arch amd64
```

### Publish image

```bash
./scripts/publish.sh --target image
```

### Publish binaries

All canonical binaries:

```bash
./scripts/publish.sh --target binary
```

Specific platform:

```bash
./scripts/publish.sh \
  --target binary \
  --os linux \
  --arch arm64
```

## Manual publication safeguards

Stable publication requires a clean Git working tree.

Before publishing, the script fetches the current `origin` refs.

If the current commit is not contained in `origin/main`, publication displays a notice and requires an explicit confirmation.

For **new GitHub Releases**, the current commit must also exist on at least one fetched `origin` branch or tag. This is a hard requirement because GitHub cannot create a release targeting a commit that has not been pushed.

Existing GitHub Releases may have matching binary assets replaced after the normal publication warning.

This supports intentionally republishing the same upstream Caddy version when the GES plugin set changes.

## Manual GHCR publication

Container publication uses the already-built OCI archive.

The image is **not rebuilt** during publication.

`skopeo copy --all` copies the complete OCI index to:

```text
ghcr.io/ges-automation/caddy:<VERSION>
```

The exact same image is then promoted to:

```text
ghcr.io/ges-automation/caddy:latest
```

The publication script verifies that both tags resolve to the same top-level manifest digest.

## Manual GitHub Release publication

Standalone binary packages are published to:

```text
v<VERSION>
```

For example:

```text
v2.11.4
```

A canonical release contains:

```text
caddy-2.11.4-linux-amd64.tar.gz
caddy-2.11.4-linux-arm64.tar.gz
caddy-2.11.4-windows-amd64.zip
```

If the release already exists, matching assets are replaced rather than creating another release.

## Build cache

The Dockerfile cross-compiles Caddy using:

```text
CGO_ENABLED=0
GOOS=<target OS>
GOARCH=<target architecture>
```

The builder itself runs on the build host architecture.

This allows Linux ARM64 and Windows AMD64 artifacts to be produced from an AMD64 Linux build host without a native Go installation or target-platform build machine.

BuildKit can reuse compilation layers between stable binary and image builds for the same target platform.

## Repository layout

```text
.
├── .github/
│   ├── renovate.json
│   └── workflows/build.yml
├── Dockerfile
├── Makefile
├── README.md
├── LICENSE
├── .gitignore
└── scripts/
    ├── build.sh
    ├── caddy-release.sh
    ├── publish-ci.sh
    └── publish.sh
```

## License

The build definitions and supporting scripts in this repository are licensed under the terms in [LICENSE](LICENSE).

Caddy and all included third-party modules remain subject to their respective upstream licenses.
