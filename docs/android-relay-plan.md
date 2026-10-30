# MeoCursor — Android 手机端 + 中转服务完整方案

> 产品：在现有 macOS Portal 之外，增加 **原生 Android App**，通过公网/可控中转服务远程查看本机 Cursor 项目状态、会话摘要，并向 Mac 端投递提示词  
> 技术建议：Android Kotlin + 中转服务（Go / Node / Cloudflare Worker 任选）+ MeoCursor 内嵌「Bridge Agent」  
> 状态：**开发中**（2026-10-30）— Relay + Mac Bridge + Android 骨架已落地  
> 工程：[`meocursor_app`](../../meocursor_app)（Relay / Android）；Mac Bridge 在本仓 `Sources/MeoCursor/Bridge/`  
> 协议：[`meocursor_app/docs/protocol.md`](../../meocursor_app/docs/protocol.md)  
> 关联：[`design.md`](./design.md) · [`phase1-plan.md`](./phase1-plan.md) · [`evolution-plan.md`](./evolution-plan.md) · [`toolbar-mode-plan.md`](./toolbar-mode-plan.md)

---

## 0. 一句话结论

**不要把「Web API」直接开在内网 Mac 上给手机打。**  
正确形态是：**Mac 主动连出到中转服务（Outbound）**，手机也连同一中转；中转只做鉴权、会话绑定、状态缓存与消息转发。  
手机永远不直连家里的 Mac IP；Mac 永远不必做端口映射 / 公网暴露。

```text
┌─────────────┐         WSS/HTTPS          ┌──────────────────┐         WSS/HTTPS         ┌─────────────────┐
│  Android    │ ─────────────────────────► │  Relay Server    │ ◄─────────────────────── │  MeoCursor.app  │
│  原生 App   │   拉状态 / 推提示词 / 收事件 │  (公网或自建 VPS) │   上报快照 / 收命令 / ACK │  Bridge Agent   │
└─────────────┘                            └──────────────────┘                           └────────┬────────┘
                                                                                                   │
                                                                                                   ▼
                                                                                          Cursor IDE（本机 AX 粘贴发送）
```

这与「给本应用做一个 Web API」的直觉不矛盾：API 仍存在，但 **宿主是中转服务 + Mac 上的本地 Bridge**，而不是把 HTTP 监听绑在内网 Mac 的 0.0.0.0。

---

## 1. 背景与目标

### 1.1 动机

用户离开办公桌后仍希望：

1. 一眼看到 Mac 上 Cursor 开了哪些项目、谁在 Busy  
2. 翻看每个项目最近会话的提示词 / 回答摘要  
3. 在手机上写一句提示词，投到 Mac 端对应项目的 Cursor 输入框并发送  

现有 MeoCursor 已具备本机能力（进程扫描 + transcript 索引 + Accessibility 粘贴发送），缺的是 **跨网络可达的安全通道**。

### 1.2 产品目标（Mobile Phase 0 / MVP）

| # | 能力 | 验收标准 |
|---|------|----------|
| 1 | 项目状态墙 | 手机看到与 Mac Portal 一致的打开项目列表 + Busy/Idle/Stale |
| 2 | KPI | 打开数 / 忙碌数 / 会话数；Mac 在线 / Cursor 在线 |
| 3 | 会话列表 | 按项目或跨项目查看最近 transcript（摘要级） |
| 4 | 会话详情 | 查看该会话最近一轮提示词 + AI 回答（可截断） |
| 5 | 远程投递提示词 | 选中项目 → 输入 → 发送 → Mac 执行 `sendPrompt` → 手机收到成功/失败 |
| 6 | 实时性 | 状态变化 ≤ 2s 级到达手机（取决于上报间隔） |
| 7 | 安全配对 | 手机与 Mac 必须配对后才能读写；无配对则不可见 |

### 1.3 非目标（本期明确不做）

| 不做 | 原因 |
|------|------|
| 在手机上完整回放整段 jsonl 全文 | 流量/隐私/实现成本高；MVP 用摘要 + 可选「拉更多」 |
| 手机直接控制 Cursor 取消对话 / 切模型 | 无稳定公开 API；AX 序列脆弱 |
| 手机端跑 Agent / 调 Cursor SDK | 产品边界是「遥控本机 IDE」 |
| 上架 Google Play 正式分发（可后置） | 先侧载 / 内测通道 |
| 把中转做成多租户 SaaS 商业化 | 先单用户 / 家庭自用 |
| iOS 客户端 | 可复用同一 API；本期只做 Android |
| 在内网 Mac 上对公网开端口 | 安全与 NAT 双输 |

