# MeoCursor — Cursor AI 活动监控大屏方案

> 产品：本机 Cursor IDE 旁路监控 Portal  
> 技术：Swift + AppKit（macOS 13+），零第三方依赖（一期）  
> 状态：**Phase 1 MVP 已完成**（2026-10-29）；信号备忘见 [`signals.md`](./signals.md)  
> 一期执行：[`phase1-plan.md`](./phase1-plan.md)

---

## 1. 背景与目标

### 1.1 问题

多窗口 / 多项目并行使用 Cursor 时，无法一眼看到：

1. 当前打开了几个 IDE 项目  
2. 哪个项目里的 AI 对话正在跑、哪个已空闲  
3. 最近活跃的 transcript（对话）是哪些  

Cursor **不提供**「列出 IDE 内全部对话状态」的公开 API。  
Cursor SDK 只覆盖「自己程序拉起的 Agent」，管不到 IDE UI 里的 Chat/Agent。

### 1.2 产品目标（一期 MVP）

做成一个 **大屏 Portal 风格** 的本机监控窗：

| # | 能力 | 验收标准 |
|---|------|----------|
| 1 | 打开项目列表 | 实时反映当前 Cursor extension-host 工作区 |
| 2 | 项目忙碌 / 空闲 | 每项目一目了然：Busy / Idle（含短暂 Stale） |
| 3 | 最近活跃 transcript | 跨项目按活跃时间排序的会话列表 |
| 4 | 大屏可读 | 全屏或近全屏时信息密度高、状态色一眼可辨 |
| 5 | 自动刷新 | 无需手动刷新即可跟进状态变化 |

### 1.3 非目标（一期明确不做）

- 官方级精确状态机（`token streaming` 精确到毫秒）  
- 完整对话回放 UI（Feed 仅摘要 + tooltip；自进化区另见 [`evolution-plan.md`](./evolution-plan.md)）  
- 窗口截图 OCR / 遮挡窗口读字  
- 深度控制 Cursor（取消对话等）；**有限控制**：粘贴发送提示词 + 自进化元提示词  
- Cloud Agent / cursor-agent worker 深度监控（可显示计数，不作为主状态源）  
- 多机 / 远程汇总  
- 可编辑门户栅格（Grafana 式拖拽）——一期用固定大屏布局  

---

## 2. 可行性结论（已验证）

在本机实测可观测信号：

| 信号 | 位置 / 方式 | 可靠度 | 用途 |
|------|-------------|--------|------|
| 打开的工作区 | `extension-host` 进程 env：`CURSOR_WORKSPACE_LABEL` | ★★★★★ | 项目列表 |
| Agent 执行中 | 同进程族：`CURSOR_EXTENSION_HOST_ROLE=agent-exec` | ★★★★☆ | Busy 强信号 |
| 对话 transcript | `~/.cursor/projects/<slug>/agent-transcripts/<uuid>/*.jsonl` | ★★★★☆ | 会话列表 + 活跃度（3.30+ 常滞后） |
| 本轮结束 | jsonl 末行附近 `{"type":"turn_ended",...}` | ★★★★☆ | Idle / Done |
| 文件增长 | `mtime` + `size` 变化 | ★★★★☆ | Streaming / Busy |
| `state.vscdb` composerData | `cursorDiskKV` + `composerHeaders` | ★★★★★ | **3.30+ Busy 主信号**（对齐 MeoLaunch） |
| AgentStores wal 增长 | Application Support 内部库 | ★★★☆☆ | 侧信道 |
| 窗口截图 OCR | Screen Recording + CGWindow | ★☆☆☆☆ | 一期不做 |

**结论：** 采用 **composerData（主）+ 进程扫描 + transcript/侧信道（回退）** 融合；不做截屏。详见 [`signals.md`](./signals.md)。

---

## 3. 产品形态：大屏 Portal

### 3.1 定位

不是设置页，不是列表工具，而是 **运维大屏**：

- 默认启动接近全屏（或记住上次窗口尺寸）  
- 深色底、高对比状态色、少装饰  
- 顶部 KPI 条 + 中部项目墙 + 底部 / 右侧活跃会话流  

