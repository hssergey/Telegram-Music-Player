#!/usr/bin/env bash
# Builds libtdjson.so for Linux inside Docker and copies it to linux/tdlib/.
#
# Requirements: Docker, ~15 GB free disk space, a few minutes of CPU time.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="tgmusic-build:1"
# Pinned TDLib revision for reproducible builds. Update it if you need a newer
# Telegram API (and check td_api.tl for changed method signatures).
TDLIB_REV="${TDLIB_REV:-d18edaa2992e9caf2968d44b5fb8bec52ebd1e66}"

echo "==> Building build image $IMAGE"
docker build -t "$IMAGE" -f "$ROOT/docker/Dockerfile.linux" "$ROOT/docker"

mkdir -p "$ROOT/linux/tdlib"

echo "==> Building TDLib $TDLIB_REV (this takes a while)"
docker run --rm \
  -v "$ROOT/linux/tdlib:/out" \
  -e TDLIB_REV="$TDLIB_REV" \
  "$IMAGE" bash -lc '
    set -euo pipefail
    rm -rf /src/td /src/build
    mkdir -p /src/td
    cd /src/td
    git init -q
    git remote add origin https://github.com/tdlib/td.git
    git fetch -q --depth 1 origin "$TDLIB_REV"
    git checkout -q FETCH_HEAD

    cmake -S /src/td -B /src/build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DTD_ENABLE_JAVA=OFF \
      -DTD_ENABLE_LTO=OFF \
      -DCMAKE_C_COMPILER=clang \
      -DCMAKE_CXX_COMPILER=clang++

    cmake --build /src/build --target tdjson -j8
    cp /src/build/libtdjson.so /out/libtdjson.so
    strip --strip-unneeded /out/libtdjson.so || true
  '

echo "==> Done:"
ls -lh "$ROOT/linux/tdlib"
