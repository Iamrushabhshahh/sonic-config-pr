#!/usr/bin/env bash
# Download the SONiC-VS container image and load it into Docker (skips if already loaded).
set -euo pipefail

SONIC_BRANCH="${SONIC_BRANCH:-master}"   # e.g. master or 202511
IMG_FILE="${IMG_FILE:-/tmp/docker-sonic-vs.gz}"
URL="https://sonic-build.azurewebsites.net/api/sonic/artifacts?branchName=${SONIC_BRANCH}&platform=vs&target=target/docker-sonic-vs.gz"

if docker image inspect docker-sonic-vs:latest >/dev/null 2>&1; then
  echo "docker-sonic-vs:latest already loaded"
  exit 0
fi

if [ ! -s "$IMG_FILE" ]; then
  echo "Downloading SONiC-VS ($SONIC_BRANCH), about 240 MB..."
  curl -fL --retry 3 -o "$IMG_FILE" "$URL"
fi

echo "Loading image..."
docker load < "$IMG_FILE"
docker image inspect docker-sonic-vs:latest >/dev/null
echo "docker-sonic-vs:latest ready"
