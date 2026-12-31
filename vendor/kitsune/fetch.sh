#!/bin/bash
# Fetch ONNX Runtime (from Microsoft's NuGet package) and the Kitsune p0.05b
# timing model. Model weights: CC BY-NC 4.0 (Multy123), personal use only.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
frameworks="$root/Frameworks"
model="$frameworks/Kitsune"
work="$root/build/kitsune"
mkdir -p "$model" "$work"

fetch() { # url sha256 destination
  if [[ -f "$3" ]] && echo "$2  $3" | shasum -a 256 -c --status; then return; fi
  curl -fsSL --retry 3 "$1" -o "$3"
  echo "$2  $3" | shasum -a 256 -c --status || { echo "Checksum mismatch: $1" >&2; rm -f "$3"; exit 1; }
}

if [[ ! -d "$frameworks/onnxruntime.xcframework" ]]; then
  version=1.32.0
  fetch "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$version/microsoft.ml.onnxruntime.$version.nupkg" \
    a9150bc2992cbbb6722070da9910e1ffa989a8bfc67bdd5bb8e745ca755641db "$work/onnxruntime.nupkg"
  unzip -q -o "$work/onnxruntime.nupkg" runtimes/ios/native/onnxruntime.xcframework.zip -d "$work"
  unzip -q -o "$work/runtimes/ios/native/onnxruntime.xcframework.zip" -d "$frameworks"
  rm -rf "$work/onnxruntime.nupkg" "$work/runtimes"
fi

base=https://huggingface.co/subthx/kitsune-onnx/resolve/62a5559038be824139716492cadabb196752ad32
fetch "$base/kitsune-p0.05b/model.int8.onnx" 4604607853ae454e3be35656f8db7a2ca83fbe16ef66f72f4952a572bba88850 "$model/model.int8.onnx"
fetch "$base/kitsune-p0.05b/tokenizer.json" f604c2935adb455b6b5b66bb17ea9527f0b6e880cf26e3158a0c10a1709ac8e6 "$model/tokenizer.json"
fetch "$base/nemo80_fbanks.npy" 8979aaa51d4a8b7b62efc2aa488e9901138b60f114f46bc17dcca80c0a5f71ae "$model/nemo80_fbanks.npy"
