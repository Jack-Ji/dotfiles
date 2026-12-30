#!/usr/bin/env bash
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NVIM_DIR="$(cd "${TESTS_DIR}/.." && pwd)"
TMP_XDG="$(mktemp -d)"
trap 'rm -rf "${TMP_XDG}"' EXIT

mkdir -m 0755 -p "${TMP_XDG}/config" "${TMP_XDG}/state" "${TMP_XDG}/data" "${TMP_XDG}/cache"
ln -s "${NVIM_DIR}" "${TMP_XDG}/config/nvim"

ORIG_GOCACHE=""
if command -v go >/dev/null 2>&1; then
  ORIG_GOCACHE="$(go env GOCACHE 2>/dev/null || true)"
fi

export XDG_CONFIG_HOME="${TMP_XDG}/config"
export XDG_STATE_HOME="${TMP_XDG}/state"
export XDG_DATA_HOME="${TMP_XDG}/data"
export XDG_CACHE_HOME="${TMP_XDG}/cache"
unset KAIJU_EMBEDDED KAIJU_EDITOR KAIJU_PROJECT KAIJU_MCP_TOKEN KAIJU_MCP_PORT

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

run_kaiju_go_tests() {
  local kaiju_dir="${NVIM_DIR}/kaiju"
  local go_work="${kaiju_dir}/go.work"
  if ! command -v go >/dev/null 2>&1; then
    echo "=== SKIP: nvim/kaiju Go tests (go not found) ==="
    return 0
  fi
  if [[ ! -f "${go_work}" ]]; then
    echo "=== SKIP: nvim/kaiju Go tests (go.work not found) ==="
    return 0
  fi
  local in_use_block=0
  local line path trimmed
  local found_use=0
  while IFS= read -r line || [[ -n "${line}" ]]; do
    line="${line%%//*}"
    trimmed="$(printf '%s' "${line}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [[ -z "${trimmed}" ]] && continue
    if [[ "${in_use_block}" -eq 1 ]]; then
      if [[ "${trimmed}" == ")" ]]; then
        in_use_block=0
        continue
      fi
      path="${trimmed}"
    elif [[ "${trimmed}" =~ ^use[[:space:]]*\($ ]]; then
      in_use_block=1
      continue
    elif [[ "${trimmed}" =~ ^use[[:space:]]+(.+)$ ]]; then
      path="${BASH_REMATCH[1]}"
    else
      continue
    fi
    path="${path#\"}"
    path="${path%\"}"
    path="${path#\'}"
    path="${path%\'}"
    [[ -z "${path}" ]] && continue
    found_use=1
    if [[ "${path}" != /* ]]; then
      path="${kaiju_dir}/${path}"
    fi
    if [[ ! -d "${path}" || ! -r "${path}" ]]; then
      echo "=== SKIP: nvim/kaiju Go tests (unreadable go.work target: ${path}) ==="
      return 0
    fi
  done < "${go_work}"
  if [[ "${found_use}" -eq 0 ]]; then
    echo "=== SKIP: nvim/kaiju Go tests (no use entries in go.work) ==="
    return 0
  fi
  echo "=== Running nvim/kaiju Go tests ==="
  local go_status=0
  if [[ -n "${ORIG_GOCACHE}" ]]; then
    (cd "${kaiju_dir}" && GOCACHE="${ORIG_GOCACHE}" go test -tags=editor,debug,rawsrc,filedrop ./...) || go_status=$?
  else
    (cd "${kaiju_dir}" && go test -tags=editor,debug,rawsrc,filedrop ./...) || go_status=$?
  fi
  if [[ "${go_status}" -eq 0 ]]; then
    echo "=== PASS: nvim/kaiju Go tests ==="
  else
    echo "=== FAIL: nvim/kaiju Go tests ===" >&2
    failed=1
  fi
}

run_kaiju_go_tests

exit "${failed}"
