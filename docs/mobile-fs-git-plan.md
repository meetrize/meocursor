# MeoCursor — 手机「文件浏览」+「Git 变更 / 生成提交」升级方案

> 状态：**Phase 1–3 已落地**（2026-11-10）— Mac Bridge + Relay + Android 详情 Files/Git；远程提交默认关  
> 范围：Android App + Mac Bridge + Relay 协议扩展  
> 关联：[`android-relay-plan.md`](./android-relay-plan.md) · [`meocursor_app/docs/protocol.md`](../../meocursor_app/docs/protocol.md)

---

## 0. 一句话结论

两个功能都走既有三角色：**手机 → 公网 Relay → Mac Bridge（Outbound）**，Mac 在本机读盘 / 跑白名单 `git` /（可选）驱动 Cursor SCM，**绝不**在 Relay 落盘源码全文，**绝不**开放任意 shell。

你提的方向可行，但有几处必须先补齐，否则会不安全或做不稳：

1. 当前 snapshot 里打开项目只有 `id=label`（如 `meonote`），**没有绝对路径** → 文件/Git 无法可靠定位仓库。  
2. 当前 `command.result` 只有 `status/code/message`，**带不回目录列表 / 文件正文 / git status** → 协议必须扩展 `data`。  
3. 「触发 Cursor Git 面板自动生成提交消息并提交」依赖 **Accessibility 点 UI**，比 `sendPrompt` 更脆 → 必须做 **AX 主路径 + 可靠降级路径**，并要求手机二次确认。

---

## 1. 产品目标与验收

### 1.1 功能 A — 项目文件浏览器

| # | 能力 | 验收 |
|---|------|------|
| A1 | 项目详情进入「文件」Tab | 列出根目录条目（文件夹 / 文件） |
| A2 | 点文件夹进入 | 面包屑可回退；相对路径正确 |
| A3 | 点文件打开 | 文本代码只读查看（等宽字体、行号可选） |
| A4 | Markdown | `.md` 默认渲染预览，可切「源码」 |
| A5 | 大文件 / 二进制 | 明确提示，不崩、不拖垮流量 |
| A6 | 安全 | 无法 `../` 逃出项目根；敏感路径可拒绝 |

### 1.2 功能 B — Git 变更 + 生成提交

| # | 能力 | 验收 |
|---|------|------|
| B1 | 项目详情「Git」Tab | 看到 branch、脏文件列表、增删统计 |
| B2 | 点文件可看 diff 摘要 | 有截断上限；可选「拉更多」 |
| B3 | 「生成提交消息并提交」 | 手机确认后，Mac 侧完成生成 + commit；手机收到成功/失败 |
| B4 | 可追溯 | 结果带回 commit hash / 消息正文；失败有可读错误码 |

### 1.3 明确不做（本期）

| 不做 | 原因 |
|------|------|
| 手机编辑并写回文件 | 冲突与误写风险高；本期只读 |
| 手机任意 `git` 子命令 / shell | 违反既有安全边界 |
| Relay 缓存源码全文 | 隐私 L2/L3；只做短 TTL 转发 |
| 完美复刻 Cursor SCM 全部交互 | AX 成本过高；只覆盖「生成消息 + Commit」主路径 |
| 多仓 monorepo 智能根推断（仅启发式） | 先要求「项目根 = Cursor workspace 根」 |

---

## 2. 对你原想法的缺口与补强

### 2.1 路径身份问题（必补）

现状：

- 打开中项目：`id` ≈ 窗口 label（目录名）  
- 历史项目：`id` = 绝对路径  

若不改，文件浏览会猜 `~/Projects/<label>`（和自进化里一样，不可靠）。

**方案（推荐）：**

1. Snapshot 为每个打开项目增加 `path`（绝对路径）与 `gitRoot?`（若与 path 不同再填）。  
2. Mac 侧维护 `ProjectPathResolver`：`projectId` → 绝对路径（优先 snapshot.path；历史项目用 id；禁止仅凭 label 跨盘猜测——失败则返回 `path_unresolved`）。  
3. Android 所有 FS/Git 请求携带 `projectId`；**路径字段只用相对路径** `relPath`（POSIX，正斜杠，禁止 `..` 段）。

### 2.2 协议回传能力不足（必补）

现状 `command.result` 不能携带结构化数据。

