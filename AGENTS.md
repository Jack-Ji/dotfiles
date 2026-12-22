# AGENTS.md — Inkstone Neovim Toolset Guidelines

This repository hosts **Inkstone**, a personal, pure-Lua, zero-external-dependency, cross-platform Neovim (`0.10.4+` / `0.11+`) toolset under `nvim/`.

## Required Reading Order

Before making non-trivial changes to Inkstone:
1. Read `nvim/DESIGN.md` for architecture, API compatibility matrix, cross-platform invariants, and known pitfalls.
2. Read `nvim/FEEDBACK.md` — it is the **Single Source of Truth (SSOT)** for pending bugs, improvements, and UX notes. Mark resolved entries `[x]` directly in `nvim/FEEDBACK.md` (and note the fix if helpful) so `:InkstoneFeedback` updates live.

## Hard Constraints

- **Personal project**: No backward-compatibility shims or legacy aliases needed; keep code clean and concise.
- **Zero external downloads / pure Lua**: Rely only on built-in Neovim APIs (`vim.lsp`, `vim.diagnostic`, `vim.diff`, `vim.system`, `vim.fs`, `vim.ui`, Treesitter).
- **Cross-platform**: Linux, macOS (Bash 3.2 / `Apple_Terminal`), and Windows (PowerShell / NTFS / CRLF / `.cmd`/`.bat`) via `inkstone.core.platform`.
- **Directory permissions**: All newly created directories MUST be mode `0755` (`mkdir -m 0755` / `vim.fn.mkdir(dir, "p", 0x1ed)`).
- **Keymap discipline**: `:Inkstone*` commands (`:InkstoneFeedback`, `:InkstoneNote`, `:InkstoneDev*`, `:InkstoneReload`) are infrequent meta-commands — **do NOT bind global `<leader>` shortcuts** for them. Keep `<leader>at` for `AI: toggle auto-analysis`.
- **Docs formatting**: Keep every line in `nvim/README.md` and `nvim/ORG.md` `<= 200` chars and display width.
- **Git & artifacts**: Do NOT commit or push unless explicitly asked. Ignore pre-existing untracked `.nvimlog`.
- **Communication**: Respond concisely in Chinese with clickable `file://` links.

## Verification

Always run the isolated regression suite after code changes (it uses temporary `XDG_*` dirs and never touches `~/.local/state`, `~/notes`, or `nvim/FEEDBACK.md`):

```bash
./nvim/tests/run.sh
```

After editing Lua modules or the colorscheme inside Neovim, remind the user they can run `:InkstoneReload` (keeping their `:InkstoneDev` session alive).
