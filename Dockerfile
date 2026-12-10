# syntax=docker/dockerfile:1
# SPDX-FileCopyrightText: © 2026 GES Automation Technology, Inc.
# SPDX-FileContributor: Andrew J. Moore
# SPDX-License-Identifier: 0BSD
#
# ------------------------------------------------------------------------------------------
# File:        Dockerfile
# Revision:    r2
# Modified:    2026-12-10
# Author:      Andrew J. Moore
# License:     BSD Zero Clause License (0BSD)
# Source:      https://github.com/ges-automation/caddy
# Description: Cross-compiles Caddy with the GES module set and defines standalone-binary
#              and Linux container-image output stages for Docker Buildx.
# ------------------------------------------------------------------------------------------
#
# CADDY_RELEASE selects the upstream source tag. CADDY_BASE selects the
# official builder and runtime minor-series tags. CADDY_REF overrides the
# source for local development builds.
#
# Build variables:
#   - TARGETOS / TARGETARCH are supplied automatically by Docker Buildx.
#
# The build stage always runs on BUILDPLATFORM, allowing Go/xcaddy to
# cross-compile without executing the target-architecture binary.

ARG CADDY_RELEASE=2.11.9
ARG CADDY_BASE=2.11

# -----------------------------------------------------------------------------
# Cross-compilation stage
# -----------------------------------------------------------------------------

FROM --platform=$BUILDPLATFORM caddy:${CADDY_BASE}-builder AS builder

ARG CADDY_RELEASE
ARG CADDY_REF
ARG TARGETOS
ARG TARGETARCH

RUN <<'EOF'
set -efu
plugins='
github.com/caddy-dns/cloudflare@v0.2.4
github.com/WeidiDeng/caddy-cloudflare-ip@v0.0.0-20231130002422-f53b62aa13cb
github.com/fvbommel/caddy-combine-ip-ranges@v0.0.1
github.com/caddy-dns/route53@v1.6.3
github.com/porech/caddy-maxmind-geolocation@v1.0.3
github.com/caddyserver/ntlm-transport@v0.1.2
'

set --
for plugin in $plugins; do
    set -- "$@" --with "$plugin"
done

mkdir -p /out
CGO_ENABLED=0 GOOS="$TARGETOS" GOARCH="$TARGETARCH" \
    xcaddy build "${CADDY_REF:-v$CADDY_RELEASE}" --output /out/caddy "$@"

# Go can select a higher version to satisfy a plugin's own requirements.
build_info="$(go version -m /out/caddy)"
printf '%s\n' "$build_info"
expected="$plugins"
if [ -z "${CADDY_REF:-}" ]; then
    expected="github.com/caddyserver/caddy/v2@v$CADDY_RELEASE $expected"
fi
for module in $expected; do
    path="${module%@*}"
    version="${module##*@}"
    if ! printf '%s\n' "$build_info" | awk -v path="$path" -v version="$version" '
        $1 == "dep" && $2 == path && $3 == version { found = 1 }
        END { exit !found }
    '; then
        echo "Error: the compiled binary does not contain $module." >&2
        exit 1
    fi
done
EOF

# -----------------------------------------------------------------------------
# Binary artifact target
#
# Used by build scripts to export a cross-compiled standalone Caddy binary.
# For Windows builds, the build script renames the exported file to caddy.exe.
# -----------------------------------------------------------------------------

FROM scratch AS binary

COPY --from=builder /out/caddy /caddy

# -----------------------------------------------------------------------------
# Linux container image target
#
# Buildx automatically selects the runtime image matching TARGETPLATFORM.
# The Caddy binary itself was cross-compiled natively in the builder stage.
# No target-architecture RUN instructions are used, so QEMU is not required.
# -----------------------------------------------------------------------------

FROM caddy:${CADDY_BASE} AS image

COPY --from=builder /out/caddy /usr/bin/caddy