**扩展（向后兼容）：**

```json
{
  "type": "command.result",
  "id": "cmd_…",
  "payload": {
    "commandId": "cmd_…",
    "status": "executed|failed",
    "code": "optional_error_code",
    "message": "optional human text",
    "data": { }
  }
}
```

旧客户端忽略 `data` 即可。  
大 payload 另设硬顶（见 §5），超限返回 `payload_too_large` + 分页游标。

### 2.3 「点 Cursor 自动生成提交」的脆弱性（必说清）

Cursor Source Control 的「Generate commit message」是 **UI 控件**，没有稳定公开 API。AX 选择器会随 Cursor 版本漂移。

**推荐策略：双轨**

| 轨 | 行为 | 稳定性 | 是否符合你的字面需求 |
|----|------|--------|----------------------|
| **B-AX（主愿景）** | Bridge 聚焦对应项目窗口 → 打开 SCM → 点 Generate → 等消息填入 → 点 Commit | 中低 | ✅ 正是 Cursor 面板能力 |
| **B-Local（保底）** | Bridge 白名单执行 `git status/diff`；用本地规则或「把 diff 摘要投进 Cursor Chat 让 Agent 生成消息再回传」；最终 `git commit -m`（仅已暂存） | 高 | ⚠️ 不是点 SCM 按钮，但结果等价且可验收 |

产品上建议：

1. 按钮文案：**「用 Cursor 生成并提交」**（走 B-AX）。  
2. AX 失败时弹：**「改用本机 Git 提交（需手机确认消息）」**，消息可先由 Mac 根据 `git diff --staged` 生成草稿，手机可改再提交（B-Local）。  
3. Mac 偏好增加开关：`remoteAllowGitCommit`（默认关或开但需配对设备确认）。

### 2.4 Staging 语义（你方案里易漏）

Cursor「生成提交消息」通常针对 **已暂存（staged）** 变更。

手机端必须展示：

- Staged / Unstaged / Untracked 分组  
- 若 staged 为空：禁止「生成并提交」，提示「请先在 Mac Cursor 里 Stage，或使用（可选）一键 Stage」  

**本期建议：**

- **默认不提供**手机端 `git add`（误 add 密钥风险）。  
- 可选 P1：`command.git.stage` 仅允许 `relPaths[]` 白名单 add，仍禁止 `add -A` 作为默认按钮。

### 2.5 敏感文件与流量（安全洞）

| 风险 | 缓解 |
|------|------|
| 读到 `.env` / 私钥 | 扩展名/路径黑名单；命中返回 `sensitive_blocked` |
| 巨大 `node_modules` | 目录列举默认隐藏常见大目录；可「显示隐藏项」 |
| 单文件 50MB | 硬顶例如 256KB 文本预览；超过只给 meta |
| 二进制 | `kind=binary`，不传 content |
| Relay 日志 | 只记 hash/长度，不记正文 |
| 手机误提交 | 二次确认 + 展示 shortstat + 可选「输入项目名末 4 位确认」 |

### 2.6 并发与窗口焦点

- 同一 `projectId` 同时只允许 1 个 commit 命令（Mac 侧串行队列已有 `commandSerial`，扩展即可）。  
- 文件浏览可并行但限流（每设备 2 个 in-flight query）。  
- Commit 前必须 `focusWorkspace(label)`；失败码复用 `no_matching_window` / `needs_accessibility`。

---

## 3. 总体架构

```text
┌─────────────┐   WS command.*    ┌─────────────┐   WS command.*    ┌──────────────────┐
│ Android App │ ───────────────► │ Relay       │ ───────────────► │ MeoCursor Bridge │
│ 文件/Git UI │ ◄─────────────── │ 转发+TTL    │ ◄─────────────── │ FS / git / AX    │
└─────────────┘   command.result  └─────────────┘   + data 载荷     └────────┬─────────┘
                                                                              │
                                                                     ┌────────▼────────┐
                                                                     │ 磁盘 + git +    │
                                                                     │ Cursor SCM (AX) │
                                                                     └─────────────────┘
```

原则：

- **查询类**（list / read / status / diff）：Mac 读本地，经 Relay **一次性**回传，`data` 默认不落盘。  
- **动作类**（commit）：与现有 `prompt.send` 一样走命令状态机 + 进度。  
- Relay **不解析**文件内容；只做鉴权、配对校验、大小限制、TTL。

