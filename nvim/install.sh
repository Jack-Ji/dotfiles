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
KAIJU=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Symlink ${SCRIPT_DIR} to ${TARGET}.

Options:
  --kaiju      Install/update the Kaiju native Go workspace plugin from ${SCRIPT_DIR}/kaiju
               (or remove the managed Kaiju plugin when combined with --uninstall)
  --dry-run    Print planned actions without changing the filesystem
  --uninstall  Remove ${TARGET} only if it points to ${SCRIPT_DIR}
  -h, --help   Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --kaiju)
      KAIJU=1
      shift
      ;;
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
    "agy:acp ai & InkstoneDev"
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

resolve_kaiju_plugins_dir() {
  if [[ -n "${KAIJU_PLUGINS_DIR:-}" ]]; then
    printf '%s\n' "$KAIJU_PLUGINS_DIR"
  elif [[ "$(uname -s)" == "Darwin" ]]; then
    printf '%s\n' "${HOME}/Library/Application Support/KaijuEngine/Editor/plugins"
  else
    printf '%s\n' "${CONFIG_ROOT}/KaijuEngine/Editor/plugins"
  fi
}

render_kaiju_plugin_json() {
  local src="$1"
  local dst="$2"
  if command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
src, dst = sys.argv[1], sys.argv[2]
with open(src, "r", encoding="utf-8") as f:
    data = json.load(f)
data["Enabled"] = True
with open(dst, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
    f.write("\n")
' "$src" "$dst"
    return
  fi
  awk '
    /"Enabled"[[:space:]]*:/ {
      sub(/"Enabled"[[:space:]]*:[[:space:]]*(true|false)/, "\"Enabled\": true")
      found = 1
    }
    { lines[NR] = $0 }
    END {
      if (!found) {
        last = 0
        for (i = NR; i >= 1; i--) {
          if (lines[i] ~ /}[[:space:]]*$/) {
            last = i
            break
          }
        }
        prev = 0
        for (i = last - 1; i >= 1; i--) {
          if (lines[i] ~ /[^[:space:]]/) {
            prev = i
            break
          }
        }
        if (prev > 0 && lines[prev] !~ /,[[:space:]]*$/ && lines[prev] !~ /\{[[:space:]]*$/) {
          lines[prev] = lines[prev] ","
        }
        for (i = 1; i <= NR; i++) {
          if (i == last) {
            print "  \"Enabled\": true"
          }
          print lines[i]
        }
      } else {
        for (i = 1; i <= NR; i++) {
          print lines[i]
        }
      }
    }
  ' "$src" > "$dst"
}

uninstall_kaiju_plugin() {
  local kaiju_plugins_dir kaiju_target
  kaiju_plugins_dir="$(resolve_kaiju_plugins_dir)"
  kaiju_target="${kaiju_plugins_dir}/inkstone"
  if [[ ! -e "$kaiju_target" && ! -L "$kaiju_target" ]]; then
    echo "Nothing to uninstall: Kaiju plugin not found at $kaiju_target."
    return 0
  fi
  if [[ -L "$kaiju_target" || ! -f "$kaiju_target/.inkstone-managed" ]]; then
    echo "Skipping: $kaiju_target is not managed by Inkstone install.sh" >&2
    return 1
  fi
  run rm -rf "$kaiju_target"
  echo "Removed Kaiju plugin: $kaiju_target"
}

install_kaiju_plugin() {
  local kaiju_src="${SCRIPT_DIR}/kaiju"
  if [[ ! -f "$kaiju_src/go.mod" || ! -f "$kaiju_src/plugin.json" ]]; then
    echo "Error: Kaiju plugin source not found at $kaiju_src" >&2
    return 1
  fi
  local kaiju_plugins_dir kaiju_target
  kaiju_plugins_dir="$(resolve_kaiju_plugins_dir)"
  kaiju_target="${kaiju_plugins_dir}/inkstone"

  # Remove conflicting legacy Git plugin entries so Kaiju does not register duplicates.
  if [[ -d "$kaiju_plugins_dir" ]]; then
    local entry
    for entry in "$kaiju_plugins_dir"/git_*; do
      [[ -e "$entry" || -L "$entry" ]] || continue
      if [[ -d "$entry" && -f "$entry/plugin.json" ]] && \
         grep -qiE '"GitModule"[[:space:]]*:[[:space:]]*"github\.com/jack-ji/(kaiju-inkstone|dotfiles/nvim/kaiju)([^"]*)?"' "$entry/plugin.json"; then
        echo "Removing conflicting Git plugin: $entry"
        run rm -rf "$entry"
      fi
    done
  fi

  if [[ ! -d "$kaiju_plugins_dir" ]]; then
    run mkdir -p -m 0755 "$kaiju_plugins_dir"
  fi

  local is_new=0
  if [[ -L "$kaiju_target" ]] || { [[ -e "$kaiju_target" ]] && [[ ! -f "$kaiju_target/.inkstone-managed" ]]; }; then
    local kbackup="${kaiju_target}.bak.$(date +%Y%m%d%H%M%S)"
    echo "Backing up existing Kaiju plugin $kaiju_target -> $kbackup"
    run mv "$kaiju_target" "$kbackup"
    is_new=1
  elif [[ ! -d "$kaiju_target" ]]; then
    is_new=1
  fi

  if [[ ! -d "$kaiju_target" ]]; then
    run mkdir -p -m 0755 "$kaiju_target"
  fi

  local changed=0
  local src base dst
  for src in "$kaiju_src"/*.go; do
    [[ -f "$src" ]] || continue
    base="$(basename "$src")"
    case "$base" in
      *_test.go) continue ;;
    esac
    dst="${kaiju_target}/${base}"
    if [[ ! -f "$dst" ]] || ! cmp -s "$src" "$dst"; then
      run cp "$src" "$dst"
      run chmod 0644 "$dst"
      changed=1
    fi
  done

  for base in go.mod go.sum; do
    src="${kaiju_src}/${base}"
    [[ -f "$src" ]] || continue
    dst="${kaiju_target}/${base}"
    if [[ ! -f "$dst" ]] || ! cmp -s "$src" "$dst"; then
      run cp "$src" "$dst"
      run chmod 0644 "$dst"
      changed=1
    fi
  done

  # Remove stale or test *.go files from the target directory.
  if [[ -d "$kaiju_target" ]]; then
    for dst in "$kaiju_target"/*.go; do
      [[ -f "$dst" ]] || continue
      base="$(basename "$dst")"
      if [[ "$base" == *_test.go || ! -f "$kaiju_src/$base" ]]; then
        run rm -f "$dst"
        changed=1
      fi
    done
  fi

  local tmp_json
  tmp_json="$(mktemp)"
  render_kaiju_plugin_json "$kaiju_src/plugin.json" "$tmp_json"
  if [[ ! -f "$kaiju_target/plugin.json" ]] || ! cmp -s "$tmp_json" "$kaiju_target/plugin.json"; then
    run cp "$tmp_json" "$kaiju_target/plugin.json"
    run chmod 0644 "$kaiju_target/plugin.json"
    changed=1
  fi
  rm -f "$tmp_json"

  local marker="${kaiju_target}/.inkstone-managed"
  local expected_marker
  expected_marker="$kaiju_src"
  local marker_current=""
  if [[ -f "$marker" ]]; then
    marker_current="$(cat "$marker")"
  fi
  if [[ ! -f "$marker" || "$marker_current" != "$expected_marker" ]]; then
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "[dry-run] write $marker"
    else
      printf '%s\n' "$expected_marker" > "$marker"
      chmod 0644 "$marker"
    fi
  fi

  if [[ "$is_new" -eq 1 ]]; then
    echo "Installed Kaiju plugin: $kaiju_target"
  elif [[ "$changed" -eq 1 ]]; then
    echo "Updated Kaiju plugin: $kaiju_target"
  else
    echo "Kaiju plugin already up to date: $kaiju_target"
  fi
  if ! command -v go >/dev/null 2>&1; then
    echo "Warning: go not found in PATH (Go 1.27+ is required to compile the Kaiju plugin)." >&2
  fi
  echo "Restart Kaiju Editor to accept the 'Recompile now' prompt (or Settings -> Plugins -> Recompile editor)."
}

status=0
if [[ "$UNINSTALL" -eq 1 ]]; then
  if [[ -L "$TARGET" ]]; then
    current="$(resolve_path "$TARGET")"
    expected="$(resolve_path "$SCRIPT_DIR")"
    if [[ "$current" == "$expected" ]]; then
      run rm "$TARGET"
      echo "Removed symlink: $TARGET"
    else
      echo "Skipping: $TARGET points to $current (expected $expected)" >&2
      status=1
    fi
  else
    echo "Nothing to uninstall: $TARGET is not a symlink."
  fi
  if [[ "$KAIJU" -eq 1 ]]; then
    if ! uninstall_kaiju_plugin; then
      status=1
    fi
  fi
  exit "$status"
fi

if [[ ! -d "$CONFIG_ROOT" ]]; then
  run mkdir -p -m 0755 "$CONFIG_ROOT"
fi

already_linked=0
if [[ -L "$TARGET" ]]; then
  current="$(resolve_path "$TARGET")"
  expected="$(resolve_path "$SCRIPT_DIR")"
  if [[ "$current" == "$expected" ]]; then
    echo "Already linked: $TARGET -> $SCRIPT_DIR"
    already_linked=1
  else
    backup="${TARGET}.bak.$(date +%Y%m%d%H%M%S)"
    echo "Backing up existing symlink $TARGET -> $backup"
    run mv "$TARGET" "$backup"
  fi
elif [[ -e "$TARGET" ]]; then
  backup="${TARGET}.bak.$(date +%Y%m%d%H%M%S)"
  echo "Backing up existing $TARGET -> $backup"
  run mv "$TARGET" "$backup"
fi

if [[ "$already_linked" -eq 0 ]]; then
  run ln -s "$SCRIPT_DIR" "$TARGET"
  echo "Linked: $TARGET -> $SCRIPT_DIR"
fi

if [[ "$KAIJU" -eq 1 ]]; then
  echo ""
  install_kaiju_plugin
fi

if [[ "$already_linked" -eq 0 ]]; then
  if command -v nvim >/dev/null 2>&1; then
    echo "Neovim: $(nvim --version | head -n 1)"
  else
    echo "Warning: nvim not found in PATH." >&2
  fi
fi

print_lsp_status
