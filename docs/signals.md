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
4. 或 size/mtime 在 `growingWindow`（3s）内刚增长 → **BUSY**
5. 末行已是 `turn_ended` 且 `mtime` 在 `staleWindow`（8s）内 → **STALE**
6. 否则 → **IDLE**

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
