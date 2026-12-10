# SPDX-FileCopyrightText: © 2026 GES Automation Technology, Inc.
# SPDX-FileContributor: Andrew J. Moore
# SPDX-License-Identifier: 0BSD

# Shared by build.sh and publish.sh so both use the Dockerfile's release pin.
read_caddy_release() {
    CADDY_VERSION="$(sed -n 's/^ARG CADDY_RELEASE=//p' "$REPO_DIR/Dockerfile")"
    if ! printf '%s\n' "$CADDY_VERSION" | grep -Exq '[0-9]+\.[0-9]+\.[0-9]+' ||
        [ "$(printf '%s\n' "$CADDY_VERSION" | wc -l)" -ne 1 ]; then
        echo "Error: expected exactly one stable CADDY_RELEASE in Dockerfile." >&2
        return 1
    fi
}
