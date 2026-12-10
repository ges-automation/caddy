# GES Caddy

<!-- Temporary docs-only check. -->

Custom [Caddy](https://caddyserver.com/) builds used by GES Automation Technology. Docker Buildx uses [xcaddy](https://github.com/caddyserver/xcaddy) to compile a pinned Caddy release with six plugins.

## Downloads

- [GitHub Releases](https://github.com/ges-automation/caddy/releases) provides standalone Linux AMD64, Linux ARM64, and Windows AMD64 archives.
- [GitHub Container Registry](https://github.com/ges-automation/caddy/pkgs/container/caddy) provides one image for Linux AMD64 and ARM64.

```sh
docker pull ghcr.io/ges-automation/caddy:latest
docker pull ghcr.io/ges-automation/caddy:2.11.9-47670c5
```

Git and GHCR use the same tag, `<caddy-version>-<7-character-source-sha>`. For example, the tag `2.11.9-47670c5` identifies this repository's commit `47670c5`, and the release title is **Caddy 2.11.9 (47670c5)**. A plugin update can produce a new build of the same upstream Caddy version.

## Automatic updates

The [Dockerfile](Dockerfile) pins the Caddy source release and these Go modules:

- `github.com/caddy-dns/cloudflare`
- `github.com/WeidiDeng/caddy-cloudflare-ip`
- `github.com/fvbommel/caddy-combine-ip-ranges`
- `github.com/caddy-dns/route53`
- `github.com/porech/caddy-maxmind-geolocation`
- `github.com/caddyserver/ntlm-transport`

`CADDY_BASE` separately selects the official builder and runtime image series. The build checks the Caddy and plugin versions compiled into each binary.

[Renovate](https://github.com/apps/renovate) opens dependency update PRs. Caddy, plugin, and base image updates merge automatically after **Build and verify artifacts** passes. Review GitHub Actions dependency updates manually.

[GitHub Actions](.github/workflows/build.yml) completes the required check without compiling when a PR changes only `README.md` or `LICENSE`. Other PRs and manually dispatched runs build all artifacts, smoke-test the Linux AMD64 binary, and upload a `caddy-artifacts` bundle with checksums for seven days. Successful builds triggered by changes to build inputs on `main` also publish the three binary archives and their checksums to GitHub Releases and the multi-platform image to GHCR. The newest release updates `latest`.

For a fresh setup, install the Renovate GitHub App for this repository, enable **Allow auto-merge** in repository settings, and require **Build and verify artifacts** on PRs to `main`. In the Caddy package's **Manage Actions access** settings, grant this repository **Write** access. The publish job uses GitHub's temporary workflow token.

## Local builds

Use a Bash-compatible environment with Git, Docker Engine and Buildx, GNU Make, `tar`, `zip`, and `sha256sum`. Docker handles compilation and cross-compilation, including the Windows binary.

```sh
make package                         # also the default target
make package OS=linux ARCH=arm64      # build one platform
make image                           # build the multi-platform OCI archive
```

Stable builds use the Dockerfile pin and require a clean checkout. Outputs go to `dist/`:

| Output | File |
| --- | --- |
| Linux AMD64 executable | `caddy-<version>-linux-amd64.tar.gz` |
| Linux ARM64 executable | `caddy-<version>-linux-arm64.tar.gz` |
| Windows AMD64 executable | `caddy-<version>-windows-amd64.zip` |
| Linux AMD64 and ARM64 OCI image | `caddy-<version>-linux-multiarch.oci.tar` |

For local development, set `VERSION` to an upstream Caddy branch, tag, or full commit SHA. Development artifacts use a `-dev` suffix. A development image is loaded into Docker's local image store.

```sh
make package VERSION=master OS=linux ARCH=amd64
make image VERSION=master ARCH=arm64
```

Run `make help` for available targets. `make clean` removes `dist/` and local Caddy build images and prunes the full Docker Buildx cache.

## Manual fallback

Use a clean checkout of the commit you intend to publish. Build the artifacts locally or extract the Actions bundle from that commit into `dist/`. The files in `dist/.build/` tie each archive to its source commit and checksum. Rebuild older archives that lack this metadata.

```sh
make package image

# Publish the multi-platform image.
skopeo login ghcr.io
make image-push

# Publish the standalone binaries.
gh auth login
make release
```

For GHCR, use a GitHub personal access token (classic) with `write:packages` as the Skopeo password. Your GitHub account needs write access to the package. For GitHub Releases, sign in with an account that can create releases in this repository. See [GitHub's registry authentication instructions](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry#authenticating-to-the-container-registry) and [GitHub CLI sign-in](https://cli.github.com/manual/gh_auth_login).

The publish targets reuse the existing artifacts and use the same tag as Actions. The current `origin/main` commit can update `latest`. For a binary-only repair, you can select packages with `make release OS=linux` or `make release OS=windows ARCH=amd64`. Existing versioned image digests and release assets are preserved.
