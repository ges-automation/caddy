#!/usr/bin/env bash
# SPDX-FileCopyrightText: © 2026 GES Automation Technology, Inc.
# SPDX-FileContributor: Andrew J. Moore
# SPDX-License-Identifier: 0BSD

set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd)"
. "$REPO_DIR/scripts/caddy-release.sh"
repo=ges-automation/caddy
image="ghcr.io/$repo"

usage() {
    cat <<'EOF'
Usage:
  ./scripts/publish.sh --target image
  ./scripts/publish.sh --target binary [--os linux|windows [--arch amd64|arm64]]

Publish stable artifacts already built by make image or make package.
Authenticate with skopeo login ghcr.io for images or gh auth login for releases.
EOF
}

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

verify_artifact() {
    local artifact="$1" recorded_commit recorded_digest digest
    local metadata=".build/$artifact"
    if [[ ! -f "$artifact" || ! -f "$metadata" ]] ||
        ! read -r recorded_commit recorded_digest < "$metadata" ||
        [[ "$recorded_commit" != "$commit" ]]; then
        fail "$artifact needs to be rebuilt at $commit before publishing."
    fi
    digest="$(sha256sum < "$artifact")"
    [[ "${digest%% *}" == "$recorded_digest" ]] ||
        fail "$artifact has changed since it was built. Rebuild it before publishing."
}

publish_image() {
    local archive="caddy-$CADDY_VERSION-linux-multiarch.oci.tar"
    local source="oci-archive:$archive"
    local destination="docker://$image:$CADDY_RELEASE_TAG"
    local digest actual

    verify_artifact "$archive"
    digest="$(skopeo inspect --raw "$source" | skopeo manifest-digest /dev/stdin)"
    if skopeo inspect --raw "$destination" > "$work_dir/manifest" 2> "$work_dir/inspect-error"; then
        actual="$(skopeo manifest-digest "$work_dir/manifest")"
    elif grep -Eqi 'manifest unknown|name unknown' "$work_dir/inspect-error"; then
        skopeo copy --all --preserve-digests --retry-times 3 \
            --digestfile "$work_dir/image-digest" "$source" "$destination"
        actual="$(cat "$work_dir/image-digest")"
    else
        cat "$work_dir/inspect-error" >&2
        exit 1
    fi
    [[ "$actual" == "$digest" ]] ||
        fail "$image:$CADDY_RELEASE_TAG has a different digest. The versioned tag must be preserved."

    if [[ "$latest" == true ]]; then
        skopeo copy --all --preserve-digests --retry-times 3 \
            --digestfile "$work_dir/latest-digest" "$source" "docker://$image:latest"
        [[ "$(cat "$work_dir/latest-digest")" == "$digest" ]] ||
            fail "$image:latest has a different digest from $CADDY_RELEASE_TAG."
        printf 'Published %s:latest (%s)\n' "$image" "$digest"
    fi
    printf 'Published %s:%s (%s)\n' "$image" "$CADDY_RELEASE_TAG" "$digest"
}