### 1.4 与现有能力的映射

| 手机需求 | Mac 现有落点 | 改造点 |
|----------|--------------|--------|
| 项目状态 | `PortalSnapshot.projects` / `PortalKPI` / `CursorPresence` | 序列化后上报 Relay |
| 会话历史 | `TranscriptSession` + `TranscriptPreviewReader` | 上报摘要；详情按需拉取 |
| 发送提示词 | `PortalViewModel.sendPrompt` → `CursorWindowFocuser` | Bridge 消费 `prompt.send` 命令 |
| 历史项目 | `historicalProjects` + `CursorLauncher` | MVP 可选只读；打开项目可 P1 |
| 自进化区 | `Evolution*` | **P2**，手机不做 |

---

## 2. 拍板决策（建议默认，开发前可改）

| # | 决策 | 选择 | 备选 |
|---|------|------|------|
| 1 | 网络拓扑 | **Mac Outbound + 公网 Relay** | 仅同 Wi‑Fi 局域网；或 Tailscale 直连 |
| 2 | 实时通道 | **WebSocket（双向）** + REST 补拉 | 纯轮询（简单但费电） |
| 3 | 中转实现 | **Node.js（已实现）** — 本机无 Go | 日后可换 Go |
| 4 | Android | **Kotlin + Jetpack Compose**（`meocursor_app/android`） | — |
| 5 | 配对 | **Mac 短码 → 手机手动输入**（QR 可后补） | — |
| 6 | 鉴权 | **device token + agent token**（Keychain / DataStore） | — |
| 7 | 对话正文上云 | **默认开 L1 摘要**（Mac 偏好可关） | — |
| 8 | 提示词执行 | 复用 AX `sendPrompt` | — |
| 9 | Mac 离线 | 醒目离线 + 命令失败 `agent_offline`；TTL 120s | — |
| 10 | 仓库形态 | **`meocursor_app` 独立仓放 Relay/Android**；Bridge 在本仓 | — |
| 11 | TLS | 生产 WSS；**本机明文 `http://127.0.0.1:8787` 联调** | — |
| 12 | 多 Mac | MVP **单 Mac** | P1 |
| 13 | 打开历史项目 | **纳入 MVP**（`command.project.open`） | — |
| 14 | 防睡眠 | **纳入 MVP**（在线时 `caffeinate -dims`，默开） | — |
| 15 | 公网 | 用户已有服务器与域名；部署见 `meocursor_app/docs/deploy.md` | — |

---

## 3. 总体架构

### 3.1 三角色

| 角色 | 运行位置 | 职责 |
|------|----------|------|
| **MeoCursor Bridge Agent** | 用户 Mac（嵌在现有 App 内或同进程模块） | 读 `PortalSnapshot`；推送增量；拉取并执行远程命令；回报结果 |
| **Relay Server** | VPS / 家庭公网机 / 云函数+WS | 鉴权、配对、房间（mac↔phones）、状态缓存、命令队列、限流审计 |
| **Android App** | 用户手机 | UI；订阅状态；浏览会话；编辑并发送提示词；展示 ACK/错误 |

### 3.2 为什么是「中转」而不是「Mac 上开 API」

| 方案 | 优点 | 致命问题 |
|------|------|----------|
| A. Mac 监听 HTTP，手机直连局域网 IP | 实现快 | 出门不可用；换 Wi‑Fi 就断；暴露面大 |
| B. Mac 做端口映射 / DDNS | 出门可用 | 公网裸奔 Cursor 旁路控制；证书与防火墙难 |
| C. **Mac 主动连 Relay（推荐）** | 穿透 NAT；无入站端口；易鉴权；可审计 | 需一台常开的中转；有一点延迟 |
| D. Tailscale / ZeroTier 组网后直连 Mac | 安全、少中间人 | 手机装客户端；仍建议 Mac 只对本机或 Tailscale IP 监听；运维心智不同 |

**建议：** 主路径走 **C**；高级用户可选 **D**（Relay 可部署在「仅 Tailscale 可达」的机器上，进一步缩小暴露）。

### 3.3 数据主权分层

```text
敏感度 L0  元数据：项目名、Busy/Idle、会话 id、mtime、是否在线
敏感度 L1  摘要：最近提示词 / 回答截断（默认 ≤ 2KB）
敏感度 L2  全文：完整 jsonl 段落（默认不上云；按需临时拉取，短 TTL）
敏感度 L3  控制面：发送提示词正文、配对密钥、token
```

