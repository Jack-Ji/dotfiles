# Inkstone Org 使用与实验指南

本文档面向 **阅读 + 动手实验**，帮助你从零掌握 Inkstone 的 **Org-flavored Markdown** 工作流。
无需记忆全部命令，建议先按第 2 节的 7 个小实验走一遍，10 分钟即可形成肌肉记忆。

- 设计与实现细节见 **[DESIGN.md](DESIGN.md)**（第 6.7 节）
- 整体配置与键位总览见 **[README.md](README.md)**

---

## 1. 核心理念与目录结构

### 为什么是 Org-flavored Markdown？

所有文件都是 **100% 标准 `.md`**：
- 在 GitHub、飞书、Obsidian 或 AI 对话中可直接打开阅读，无需格式转换；
- 在 Neovim 中自动叠加 TODO 颜色高亮、折叠、进度计数、双链跳转、Agenda 聚合与计时能力。

### 双范围聚合心智模型

Inkstone 会自动把两类地方的 `.md` 合并到同一个视图里：

```text
~/notes/  (全局笔记库，可通过 vim.g.inkstone_org_dir 修改，标记为 [G])
├── inbox.md              # 默认 Capture 收件箱
├── journal/
│   └── 2026-12-21.md     # 每日工作日志（:Org journal 自动按模板创建）
├── reports/
│   └── 2026-12-21-weekly.md  # AI 周报/日报导出目录
├── archive.md            # 归档库（默认不出现在 Agenda 中）
└── *.md                  # 你新建的任意专题笔记

<当前代码仓库>/  (自动识别 .git/go.mod/Cargo.toml 等，标记为 [P])
├── TODO.md               # 项目级待办（与代码同行版本管理）
└── NOTES.md              # 项目级设计与备忘
```

> 代码仓库中仅自动聚合根目录的 `TODO.md` 和 `NOTES.md`，不会误扫仓库里的其他文档。

---

## 2. 动手实验路线（7 步从零上手）

> 实验前可先在 `nvim/init.lua` 确认默认目录（默认 `~/notes`），或临时测试时执行：
> `:let g:inkstone_org_dir = '/tmp/org_demo'`

### 实验 1：打开今日日志

1. 按 `<leader>nj`（或执行 `:Org journal`）。
2. 已有日志直接打开，首次按 `2` 确认创建并打开 `~/notes/journal/YYYY-MM-DD.md`，内置「今日计划 / 进展与记录 / 明日待办」模板。
3. 观察底部状态栏右侧：在 Markdown 文件中会自动显示纯内存计算的字数与待办进度，如 `42字 1/3`。

### 实验 2：写入一段「全特性演示文档」

将下面内容粘贴进刚才打开的日志（或新建 `~/notes/demo.md`）并保存：

```markdown
# Inkstone Org 实验 [0/3]

## TODO [#A] 熟悉任务流转 :learn:org: @due(2026-12-25)
- [ ] 试试切换复选框状态
- [ ] 试试用 AI 拆解任务
- [ ] 试试归档已完成的子树

## DOING 写作增强体验 @sched(today)
相关笔记：[[架构笔记#核心思路]]
参考源码：nvim/lua/inkstone/plugins/org.lua:1

```bash
# 代码块里的井号和列表不会被当成标题或任务
- [ ] 这一行不会进入 Agenda
```

| 名称 | 优先级 | 说明 |
| :--- | :---: | ---: |
| 梳理任务 | 高 | 支持中文宽字符对齐 |
| weekly report | 中 | 混合英文同样对齐 |
```

> 保存后可以看到 TODO/DOING、`[#A]`、`:learn:org:`、`@due(...)`、`[[双链]]` 与 `[0/3]` 均已自动着色。

### 实验 3：体验折叠、子树操纵与进度联动

把光标放到演示文档对应行上逐个按键：

