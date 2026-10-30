# MeoCursor — Cursor 信号备忘

实测日期：2026-10-29（本机 Cursor）；Busy 规则修订 2026-10-30

## 进程

| 信号 | 位置 | 备注 |
|------|------|------|
| 工作区 label | env `CURSOR_WORKSPACE_LABEL` | 经 `KERN_PROCARGS2` 读取 |
| Host 角色 | env `CURSOR_EXTENSION_HOST_ROLE` | `user` / `retrieval` / `always-local` / `agent-exec` |
| 进程标题 | argv 首段 / `VSCODE_PROCESS_TITLE` | `extension-host (role) label [n-m]` |

发现方式：`ps -axo pid=,command=` 筛 `Cursor` + `extension-host`，再对 pid 读 `KERN_PROCARGS2`。

**重要：** 每个打开的工作区都会常驻一个 `agent-exec` extension-host，**即使当前没有在跑 Agent**。  
因此一期 Busy **不能** 单靠 `agent-exec` 判定。

Busy 判定（落地）：

1. 读 jsonl **最后一条完整 JSON**（不要用「尾部 8KB 里是否出现过 `turn_ended`」——旧回合的 ended 会误伤）
2. 解析 **顶层** `type` / `role`（禁止对整行做 `"type":"turn_ended"` 子串匹配——正文里常有该字符串会误判 Idle）
3. 尾部读取须 **对齐 UTF-8 码点**（跳过 leading continuation bytes；失败则 lossy 解码）。禁止因截断落在中文字节中间导致整段 `String(encoding:)` 失败，进而把已 `turn_ended` 的文件误判成开放回合（假忙碌）
4. 若文件末尾在最后一条完整 `{…}` 之后仍有非空白内容（下一行 JSON 尚在缓冲）→ **BUSY**（`hasIncompleteTrailer`），即使末行完整对象已是 `turn_ended`
5. 若末行顶层 **不是** `turn_ended`，且满足其一 → **BUSY / streaming**：
   - `mtime` 年龄 ≤ `openTurnSoftWindow`（默认 180s）
   - 或存在 incomplete trailer
   - 或同 slug 侧信道热（见下）
6. 末行 **不是** `turn_ended` 时，size/mtime 刚增长也可 → **BUSY**：
   - `hot`：相对上次采样变大，且 `mtime` 年龄 ≤ `growingWindow`（3s）
   - `catchup`：采样间隔 ≥ `catchUpSampleGap`（2.5s）且相对上次采样变大（隔夜赶上）
7. 末行 **已是** `turn_ended` → **不得**再靠 hot/catchup 保持 Busy；仅当 incomplete trailer，或本轮采样相对 `sizeAtTurnEnded` 又变大且年龄 ≤ `growingWindow` 时短暂 Busy；稳定 ended 时每次把锚点重设为当前 size
8. 末行已是 `turn_ended` 且 `mtime` 在 `staleWindow`（8s）内 → **STALE**，之后 → **IDLE**
9. **侧信道**（`growingLabels`，可在尚无父 jsonl / 工具仍在跑时标 Busy）：
   - `agent-tools` / `terminals` 文件 `mtime` ≤ `sideActivityWindow`（45s）
   - `terminals/*.txt` 头含 `pid` 且无 `last_exit_code`，且 `mtime` ≤ `terminalRunningWindow`（90s）→ 命令仍在跑
   - **AgentStores**：仅当该 session 的父 jsonl **不存在**或末行**不是**稳定 `turn_ended` 时，才看
     `…/AgentStores/…/<sessionId>/.sync/index.sqlite-wal` 的 **size 增长**（≥4KB 且年龄 ≤12s）。
     **禁止**用 `sync.lock` / 单纯 mtime——结束后 lock 仍会每秒心跳，会造成假忙碌
   - 存在**无父 jsonl** 的会话目录，目录或子文件 `mtime` ≤ `parentlessSessionWindow`（180s）
   - `subagents/*.jsonl` 开放回合 / 增长（只参与 Busy，不进 Activity 列表）
10. 项目卡 Busy：
   - **优先**该 label **最新** parent session 的 `turnStatus == streaming`（旧会话无 `turn_ended` 不得顶住忙碌）
   - 或 `growingLabels` 含该 label（侧信道 / subagent / incomplete trailer）
   - 多项目互不串扰

扫描泵保活（防「放一夜后首次 AI 漏检」）：

- `DispatchSourceTimer` 1s + QoS `userInitiated`
- `ProcessInfo.beginActivity(.userInitiatedAllowingIdleSystemSleep)` 抗 App Nap（不阻止合盖休眠）
- `NSWorkspace.didWake` / `screensDidWake` / `sessionDidBecomeActive` / `NSApplication.didBecomeActive` → `forceScan`
- FSEvents 递归监视 `~/.cursor/projects` → 合批后 `forceScan`

## Transcript

路径：

```text
~/.cursor/projects/<slug>/agent-transcripts/<uuid>/<uuid>.jsonl
```

侧信道（更早 / 长工具保活 / 无父 jsonl）：

```text
~/.cursor/projects/<slug>/agent-tools/*
~/.cursor/projects/<slug>/terminals/*
~/.cursor/projects/<slug>/agent-transcripts/<sessionId>/          # 可暂无 <sessionId>.jsonl
~/.cursor/projects/<slug>/agent-transcripts/<sessionId>/subagents/*.jsonl
~/Library/Application Support/Cursor/AgentStores/cursor_agent_stores/<sessionId>/.sync/index.sqlite-wal
```

- Activity 列表排除 subagents；Busy 仍读 subagent 增长
- AgentStores：只认 wal **体积增长**，且忽略已 `turn_ended` 的 session；不要碰 `sync.lock`
- 本轮结束：文件末尾附近 `{"type":"turn_ended","status":"success"}`
- slug 示例：`Users-meetrice-Projects-meobrowser` → 显示名取末段 `meobrowser`；`Volumes-SSD4T-pro-meonote` → `meonote`

## 隐私

- 禁止采集 / 日志打印含 `crsr_`、`api-key`、`token=` 等字段
- UI 不渲染 message 正文，只元数据
