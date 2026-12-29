#!/usr/bin/env bash
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NVIM_DIR="$(cd "${TESTS_DIR}/.." && pwd)"
TMP_XDG="$(mktemp -d)"
trap 'rm -rf "${TMP_XDG}"' EXIT

mkdir -m 0755 -p "${TMP_XDG}/config" "${TMP_XDG}/state" "${TMP_XDG}/data" "${TMP_XDG}/cache"
ln -s "${NVIM_DIR}" "${TMP_XDG}/config/nvim"

export XDG_CONFIG_HOME="${TMP_XDG}/config"
export XDG_STATE_HOME="${TMP_XDG}/state"
export XDG_DATA_HOME="${TMP_XDG}/data"
export XDG_CACHE_HOME="${TMP_XDG}/cache"

SUITES=(
  verify_nvim.lua
  verify_directory.lua
  verify_kaiju.lua
  verify_telemetry.lua
  verify_org.lua
  verify_ai.lua
  verify_agent_term.lua
  verify_feedback.lua
)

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

failed=0
for suite in "${SUITES[@]}"; do
  echo "=== Running ${suite} ==="
  export MOCK_ACP_STORE="${TMP_XDG}/${suite}.mock_acp_store.json"
  rm -f "${MOCK_ACP_STORE}"
  set -- --headless -u "${NVIM_DIR}/init.lua" -c "luafile ${TESTS_DIR}/${suite}"
  if [[ "${suite}" == "verify_directory.lua" ]]; then
    set -- "$@" "${NVIM_DIR}"
  fi
  if "${NVIM_BIN}" "$@"; then
    echo "=== PASS: ${suite} ==="
  else
    echo "=== FAIL: ${suite} ===" >&2
    failed=1
  fi
done

exit "${failed}"