策略：

- L0 **始终**可同步（产品核心）  
- L1 需用户在 Mac「远程同步」开关中开启  
- L2 仅手机点「加载更多」时，Mac 经 Relay **一次性**推送，Relay **不落盘**或极短缓存（≤ 60s）  
- L3 全程 TLS；Relay 日志只记 hash / 长度，不记正文  

### 3.4 信任边界

```text
Android 只信任：持有 valid device token 的 Relay API
Relay  只信任：持有 valid agent/device token 的连接
Mac    只信任：配对成功的 agent 身份；执行命令前校验 projectId 属于本机快照
```

Mac **绝不**执行「任意 shell」类命令。允许的命令白名单见 §6.3。

---

## 4. Android App — 功能与界面

### 4.1 信息架构（底部 4 Tab）

```text
┌────────────────────────────────────┐
│  状态 / 项目 / 会话 / 我的          │  ← BottomBar
└────────────────────────────────────┘
```

| Tab | 名称 | 职责 |
|-----|------|------|
| 1 | **状态** | KPI + Mac/Cursor 在线条 + Busy 项目高亮列表（盯盘） |
| 2 | **项目** | 全部打开项目（可含历史只读）；点入项目详情 |
| 3 | **会话** | 跨项目 Activity Feed；可按项目过滤 |
| 4 | **我的** | 配对、同步偏好、通知、关于、退出配对 |

另：**全局「写提示词」FAB**（或状态页底部 Composer），始终可见但需先选目标项目。

### 4.2 关键线框

#### 4.2.1 状态页（首屏）

```text
┌──────────────────────────────────────┐
│ MeoCursor          Mac ● 在线  12:56 │
│ Cursor ● 运行中 · 3 项目 · 1 忙碌    │
├──────────────────────────────────────┤
│  打开 3     忙碌 1     会话 12       │  KPI 三格
├──────────────────────────────────────┤
│ ● meonote          BUSY   2s 前      │
│ ○ meostock         IDLE   11:22      │
│ ○ meobrowser       IDLE   昨日       │
├──────────────────────────────────────┤
│ 目标：meonote              [更换]    │
│ ┌──────────────────────────────────┐ │
│ │ 在手机上写提示词…                 │ │
│ └──────────────────────────────────┘ │
│                        [ 发送到 Mac ] │
└──────────────────────────────────────┘
```

视觉约定（对齐现有 Portal，避免「AI 紫渐变」）：

- 浅色底 + 白面板；Busy `#E24B2E` 呼吸点；Idle `#1AA36A`；Stale `#C48A0A`  
- 字体：中文用系统无衬线；等宽用于时间 / 短 id  
- 首屏只干一件事：**盯盘 + 快速投递**

#### 4.2.2 项目详情

```text
meonote                         ● BUSY
路径摘要 / 会话数 / 最近活跃
────────────────────────────────
最近会话
  · 12:35  进行中  「帮我修安装脚本…」
  · 11:02  已结束  「加一个工具条模式…」
────────────────────────────────
[ 设为提示词目标 ]   [ 打开会话列表 ]
```

#### 4.2.3 会话列表 / 详情

- 列表行：项目名 · 时间 · 状态点 · 提示词一行摘要  
- 详情：提示词块 + 回答块（可折叠）；底部「基于此继续写」→ 预填 Composer  
- **不提供** Finder 定位（手机无意义）；可显示 session uuid 短码便于口头对齐

#### 4.2.4 发送流程 UI

1. 选择目标项目（默认上次；Busy 项目可一键选）  
2. 输入文本（支持多行）  
3. 点发送 → 按钮进入 `投递中`  
4. 结果：  
   - `queued`：已到 Relay，等 Mac  
   - `delivered`：Mac 已收到  
   - `executed`：AX 发送成功  
   - `failed`：展示错误文案（无辅助功能 / 找不到窗口 / Mac 锁屏等）  
5. 可选：发送成功后自动跳到该项目会话列表并高亮「等待新回复」

#### 4.2.5 配对页（首次启动）

```text
1. 打开 Mac 上 MeoCursor → 设置 → 远程访问 → 显示配对码
2. 扫 QR 或手动输入 8 位码（5 分钟有效）
3. 绑定成功 → 进入状态页
```

### 4.3 功能清单（分优先级）

#### P0 — MVP（必须）

