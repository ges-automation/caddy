#!/usr/bin/env bash
# SPDX-FileCopyrightText: © 2026 GES Automation Technology, Inc.
# SPDX-FileContributor: Andrew J. Moore
# SPDX-License-Identifier: 0BSD

# Publish the artifacts already verified by the main-branch workflow.
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO_DIR/scripts/caddy-release.sh"
read_caddy_release

repo="${GITHUB_REPOSITORY:?}"
set_caddy_release_tag "${GITHUB_SHA:?}"
tag="$CADDY_RELEASE_TAG"
image="ghcr.io/${repo,,}"
versioned_image="docker://$image:$tag"
archive="caddy-$CADDY_VERSION-linux-multiarch.oci.tar"
packages=(
    "caddy-$CADDY_VERSION-linux-amd64.tar.gz"
    "caddy-$CADDY_VERSION-linux-arm64.tar.gz"
    "caddy-$CADDY_VERSION-windows-amd64.zip"
)
work_dir="$(mktemp -d)"
trap 'rm -rf -- "$work_dir"' EXIT
auth_file="$work_dir/registry.json"

cd "$REPO_DIR/dist"
sha256sum --check --strict SHA256SUMS
sha256sum "${packages[@]}" > "$work_dir/SHA256SUMS"

expected_digest="$(skopeo inspect --raw "oci-archive:$archive" | skopeo manifest-digest /dev/stdin)"
notes="$(printf 'Custom Caddy %s build from %s. Container: `%s:%s` (`%s`).' \
    "$CADDY_VERSION" "$GITHUB_SHA" "$image" "$tag" "$expected_digest")"
if release="$(gh release view "$tag" --repo "$repo" --json isDraft,targetCommitish)"; then
    if [ "$(jq -r '.targetCommitish' <<< "$release")" != "$GITHUB_SHA" ]; then
        echo "Release $tag already targets another commit." >&2
        exit 1
    fi
    draft="$(jq -r '.isDraft' <<< "$release")"
    if [ "$draft" = true ]; then
        gh release upload "$tag" "${packages[@]}" "$work_dir/SHA256SUMS" --repo "$repo" --clobber
    fi
else
    gh release create "$tag" "${packages[@]}" "$work_dir/SHA256SUMS" --repo "$repo" \
        --target "$GITHUB_SHA" --draft --title "Caddy $CADDY_VERSION ($CADDY_SHORT_COMMIT)" --notes "$notes"
    draft=true
fi

printf '%s\n' "${GH_TOKEN:?}" | skopeo login --authfile "$auth_file" \
    --username "${GITHUB_ACTOR:?}" --password-stdin ghcr.io

if skopeo inspect --raw --authfile "$auth_file" "$versioned_image" \
    > "$work_dir/remote-manifest" 2> "$work_dir/inspect-error"; then
    actual_digest="$(skopeo manifest-digest "$work_dir/remote-manifest")"
elif [ "$draft" = true ] && grep -Eqi 'manifest unknown|name unknown|not found' "$work_dir/inspect-error"; then
    skopeo copy --all --preserve-digests --retry-times 3 --authfile "$auth_file" \
        --digestfile "$work_dir/image-digest" "oci-archive:$archive" "$versioned_image"
    actual_digest="$(cat "$work_dir/image-digest")"
else
    cat "$work_dir/inspect-error" >&2
    exit 1
fi
if [ "$actual_digest" != "$expected_digest" ]; then
    echo "Image $image:$tag does not match the build's digest. Refusing to replace it." >&2
    exit 1
fi

# An older workflow rerun can publish its version without moving latest back.
promote=true
if latest_tag="$(gh release view --repo "$repo" --json tagName --jq .tagName 2> "$work_dir/latest-error")"; then
    relation="$(gh api "repos/$repo/compare/$GITHUB_SHA...$latest_tag" --jq .status)"
    case "$relation" in
        identical|behind) ;;
        ahead|diverged) promote=false ;;
        *)
            echo "Could not determine the release order for $tag and $latest_tag." >&2
            exit 1
            ;;
    esac
elif ! grep -Fxq 'release not found' "$work_dir/latest-error"; then
    cat "$work_dir/latest-error" >&2
    exit 1
fi
if [ "$promote" = true ]; then
    # Publish from the verified archive in case the registry has not indexed the new digest yet.
    skopeo copy --all --preserve-digests --retry-times 3 --authfile "$auth_file" \
        --digestfile "$work_dir/latest-digest" "oci-archive:$archive" "docker://$image:latest"
    if [ "$(cat "$work_dir/latest-digest")" != "$actual_digest" ]; then
        echo "The latest image tag does not match $tag." >&2
        exit 1
    fi
fi
if [ "$draft" = true ]; then
    gh release edit "$tag" --repo "$repo" --draft=false --latest="$promote"
fi