1. **状态循环**：光标移到 `- [ ] 试试切换复选框状态`，连续按 `<leader>nt`：
   - 观察变化：`[ ]` → `[/]` → `[x]`（自动附加 `@done(YYYY-MM-DD)`）→ `[-]` → `[ ]`。
   - 切换到 `[x]` 时，注意上方标题 `[0/3]` 会自动刷新为 `[1/3]`，且父任务状态会自底向上自动联动（部分完成→`DOING`、全部完成→`DONE`、全取消→`CANCEL`）！
2. **标题状态与优先级**：光标移到 `## TODO [#A] ...`，按 `<leader>nt` 体验 `DOING/WAIT/DONE/CANCEL` 循环（直接修改父任务本身时不会被自动回滚）；按 `<leader>np` 循环 `[#A]` → `[#B]` → `[#C]` → 无。
3. **日期设置**：按 `<leader>nd` 设置截止日期（试试输入 `today`、`tomorrow`、`+3d`、`+1w` 或空值清空）；`<leader>ns` 设置计划日期 `@sched(...)`。
4. **大纲折叠**：Normal 模式按 `za` / `zA` 折叠或展开当前标题或含子任务的列表/复选框子树（折叠行按 `<Right>` 展开并定位首行 col 0，`<Left>` 保持折叠）。
   按 `<S-Tab>` 在 `99 → 0 → 1` 全局层级间循环（非表格行 `<Tab>` 保留 `<C-i>` 前进跳转）。
5. **子树操纵**：把光标放在 `## TODO` 或父复选框/列表任务上，按 `<M-l>` / `<M-h>` 整体升降级（含全部子任务），按 `<M-j>` / `<M-k>` 与相邻同级子树互换并自动重排编号列表。

### 实验 4：写代码时零打断 Capture

1. 打开任意代码文件，把光标停在某一行（例如函数定义处）。
2. 按 `<leader>nc` 打开捕获浮窗（底部 `footer` 会自动显示 `ref: 相对路径:行号`）。
3. 在浮窗内：
   - 按 `<C-t>` 切换写入目标：`Inbox` → `Journal` → `Project TODO`（写入当前仓库 `TODO.md`）。
   - 按 `<C-p>` 切换优先级：`none` → `[#A]` → `[#B]` → `[#C]`。
   - 按 `<CR>` 换行，按 `<C-s>` 后按 `2` 保存。`<C-r>` 恢复草稿也需确认。

### 实验 5：打开多色 Agenda 仪表盘

1. 按 `<leader>na` 打开 Agenda 浮窗，所有未完成任务按 5 个分区自动聚合：
   - `● Overdue`（红）：已逾期
   - `◆ Today`（黄）：今天计划或截止
   - `▸ Upcoming (7d)`（蓝）：未来 7 天内到期
   - `★ Active / High Priority`（金）：`DOING` / `WAIT` 或 `[#A]`
   - `○ Backlog`（珊瑚）：其余待办
2. 在 Agenda 浮窗内直接操作：
   - 用 `j` / `k` 或上下方向键切换任务，自动跳过分组标题和空行。`gg` / `G` 跳到首条 / 末条。空分组的 `(none)` 行可停留，任务操作在该行无效。
   - 按 `f` 在 `ALL` → `GLOBAL [G]` → `PROJECT [P]` 之间切换范围。
   - 按 `/` 过滤（统一规则：`空格=OR`、`逗号=AND`；`:tag` 匹配标签并自动补全，普通词匹配全文，如 `:work,deploy :urgent`）。
   - 光标移到任务行按 `t` 改状态、`p` 改优先级、`d` 改截止日期、`a` 归档子树（原地刷新无需切文件）。
   - 按 `<Tab>` 在「正常待办」与「已归档视图」之间切换（已归档视图支持 `u` 还原回原文件、`D` 删除）。
   - 当前筛选生效时，标题与顶部状态行会醒目高亮显示 `[Filter: ...]`，按 `X` 一键清空筛选。
   - 按 `<CR>` 居中跳转到任务所在文件与行号。

### 实验 6：体验写作增强（表格 / 大纲 / 双链 / 归档）

