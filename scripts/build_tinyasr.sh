#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

COMMIT="39021c5372df3d311c9968583c60331e03ab097b"
SRC="${TMPDIR:-/tmp}/ruspher-tinyasr-src"
export PATH="$HOME/.cargo/bin:$PATH"

if ! command -v cargo >/dev/null 2>&1; then
  echo "cargo not found. Install Rust first: https://rustup.rs" >&2
  exit 1
fi

if [[ ! -d "${SRC}/.git" ]]; then
  echo "==> cloning tinyasr @ ${COMMIT} (sparse: src, include)"
  git clone --filter=blob:none --no-checkout https://github.com/dkaraush/tinyasr.git "${SRC}"
  git -C "${SRC}" sparse-checkout init --cone
  git -C "${SRC}" sparse-checkout set src include Cargo.toml LICENSE
fi

git -C "${SRC}" fetch --depth 1 origin "${COMMIT}"
git -C "${SRC}" checkout "${COMMIT}"

rustup target add aarch64-apple-darwin >/dev/null 2>&1 || true

echo "==> building libtinyasr.a (macOS arm64)"
(cd "${SRC}" && cargo build --release --features c-api --target aarch64-apple-darwin)

LIB="${SRC}/target/aarch64-apple-darwin/release/libtinyasr.a"
strip -x -S "${LIB}"

mkdir -p Vendor/TinyASR/lib Vendor/TinyASR/include
cp "${LIB}" Vendor/TinyASR/lib/libtinyasr.a
cp "${SRC}/include/tinyasr.h" "${SRC}/include/tinylid.h" Vendor/TinyASR/include/
cp "${SRC}/LICENSE" Vendor/TinyASR/LICENSE
cp "${SRC}/LICENSE" Resources/ThirdParty/TINYASR_LICENSE.md

echo "==> done: Vendor/TinyASR/lib/libtinyasr.a ($(du -h Vendor/TinyASR/lib/libtinyasr.a | cut -f1))"
