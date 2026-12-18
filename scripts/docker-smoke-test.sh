#!/usr/bin/env bash
# Builds the production image, starts it and checks that it serves the API.
set -euo pipefail

image="${IMAGE:-dxe-geojson:smoke-test}"
container="dxe-geojson-smoke-test"
host_port="${HOST_PORT:-3000}"
base_url="http://localhost:${host_port}"

cleanup() {
  docker rm -f "$container" >/dev/null 2>&1 || true
}
trap cleanup EXIT

fail() {
  echo "FAIL: $1" >&2
  docker logs "$container" >&2 || true
  exit 1
}

cd "$(dirname "$0")/.."
docker build -t "$image" .

cleanup
docker run -d --name "$container" -p "${host_port}:3000" "$image" >/dev/null

echo "Waiting for the container to be healthy..."
for attempt in $(seq 1 30); do
  status="$(docker inspect -f '{{.State.Health.Status}}' "$container")"
  if [ "$status" = "healthy" ]; then
    break
  fi
  if [ "$(docker inspect -f '{{.State.Running}}' "$container")" != "true" ]; then
    fail "container exited"
  fi
  sleep 2
done
if [ "$status" != "healthy" ]; then
  fail "container is $status after 60 s"
fi

node_version="$(docker exec "$container" node --version)"
if [[ "$node_version" != v22.* ]]; then
  fail "expected Node 22, got $node_version"
fi
echo "OK: Node $node_version"

if [ "$(docker exec "$container" id -u)" = "0" ]; then
  fail "the app runs as root"
fi
echo "OK: runs as a non-root user"

# The NARD route falls back to the snapshot bundled at build time when
# thenard.org is unreachable, so it answers with features either way.
nard_body="$(curl --silent --show-error --fail --max-time 30 "$base_url/api/nard")" || fail "/api/nard did not answer 200"
if [[ "$nard_body" != '[{"type":"Feature","geometry":{"type":"Point","coordinates":'* ]]; then
  fail "/api/nard did not return GeoJSON features"
fi
echo "OK: /api/nard returns GeoJSON features"

not_found_status="$(curl --silent --output /dev/null --write-out '%{http_code}' "$base_url/does-not-exist")"
if [ "$not_found_status" != "404" ]; then
  fail "expected 404 for an unknown path, got $not_found_status"
fi
echo "OK: unknown paths return 404"

echo "Smoke test passed."
