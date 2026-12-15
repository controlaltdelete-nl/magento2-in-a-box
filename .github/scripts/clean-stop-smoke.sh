#!/usr/bin/env bash
set -euo pipefail

# Guards the SIGTERM handling in entrypoint.sh: docker stop has to shut MySQL
# down cleanly and exit 0 instead of being killed when the grace period ends.

container="$1"
start=${SECONDS}

docker stop --time 60 "${container}" > /dev/null

duration=$((SECONDS - start))
exit_code="$(docker inspect -f '{{.State.ExitCode}}' "${container}")"
echo "docker stop took ${duration}s, exit code ${exit_code}."

if [[ "${exit_code}" != "0" ]]; then
    echo "The container did not stop cleanly, it was probably killed after the grace period."
    docker logs --tail 30 "${container}"
    exit 1
fi

if ! docker cp "${container}:/var/log/mysql/error.log" - | tar -xO | tail -n 3 | grep -q "Shutdown complete"; then
    echo "MySQL did not log a clean shutdown."
    exit 1
fi

echo "MySQL shut down cleanly."
