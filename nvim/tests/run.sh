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
  verify_telemetry.lua
  verify_org.lua
  verify_agy.lua
  verify_agent_term.lua
)

failed=0
for suite in "${SUITES[@]}"; do
  echo "=== Running ${suite} ==="
  export MOCK_ACP_STORE="${TMP_XDG}/${suite}.mock_acp_store.json"
  rm -f "${MOCK_ACP_STORE}"
  if nvim --headless -u "${NVIM_DIR}/init.lua" -c "luafile ${TESTS_DIR}/${suite}"; then
    echo "=== PASS: ${suite} ==="
  else
    echo "=== FAIL: ${suite} ===" >&2
    failed=1
  fi
done

exit "${failed}"
