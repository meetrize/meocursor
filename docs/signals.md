# MeoCursor — Cursor 信号备忘

实测日期：2026-10-29（本机 Cursor）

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
3. 若末行顶层 **不是** `turn_ended`，且 `mtime` 在 `activeTurnWindow`（默认 45min，仅防遗弃文件）内 → **BUSY / streaming**  
   （长工具调用可能数分钟不写 jsonl，不能用短窗口）
4. 末行 **不是** `turn_ended` 时，size/mtime 刚增长也可 → **BUSY**：
   - `hot`：相对上次采样变大，且 `mtime` 年龄 ≤ `growingWindow`（3s）
   - `catchup`：采样间隔 ≥ `catchUpSampleGap`（2.5s）且相对上次采样变大（隔夜赶上）
5. 末行 **已是** `turn_ended` → **不得**再靠 hot/catchup 保持 Busy；仅当本轮采样相对 `sizeAtTurnEnded` 又变大（下一行 JSON 尚在缓冲）且年龄 ≤ `growingWindow` 时短暂 Busy，并**每次**把 ended 锚点重设为当前 size（禁止永久粘住）
6. 末行已是 `turn_ended` 且 `mtime` 在 `staleWindow`（8s）内 → **STALE**，之后 → **IDLE**
7. 项目卡 Busy **只**由该 label 下、且仍在 `activeTurnWindow` 内的 session 的 `turnStatus == streaming` 决定（多项目互不串扰；已 ended 的 session 不顶住忙碌）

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

- 排除：`…/subagents/…`
- 本轮结束：文件末尾附近 `{"type":"turn_ended","status":"success"}`
- slug 示例：`Users-meetrice-Projects-meobrowser` → 显示名取末段 `meobrowser`；`Volumes-SSD4T-pro-meonote` → `meonote`

## 隐私

- 禁止采集 / 日志打印含 `crsr_`、`api-key`、`token=` 等字段
- UI 不渲染 message 正文，只元数据