- [ ] 配对 / 解除配对  
- [ ] 实时项目列表 + KPI + 在线状态  
- [ ] 跨项目会话列表（摘要）  
- [ ] 会话详情（L1 摘要）  
- [ ] 远程发送提示词 + 结果回执  
- [ ] Mac 离线 / Cursor 未运行空态  
- [ ] 基础推送：Busy 变化、发送失败（可选系统通知）

#### P1 — 好用

- [ ] 历史项目只读列表  
- [ ] 「打开历史项目」命令（调 Mac `CursorLauncher`）  
- [ ] 按项目过滤 Feed  
- [ ] 提示词草稿本地保存  
- [ ] 发送队列（Mac 短暂掉线 ≤ N 分钟）  
- [ ] 多 Mac 切换  
- [ ] 深色模式跟随系统  
- [ ] 生物识别锁定 App（内容敏感时）

#### P2 — 增强

- [ ] 自进化固定提问快捷芯片  
- [ ] L2 按需拉长文  
- [ ] 语音输入转提示词  
- [ ] 手表 / 磁贴（Busy 数）  
- [ ] iOS 客户端复用 API  

### 4.4 Android 技术建议

| 项 | 建议 |
|----|------|
| 语言 UI | Kotlin + Jetpack Compose |
| 网络 | OkHttp + 官方/自研 WS 客户端 |
| 状态 | 单 Activity；`ViewModel` + `StateFlow` |
| 本地 | DataStore（token、偏好）；Room 仅缓存最近快照（可选） |
| 推送 | 有 Relay 长连时可先不做 FCM；后台被杀后用 FCM data 唤醒（P1） |
| 最低 SDK | 26+（Android 8） |
| 包名 | `com.meetrice.meocursor`（或 `.mobile`） |

### 4.5 交互与边界文案（必须写进 App）

远程发送 **不是**「云端 Agent」，而是「遥控你的 Mac 往 Cursor 里粘贴」。需在 UI 明示：

> 将通过你的 Mac 上已打开的 Cursor 窗口发送。请确保 Mac 未休眠、未锁屏，且 MeoCursor 已授予辅助功能权限。

失败文案与 Mac 侧对齐（见现有 `lastFocusError`）。

---

## 5. Mac 端（MeoCursor）如何与服务端通信

### 5.1 嵌入方式

在现有 App 内新增模块（同进程，最省事）：

```text
Sources/MeoCursor/
  Bridge/
    BridgeAgent.swift          // 连接、心跳、重连
    BridgeProtocol.swift       // 编解码信封
    BridgeSnapshotEncoder.swift
    BridgeCommandHandler.swift // 执行白名单命令
    BridgeSettingsView.swift   // 偏好：开关、配对、Relay URL
```

**不建议**再做一个独立菜单栏守护进程（除非未来要「关 Portal 仍在线上」——可列为 P1）。

### 5.2 连接生命周期

```text
用户打开「启用远程访问」
  → 读取 Preferences: relayURL, agentToken（若无则走配对）
  → BridgeAgent.connect()  // WSS
  → hello { agentId, appVersion, protocolVersion }
  → server: hello_ok / need_pair
  → 定时 snapshot.push（默认 1s 与本机刷新对齐，或有 diff 才发）
  → 收 command.* → 执行 → command.result
  → 心跳 ping/pong（15–30s）
  → 断线指数退避重连（1s → 30s 封顶）
```

### 5.3 上报内容（Snapshot）

复用 `PortalSnapshot`，导出精简 DTO（避免把本地 `fileURL` 绝对路径无差别上传；可上传 **hash 后的 path id** 或仅 label/slug）：

```json
{
  "type": "snapshot.full",
  "ts": 1730265600,
  "presence": "running",
  "kpi": { "projects": 3, "busy": 1, "sessions": 12 },
  "projects": [
    {
      "id": "meonote",
      "label": "meonote",
      "activity": "busy",
      "sessionCount": 2,
      "lastActivityAt": 1730265590
    }
  ],
  "historical": [ { "id": "…", "label": "meostock" } ],
  "feed": [
    {
      "id": "uuid",
      "projectId": "meonote",
      "modifiedAt": 1730265590,
      "turnStatus": "streaming",
      "promptPreview": "…",
      "answerPreview": "…",
      "open": true
    }
  ],
  "privacy": { "includeBody": true, "maxPreviewChars": 2000 }
}
```

增量：

```json
{ "type": "snapshot.diff", "ts": …, "projects": […changed…], "feedUpserts": […], "feedRemoves": [] }
```

首连或版本漂移时强制 `snapshot.full`。

### 5.4 接收命令

`BridgeCommandHandler` 只处理白名单（§6.3）。执行 `prompt.send` 时：

