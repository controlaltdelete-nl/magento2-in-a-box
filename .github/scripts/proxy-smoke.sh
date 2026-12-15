#!/usr/bin/env bash
set -euo pipefail

# Runs the image behind a TLS-terminating proxy, the way Traefik, Caddy or the
# DDEV router front it: URL is https, the container itself serves plain HTTP and
# Magento relies on X-Forwarded-Proto. A regression shows up as a redirect loop
# or as http:// links on an https page.

image="$1"
host="magento-proxy.test"
port="${PROXY_SMOKE_PORT:-8443}"
base_url="https://${host}:${port}"
network=proxy-smoke
magento=proxy-smoke-magento
caddy=proxy-smoke-caddy
workdir="$(mktemp -d)"

cleanup() {
    local exit_code=$?
    if (( exit_code != 0 )); then
        docker logs --tail 50 "${magento}" || true
        docker logs --tail 20 "${caddy}" || true
    fi
    docker rm -f "${caddy}" "${magento}" > /dev/null 2>&1 || true
    docker network rm "${network}" > /dev/null 2>&1 || true
    rm -rf "${workdir}"
}
trap cleanup EXIT

printf '%s {\n\ttls internal\n\treverse_proxy %s:80\n}\n' "${host}" "${magento}" > "${workdir}/Caddyfile"

docker network create "${network}" > /dev/null
docker run --detach --name "${magento}" --network "${network}" -e URL="${base_url}/" "${image}" > /dev/null
docker run --detach --name "${caddy}" --network "${network}" -p "${port}:443" \
    -v "${workdir}/Caddyfile:/etc/caddy/Caddyfile:ro" caddy:2-alpine > /dev/null

"$(dirname "$0")/wait-for-healthy.sh" "${magento}"

assert_https_page() {
    local path="$1"
    local expected="$2"
    local result

    if ! result="$(curl --silent --show-error --insecure --location --max-redirs 5 \
        --resolve "${host}:${port}:127.0.0.1" \
        --output "${workdir}/body" --write-out '%{http_code} %{url_effective}' \
        "${base_url}${path}")"; then
        echo "Requesting ${path} failed, a redirect loop ends here too."
        exit 1
    fi

    echo "${path} -> ${result}"

    if [[ "${result}" != "200 ${base_url}/"* ]]; then
        echo "Expected ${path} to end on a 200 over https."
        exit 1
    fi

    if ! grep -qF "${expected}" "${workdir}/body"; then
        echo "${path} does not contain ${expected}."
        exit 1
    fi

    if grep -qF "http://${host}" "${workdir}/body"; then
        echo "${path} links to http://${host}, so the forwarded protocol was ignored."
        exit 1
    fi
}

assert_https_page / "</html>"
assert_https_page /admin 'name="login[username]"'

echo "The storefront and admin load over https behind a TLS-terminating proxy."