---

## 4. 协议草案（v1 扩展）

### 4.1 新增命令类型

| type | 方向 | 说明 |
|------|------|------|
| `command.fs.list` | Device→Agent | 列目录 |
| `command.fs.read` | Device→Agent | 读文件（文本预览） |
| `command.git.status` | Device→Agent | status + branch + shortstat |
| `command.git.diff` | Device→Agent | 单文件或汇总 diff（截断） |
| `command.git.commit` | Device→Agent | 生成消息并提交（见 mode） |

进度仍用 `command.progress`；最终用扩展后的 `command.result`。

### 4.2 Payload 形状

#### `command.fs.list`

```json
{
  "projectId": "meonote",
  "relPath": "",
  "cursor": null,
  "limit": 200,
  "includeHidden": false
}
```

`data` 成功例：

```json
{
  "projectId": "meonote",
  "relPath": "Sources",
  "entries": [
    { "name": "MeoCursor", "kind": "dir", "mtime": 1731 },
    { "name": "a.swift", "kind": "file", "size": 1204, "mtime": 1731 }
  ],
  "nextCursor": null
}
```

#### `command.fs.read`

```json
{
  "projectId": "meonote",
  "relPath": "README.md",
  "maxBytes": 262144,
  "encoding": "utf-8"
}
```

`data`：

```json
{
  "relPath": "README.md",
  "kind": "text",
  "language": "markdown",
  "truncated": false,
  "size": 4096,
  "content": "# …"
}
```

`kind`: `text` | `binary` | `too_large` | `sensitive`。

#### `command.git.status`

```json
{ "projectId": "meonote" }
```

`data`：

```json
{
  "branch": "main",
  "upstream": "origin/main",
  "dirty": true,
  "staged": [{ "path": "a.swift", "status": "M" }],
  "unstaged": [{ "path": "b.kt", "status": "M" }],
  "untracked": [{ "path": "tmp.log", "status": "?" }],
  "shortstat": "2 files changed, 10 insertions(+), 3 deletions(-)"
}
```

#### `command.git.diff`

```json
{
  "projectId": "meonote",
  "relPath": "a.swift",
  "staged": true,
  "maxBytes": 131072
}
```

#### `command.git.commit`

```json
{
  "projectId": "meonote",
  "mode": "cursor_scm",
  "confirmToken": "user-tapped-confirm",
  "messageOverride": null
}
```

`mode`：

- `cursor_scm`：AX 点 Cursor Generate + Commit（你的主需求）  
- `local_git`：降级；若 `messageOverride` 非空则直接 `git commit -m`；为空则 Mac 生成草稿失败并要求手机带消息重试  

成功 `data`：

```json
{
  "mode": "cursor_scm",
  "commitHash": "abc1234",
  "message": "修复…",
  "branch": "main"
}
```

### 4.3 错误码（建议固定）

| code | 含义 |
|------|------|
| `agent_offline` | Mac 不在线 |
| `path_unresolved` | 项目路径解析失败 |
| `path_escape` | relPath 非法 / 越狱 |
| `not_found` | 文件或目录不存在 |
| `sensitive_blocked` | 敏感路径 |
| `too_large` | 超过上限 |
| `not_a_git_repo` | 无 .git |
| `nothing_staged` | 无暂存，拒绝提交 |
| `needs_accessibility` | AX 权限 |
| `no_matching_window` | 找不到项目窗口 |
| `scm_ui_not_found` | Cursor SCM 控件找不到（版本漂移） |
| `commit_failed` | git/AX 提交失败 |
| `rejected_by_preference` | Mac 关闭了远程 Git |
| `payload_too_large` | 回包过大 |

---

## 5. Mac Bridge 设计

### 5.1 新模块（建议落点）

```text
Sources/MeoCursor/Bridge/
  ProjectPathResolver.swift   // projectId → URL，jail
  BridgeFSService.swift       // list / read，黑名单，截断
  BridgeGitService.swift      // 白名单 git 子命令
  BridgeCursorSCMAutomator.swift  // Command Palette：generate / commit / push
  BridgeCommandHandler.swift  // 分发扩展
```

### 5.2 Path jail（核心）

