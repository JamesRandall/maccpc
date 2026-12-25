#!/bin/sh
# Builds the Rust core as build/lib/libcpc.a (and maccpc-cli).
#   scripts/build-core.sh              this Mac's architecture
#   PROFILE=quick scripts/build-core.sh  the same, in seconds, and a little slower to run
#   UNIVERSAL=1 scripts/build-core.sh  Apple silicon and Intel
set -e
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
mkdir -p build/lib build/bin
if [ -n "$UNIVERSAL" ]; then
    for t in aarch64-apple-darwin x86_64-apple-darwin; do cargo build --release --target $t -p cpc-ffi -p maccpc-cli; done
    lipo -create target/aarch64-apple-darwin/release/libcpc.a target/x86_64-apple-darwin/release/libcpc.a -output build/lib/libcpc.new
    lipo -create target/aarch64-apple-darwin/release/maccpc-cli target/x86_64-apple-darwin/release/maccpc-cli -output build/bin/maccpc-cli
else
    PROFILE=${PROFILE:-release}
    cargo build --profile "$PROFILE" -p cpc-ffi -p maccpc-cli
    cp "target/$PROFILE/libcpc.a" build/lib/libcpc.new
    cp "target/$PROFILE/maccpc-cli" build/bin/
fi
# SwiftPM doesn't notice when a library it links changes, so make it link again.
if cmp -s build/lib/libcpc.new build/lib/libcpc.a; then
    rm build/lib/libcpc.new
else
    mv build/lib/libcpc.new build/lib/libcpc.a
    rm -f .build/out/Products/*/MacCPC .build/out/Products/*/maccpc-mcp
    rm -rf .build/out/Products/*/*.xctest
fi
