#! /usr/bin/env bash

# Build the single backend image (API + compiled frontend) and push it to a
# registry the cluster nodes can pull from.
#
#   REGISTRY=ghcr.io/CharlesITdev ./k8s/build.sh
#
# The registry has to be reachable from the k3s nodes, not just from this
# machine, and docker login to it has to have happened already.

set -e
set -x

if [[ -z "${REGISTRY:-}" ]]; then
  echo "REGISTRY is not set. Example: REGISTRY=ghcr.io/CharlesITdev $0" >&2
  exit 1
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

tag="${TAG:-$(git rev-parse --short HEAD)}"
image="${REGISTRY}/opneco-backend:${tag}"

# Empty VITE_API_URL keeps the frontend on the same origin as the API, which is
# what the Ingress serves.
docker build \
  --file backend/Dockerfile \
  --build-arg VITE_API_URL= \
  --tag "$image" \
  .

docker push "$image"

echo
echo "Pushed ${image}"
echo
echo "After kubectl apply -k k8s/ and kubectl apply -f k8s/secrets.yaml, point the"
echo "deployment at it (both the app container and the migrations initContainer):"
echo
echo "  kubectl set image deployment/backend \\"
echo "    backend=${image} migrations=${image} \\"
echo "    -n helldivers"