```text
root = resolve(projectId)
abs  = root.appending(relPath)  // 标准化、解析 symlink 后
require abs.path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
       || abs == root
```

黑名单（可配置）：

- `.env`, `.env.*`, `*.pem`, `*.p12`, `id_rsa*`, `*.keystore`  
- `.git/` 内物体默认不可读（status/diff 走 git 命令，不直读对象）  
- 目录列举默认跳过：`node_modules`, `.git`, `build`, `DerivedData`, `.gradle`, `Pods`

### 5.3 Git 白名单（只允许 argv 模板）

允许：

- `git -C <root> rev-parse --abbrev-ref HEAD`  
- `git -C <root> status --porcelain=v2 -b`  
- `git -C <root> diff --stat` / `git diff --cached --stat`  
- `git -C <root> diff -- <path>` / `--cached`（path 已 jail）  
- `git -C <root> commit -m <msg>`（仅 `local_git` 且 msg 长度受限）  

禁止：任意 `-c`、`alias`、`!`、外部 pager；`GIT_DIR` 环境覆盖；`add -A` 默认入口。

### 5.4 Cursor SCM 自动化（B-AX）草图

1. `focusWorkspace(label)`  
2. 打开 Source Control（快捷键或菜单 AX，需实测当前 Cursor 版本）  
3. 定位「Generate commit message」按钮 / 菜单项并按压  
4. 轮询 Message 输入框直到非空或超时（如 45s）  
5. 定位 Commit 并按压  
6. 用 `git rev-parse HEAD` + `git log -1 --pretty=%B` 校验是否产生新提交  

失败则返回 `scm_ui_not_found` / 超时，Android 引导降级 `local_git`。

> 实现前用 1～2 天做 **Cursor 版本身土 AX 探针**（录控件树），把选择器写进可配置表，避免写死魔法字符串。

### 5.5 偏好项

| Key | 默认 | 含义 |
|-----|------|------|
| `remoteAllowFSBrowse` | true | 允许远程列目录/读文件 |
| `remoteAllowGitStatus` | true | 允许远程看 git |
| `remoteAllowGitCommit` | false→可改 true | 允许远程提交 |
| `remoteFSMaxFileBytes` | 262144 | 读文件上限 |
| `remoteGitCommitMode` | `cursor_scm_then_local` | 策略 |

---

## 6. Android UI 方案

### 6.1 信息架构

在现有「点项目」路径上增加 **项目详情**（若尚无独立页则新建）：

```text
项目详情：meonote          Mac● · 已连接
[ 会话 ] [ 文件 ] [ Git ]
```

### 6.2 文件 Tab

```text
meonote / Sources / MeoCursor
────────────────────────────────
📁 Bridge/
📁 Domain/
📄 Package.swift
📄 README.md
```

- 顶栏面包屑  
- 文件页：代码 Viewer（等宽）；`md` 用 Markwon/Compose Markdown 渲染 +「源码」切换  
- 加载态 / 空目录 / 被拦截敏感文件的说明

### 6.3 Git Tab

```text
branch: main ↑ origin/main
2 files changed, 10+, 3-
────────────────────────────────
STAGED
  M  Sources/.../BridgeAgent.swift
UNSTAGED
  M  docs/foo.md
UNTRACKED
  ?  tmp.apk
────────────────────────────────
[ 用 Cursor 生成并提交 ]
```

确认对话框必须展示：

- shortstat  
- staged 文件列表（可滚动）  
- 模式说明：将操作 Mac 上 Cursor / 或本机 git  

提交中展示 progress：`focusing → generating → committing → verifying`。

### 6.4 客户端状态机

- 每个 query：`Idle → Loading → Ready | Error`  
- 切换目录取消上一次 in-flight（避免乱序回包）  
- `commandId` 匹配后才落 UI  

---

## 7. Relay 改动（小）

1. 放行新 `command.*` 类型（设备→Agent 转发规则与现网一致）。  
2. 对 `command.result.data` **不落盘**；可选内存短缓存 ≤ 60s（仅便于断线重试，默认不做）。  
3. 单消息大小上限（例如 512KB～1MB），超出由 Agent 侧截断并标 `truncated`。  
4. 限流：每 device 对 `fs.*` / `git.*` 的 QPS（防误循环列举）。

---

## 8. 分阶段交付（建议）