1. 校验 `projectId` 在当前 `projects` 中（或允许历史项目则走 launcher — P1）  
2. 调用现有 `viewModel.sendPrompt` / `CursorWindowFocuser.sendPrompt`  
3. 回传 `command.result`（含错误枚举）  

**线程：** 网络 IO 在后台；AX 操作必须回主线程（与现有一致）。

### 5.5 Mac 端设置 UI（最小）

偏好 / 独立面板：

| 控件 | 说明 |
|------|------|
| 启用远程访问 | 总开关 |
| Relay 地址 | 默认官方/自建 URL |
| 配对 | 显示 QR + 短码；「重新配对」作废旧 token |
| 同步对话摘要 | L1 开关（默认关更安全，或默认开更易用——**产品需二选一，建议默认开但首次弹窗确认**） |
| 已配对设备列表 | 名称 / 最后在线 / 撤销 |
| 连接状态 | 已连接 / 重连中 / 错误 |

### 5.6 系统约束（用户常忽略，必须写进产品）

远程发送依赖本机 GUI 自动化，下列任一不满足都会失败：

| 条件 | 不满足时现象 |
|------|----------------|
| Mac 未睡眠 | 整机无响应 / Agent 断线 |
| 用户已登录图形会话 | 锁屏后 AX 常失败 |
| MeoCursor 在跑 | Bridge 不在线 |
| 辅助功能已授权 | `needsAccessibility` |
| 目标项目 Cursor 窗口存在 | `noMatchingWindow` |
| 剪贴板可写 | 粘贴失败（少见） |

**缓解（方案层）：**

- Mac 侧可选「防止闲置睡眠」（`caffeinate` 或 IOKit assertion）——需用户显式同意  
- 锁屏检测：失败时返回 `mac_locked`，手机提示「请解锁 Mac」  
- P1：命令改为「写入待发送队列」，用户回座位一键清空——降低强制解锁压力  

### 5.7 与本机刷新泵的关系

不要另起一套扫描。Bridge **订阅** `PortalViewModel` 已有快照：

```text
FusionEngine → PortalViewModel.snapshot
                    │
                    ├──► Portal UI
                    └──► BridgeAgent.publisher（diff → Relay）
```

这样手机状态与大屏天然一致，也避免双倍扫盘。

---

## 6. 中转服务（Relay）如何实现

### 6.1 职责边界（薄中转）

| 做 | 不做 |
|----|------|
| TLS 终结、鉴权、配对 | 读用户 `~/.cursor` |
| 维护 `agentId ↔ deviceIds` 房间 | 解析 jsonl、跑 AI |
| 缓存最近一份 snapshot（内存 + 可选 Redis） | 永久存对话正文 |
| 命令队列（短 TTL） | 任意插件市场 |
| 限流、审计日志（元数据） | 替用户保管 Cursor 登录态 |

### 6.2 推荐技术选型

**方案 R1（推荐自建）：Go + gorilla/websocket 或 nhooyr/websocket + chi**

- 单静态二进制，systemd / Docker 部署简单  
- 并发连接模型清晰  

**方案 R2：Node.js + ws + Fastify**

- 迭代快；与 JSON 协议亲和  

**方案 R3：Cloudflare Workers + Durable Objects**

- 免管 VPS；全球边缘；适合低 QPS 个人用  
- 需验证长连接计费与限制  

MVP 建议 **R1 或 R2 一台小 VPS（1 核 1G 足够）**。

### 6.3 协议草案（WebSocket 信封）

所有消息：

```json
{
  "v": 1,
  "id": "uuid",           // 请求/命令 id；事件可空
  "type": "snapshot.full",
  "ts": 1730265600,
  "payload": { }
}
```

#### 连接身份

- Header：`Authorization: Bearer <token>`  
- 或首帧 `auth { role: "agent"|"device", token }`  

#### Agent → Relay

| type | 含义 |
|------|------|
| `hello` | 版本、能力集 |
| `snapshot.full` / `snapshot.diff` | 状态 |
| `command.result` | 命令执行结果 |
| `pair.offer` | 生成短码（也可走 REST） |
| `ping` | 心跳 |

#### Device → Relay

| type | 含义 |
|------|------|
| `hello` | 版本 |
| `subscribe` | 订阅某 `agentId`（须已配对） |
| `command.prompt.send` | 投递提示词 |
| `command.project.open` | P1 打开历史项目 |
| `session.get` | 请求 L2 详情（Relay 转 Mac） |
| `ping` | 心跳 |