1. **表格对齐**：光标停在演示文档的 Markdown 表格任意一行，在 Normal 模式按 `<Tab>` 切换单元格，中文与英文列会按真实显示宽度自动对齐并保留左右/居中对齐符。
2. **原生标题 Outline**：按 `<leader>o` 打开右侧大纲栏，写 Markdown 时无需 LSP 即可展示 `H1/H2/H3` 标题树，与光标实时联动。
3. **双链跳转与反链**：
   - 光标停在 `[[架构笔记#核心思路]]` 上按 `gd`：缺失时按 `2` 创建 `~/notes/架构笔记.md` 并跳转；再切回演示文档，把光标停在 `nvim/lua/inkstone/plugins/org.lua:1` 按 `gd`，会直接居中跳到源码行。
   - 在 `架构笔记.md` 中按 `<leader>nb` 查看所有引用它的反向链接。
   - 按 `<leader>fn` 可模糊搜索全部笔记文件与标题。
4. **子树归档与撤销**：光标停在已完成的标题上按 `<leader>nA`，整棵子树会自动追加
   `@archived(YYYY-MM-DD) @src(...)` 并移入 `archive.md`；按 `<leader>nU` 可同时回滚原文件与 `archive.md`。

Capture 读取或写入失败时可保留草稿重试。目标缓冲区已有未保存修改时，改动仅写入缓冲区，请手动保存后同步。

在 `<leader>fn` 的笔记列表中按 `<C-a>` 归档整篇到 `archive/`，按 `<C-d>` 永久删除。回车取消，按 `2` 确认。只接受已保存的普通全局笔记，目标重名时中止。
在 Markdown 中按 `<leader>nU` 可撤销最近的整篇或子树归档，两者共用最近 20 条记录，重载或退出后清空。若原位置被占用或归档内容变化，保留记录供核对。
跨文件操作中断时可能留下两份笔记。请先备份并比较原位置和归档副本，确认内容完整后再去重。普通 Agenda 排除 `archive.md` 与 `archive/`，搜索包含两者。
Agenda 确认期间若选择已变化，会提示重新选择。归档视图按 `D` 删除前还要求文件与显示时一致。报告按完成或归档日期筛选近期 DONE。

### 实验 7：计时、AI 联动与 Git 双向同步

1. **任务计时**：
   - 光标移到某任务行按 `<leader>ni` 开始计时，底部状态栏会高亮显示 `⏱ 0m <任务名>`。
   - 完成后在任意窗口按 `<leader>no` 停止计时（支持选择 `结束并标为 DONE` / `保持当前状态` / `取消并继续计时`）；执行 `:Org clock report` 查看今日与近 7 天耗时统计。
2. **AI 任务拆解与周报**（默认按 `agy`、`codex-acp`、`dsh` 的顺序选择 ACP 后端，可用 `:AI switch` 手动切换）：
   - 光标停在某个目标标题上按 `<leader>nB`，AI 会生成 `- [ ]` 子任务并在 `vim.text.diff` 浮窗预览；按 `a` 或 `<CR>` 插入并自动刷新 `[x/y]` 计数（可 `u` 撤销）。
   - 按 `<leader>nw`（或 `:Org report daily`）自动汇总近期 `DONE/DOING` 任务、计时记录与当前仓库 `git log`，生成中文周报/日报；浮窗内按 `s` 存至 `~/notes/reports/`，`y` 复制到剪贴板。
3. **私有 Git 仓库双向同步**（推荐多端同步）：
   - 执行 `:Org sync init <你的私有仓库URL>`（如 `git@github.com:you/notes.git`）初始化并绑定远端。
   - 之后随时按 `<leader>nS` 异步执行 `add → commit → pull --rebase --autostash → push`（状态栏显示 `OrgSync` 动画，完成后输出含 diff 统计的结果）。
   - 执行 `:Org sync status` 查看分支、远端、最近 8 条提交与冲突状态。

---

## 3. 语法规范详表

### 任务状态与复选框

