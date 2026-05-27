#!/bin/bash
# WhisperKit auto-downloads the chosen CoreML model on first run, so this
# script is here only as a manual fallback for offline / pre-warmed setups.
# It pre-downloads the small.en CoreML bundle from Hugging Face into the
# WhisperKit cache directory so the first transcription is instant.

set -euo pipefail

MODEL="openai_whisper-small.en"
CACHE="$HOME/Library/Application Support/Yappy/Models/$MODEL"
REPO="https://huggingface.co/argmaxinc/whisperkit-coreml"

echo "==> Target: $CACHE"
mkdir -p "$CACHE"

if ! command -v git >/dev/null 2>&1; then
    echo "ERROR: git is required" >&2
    exit 1
fi

if [[ ! -d "$CACHE/.git" ]]; then
    echo "==> Cloning $REPO (sparse, ~500 MB for small.en)"
    git clone --filter=blob:none --no-checkout "$REPO" "$CACHE"
    cd "$CACHE"
    git sparse-checkout init --cone
    git sparse-checkout set "$MODEL"
    git checkout
else
    echo "==> Updating existing checkout"
    cd "$CACHE"
    git pull --ff-only
fi

echo "==> Done. WhisperKit will pick up the model from this path on first run."