### 3.2 信息架构（一期固定布局）

```text
┌──────────────────────────────────────────────────────────────────────────┐
│  MeoCursor          ● LIVE  刷新 1.0s     项目 3   忙碌 1   会话 12       │  Header / KPI
├──────────────────────────────┬───────────────────────────────────────────┤
│  PROJECTS                    │  ACTIVITY FEED                            │
│  ┌────────────────────────┐  │  最近活跃 transcript（跨项目）              │
│  │ meonote      ● BUSY   │  │  ● meobrowser  ·  12:35  ·  streaming     │
│  │  sessions: 2  last 2s │  │  ○ meonote     ·  11:22  ·  idle         │
│  └────────────────────────┘  │  ○ meostock    ·  昨日   ·  idle         │
│  ┌────────────────────────┐  │  …                                        │
│  │ meostock     ○ IDLE   │  │                                           │
│  └────────────────────────┘  │                                           │
│  ┌────────────────────────┐  │                                           │
│  │ meobrowser   ○ IDLE   │  │                                           │
│  └────────────────────────┘  │                                           │
└──────────────────────────────┴───────────────────────────────────────────┘
│  状态说明 · 数据源 · 上次扫描时间 · Cursor 未运行时的空态                  │  Footer
└──────────────────────────────────────────────────────────────────────────┘
```

布局比例建议（可调，写入 `UserDefaults`）：

- 左栏 Projects：**约 42%**  
- 右栏 Activity：**约 58%**  
- Header 高：**56–64 pt**  
- Footer 高：**28–32 pt**  

### 3.3 视觉语言（大屏）

| Token | 建议值（默认浅色） | 用途 |
|-------|--------|------|
| 背景 | `#F4F6F8` | 主底 |
| 面板 | `#FFFFFF` | 卡片 / 栏 |
| 分割线 | `#D8DEE6` | 弱分隔 |
| 主文字 | `#1A222E` | 标题、项目名 |
| 次文字 | `#5A6A7E` | 时间、路径 |
| Busy | `#E24B2E` | 脉冲圆点 + 标签 |
| Idle | `#1AA36A` | 静态圆点 |
| Stale | `#C48A0A` | 刚停写但仍未确认 idle |
| Streaming 强调 | Busy 色 + 微动画（opacity 呼吸） | 活跃卡片 |

字体：

- 标题 / KPI：SF Pro Rounded 或 SF Pro Display，偏大（KPI 数字 28–36 pt）  
- 列表：SF Mono 用于时间戳 / uuid 短码；SF Pro Text 用于项目名  

动画：

- Busy 圆点 **1.2s 呼吸**（opacity 1.0 ↔ 0.45）  
- 列表行插入用短 fade（≤150ms），避免花哨  

**刻意不做：** 紫渐变、玻璃拟态多层阴影、emoji 装饰、圆角胶囊堆砌。

### 3.4 空态 / 异常态

| 场景 | UI |
|------|-----|
| Cursor 未运行 | 居中：「未检测到 Cursor」+ 打开的项目数 0 |
| Cursor 运行但无工作区 | 「Cursor 已打开，暂无工作区窗口」 |
| 有项目但无 transcript | 项目显示 Idle；Activity 区「暂无会话记录」 |
| `~/.cursor/projects` 不可读 | Footer 红字错误；仍尽量显示进程侧项目 |

---

## 4. 领域模型

### 4.1 核心类型

```swift
enum ProjectActivity: Equatable {
    case busy(reason: BusyReason)
    case stale          // 最近有写入，但 agent-exec 已消失，冷却中
    case idle
}

enum BusyReason: Equatable {
    case agentExec              // 进程侧强信号
    case transcriptGrowing      // 文件仍在增长
    case both
}

struct CursorProject: Identifiable, Equatable {
    var id: String                  // workspace label，如 "meonote"
    var label: String
    var activity: ProjectActivity
    var openHostRoles: Set<String>  // user / retrieval / agent-exec …
    var sessionCount: Int           // 该项目下 transcript 会话数
    var lastActivityAt: Date?       // 最近一次 transcript 写入
}

struct TranscriptSession: Identifiable, Equatable {
    var id: String                  // uuid
    var projectLabel: String        // 从路径 slug 解析出的显示名
    var projectSlug: String         // 目录名，如 Volumes-SSD4T-pro-meonote
    var fileURL: URL
    var byteSize: Int64
    var modifiedAt: Date
    var turnStatus: TurnStatus      // running / ended / unknown
    var endedStatus: String?        // success / …（若有 turn_ended）
}

enum TurnStatus: Equatable {
    case streaming              // 近期 size/mtime 在变，且未见 turn_ended（或 ended 后又增长）
    case ended
    case idleUnknown            // 有文件但不活跃
}
```