| 类型 | 循环顺序 | 特殊行为 |
| --- | --- | --- |
| 标题任务 | `无 → TODO → DOING → WAIT → DONE → CANCEL → 无` | 变为 `DONE` 自动追加 `@done(YYYY-MM-DD)`；离开 `DONE` 自动移除 |
| 复选框 | `[ ] → [/] → [x] → [-] → [ ]` | 变为 `[x]` 自动追加 `@done(YYYY-MM-DD)`；离开 `[x]` 自动移除 |

手动编辑 `[x]` 或 `DONE` 为其他状态时同样会自动移除行尾残留的 `@done(...)`；将已有未完成任务手动改为 `[x]` / `DONE` 时自动补齐当天 `@done`，历史已完成项不受影响。

任务写到一半时，在行尾加一个 `\` 再按 Insert `<CR>` 或 Normal `o`。下一行与正文对齐，保留原行的 `\`，不添加项目符号。连续续写时缩进保持不变。
最后一行不加反斜杠，按回车或 `o` 即可新建同级项目。复选框重置为空，编号列表自动递增。
复选框或任务关键字保留在首行。`@done`、`@clock`、`@due`、`@sched` 和归档标记追加在最后一行末尾，状态与计时提示也显示在该行。
在 Agenda 中按 `K` 查看详情时，多行任务的标题保留换行，隐藏续行符和对齐缩进。日期、所属项目和正文显示在完整标题下方。

```markdown
- [ ] 整理会议记录，\
      补充行动项和负责人