#### Relay → Device

| type | 含义 |
|------|------|
| `snapshot.full` / `diff` | 转发或自缓存打出 |
| `agent.presence` | online/offline |
| `command.progress` | queued / delivered / executed / failed |
| `error` | 鉴权失败等 |

#### 命令白名单（payload）

```json
// prompt.send
{
  "type": "command.prompt.send",
  "id": "cmd-…",
  "payload": {
    "projectId": "meonote",
    "text": "……",
    "clientMeta": { "app": "android", "v": "0.1.0" }
  }
}
```

**明确禁止：** `shell.exec`、`file.write`、任意路径读取、改系统设置。

### 6.4 REST 辅助 API（可与 WS 并存）

便于调试与配对：

| Method | Path | 说明 |
|--------|------|------|
| `POST` | `/v1/pair/start` | Mac 持 agent 临时凭证申请短码 |
| `POST` | `/v1/pair/complete` | 手机提交短码 → 得 deviceToken + agentId |
| `GET`  | `/v1/agents/:id/snapshot` | 拉最近缓存（手机冷启动） |
| `GET`  | `/v1/health` | 探活 |
| `DELETE` | `/v1/devices/:id` | 撤销设备 |

配对短码：8 位，5 分钟，一次性；失败超限锁定。

### 6.5 数据模型（Relay 侧）

```text
Agent
  id, name, tokenHash, createdAt, lastSeenAt, protocolVersion

Device
  id, agentId, name, tokenHash, createdAt, lastSeenAt, platform

PairingCode
  code, agentId, expiresAt, consumedAt

SnapshotCache
  agentId → { json, updatedAt }   // 内存为主

CommandQueue
  id, agentId, deviceId, type, payload, status, createdAt, expiresAt
```

持久化：SQLite（单机）或 Postgres（多实例）。MVP SQLite 足够。

### 6.6 命令状态机

```text
accepted → queued → delivered → executed
                         ↘ failed
              ↘ expired（TTL，建议 120s）
```

手机 UI 按状态展示；过期后提示「Mac 未及时处理，请重试」。

### 6.7 部署拓扑

```text
Internet
   │
   ├─ Android ──WSS──►  Caddy/Nginx (TLS) ──► Relay :8080
   │
   └─ Mac MeoCursor ──WSS──► 同上
```

环境变量示例：

```bash
RELAY_LISTEN=:8080
RELAY_DATABASE_URL=sqlite://./relay.db
RELAY_TOKEN_PEPPER=...
RELAY_MAX_PREVIEW_CHARS=4000
RELAY_CMD_TTL_SEC=120
RELAY_RATE_LIMIT_PER_DEVICE=30/min
```

### 6.8 安全清单（服务端）

- [ ] 全站 HTTPS；禁明文 WS 上生产  
- [ ] token 只存 hash（argon2id / scrypt）  
- [ ] 每设备独立 token；撤销即时踢下线  
- [ ] 命令与 snapshot 按 `agentId` 强隔离（防串房）  
- [ ] 速率限制：发送提示词、配对尝试  
- [ ] 正文日志默认关闭；开启须采样且打码  
- [ ] 定期清理过期 PairingCode / 命令  
- [ ] 可选：IP 允许列表（家庭出口固定时）  

---

## 7. 端到端时序

### 7.1 配对

```text
Mac                Relay                 Android
 |-- pair/start -->|                      |
 |<- code+QR ------|                      |
 |                 |<-- pair/complete ----|
 |                 |--- deviceToken ------|
 |<- device.joined-|                      |
 |                 |                      |
```

### 7.2 状态同步

```text
Mac  snapshot.diff ──► Relay ──► 所有已订阅 Device
Device 冷启动 GET /snapshot 或 subscribe 后收 full
```

### 7.3 远程提示词

```text
Android  command.prompt.send
   → Relay 校验配对、入队、标记 queued
   → Mac   收到 command
   → Mac   AX sendPrompt
   → Mac   command.result{executed|failed}
   → Relay 转 Android（progress）
   → （可选）随后 snapshot.diff 中出现新的 streaming 会话
```

---

## 8. 你可能考虑不周、但方案必须覆盖的点

### 8.1 产品 / UX

1. **「查看所有项目」含不含历史项目？**  
   打开中 vs Cursor 最近记录是两套数据；需在 UI 分区，避免用户以为历史项目也能立刻 Busy。  
2. **会话「历史」深度**  
   本机 feed 默认约 30 条；手机是否要分页拉更多？MVP 对齐 30，P1 再做 `feed.query`。  