### 4.2 忙碌判定规则（已落地）

对每个 **打开中的** 项目：

```text
hasAgentExec = 存在 CURSOR_WORKSPACE_LABEL==label 且 ROLE==agent-exec
growing      = 该项目任一 transcript 在 GROWING_WINDOW（默认 3s）内增长，
               或 mtime 新鲜且未见 turn_ended
recentWrite  = 该项目最近 transcript mtime 距今 < STALE_WINDOW（默认 8s）

if growing:
    activity = .busy(reason: hasAgentExec ? .both : .transcriptGrowing)
else if recentWrite:
    activity = .stale
else:
    activity = .idle
```

**实测修正（2026-10）：** 每个打开工作区都会常驻 `agent-exec` host，故 **不可** 用 `hasAgentExec` 单独判 Busy。详见 [`signals.md`](./signals.md)。

KPI「忙碌」计数：`activity == .busy` 的项目数（`stale` 不计入忙碌）。

### 4.3 Transcript「最近活跃」排序

```text
sort key = modifiedAt DESC
limit    = 30（可配置）
仅扫描 ~/.cursor/projects/*/agent-transcripts/*/*.jsonl
排除路径含 /subagents/ 的文件（子代理明细一期不进主列表；可后续折叠）
```

`TurnStatus`：

1. 读文件末尾 **最多 8KB**（不要整文件加载）  
2. 若末行 JSON 含 `"type":"turn_ended"` → 倾向 `ended`  
3. 若 `now - modifiedAt < GROWING_WINDOW` 且 size 相对上次采样增加 → `streaming`  
4. 否则若 `ended` → `ended`；否则 `idleUnknown`

---

## 5. 数据源设计

### 5.1 ProcessScanner

**输入：** 无（读本机进程）  
**输出：** `[WorkspaceProcessSnapshot]`

实现选项（按推荐顺序）：

1. **`sysctl` / `libproc`（Swift）** 枚举进程，再读环境变量  
   - 环境变量读取：对目标 pid 使用 `KERN_PROCARGS2` 解析（与 `ps eww` 同类）  
2. 兜底：调用 `/bin/ps` 或 `pgrep` + 解析（实现快，脆弱，仅作 fallback）

过滤规则：

```text
进程名 / 命令行 含 "Cursor Helper" 且 含 "extension-host"
解析 env:
  CURSOR_WORKSPACE_LABEL
  CURSOR_EXTENSION_HOST_ROLE
```

聚合：

```text
Dictionary<label, Set<role>>
```

**隐私注意：** 某些 `cursor-agent` 进程 argv 可能含 api-key。  
**MeoCursor 禁止采集 / 日志打印任何 `crsr_` / api-key / secret 字段**；只保留 workspace label 与 role。

### 5.2 TranscriptWatcher

**根目录：** `~/.cursor/projects`  
**机制：**

- 启动时全量扫描一次（深度有限）  
- 使用 `DispatchSourceFileSystemObject` 或 FSEvents 监视：  
  - `projects` 目录  
  - 已知的 `agent-transcripts` 目录  
- 配合 **1.0s 定时器** 做一次 reconcile（防漏事件）

每会话维护：

```swift
struct FileSample {
    var size: Int64
    var mtime: Date
    var sampledAt: Date
}
```

连续两次采样 size 变大 → growing。

**路径 slug → 显示名：**

| slug 示例 | 显示策略 |
|-----------|----------|
| `Volumes-SSD4T-pro-meonote` | 取最后一段 `meonote`；若能与 `CURSOR_WORKSPACE_LABEL` 匹配则用 label |
| `Users-meetrice-Projects-meobrowser` | 同上 → `meobrowser` |

