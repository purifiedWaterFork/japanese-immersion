#!/bin/bash
# Fetch the pinned whisper.cpp release and apply the vocabulary patch.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dest="${1:?usage: fetch.sh <destination>}"
commit=96ec4d9823e9d0211944172da35f9f29134af990

if [[ ! -d "$dest/.git" ]]; then
  git init -q "$dest"
  git -C "$dest" remote add origin https://github.com/ggml-org/whisper.cpp
fi
git -C "$dest" fetch -q --depth 1 origin "$commit"
git -C "$dest" checkout -q --force "$commit"
python3 "$here/patch.py" "$dest"
