# MeoCursor — Cursor 信号备忘

实测日期：2026-10-29（本机 Cursor）；Busy 规则修订 2026-10-30（多信号融合 / MeoLaunch 长间隔）

## 进程（按工作区 label 独立）

| 信号 | 位置 | 备注 |
|------|------|------|
| 工作区 label | env `CURSOR_WORKSPACE_LABEL` | 经 `KERN_PROCARGS2` 读取 |
| Host 角色 | env `CURSOR_EXTENSION_HOST_ROLE` | `user` / `retrieval` / `always-local` / `agent-exec` |
| 进程标题 | argv / `VSCODE_PROCESS_TITLE` | `extension-host (role) label [n-m]`（env 缺失时回退） |

发现方式：libproc 枚举 Cursor 进程 → `KERN_PROCARGS2` 读 argv/env（不 spawn `ps`）。

**重要：** 每个打开的工作区都会常驻一个 `agent-exec` extension-host，**即使当前没有在跑 Agent**。  
因此 **禁止** 单靠 `agent-exec` 判定 Busy。

每个 open label **独立**融合，互不串扰。调试：`/tmp/meocursor-project-signals.txt`。

## Busy 判定（落地 · 多信号 OR）

项目卡 Busy = 下列 **任一** 为真（均限定在该 label 的最新 parent session）：

### A. Transcript 主信号

1. 读 jsonl **最后一条完整 JSON**（不要用「尾部 8KB 里是否出现过 `turn_ended`」）
2. 解析 **顶层** `type` / `role`（禁止对整行做 `"type":"turn_ended"` 子串匹配）
3. 尾部读取须 **对齐 UTF-8**；失败则 lossy。禁止因截断中文导致误判
4. 末尾 incomplete trailer → **BUSY**
5. 末行不是 `turn_ended`，且满足 → **streaming / Busy**：
   - 末行 `user` 且年龄 ≤ `userAwaitExecWindow`（45min）
   - 或末行 `assistant` 且年龄 ≤ `assistantSoftEndGrace`（25s）
   - 或 incomplete trailer
   - 或侧信道热且末行 user/assistant、年龄 ≤ `agentExecSupportWindow`
6. size/mtime 增长（hot 3s / catch-up）→ **BUSY**
7. 末行 **已是** `turn_ended` → 不得靠 hot/catchup；仅 incomplete 或越过 `sizeAtTurnEnded` 锚点短 Busy
8. **Soft-quiet**：完整 assistant 尾、无增长、年龄 > grace → `idleUnknown`（**不是** `ended`）

### B. agent-exec 支撑（覆盖长工具 / 思考间隔）

- 有 `agent-exec` **且** 最新 session **不是** confirmed `turn_ended`
- 末行 `user`：年龄 ≤ `userAwaitExecWindow`（45min）→ **BUSY**（模型长时间不刷 jsonl）
- 末行 `assistant`：年龄 ≤ `agentExecSupportWindow`（10min）且 streaming/idleUnknown → **BUSY**
- → `BusyReason.agentExec`（可与 growth 合成 `.both`）
- 典型 MeoLaunch：对话中 jsonl 停写，但回合未 `turn_ended`，仍显示忙碌

### C. 侧信道（`growingLabels`，按 slug 并发探测）

- `agent-tools` mtime ≤ 60s
- `terminals/*.txt` 仍 running 且 mtime ≤ 30s（忽略冷背景 server）
- **AgentStores** wal **体积增长**（≥2KB，年龄 ≤20s）；父 jsonl 已稳定 `turn_ended` 则忽略；禁止 `sync.lock` mtime
- 无父 jsonl 的 session 目录 / 子文件 mtime ≤ 180s
- `subagents/*.jsonl` 开放回合 / 增长（只参与 Busy，不进 Activity）

### D. 结束态

- 末行 `turn_ended` 且年龄 < `staleWindow`（8s）→ **STALE**，之后 **IDLE**
- soft-quiet + 无 agent-exec 支撑 + 超 support 窗 → **IDLE**

## Transcript 路径

```text
~/.cursor/projects/<slug>/agent-transcripts/<uuid>/<uuid>.jsonl
~/.cursor/projects/<slug>/agent-tools/*
~/.cursor/projects/<slug>/terminals/*
~/Library/Application Support/Cursor/AgentStores/cursor_agent_stores/<sessionId>/.sync/index.sqlite-wal
```

## 扫描泵

- `DispatchSourceTimer` 1s + QoS `userInitiated`
- `ProcessInfo.beginActivity(.userInitiatedAllowingIdleSystemSleep)` 抗 App Nap
- Wake / becomeActive → `forceScan`（清 growth baseline）
- FSEvents：`~/.cursor/projects` **与** AgentStores 根目录（各自独立 watcher）
- 侧信道：`concurrentPerform` 按 slug 并行；`samples` 加锁

## 隐私

- 禁止采集 / 日志打印含 `crsr_`、`api-key`、`token=` 等字段
- UI 不渲染 message 正文，只元数据
