#!/usr/bin/env bash
set -euo pipefail

# Ensure newly created directories default to 0755 and files to 0644.
umask 022

# Portable realpath resolver (works on Linux, modern macOS, and older BSD macOS Bash 3.2).
resolve_path() {
  local target="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$target"
    return
  fi
  local dir
  while [[ -L "$target" ]]; do
    dir="$(cd -P "$(dirname "$target")" && pwd)"
    target="$(readlink "$target")"
    if [[ "$target" != /* ]]; then
      target="${dir}/${target}"
    fi
  done
  dir="$(cd -P "$(dirname "$target")" && pwd)"
  printf '%s/%s\n' "$dir" "$(basename "$target")"
}

SCRIPT_DIR="$(resolve_path "$(dirname "${BASH_SOURCE[0]}")")"
CONFIG_ROOT="${XDG_CONFIG_HOME:-$HOME/.config}"
TARGET="${CONFIG_ROOT}/nvim"

DRY_RUN=0
UNINSTALL=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Symlink ${SCRIPT_DIR} to ${TARGET}.

Options:
  --dry-run    Print planned actions without changing the filesystem
  --uninstall  Remove ${TARGET} only if it points to ${SCRIPT_DIR}
  -h, --help   Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --uninstall)
      UNINSTALL=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown option '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] $*"
  else
    "$@"
  fi
}

print_lsp_status() {
  echo ""
  echo "Detected LSP servers in PATH:"
  local servers=(
    "gopls:go/gomod/gowork"
    "templ:templ"
    "rust-analyzer:rust"
    "clangd:c/cpp"
    "phpactor:php"
    "zls:zig/zon"
    "ols:odin"
    "dart:dart"
    "goose:goose"
    "lua-language-server:lua"
    "pyright-langserver:python"
    "typescript-language-server:js/ts"
    "codex-acp:acp ai assistant"
    "codex:InkstoneDev"
  )
  for entry in "${servers[@]}"; do
    local bin="${entry%%:*}"
    local langs="${entry#*:}"
    if command -v "$bin" >/dev/null 2>&1; then
      printf "  [OK     ] %-28s (%s)\n" "$bin" "$langs"
    else
      printf "  [missing] %-28s (%s)\n" "$bin" "$langs"
    fi
  done
}

if [[ "$UNINSTALL" -eq 1 ]]; then
  if [[ -L "$TARGET" ]]; then
    current="$(resolve_path "$TARGET")"
    expected="$(resolve_path "$SCRIPT_DIR")"
    if [[ "$current" == "$expected" ]]; then
      run rm "$TARGET"
      echo "Removed symlink: $TARGET"
    else
      echo "Skipping: $TARGET points to $current (expected $expected)" >&2
      exit 1
    fi
  else
    echo "Nothing to uninstall: $TARGET is not a symlink."
  fi
  exit 0
fi

if [[ ! -d "$CONFIG_ROOT" ]]; then
  run mkdir -p -m 0755 "$CONFIG_ROOT"
fi

if [[ -L "$TARGET" ]]; then
  current="$(resolve_path "$TARGET")"
  expected="$(resolve_path "$SCRIPT_DIR")"
  if [[ "$current" == "$expected" ]]; then
    echo "Already linked: $TARGET -> $SCRIPT_DIR"
    print_lsp_status
    exit 0
  fi
  backup="${TARGET}.bak.$(date +%Y%m%d%H%M%S)"
  echo "Backing up existing symlink $TARGET -> $backup"
  run mv "$TARGET" "$backup"
elif [[ -e "$TARGET" ]]; then
  backup="${TARGET}.bak.$(date +%Y%m%d%H%M%S)"
  echo "Backing up existing $TARGET -> $backup"
  run mv "$TARGET" "$backup"
fi

run ln -s "$SCRIPT_DIR" "$TARGET"
echo "Linked: $TARGET -> $SCRIPT_DIR"

if command -v nvim >/dev/null 2>&1; then
  echo "Neovim: $(nvim --version | head -n 1)"
else
  echo "Warning: nvim not found in PATH." >&2
fi

print_lsp_status
