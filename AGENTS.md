# AGENTS.md — Inkstone Neovim Toolset Guidelines

This repository hosts **Inkstone**, a personal, cross-platform toolset spanning the pure-Lua Neovim (`0.13+`) configuration under `nvim/` and its companion native Kaiju Editor Go (`1.27+`) workspace plugin under `nvim/kaiju/` (module `github.com/jack-ji/dotfiles/nvim/kaiju`). Both are managed under `nvim/DESIGN.md`, `nvim/FEEDBACK.md`, and `./nvim/tests/run.sh`.

## Required Reading Order

Before making non-trivial changes to Inkstone:
1. Read `nvim/DESIGN.md` for architecture, API compatibility matrix, cross-platform invariants, and known pitfalls.
2. Read `nvim/FEEDBACK.md` — it is the **Single Source of Truth (SSOT)** for pending bugs, improvements, and UX notes. After completing and verifying a fix/improvement, create one standalone local git commit linked to the issue ID (e.g. `fix(inkstone): #176 ...`), then move the entry to `## 待确认验收` with `[?]` and attach a concise, conclusion-first `  - **处理说明**：...` referencing `commit <short-sha>` (do NOT jump straight to `[x]`, and do NOT `git push` unless asked). Users confirm `[?]` -> `[x]` archived inside `:InkstoneFeedback`.

For non-trivial Inkstone development, follow [.agents/skills/inkstone-dev/SKILL.md](.agents/skills/inkstone-dev/SKILL.md) after the required reading. Load only the relevant playbook and references. Read-only diagnosis stays read-only.

## Hard Constraints

