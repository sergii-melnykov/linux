#!/usr/bin/env bash
# Ollama local model runner (optional; not run by setup.sh)
set -euo pipefail

if command -v ollama &>/dev/null; then
  echo "Ollama is already installed: $(ollama --version 2>/dev/null || true)"
  exit 0
fi

echo "Installing Ollama..."
curl -fsSL https://ollama.com/install.sh | sh

echo "Ollama install complete."