publish_binaries() {
    local artifact draft refs tagged_commit assets existing_digest digest
    local -a missing=()

    for artifact in "${packages[@]}"; do
        verify_artifact "$artifact"
    done
    # Inspect both the direct ref and the peeled ref for annotated tags.
    refs="$(git ls-remote --tags origin "refs/tags/$CADDY_RELEASE_TAG" "refs/tags/$CADDY_RELEASE_TAG^{}")"
    tagged_commit="$(awk '/\^\{\}$/ { peeled = $1 } NR == 1 { direct = $1 }
        END { print (peeled ? peeled : direct) }' <<< "$refs")"
    [[ -z "$tagged_commit" || "$tagged_commit" == "$commit" ]] ||
        fail "Git tag $CADDY_RELEASE_TAG already points to a different commit."

    if draft="$(gh release view "$CADDY_RELEASE_TAG" --repo "$repo" --json isDraft --jq .isDraft \
        2> "$work_dir/release-error")"; then
        [[ "$draft" == false ]] || fail "Release $CADDY_RELEASE_TAG is still a draft."
        [[ "$tagged_commit" == "$commit" ]] || fail "Could not verify the tag for release $CADDY_RELEASE_TAG."
        assets="$(gh api "repos/$repo/releases/tags/$CADDY_RELEASE_TAG" \
            --jq '.assets[] | [.name, (.digest // "unknown")] | @tsv')"
        for artifact in "${packages[@]}"; do
            existing_digest="$(awk -F '\t' -v name="$artifact" '$1 == name { print $2 }' <<< "$assets")"
            if [[ -z "$existing_digest" ]]; then
                missing+=("$artifact")
            else
                digest="$(sha256sum < "$artifact")"
                [[ "$existing_digest" == "sha256:${digest%% *}" ]] ||
                    fail "$artifact differs from the existing release asset or its digest is unavailable."
            fi
        done
        if (( ${#missing[@]} > 0 )); then
            gh release upload "$CADDY_RELEASE_TAG" "${missing[@]}" --repo "$repo"
        fi
    elif grep -Fxq 'release not found' "$work_dir/release-error"; then
        gh release create "$CADDY_RELEASE_TAG" "${packages[@]}" --repo "$repo" \
            --target "$commit" --title "Caddy $CADDY_VERSION ($CADDY_SHORT_COMMIT)" \
            --notes "Custom Caddy $CADDY_VERSION build from $commit." --latest="$latest"
    else
        cat "$work_dir/release-error" >&2
        exit 1
    fi
    printf 'Published GitHub Release %s\n' "$CADDY_RELEASE_TAG"
}

target=
os=
arch=
while (( $# > 0 )); do
    case "$1" in
        --target|--os|--arch)
            (( $# >= 2 )) && [[ -n "$2" ]] || fail "$1 requires a value."
            case "$1" in
                --target) target="$2" ;;
                --os) os="$2" ;;
                --arch) arch="$2" ;;
            esac
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        *) fail "Unknown argument: $1" ;;
    esac
done

read_caddy_release
case "$target" in
    image)
        [[ -z "$os$arch" ]] || fail "--os and --arch are only valid for binary packages."
        command -v skopeo >/dev/null || fail "Install Skopeo to publish images."
        ;;
    binary)
        case "$os/$arch" in
            /) platforms=(linux-amd64 linux-arm64 windows-amd64) ;;
            linux/) platforms=(linux-amd64 linux-arm64) ;;
            linux/amd64|linux/arm64) platforms=("linux-$arch") ;;
            windows/|windows/amd64) platforms=(windows-amd64) ;;
            *) fail "Unsupported binary selection: OS=$os ARCH=$arch." ;;
        esac
        packages=()
        for platform in "${platforms[@]}"; do
            extension=tar.gz
            [[ "$platform" != windows-amd64 ]] || extension=zip
            packages+=("caddy-$CADDY_VERSION-$platform.$extension")
        done
        command -v gh >/dev/null || fail "Install GitHub CLI to publish releases."
        ;;
    *) usage >&2; fail "Choose --target image or --target binary." ;;
esac

cd "$REPO_DIR"
commit="$(git rev-parse HEAD)"
status="$(git status --porcelain)"
[[ -z "$status" ]] || fail "Publication requires a clean Git working tree."
set_caddy_release_tag "$commit"

git fetch --quiet origin '+refs/heads/main:refs/remotes/origin/main'
main_commit="$(git rev-parse refs/remotes/origin/main)"
latest=false
if [[ "$commit" == "$main_commit" ]]; then
    latest=true
elif ! git merge-base --is-ancestor "$commit" "$main_commit"; then
    printf 'Commit %s is outside origin/main. Publish %s anyway? [y/N] ' "$commit" "$CADDY_RELEASE_TAG"
    read -r answer
    [[ "$answer" =~ ^([Yy]|[Yy][Ee][Ss])$ ]] || fail "Publication cancelled."
fi

command -v sha256sum >/dev/null || fail "Install sha256sum to verify local artifacts."
[[ -d dist ]] || fail "Build the stable artifacts before publishing."
cd dist
work_dir="$(mktemp -d)"
trap 'rm -rf -- "$work_dir"' EXIT
case "$target" in
    image) publish_image ;;
    binary) publish_binaries ;;
esac