- [ ] 发送纪要
```

### 元数据语法

| 元素 | 示例 | 说明 |
| --- | --- | --- |
| 优先级 | `[#A]` / `[#B]` / `[#C]` | 紧跟在状态词或复选框之后；`[#A]` 会自动进入 Agenda 的 Active 区 |
| 进度 Cookie | `[2/5]` / `[40%]` | 写在标题或父复选框行上；统计直属复选框与直属子标题任务（忽略 `CANCEL`），同行支持多个计数 |
| 标签 | `:work:后端:` | 写在行尾或 `@due/@sched` 之前，支持中英文，可在 Agenda 中按 `/` 过滤 |
| 截止日期 | `@due(2026-12-25)` | 可带时间与周期（如 `2026-12-25 14:30 +1w`）；逾期标红、当天标黄 |
| 计划日期 | `@sched(2026-12-22)` | 可带时间与周期（`+` 原基准顺延、`.+` 按完成日、`++` 追赶至未来） |
| 预估工时 | `@effort(1h30m)` | 支持 `2h`、`30m`、`1h30m`、`0:45` 格式，在 Agenda 列表与详情中展示 |
| 完成/归档时间戳 | `@done(...)` / `@archived(...)` | 自动维护，周报据此筛选近期完成项 |

> YAML Frontmatter、围栏代码块与行内反引号 `` `...` `` 内的 `@due(...)`、`[[...]]`、`[0/3]` 与 `path:line` 会自动忽略，不会被误解析或误改写。

### 日期快捷输入

`<leader>nd` / `<leader>ns` / Agenda 中按 `d` 或 `s` 均支持：
- `today`（或 `0`）、`tomorrow`（或 `tmr`）、`yesterday`
- 相对偏移：`+Nd` / `-Nd`、`+Nw` / `-Nw`、`+Nm` / `-Nm`、`+Ny` / `-Ny`（月末自动钳制）
- 星期：`mon`..`sun`（即将到来的星期几）、`next fri`（下周对应星期）
- 绝对日期：`YYYY-MM-DD`，可附加 `HH:MM` 与周期（`+1w`、`.+2d`、`++1m`）
- 留空或 `clear` / `none`（清除该日期）

### 链接与代码引用

- `[[目标笔记]]`：按文件名（忽略大小写）查找，不存在则自动在 `~/notes/` 下创建。
- `[[目标笔记|显示别名]]`：跳转目标仍为 `目标笔记`。
- `[[目标笔记#章节名]]`：打开目标笔记并居中跳到包含该章节名的标题。
- `path/to/file.ext:123`：打开对应文件并居中跳到第 123 行。

---

## 4. 状态栏与同步冲突处理

### 状态栏显示优先级

1. **计时中**（金色高亮）：`⏱ 12m <任务名>`
2. **Git 同步异常/进行中**：`ORG:sync` / `ORG:conflict` / `ORG:err`（正常空闲时自动隐藏保持简洁）
3. **Markdown 缓冲**：`<N>字 <已完成>/<总任务>`

### Git 同步遇到冲突怎么办？

`org_sync.lua` 不会强行覆盖你的任何本地改动。如果多端同时编辑同一行导致 rebase 冲突：
1. 状态栏会显示 `ORG:conflict`；
2. 执行 `:Org sync status` 查看冲突文件名；
3. 手动编辑解决 `<<<<<<<` 冲突标记后，在终端或 `~/notes` 目录完成 `git add` 与 `git rebase --continue`（或 `git rebase --abort`）；
4. 再次按 `<leader>nS` 恢复同步。

---

## 5. 完整快捷键与命令速查

Agenda 中切换状态或优先级、归档、还原、删除和撤销，以及保存报告、手动初始化或同步仓库时，先按 `2` 确认。直接回车默认取消。
编辑器中用 `<leader>nA` 归档子树、用 `<leader>nU` 撤销归档也需确认。初始化与同步不会并行执行。重载会清除尚未启动同步的定时任务和查询回调。

### 全局快捷键（`<leader>n*`）

| 快捷键 | 命令 | 功能 |
| --- | --- | --- |
| `<leader>na` | `:Org agenda [list\|week\|day\|archived]` | 打开多视图 Agenda 仪表盘 |
| `<leader>nc` | `:Org capture [tpl\|text]` | 多行模板捕获（Visual 选区自动带代码与 `file:L1-L2`） |
| `<leader>nj` | `:Org journal [offset]` | 打开工作日志（可传 `-1` 看昨天） |
| `<leader>fn` | — | 模糊搜索全部笔记与标题 |
| `<leader>n?` | `:Org help` | 打开 Org 专属速查卡片（兼容 `<leader>n？`） |
| `<leader>nS` | `:Org sync` | 异步 Git 双向同步 |
| `<leader>nw` | `:Org report [daily\|weekly]` | 生成 AI 周报 / 日报 |
| `<leader>no`（全局） | `:Org clock out` | 停止计时（可选取消继续计时；`:Org clock report` 看统计） |

### Markdown 文档内快捷键（buffer-local）

| 快捷键 | 命令 | 功能 |
| --- | --- | --- |
| `za` / `zA` / `<Right>` | — | 切换折叠 / 递归切换 / 展开 |
| `<S-Tab>`（Normal） | — | 循环全局折叠概览（99 / 0 / 1） |
| `gd` | — | 跳转 `[[双链]]` 或 `file:line`（未命中则回退 LSP） |
| `<M-h>` / `<M-l>` | — | 提升/降低子树层级（表格内改为左右移整列） |
| `<M-k>` / `<M-j>` | — | 上移/下移整棵子树（表格内改为上下移整行） |
| `<leader>nt` | — | 循环 TODO / 复选框状态并刷新 `[x/y]` |
| `<leader>np` | — | 循环优先级 `[#A/#B/#C]` |
| `<leader>nd` / `ns` | — | 打开月历选择器设置 / 清除 `@due` / `@sched`（支持时间与周期） |
| `<leader>nT` | `:Org table [menu\|create\|align\|sort\|calc\|csv]` | 表格动作菜单、排序、CSV 互转与安全公式重算 |
| `<leader>nR` | `:Org refile` | 跨文件移动当前标题/列表子树（自动调整层级并支持撤销） |
| `<leader>nA` | — | 归档当前子树到 `archive.md`（带 `@src(...)`） |
| `<leader>nU` | — | 撤销最近一次子树或整篇笔记归档 |
| `<leader>ni` | `:Org clock in` | 对光标所在任务开始计时 |
| `<C-a>`（Insert） | — | 移到当前行首（缩进前）。Normal 模式保留数字递增，笔记搜索框内仍为归档 |
| `<Tab>`（Normal） | — | 对齐表格并切换单元格，非表格行保留前进跳转 |
| `<leader>nb` | — | 查看引用当前笔记的反向链接 |
| `<leader>nB` | — | AI 拆解子任务（Diff 预览后插入） |

### 浮窗内部按键

| 浮窗 | 按键 |
| --- | --- |
| **Agenda** | `<CR>` 跳 · `v`/`1..4` 视图 · `[/]/.` 翻期 · `S` 分组 · `V` 预设 · `R` Refile · `c` 捕获 · `e` 改标 · `t`/`p`/`d`/`s`/`a` · `<Tab>` 归档 · `/`/`X` · `r`/`q` |
| **Agenda（已归档）** | `<CR>` 跳转 · `u` 还原回原文件 · `D` 删除 · `<Tab>` 返回待办 · `f` 范围 · `/` 过滤 · `X` 清筛选 · `q` 关闭 |
| **Capture** | `<C-s>` 保存 · `<CR>` 换行 · `<C-x>` 模板 · `<C-t>`/`<C-f>` 目标 · `<C-d/g>` 日历 · `<C-p>` 优 · `<C-k>` 标签 · `<C-o>` 引用开关 · `<C-r>` 恢复草稿 · `<C-c>`/`<Esc>`(N) 关闭 |
| **Date 日历** | Insert `<M-h/j/k/l>` · `<M-[/]>` · `<M-r>` 周期 · `<M-t>` 今；Normal `h/j/k/l` · `[/]` · `t`/`r`/`T`/`c` · `<CR>`/`q` |
| **AI 报告** | `s` 保存到 `reports/` · `y` 复制到剪贴板 · `q` 关闭 |
| **AI 拆解预览** | `<CR>` 或 `a` 插入子任务 · `q` 放弃 |
| **同步状态** | `s` 立即同步 · `q` 关闭 |

### 与 AI 工程分析联动

- **仓库级**：当前仓库 `TODO.md` / `NOTES.md`（自动跳过 `DONE`/`CANCEL`）与当前项目内的计时任务会自动注入 AI（L1 按会话哈希去重，L2 审查/重构/Chat 同步携带）。
- **全局级（`~/notes`）**：标题或任务打 `:INKSTONE-AI:`（含 `journal/`）作为全局偏好注入；打 `:<repo>:`（排除 `journal/`）作为工程设计笔记注入；始终跳过 `archive.md`、`archive/` 与 `reports/`。
- **手动引用**：在 Chat / Review 中可用 `@org` 或 Chat 会话内按 `C` 打开 Context Tray 勾选 `o`；可设 `vim.g.inkstone_ai_org_context = false` 关闭自动注入。

### 多文件操作与恢复

Refile、归档和恢复前请先保存两边的缓冲区。选择目标后按 `2` 确认，直接回车取消。若内容已变化，请刷新后重新选择。
Markdown 发起的 Refile 也能在 Agenda 非归档视图按 `u` 撤销。最近 30 条操作保留到重载或退出。归档用 `<leader>nU` 撤销。
若提示回滚失败或进程意外退出，请先核对源文件与目标文件，保留完整任务后再删除重复项。

表格菜单和 `:Org table` 的写入操作需确认（导出 CSV 及表内 `<M-h/l/j/k>` 移行移列直接生效，可用 `u` 撤销）。CSV 引号内的换行在表格中显示为 `<br>`，导出时还原。
`:Org capture` 支持补全自定义模板名。其余文本需确认后写入 Inbox。模板日期与优先级可直接在正文修改。

### 表格公式示例（GitHub/飞书自动隐藏）

```markdown
| 项目 | 单价 | 数量 | 小计 |
| :--- | ---: | ---: | ---: |
| 书籍 | 45.5 | 2 | 91.00 |
| 外设 | 199 | 1 | 199.00 |
| 合计 | | 3 | 290.00 |
<!-- calc: $4 = $2 * $3; %.2f | @last$3 = SUM($3); @last$4 = SUM($4); %.2f -->
```

> 使用 `:Org table calc` 或 `<leader>nT` 重算；支持 `SUM`/`AVG`/`MIN`/`MAX`/`COUNT`/`ROUND`/`ABS` 与 `@-$c` 累计余额。

### 高级过滤语法（Agenda `/`）

除 `空格=OR`、`逗号=AND` 和 `:tag` 外，还支持：`-:tag` / `-word` 排除、`prio=A` / `prio<=B`、`state=WAIT`、`effort<=1h`、`due=none`、`sched=none`、`has:repeater`。

其他辅助命令：`:Org sync init [remote_url]`、`:Org sync status`、`:Org table [menu|create|align|sort|calc|csv]`、`:Org refile`。

---

## 6. 常用配置项

在 `nvim/init.lua` 调用 `require("inkstone").setup()` **之前** 设置：

```lua
vim.g.inkstone_org_dir = "~/notes"         -- 全局笔记库根目录
vim.g.inkstone_org_include_repo = true     -- 是否自动聚合当前仓库 TODO.md / NOTES.md
vim.g.inkstone_org_agenda_days = 7         -- Agenda Upcoming 分区展望天数
vim.g.inkstone_org_auto_sync = false       -- 保存 ~/notes 内文件后是否自动触发 Git 同步
vim.g.inkstone_org_auto_sync_ms = 5000     -- 自动同步防抖延迟（毫秒）
vim.g.inkstone_org_cursor_hint = true          -- 编辑时在底部显示光标行上下文快捷键提示
vim.g.inkstone_org_enforce_dependencies = true -- 有未完成子任务时阻止将父任务标为 DONE
vim.g.inkstone_org_agenda_views = {}           -- 自定义 Agenda 预设视图列表
vim.g.inkstone_org_capture_templates = {}      -- 自定义或覆写 Capture 多行模板
```

---

## 7. 推荐日常工作节奏与 FAQ

### 轻量工作节奏

- **早上**：`<leader>na` 看一眼逾期与今日任务，`<leader>nj` 记下今天 3 件重点。
- **编码中**：冒出想法或发现技术债直接 `<leader>nc` 捕获（自动记下 `file:line`）；专注任务时 `<leader>ni` 计时。
- **下班前**：`<leader>na` 里快速把完成项切 `DONE`、`a` 归档，`<leader>nS` 推送同步。
- **周末**：`<leader>nw` 生成周报并按 `s` 归档到 `reports/`。

### 常见疑问

- **打开 `.md` 时按 `<Tab>` 会不会影响跳转或补全？**
  不会。非表格行 `<Tab>` 保留 `<C-i>` 前进跳转，折叠统一使用 `za`/`zA`/`<Right>`，Insert 模式下 `<Tab>` 用于表格切列与 `:tag` 标签补全。
- **刚打开 `.md` 文档会不会全部折叠成一团？**
  不会。默认 `foldlevel = 99`（全部展开），可用 `za`、`zA` 或 `<S-Tab>` 折叠。
- **为什么 `archive.md` 里的任务没有出现在 Agenda？**
  `collect_source_files()` 在扫描 Agenda 时会自动跳过 `archive.md`，避免历史任务干扰当下视线；但 `<leader>fn` 和 `<leader>nb` 仍可检索到它。
- **Windows 上 `~/notes` 路径是否可用？**
  可以。`org.lua` 会经 `vim.fn.expand` 与 `platform.normalize` 统一规范化路径分隔符。
- **计时记录保存在哪？会丢吗？**
  保存在 `stdpath("state")/inkstone_org/clock.json`（目录权限 `0755`），跨重启自动恢复已保存的计时和历史记录。
  若提示快照冲突或不可读，请检查 `clock.json`，再用 `:InkstoneReload` 重新读取。未保存的计时会在热重载时重试，状态栏显示 `! 计时未保存`。
  退出时若重试仍失败，Inkstone 会尝试在同目录保存 `clock.pending.*.json`。请对照主文件手动恢复缺失的记录，避免覆盖其他实例的更新。
