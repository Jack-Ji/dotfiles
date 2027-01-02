---
name: kaiju-upstream-sync
description: >-
  Use this skill when updating the local Kaiju Engine source repository,
  auditing new Kaiju MCP features or Go plugin/workspace/input APIs,
  or resolving "Kaiju 上游" adaptation items recorded in nvim/FEEDBACK.md.
---

# Kaiju Upstream Sync & Inkstone Adaptation

Follow these steps to safely sync Kaiju Engine upstream changes and adapt the
Inkstone companion plugin (`nvim/kaiju/`) and Neovim integration
(`nvim/lua/inkstone/plugins/kaiju.lua`).

## Scope

For a read-only audit, inspect local revisions and report missing evidence. Skip fetch, pull, installation, rebuild and feedback writes. For implementation, run only the steps covered by the request. An upstream change does not by itself authorize deployment.

## Steps

1. **Locate and safely sync Kaiju source**
   - Resolve the Kaiju repository from `$KAIJU_SOURCE_DIR` or `~/dev/kaiju`.
   - Inspect tracked cleanliness with `git status --porcelain --untracked-files=no`
     (untracked binaries such as `kaijuengine.com` do not block fast-forward pulls).
   - Run `git fetch --quiet`. Only run `git pull --ff-only` when tracked files
     are clean and `HEAD` is not ahead of upstream; otherwise stop and report
     the diff range for manual merge/rebase.

2. **Audit relevant upstream diffs**
   - Run `git diff --stat <old>..<new>` and `git log --oneline <old>..<new>`.
   - Prioritize inspecting non-test changes in:
     - **MCP / Actions**: `src/editor/editor_mcp*`, `src/editor/*_mcp*.go`,
       `src/editor/editor_action*`, `src/editor/automation/`.
     - **Plugin / Workspace**: `src/editor/editor_plugin*`,
       `src/editor/editor_update_plugins.go`, `src/editor/editor_workspace/`,
       `src/editor/editor_workspace_registry/`,
       `src/editor/editor_workspace_state*`,
       `src/editor/editor_game_interface.go`, `src/editor/editor.go`.
     - **Windowing / HID / UI / Textures**: `src/platform/windowing/`,
       `src/platform/hid/`, `src/engine/host.go`, `src/engine/ui/`,
       `src/rendering/textures/`.

3. **Adapt Inkstone cleanly**
   - Update `nvim/kaiju/` for any Go plugin interface, workspace lifecycle,
     input/windowing, or texture API changes.
   - Update `nvim/lua/inkstone/plugins/kaiju.lua` (and `statusline.lua`
     command metadata if exposing a cohesive new `:Kaiju` subcommand) for
     useful new MCP endpoints or capabilities. Keep commands and keymaps minimal
     and orthogonal.
   - Update `nvim/DESIGN.md` and `nvim/KAIJU.md` concisely when architecture or
     user-facing commands change (keep every line in `nvim/KAIJU.md` `<= 200`
     chars and display width).

4. **Verify, sync plugin, and rebuild Kaiju Editor**
   - Keep the developer's existing `nvim/kaiju/go.work` intact. If absent,
     use a temporary `GOWORK` in the platform temp directory for direct Go tests.
     Check the runner summary separately because it detects the local go.work.
     `go -C nvim/kaiju test -v -tags=editor,debug,rawsrc,filedrop ./...`
   - Run the isolated regression suite: `./nvim/tests/run.sh`.
   - When deployment is requested, sync updated plugin sources: `./nvim/install.sh --kaiju`.
   - When a rebuild is requested, rebuild the Kaiju Editor binary (`kaijuengine.com` / `kaijuengine.com.exe`)
     with enabled local Go plugins embedded. The Lua helper uses Neovim built-ins
     on Linux, macOS and Windows. Append `-dry-run` to preview without Go.
     Only the build invokes Go and the Kaiju source checkout stays clean.
     `nvim -l .agents/skills/kaiju-upstream-sync/scripts/rebuild_kaiju_editor.lua`

5. **For a resolved feedback item only, commit locally and update `nvim/FEEDBACK.md`**
   - After verification passes, if any repository files (code, docs, or skill)
     changed for this item, create one standalone local `git commit` referencing
     `#<id>` (or `#<id> #F<n>`). Do NOT `git push` unless asked.
   - Move the handled `Kaiju 上游` entry to `## 待确认验收` with `[?]` and
     append `  - **处理说明**：...` (never jump straight to `[x]`).
   - Keep both `处理说明` and the user-facing summary crisp and scannable:
     lead with a clear **调整结论** explicitly stating what code/config changes
     were actually made (or `代码调整：无（上游无破坏性或需适配的接口变更）`),
     cite `commit <short-sha>` when committed, and follow concisely with
     **已执行动作** (plugin sync + `kaijuengine.com` rebuild), **验证结果**,
     and **需人工操作** — do not dump long lists of unchanged upstream file
     paths.
   - After a rebuild, remind the user to restart Kaiju Editor to load the rebuilt
     `kaijuengine.com` (and run `:InkstoneReload` in Neovim only if Lua or
     theme files changed).
