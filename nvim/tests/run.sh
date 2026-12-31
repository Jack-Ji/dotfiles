#!/usr/bin/env bash
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ -n "${NVIM_BIN:-}" ]]; then
  :
elif command -v nvim >/dev/null 2>&1; then
  NVIM_BIN="nvim"
elif command -v vim >/dev/null 2>&1 && vim --version 2>/dev/null | head -n 1 | grep -qi "^NVIM "; then
  NVIM_BIN="vim"
else
  echo "Error: Neovim binary not found (set NVIM_BIN or add nvim to PATH)." >&2
  exit 1
fi

export NVIM_BIN
exec "${NVIM_BIN}" -l "${TESTS_DIR}/run.lua" "$@"
