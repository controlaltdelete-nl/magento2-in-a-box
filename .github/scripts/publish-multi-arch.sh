#!/usr/bin/env bash
# Usage: publish-multi-arch.sh <image> <source-tag> <target-tag>...
# Combines <image>:<source-tag>-amd64 and <image>:<source-tag>-arm64 into one
# multi-arch manifest and publishes it under every <target-tag>.
set -euo pipefail

readonly ARCHITECTURES=(amd64 arm64)

image="$1"
source_tag="$2"
shift 2

if [ "$#" -eq 0 ]; then
    echo "No target tags given" >&2
    exit 1
fi

target_arguments=()
for tag in "$@"; do
    target_arguments+=(-t "${image}:${tag}")
done

source_images=()
for arch in "${ARCHITECTURES[@]}"; do
    source_images+=("${image}:${source_tag}-${arch}")
done

create_manifest() {
    for attempt in 1 2 3; do
        if docker buildx imagetools create "${target_arguments[@]}" "${source_images[@]}"; then
            return 0
        fi

        echo "Creating the multi-arch manifest failed (attempt ${attempt}/3), retrying in 15 seconds..."
        sleep 15
    done

    return 1
}

verify_platforms() {
    local platforms
    platforms=$(docker buildx imagetools inspect "${image}:$1" --format '{{range .Manifest.Manifests}}{{.Platform.OS}}/{{.Platform.Architecture}} {{end}}')

    for arch in "${ARCHITECTURES[@]}"; do
        if [[ " ${platforms} " != *" linux/${arch} "* ]]; then
            echo "${image}:$1 is missing linux/${arch} (found: ${platforms})" >&2
            return 1
        fi
    done

    echo "${image}:$1 -> ${platforms}"
}

create_manifest

for tag in "$@"; do
    verify_platforms "${tag}"
done
