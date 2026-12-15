#!/usr/bin/env bash
set -euo pipefail

# Waits until the image HEALTHCHECK reports the container as healthy, which is
# after the entrypoint finished and the storefront responds.

container="$1"
timeout="${2:-600}"
deadline=$((SECONDS + timeout))

while (( SECONDS < deadline )); do
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} {{.State.Status}}' "${container}")"

    case "${status}" in
        "healthy running")
            echo "${container} is healthy after ${SECONDS}s."
            exit 0
            ;;
        "none "*)
            echo "${container} has no HEALTHCHECK."
            exit 1
            ;;
        *" exited"|*" dead")
            echo "${container} stopped before it became healthy."
            docker logs --tail 50 "${container}"
            exit 1
            ;;
    esac

    sleep 2
done

echo "${container} did not become healthy within ${timeout}s (status: ${status})."
docker inspect -f '{{json .State.Health.Log}}' "${container}"
exit 1