3. **发送时项目 Busy 怎么办？**  
   允许插队发送（与本机 Composer 一致），但 UI 警告「当前正在生成，可能打断或并入新一轮」——需实测 Cursor 行为后写死文案。  
4. **多设备同时发提示词**  
   Relay 对同一 agent 串行化命令；或 Mac 侧互斥锁，避免两路 AX 互踩剪贴板。  
5. **通知策略**  
   Busy→Idle「做完了」很有用；但别推送每一条 diff。默认仅：离线、发送失败、Busy 结束。  

### 8.2 系统 / 环境

6. **睡眠与锁屏**（§5.6）— 远程控制最大现实障碍。  
7. **公司网 / 对称 NAT** — Outbound WSS 一般可通；若 SSL 拦截需自定义 CA（少见）。  
8. **Relay 宕机** — 手机只读本地缓存；Mac 本地功能完全不受影响（旁路原则）。  
9. **时钟偏差** — 所有 `ts` 以发送方为准；UI 显示相对时间。  
10. **App 升级协议** — `v` 字段；不兼容时强制升级提示。  

### 8.3 安全 / 隐私

11. **提示词与代码片段上云** — 默认需知情同意；提供「仅元数据模式」。  
12. **公共 Wi‑Fi 上的手机** — 依赖 TLS；可加 App 锁。  
13. **室友扫到配对码** — 短 TTL + 确认设备名 + 可撤销。  
14. **日志泄露 api-key** — 继承现有铁律：禁止采集 `crsr_` / secret；预览需过滤高熵 token 形态（可选）。  
15. **恶意 Relay** — 自建则信任自己；若用第三方托管，等同把 L1 正文交给对方——文档必须写清。  

### 8.4 实现陷阱

16. **路径隐私** — 不要把 `/Users/meetrice/...` 原样同步；用 label / slug / 稳定 hash。  
17. **剪贴板污染** — 现有实现会暂存剪贴板；远程高频发送时恢复逻辑要稳健。  
18. **主线程卡顿** — Bridge 编码与 UI 刷新解耦。  
19. **WS 双开** — Mac 只允许同一 agentId 一条活跃 Agent 连接（新连踢旧）。  
20. **测试环境** — 需 `RELAY_URL=ws://127.0.0.1` 本地模式；Android 模拟器访问宿主机注意 `10.0.2.2`。  

### 8.5 合规 / 分发

21. **Android 后台保活** — 系统会杀 WS；需前台服务或接受「打开 App 才实时」，后台靠 FCM。  
22. **无障碍 / 隐私政策** — 若上架，需说明「控制电脑上的开发工具」。  
23. **出口合规** — 加密实现使用系统 TLS 即可，避免自造加密。  

### 8.6 运维

24. **备份** — Relay DB 丢了需重新配对（可接受）；不要指望恢复历史对话（对话在 Mac 磁盘）。  
25. **可观测** — metrics：在线 agent 数、命令成功率、p99 延迟。  
26. **成本** — 个人 VPS 约几十元/月；流量极低（秒级 KB 级 JSON）。  

---

## 9. 仓库与工程落地建议

### 9.1 目录（建议）

```text
meocursor/
  docs/android-relay-plan.md    ← 本文件
  Sources/MeoCursor/Bridge/     ← Mac Bridge（后续实现）
  relay/                        ← 中转服务（可后建子仓）
    cmd/relay/main.go
    internal/...
    Dockerfile
    README.md
  android/                      ← Android 工程（可后建子仓）
    app/
    README.md
```

前期也可 **三仓**：`meocursor` / `meocursor-relay` / `meocursor-android`，用本文件当契约。

### 9.2 配置项（Mac Preferences 增补草案）

| Key | 含义 | 默认 |
|-----|------|------|
| `remoteEnabled` | 总开关 | false |
| `relayURL` | WSS 基址 | 空或官方 |
| `agentToken` | 存 Keychain | — |
| `syncTranscriptBody` | L1 摘要 | 首次确认 |
| `maxPreviewChars` | 截断 | 2000 |
| `preventSleepWhenRemote` | 可选防睡眠 | false |

Token **必须进 Keychain**，不要明文 UserDefaults。

### 9.3 错误码统一表（三端共用）