- **Personal project**: No backward-compatibility shims or legacy aliases needed; keep code clean and concise.
- **Lua-only tooling**: Write Inkstone development, test, build, and skill scripts exclusively in Lua. Run standalone scripts with `nvim -l` using only Neovim's bundled Lua and built-in APIs. Do not introduce separate language runtimes or third-party script libraries. Keep platform launchers minimal. Use `vim.system` for tools required by the target operation, such as Go when compiling or testing the native Kaiju plugin.
- **Zero external downloads / pure Lua**: The Neovim configuration (`nvim/lua/inkstone/`) relies only on built-in Neovim APIs (`vim.lsp`, `vim.diagnostic`, `vim.text.diff`, `vim.system`, `vim.fs`, `vim.ui`, Treesitter). Always prefer built-in Neovim APIs over custom wrappers; whenever upgrading the baseline Neovim version, audit runtime `news.txt` and `deprecated.txt`, migrate deprecated APIs, remove obsolete wrappers, and keep the static deprecation check in `nvim/tests/verify_nvim.lua` up to date. `nvim/kaiju/` is the optional Go plugin for Kaiju Engine (`go.work` is machine-local and gitignored).
- **Cross-platform**: Linux, macOS (Bash 3.2 / `Apple_Terminal`), and Windows (PowerShell / NTFS / CRLF / `.cmd`/`.bat`) via `inkstone.core.platform`.
- **Directory permissions**: All newly created directories MUST be mode `0755` (`mkdir -m 0755` / `vim.fs.mkdir(dir, { parents = true, mode = 0x1ed })`).
- **Keymap discipline**: Meta-commands (`:InkstoneFeedback`, `:InkstoneNote`, `:AI dev`, `:InkstoneReload`) are infrequent — **do NOT bind global `<leader>` shortcuts** for them. Keep `<leader>at` for `AI: toggle auto-analysis`. Interactive scrollable panels MUST NOT bind bare `g` or `G` so `gg`/`G` cursor jumps always work.
- **Orthogonality & minimal entrypoints**: Keep features, `:Commands`, and keymaps strictly orthogonal — do NOT create duplicate aliases or proliferating single-purpose commands/shortcuts for actions already reachable inside a panel or via a subcommand (`:Cmd <subcmd>` with tab completion). Prefer consolidating related actions under one cohesive command or panel keymap rather than expanding the global command/keymap surface. Whenever adding or extending a `:Command` subcommand or fixed option argument, also update `statusline.lua` `cmd_hints` (including nested `sub` tables) so Command Palette (`<leader>:`), cmdline statusline hints, and the `<leader>?` Commands cheatsheet stay in sync.
- **Confirmation before mutation & undo/cancel**: Every interactive button, panel keymap, or command action that triggers a mutation (writing files/buffers, changing persisted state, staging/committing, deleting, clearing) or undo/revert/cancel (rolling back changes, recalling messages, resetting hunks, cancelling in-flight tasks, restoring archives) MUST require secondary confirmation via `ui.confirm` (row 1 = Cancel by default; `danger = true` for destructive, irreversible, undo/revert, or in-flight task cancellation actions; NEVER bypass via `#vim.api.nvim_list_uis() == 0`). For async cancellations, re-verify the same task is still in flight inside the confirmation callback (idempotent if it finished while open). Exempt: standard in-buffer Vim editing/undo keys, read-only navigation/preview/filter/refresh actions, and buttons that only open a `vim.ui.input` submission form.
- **Contextual statusline hints**: Every interactive panel, sidebar, float, or special mode view MUST surface its mode-aware shortcuts in the bottom statusline via `statusline.lua` (`vim.b[buf].inkstone_status_hints` or `statusline.register_context()`), rendered with `InkstoneStatusKey` + `InkstoneStatusMuted`, width-adaptive and pure-memory (zero subprocesses). Omit trivial standard Vim motions (`j/k`, `gg/G`, `h/j/k/l`) so statusline space stays reserved for mode-specific actions.
- **Background activity animation**: Every long-running background or async activity (AI, Dev, Feedback, OrgSync, KaijuSync, etc.) MUST expose an active-state predicate and surface a live spinner pill via `statusline.lua` (`query_ai_activity()` + `statusline.notify_activity_change()`).
- **Typography / East Asian Ambiguous width**: Avoid placing East Asian Ambiguous (`EAW=A`, e.g. `×`, `…`, `≥`, `★`, `·`) glyphs directly adjacent to text or inside aligned table columns / statusline pills; prefer pure ASCII (`...`, `(xN)`, `>=`, `!`, `?`) or explicit spacing so CJK terminals never squish or misalign.
- **Docs sync & formatting**: When changing architecture, invariants, safety/persistence boundaries, or discovering non-obvious pitfalls, update `nvim/DESIGN.md` **in place** (do NOT append patch logs at the end) and audit the document for contradictions, duplicated sections, misplaced entries, stale inventories (module tree, `vim.g.inkstone_*`, test suite counts), and obsolete removal/command/feedback-ID notes. When changing user-facing commands, keymaps, or workflows, sync `nvim/README.md` / `nvim/ORG.md` / `nvim/KAIJU.md`. Keep every line in `nvim/README.md`, `nvim/ORG.md`, and `nvim/KAIJU.md` `<= 200` chars and display width.
- **Git & artifacts**: Normal tasks do NOT commit or push unless explicitly asked. When resolving `nvim/FEEDBACK.md` items, create one standalone local git commit per resolved issue (message references `#<id>` or `#<id> #F<n>`), record the short commit hash in `FEEDBACK.md` `处理说明`, and still do NOT `git push` unless explicitly asked. Ignore pre-existing untracked `.nvimlog`.
- **Communication**: Respond concisely in Chinese with clickable `file://` links.

## Verification

Always run the isolated regression suite after code changes (it uses temporary `XDG_*` dirs and never touches `~/.local/state`, `~/notes`, or `nvim/FEEDBACK.md`; it also automatically runs `nvim/kaiju` Go tests when `go` and a readable `nvim/kaiju/go.work` are present):

```bash
./nvim/tests/run.sh
```

- **CI diagnostics**: Retrieve failed job logs with `gh` to a temporary file. Use `grep` to extract failures and bounded context before analysis. Never pass full CI logs to an AI model.
- **Test hygiene**: Tests must verify active contracts, invariants, and real regressions — do NOT accumulate one-time deletion/refactor archaeology (e.g. `"old :X removed"`, `"old module deleted"`), hardcoded machine paths, or unguarded POSIX-only permission checks. Whenever removing or refactoring features, prune superseded assertions in the same change.

After editing Lua modules or the colorscheme inside Neovim, remind the user they can run `:InkstoneReload` (keeping their `:AI dev` session alive).