匹配优先级：`workspace label` 精确匹配末段 > slug 末段。

### 5.3 StatusFusion（融合器）

```text
ProcessScanner.snapshot  ──┐
                           ├──► FusionEngine ──► UIModel (projects + feed + kpi)
TranscriptWatcher.snapshot ─┘
```

融合在主线程外的串行 queue 完成，结果 `@MainActor` 发布。

未打开但近期有 transcript 的项目：

- **一期：** 不进入 Projects 墙（只显示「当前打开」）  
- Activity Feed **仍可出现** 其会话（标注「未打开」弱样式）——可选开关，默认开  

---

## 6. 架构（Swift / AppKit）

### 6.1 模块划分

```text
MeoCursor.app
├── App/
│   ├── AppDelegate.swift
│   └── MainWindowController.swift
├── UI/
│   ├── PortalRootView.swift          // 大屏根布局（NSView 手工约束）
│   ├── HeaderKPIView.swift
│   ├── ProjectWallView.swift         // 左：项目卡片网格
│   ├── ProjectCardView.swift
│   ├── ActivityFeedView.swift        // 右：表格或自定义行
│   ├── ActivityRowView.swift
│   └── FooterStatusView.swift
├── Domain/
│   ├── Models.swift
│   └── FusionEngine.swift
├── Data/
│   ├── ProcessScanner.swift
│   ├── TranscriptIndexer.swift
│   ├── TranscriptTailReader.swift    // 只读文件尾部
│   └── PathSlug.swift
└── Support/
    ├── Clock.swift
    ├── Theme.swift
    └── Preferences.swift
```

一期 **不用 SwiftUI**（大屏自定义绘制、呼吸动画、AppKit 窗口控制更直接）；若后续要可再包一层。

### 6.2 刷新节奏

| 定时器 | 间隔 | 工作 |
|--------|------|------|
| Process tick | 1.0 s | 扫描 extension-host |
| Transcript reconcile | 1.0 s | 对已知文件 `stat`；必要时 tail |
| UI publish | 合并后 ≤ 1 帧 | 仅在 model diff 时刷新视图 |

FSEvents 触发时重置「立即 reconcile」标志，不必等满 1s。

### 6.3 性能预算

- 打开项目通常 ≤ 10；transcript 扫描上限：每个项目最近 50 个会话，全局 feed 30  
- 禁止把整个 jsonl 读进内存  
- `stat` 为主；tail 仅对 feed 可见行或状态翻转候选  
- CPU：空闲时应接近可忽略；Busy 时也保持轻量（无 OCR、无截屏）  

### 6.4 权限

| 能力 | 是否需要 | 一期 |
|------|----------|------|
| 读 `~/.cursor/projects` | 用户文件，通常无需特殊权限 | ✅ |
| 读其它进程环境变量 | 同用户进程，一般可 | ✅ |
| Screen Recording | 截窗 OCR | ❌ 不用 |
| Accessibility | AX 读 UI | ❌ 不用 |

若未来 macOS 收紧进程 env 读取，再降级到「仅 transcript 推断 Busy」。

---

## 7. 工程与构建

### 7.1 目录（本仓库）

```text
/Users/meetrice/Projects/meocursor/
├── README.md
├── docs/
│   ├── design.md              ← 本文件
│   └── phase1-plan.md
├── project.yml                ← XcodeGen（与 MeoLaunch / MeoNote 习惯对齐）
├── Sources/MeoCursor/
├── Resources/
│   ├── Info.plist
│   └── Assets.xcassets
└── Scripts/
    ├── generate.sh            # xcodegen generate
    └── build.sh               # xcodebuild
```

### 7.2 技术约束

- macOS **13.0+**（若需更宽可再降至 12）  
- Swift 5.9+  
- 沙盒：**关闭 App Sandbox**（一期需读 `~/.cursor` 与其它进程信息；若上架再另议）  
- Bundle ID：`com.meetrice.meocursor`（可改）  
- 类前缀：`MC`（如 `MCProcessScanner`）或模块内直接类型名（Swift 项目更常见无前缀）——**建议无 ObjC 前缀，用 `MeoCursor` 模块名**  