| code | 含义 | 手机提示方向 |
|------|------|----------------|
| `agent_offline` | Mac 未连 Relay | 检查 MeoCursor / 网络 |
| `mac_locked` | 锁屏或 AX 不可用 | 解锁 Mac |
| `needs_accessibility` | 未授权辅助功能 | 系统设置勾选 |
| `no_cursor` | 无 Cursor 进程 | 打开 Cursor |
| `no_matching_window` | 无对应窗口 | 打开该项目 |
| `project_not_open` | 项目未打开 | 先打开或发 open 命令 |
| `prompt_empty` | 空文本 | — |
| `rate_limited` | 过频 | 稍后 |
| `unauthorized` | token 失效 | 重新配对 |
| `cmd_expired` | 队列超时 | 重试 |

---

## 10. 分阶段实施计划

### Phase M0 — 契约与骨架（约 2–4 天）

- 冻结本协议 `v=1` JSON schema（可另附 `docs/android-relay-protocol.md`）  
- Relay：health + 内存 echo 房 + 假 snapshot  
- Mac：Bridge 能连上并发假数据  
- Android：能连上并显示假 KPI  

### Phase M1 — MVP 真数据（约 1–2 周）

- Mac 推真实 `PortalSnapshot`  
- 配对闭环  
- Android 状态 / 项目 / 会话三页  
- `prompt.send` 真执行 + 回执  
- 基础空态与错误码  

### Phase M2 — 稳固（约 1 周）

- diff 同步、重连、命令 TTL、撤销设备  
- 防睡眠可选、锁屏错误识别  
- 通知（Busy 结束 / 发送失败）  
- 本地缓存冷启动  

### Phase M3 — 增强

- 历史项目打开、多 Mac、L2 按需、FCM、自进化快捷词  

### 建议开发顺序（依赖）

```text
① Relay 最小房 + 协议
② Mac Bridge 上报
③ Android 只读 UI
④ 配对
⑤ prompt.send
⑥ 打磨与安全
```

先打通「假数据闭环」，再换真快照，避免三端同时盲调。

---

## 11. 验收清单（MVP）

- [ ] 手机配对后能看到与 Mac Portal 一致的打开项目与 Busy  
- [ ] 会话列表摘要与 Mac Feed 大致一致（允许 ≤ 2s 延迟）  
- [ ] 手机发送提示词后，目标项目 Cursor 实际收到并开始一轮  
- [ ] Mac 离线时手机明确提示且发送失败可理解  
- [ ] 撤销设备后旧 token 立即失效  
- [ ] 关闭「同步摘要」后 feed 无 prompt/answer 正文  
- [ ] Relay 重启后需重连，但不破坏本机 MeoCursor  
- [ ] 日志中无 api-key / 无完整用户路径泄露  

---

## 12. 风险与对策

| 风险 | 等级 | 对策 |
|------|------|------|
| AX 发送不稳定 | 高 | 复用已验证序列；完善错误码；P1 待发送队列 |
| 用户期望「云端 Agent」 | 中 | 文案定位为遥控本机 |
| 对话上云顾虑 | 高 | L1 开关 + 自建 Relay |
| 后台 WS 被杀 | 中 | 打开即连；FCM 补强 |
| 协议变更 | 中 | version 字段 + 兼容窗口 |
| 单 VPS 单点 | 低 | 个人场景可接受；可备份 SQLite |

---

## 13. 开放问题（已拍板）

| 问题 | 结论 |
|------|------|
| 公网 / 域名 | 用户已有；先本机 `:8787` 联调，再按 `deploy.md` 上公网 |
| L1 摘要默认 | **开**（Mac 可关） |
| 工程位置 | **`/Users/meetrice/Projects/meocursor_app`** |
| 打开历史项目 | **做** |
| 防睡眠 | **做**，默认开 |
| 中转语言 | **Node**（本机无 Go） |

---

## 14. 总结

| 层 | 做什么 |
|----|--------|
| **Android** | Compose 盯盘 + 会话 + Composer；配对；展示命令回执 |
| **Relay** | 薄中转：鉴权、房间、缓存、命令队列；不碰 Cursor 文件 |
| **Mac Bridge** | Outbound WSS；推 `PortalSnapshot`；白名单执行 `sendPrompt` |
| **安全** | 配对 token、TLS、正文可选、命令白名单、可撤销设备 |
| **现实约束** | 睡眠/锁屏/辅助功能是功能天花板，产品必须正面处理 |

按本方案实施，可在不改动 Cursor 官方能力的前提下，把现有 Portal 的「看」与「发」安全延伸到手机；同时避免内网 Mac 对公网暴露。

下一步若启动开发：建议先冻结 §6 协议为独立 `android-relay-protocol.md`，再开 Relay 骨架仓库。
`)