### Phase 1 — 地基（先做，约 2～3 天）

- Snapshot 增加 `path`  
- `command.result.data`  
- `ProjectPathResolver` + jail  
- `fs.list` / `fs.read` + Android 文件 Tab（含 md 预览）  
- 黑名单与大小上限  

### Phase 2 — Git 只读（约 1～2 天）

- `git.status` / `git.diff`  
- Android Git Tab  
- Mac `remoteAllowGitStatus`  

### Phase 3 — 提交（约 3～5 天，含 AX 探针）

- 先落地 **`local_git` + 手机确认消息**（可立即验收）  
- 并行做 **Cursor SCM AX 探针** → `cursor_scm`  
- 产品开关与降级文案  
- E2E：配对 → 列目录 → 读 README → status → commit  

### Phase 4 — 打磨（可选）

- 目录搜索（`fd`/`git ls-files` 白名单）  
- 语法高亮  
- Stage 指定文件  
- 提交前展示 AI 消息草稿供手机编辑（AX 生成后回传消息，确认再 commit）

---

## 9. 我建议的「比原想法更完善」的点

1. **相对路径协议 + 绝对路径只留在 Mac**：手机永远不直接拿本机绝对路径做拼接通用逻辑（历史项目 id 虽是绝对路径，也只当 projectId 不透明字符串）。  
2. **先只读、后提交；提交默认关**：避免「连上就能改仓库历史」。  
3. **Commit 双轨**：满足「点 Cursor 生成」的产品叙事，同时有可回归的 `local_git` 验收轨。  
4. **Staged 为准**：与 Cursor SCM 一致，减少「手机以为会提交全部改动」的事故。  
5. **敏感文件黑名单 + 大目录默认折叠**：否则公网中转场景下隐私与流量都会爆。  
6. **结果校验**：AX 点了 Commit 不等于成功；必须 `git log -1` 核对。  
7. **UI 冷静态**：沿用最近连接层经验——查询失败显示可重试，不把整页打成「连接错误」。

---

## 10. 风险清单（开发前共识）

| 风险 | 等级 | 应对 |
|------|------|------|
| Cursor 升级导致 SCM AX 失效 | 高 | 选择器可配置；降级 local_git；版本矩阵手测 |
| 路径解析歧义（同名项目） | 中 | snapshot.path；冲突时让用户选历史绝对路径项 |
| 误提交密钥 | 高 | 不默认 add -A；黑名单；确认框；偏好默认关 commit |
| 公网流量费 / 卡顿 | 中 | 分页、截断、缓存目录列表于手机内存 |
| 锁屏 / 无焦点 | 中 | 复用既有错误码；提示打开 Mac 与辅助功能 |
| 多设备同时提交 | 中 | Mac 串行；第二请求 `busy` |

---

## 11. 待你确认的决策（确认后开工）

请直接拍板下面选项（不回则按【推荐】执行）：

1. **Commit 主路径**：  
   - 【推荐】`cursor_scm` 优先，失败降级 `local_git`  
   - 仅 AX  
   - 仅 local_git（最快上线）

2. **远程提交默认开关**：  
   - 【推荐】默认关，远程面板手动开  
   - 默认开  

3. **是否允许手机 Stage 文件**：  
   - 【推荐】本期不做  
   - 做指定文件 stage  

4. **文件只读预览上限**：  
   - 【推荐】256 KiB  
   - 512 KiB / 1 MiB  

5. **Markdown**：  
   - 【推荐】渲染 + 源码切换  
   - 仅源码  

6. **交付顺序**：  
   - 【推荐】Phase1 → 2 → 3  
   - 先 Git 提交再文件（不推荐）

---

## 12. 确认后的工程拆分（预告，尚未开发）

| 仓 | 改动 |
|----|------|
| `meocursor` | Resolver / FS / Git / SCM AX / Handler / Snapshot path / 偏好 |
| `meocursor_app/relay` | 放行命令类型、消息大小、限流 |
| `meocursor_app/android` | 项目详情三 Tab、Viewer、Git UI、命令客户端 |
| `meocursor_app/docs/protocol.md` | 冻结本节协议 |

---

**下一步：** 你确认 §11 决策（或给修改意见）后，再按 Phase 1 开工实现。  
本文档路径：`docs/mobile-fs-git-plan.md`。
