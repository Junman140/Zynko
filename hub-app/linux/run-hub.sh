#!/bin/bash
# Run the new hub app on Linux from the repo, using the engine library
# built by: (cd core && cargo build --release -p zynko-hub-ffi)
here="$(cd "$(dirname "$0")/.." && pwd)"
export ZYNKO_HUB_LIB="$here/../core/target/release/libzynko_hub_ffi.so"
exec "$here/build/linux/x64/release/bundle/zynko_hub" "$@"
