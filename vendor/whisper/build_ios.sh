#!/bin/bash
# Build the patched whisper.cpp as a device-only static XCFramework (Metal).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$root/Frameworks/whisper.xcframework"
work="$root/build/whisper"

[[ -d "$out" ]] && { echo "Using cached $out"; exit 0; }

bash "$here/fetch.sh" "$work/src"
# A device slice for the app and a simulator slice for tests.
for sdk in iphoneos iphonesimulator; do
  cmake -S "$work/src" -B "$work/$sdk" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
    -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF \
    -DWHISPER_BUILD_SERVER=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
    -DGGML_METAL_USE_BF16=ON -DGGML_BLAS_DEFAULT=ON -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF
  cmake --build "$work/$sdk" --config Release --target whisper -j "$(sysctl -n hw.ncpu)"
done

mkdir -p "$work/headers"
cp "$work/src/include/whisper.h" "$work/headers/"
for h in ggml ggml-alloc ggml-backend ggml-cpu gguf; do
  cp "$work/src/ggml/include/$h.h" "$work/headers/"
done
cat > "$work/headers/module.modulemap" <<'EOF'
module whisper {
    header "whisper.h"
    header "ggml.h"
    header "ggml-alloc.h"
    header "ggml-backend.h"
    header "ggml-cpu.h"
    header "gguf.h"
    link "c++"
    link framework "Accelerate"
    link framework "Metal"
    link framework "Foundation"
    export *
}
EOF

# Parakeet is a separate model family that this app does not use.
slices=()
for sdk in iphoneos iphonesimulator; do
  libs=()
  while IFS= read -r lib; do libs+=("$lib"); done < <(find "$work/$sdk" -name '*.a' ! -name '*parakeet*' ! -name 'libwhisper-all.a')
  libtool -static -o "$work/$sdk/libwhisper-all.a" "${libs[@]}"
  slices+=(-library "$work/$sdk/libwhisper-all.a" -headers "$work/headers")
done
mkdir -p "$(dirname "$out")"
xcodebuild -create-xcframework "${slices[@]}" -output "$out"