### 7.3 构建命令（规划）

```bash
cd /Users/meetrice/Projects/meocursor
./Scripts/generate.sh
./Scripts/build.sh
open build/Build/Products/Debug/MeoCursor.app
```

---

## 8. 交互细则（一期）

| 操作 | 行为 |
|------|------|
| 启动 | 打开主 Portal 窗，立即扫描一次 |
| 点击项目卡 | **切换到对应 Cursor IDE 窗口**（标题 `label - …`）；右侧 Feed 过滤到该项目（再点取消） |
| Activity 行展示 | 简略「你: … / AI: …」；悬停 tooltip 显示更完整提示词与回答 |
| 点击 transcript 行 | 用 Finder 显示该 jsonl（`NSWorkspace.activateFileViewerSelecting`） |
| Esc / ⌘W | 关闭窗口（可配置：关窗即退出 / 保活菜单栏——一期关窗退出） |
| ⌘R | 强制立即扫描 |
| Live 指示 | Header 绿点；扫描失败变红 |

不做：编辑 transcript、删除会话、注入 Cursor。

---

## 9. 风险与对策

| 风险 | 影响 | 对策 |
|------|------|------|
| Cursor 升级改 env 名 / 路径 | 项目列表或会话消失 | 集中常量 + 版本探测；Footer 提示「信号异常」 |
| transcript 缓冲写入，UI 已在流式但文件未增 | Busy 漏检 | 依赖 `agent-exec` 互补 |
| `agent-exec` 短暂存在 / 多项目复用 | 误判 | 与 growing 双条件；stale 冷却窗 |
| slug 与 label 对不齐 | 会话挂错项目 | 末段匹配 + 手工映射表（Preferences） |
| 大量历史 jsonl | 启动慢 | 只索引 mtime 最近 N 天或每项目 Top 50 |
| 隐私（对话内容） | 误展示 | 一期 UI **不渲染 message 正文**，只元数据 |

---

## 10. 后续演进（二期+，不在本期开发）

1. 会话摘要：读 `conversation_summaries` 或 jsonl 首条 user_query 标题（截断）  
2. 子代理（subagents）折叠树  
3. Cloud / worker 面板  
4. 菜单栏精简模式（Busy 数角标）——与已落地的 **工具条模式**（水平 HUD，见 [`toolbar-mode-plan.md`](./toolbar-mode-plan.md)）形态不同  
5. 可编辑 Portal 栅格（对标 meostock portal）  
6. 通知：某项目由 Busy→Idle 时系统通知  
7. 可选窗口「动了吗」弱信号（截窗 hash，仍不做 OCR）  

---

## 11. 成功标准（MVP Done）

1. Cursor 同时打开 ≥2 个项目时，Portal 左栏正确列出。  
2. 在某一项目发起 Agent 对话期间，该项目卡显示 **BUSY**，KPI 忙碌数 ≥1。  
3. 对话结束后数秒内变为 **IDLE** 或短暂 **STALE** 再 IDLE。  
4. 右栏能看到该会话上浮到「最近活跃」顶部，状态含 streaming / ended。  
5. Cursor 退出后，项目列表清空或显示空态，无崩溃。  
6. 全屏 27"/32" 下 KPI 与卡片可读，无需凑近辨色。  

---

## 12. 待你拍板的点

开发前请确认（默认值已给出）：

| # | 问题 | 默认建议 |
|---|------|----------|
| 1 | 项目名 | **MeoCursor** / 路径 `meocursor` |
| 2 | UI 框架 | **AppKit 纯手写**（不用 SwiftUI） |
| 3 | 刷新间隔 | **1.0 s** |
| 4 | 未打开项目的旧会话是否进 Feed | **进，弱样式** |
| 5 | 是否展示 uuid / 路径 | **短 uuid + 相对提示，完整路径放 tooltip** |
| 6 | App Sandbox | **关闭** |
| 7 | 一期是否做菜单栏 | **不做** |

确认或改默认后，按 [`phase1-plan.md`](./phase1-plan.md) 开工。
