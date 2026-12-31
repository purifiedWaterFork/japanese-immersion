#!/bin/bash
# Speech detector bundled with the app so silence never reaches the recognizer.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="$root/Tuba/Models/ggml-silero.bin"
mkdir -p "$(dirname "$out")"
if [[ ! -f "$out" ]]; then
  curl -fsSL --retry 3 "https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v6.2.0.bin" -o "$out"
fi
echo "2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987  $out" | shasum -a 256 -c -
