# MeoCursor — 工具条模式升级方案

> 产品：在完整 Portal 大屏之外，增加一种「仅工具条」的紧凑展现形态  
> 技术：Swift + AppKit，复用现有 `PortalViewModel` / 钉住 / 项目聚焦  
> 状态：**P0/P1 已实现**（2026-10-30）  
> 关联：[`design.md`](./design.md) · [`phase1-plan.md`](./phase1-plan.md)

---

## 1. 背景与动机

### 1.1 问题

Portal 大屏适合盯盘，但多项目并行写代码时：

1. 完整窗口占屏过大，常被挪到副屏或压在底下，失去「一眼看 Busy」的价值  
2. 用户真正高频需要的，往往只是：**打开了几个项目、谁在 Busy、快速切到某个 Cursor 窗口、偶发打开历史项目**  
3. Activity Feed / 自进化区 / 提示词输入在「编码专注段」用得少，但占满整窗

### 1.2 与现有「窄窗 strip」的关系

当前已支持把主窗拖到极窄（`minSize.width ≈ 52`，`PortalRootView.toolbarCollapseWidth` 自动收起右栏，项目墙进入 strip 布局）。这是 **手动缩窗的降级布局**，不是独立产品模式：

| | 窄窗 strip（现状） | 工具条模式（本方案） |
|--|-------------------|---------------------|
| 进入方式 | 用户拖拽改尺寸 | 一键切换（按钮 / ⌘⇧T） |
| 布局语义 | 仍是 Portal 骨架（header + 墙 + footer） | 专用水平 HUD 工具条 |
| KPI | 随宽度塌缩成数字 | 固定「开 / 忙 / 史」三数字 |
| 历史 | 内联在项目墙下方 | 独立菜单按钮 |
| Frame | 与 Portal 共用 autosave，易互相污染 | **独立** autosave，进出可还原 |
| 半透明 | 无 | 有（50% + 悬停回实色） |

**结论：** 保留现有 strip 缩窗能力不动；工具条模式是显式 `DisplayMode`，不要靠「拖够窄」冒充进入。

### 1.3 产品目标

做成一条可钉在前台的 **水平监控工具条**，在不打断编码的前提下提供：

1. 打开 / 忙碌 / 历史 三项计数  
2. 每个打开项目一枚可点按钮（行为同项目墙点击）  
3. 历史项目菜单  
4. 半透明、钉住、一键恢复完整 Portal  

---

## 2. 拍板决策

| # | 决策 | 选择 |
|---|------|------|
| 1 | 窗口模型 | **同一主窗**切换形态（不做第二窗、不做菜单栏 Agent） |
| 2 | 工具条形态 | **水平 HUD 条**，高度约 **40–44 pt**，可拖动 |
| 3 | Frame 记忆 | Portal：`MeoCursor.MainPortal`；工具条：`MeoCursor.ToolbarMode`（互不影响） |
| 4 | 退出还原 | 退出工具条时恢复**进入前**的 Portal frame（进入时快照） |
| 5 | 工具条 KPI | **打开数 / 忙碌数 / 历史数**（完整界面仍用项目 / 忙碌 / 会话） |
| 6 | 项目按钮 | 仅当前打开项目；状态点 + 名称；点击 = `selectProject` |
| 7 | 历史 | 「历史」按钮 → `NSMenu`；项点击 = `openHistoricalProject` |
| 8 | 半透明 | `window.alphaValue`：**1.0 ↔ 0.5**；半透明时指针进入临时 1.0、离开回到 0.5 |
| 9 | 钉住 | **复用**现有 pin（`Preferences.windowPinnedOnTop` + `window.level`）；两模式共享 |
| 10 | 入口 | Header「工具条」按钮；菜单「显示 → 工具条模式」**⌘⇧T**；工具条内「展开」恢复 |
| 11 | 溢出 | 项目区可横向滚动；仍放不下时末尾 **+N** 菜单收纳剩余项 |
| 12 | 视觉 | 沿用 `Theme` 浅色与 Busy / Idle / Stale；Busy 点呼吸；不做紫渐变 / 厚玻璃 |

---

## 3. 用户故事与验收标准

### 3.1 用户故事

| ID | 作为… | 我希望… | 以便… |
|----|--------|---------|--------|
| US-1 | 多项目用户 | 一键进入仅工具条界面 | 编码时少占屏幕 |
| US-2 | 同上 | 一眼看到开 / 忙 / 史三个数 | 判断负载 |
| US-3 | 同上 | 点项目按钮切到对应 Cursor | 与点项目墙行为一致 |
| US-4 | 同上 | 从「历史」菜单打开已关闭项目 | 不用展开完整 Portal |
| US-5 | 同上 | 半透明工具条 | 少挡编辑区内容 |
| US-6 | 同上 | 钉住最前 | 不被其它窗口盖住 |
| US-7 | 同上 | 一键恢复完整界面 | 需要 Feed / 自进化时立刻回到大屏 |

### 3.2 验收清单（实现后勾选）

- [x] Header 或菜单可进入工具条；窗口变为约 40–44 pt 高的水平条  
- [x] 条首显示打开数、忙碌数、历史数，并随扫描刷新  
- [x] 每个打开项目显示为「状态点 + 名称」按钮；点击触发与项目墙相同的 `selectProject`  
- [x] 「历史」弹出菜单列出 `historicalProjects`；点击可 `openHistoricalProject`  
- [x] 「展开」/ 再次 ⌘⇧T 恢复 Portal，frame 回到进入前尺寸与位置  
- [x] 「半透明」在 100% / 50% 间切换；50% 时鼠标进入条内临时不透明  
- [x] 「钉住」与 Portal Header 钉住状态同步，偏好持久化  
- [x] 打开项目较多时：可横向滚动或出现 +N，不挤破窗口  
- [x] 启动时若上次退出处于工具条模式，恢复为工具条（偏好 `displayMode`）  
- [x] 工具条模式下扫描泵、Busy 判定、聚焦逻辑与 Portal 一致，无双份扫描器  

---

## 4. 信息架构与交互

### 4.1 工具条布局

```text
┌──────────────────────────────────────────────────────────────────────────────┐
│  3   1   8  │ ● meonote  ○ meostock  ○ meobrowser  [+2] │ 历史 ▾ │ ◐  📌  ⊞ │
│ 开  忙  史  │        （横向可滚 / +N 溢出）               │        │透 钉 展 │
└──────────────────────────────────────────────────────────────────────────────┘
     KPI 区              打开项目芯片区                         动作区
```

分区从左到右：

1. **KPI 区**：三个等宽数字列（上数字、下短标签「开 / 忙 / 史」；极窄时可只显示数字 + tooltip）  
2. **项目芯片区**：打开项目按钮序列；选中项用弱底色或描边标出（对齐 Portal 的 `filteredProjectID`）  
3. **动作区**（右对齐，固定不滚出）：历史 · 半透明 · 钉住 · 展开  

空白区域（KPI 与芯片之间的空隙、条背景）可拖动窗口（沿用 `isMovableByWindowBackground`；按钮自身 `mouseDownCanMoveWindow = false`）。

### 4.2 状态机

```text
                    ⌘⇧T / Header「工具条」
     ┌─────────────── enterToolbar ───────────────┐
     │                                              ▼
 ┌───┴────┐                                   ┌──────────┐
 │ Portal │                                   │ Toolbar  │
 └───┬────┘                                   └────┬─────┘
     ▲                                              │
     └────────────── exitToolbar ───────────────────┘
                    ⌘⇧T / 「展开」
```

进入 `enterToolbar`：

1. 快照当前 Portal `window.frame`（内存 + 写入 MainPortal autosave）  
2. `Preferences.displayMode = .toolbar`  
3. 隐藏 `PortalRootView`，显示 `ToolbarModeView`  
4. 调整 `styleMask` / `minSize` / `contentMinSize` 适配条高；应用 Toolbar frame autosave（若无则默认靠主屏顶部居中，宽约 `min(920, screen.visibleFrame.width - 48)`，高 44）  
5. 应用钉住状态；应用半透明偏好  

退出 `exitToolbar`：

1. `Preferences.displayMode = .portal`  
2. 隐藏工具条视图，显示 Portal  
3. 恢复 Portal minSize（现有 52×120）与进入前 frame  
4. `alphaValue = 1.0`（半透明**仅**作用于工具条模式；回 Portal 强制实色，避免大屏半透明难用）  
5. `toolbarTransparent` 偏好可保留，下次再进工具条时生效  

### 4.3 控件行为细则

| 控件 | 行为 |
|------|------|
| 项目芯片 | 同 `PortalViewModel.selectProject`：乐观选中 + AX 聚焦 Cursor + Feed 过滤切换 |
| 历史菜单项 | 同 `openHistoricalProject`；失败时在工具条用短 tooltip / 闪一下错误 tint（不弹大 Alert） |
| 半透明 | Toggle；开 → `alphaValue = 0.5`；关 → `1.0`；持久化 `Preferences.toolbarTransparent` |
| 半透明 + 悬停 | 仅当 `toolbarTransparent == true`：`mouseEntered` → 1.0；`mouseExited` → 0.5（用 `NSTrackingArea`） |
| 钉住 | 同现有 `applyPinnedOnTop`；工具条与 Header pin 双向同步外观 |
| 展开 | `exitToolbarMode()` |
| 空态 | 无打开项目：芯片区显示灰字「无打开项目」；历史仍可用 |

### 4.4 键盘与菜单

| 入口 | 行为 |
|------|------|
| ⌘⇧T | 在 Portal ↔ Toolbar 间切换 |
| 显示 → 工具条模式 | 勾选菜单项，反映当前是否工具条；点选 = toggle |
| ⌘R | 两种模式均触发强制刷新（已有） |
| ⌘W | 关窗退出应用（不变） |

---

## 5. UI 设计规范与优于原设想的建议

### 5.1 视觉语言（对齐现有 Theme）

| Token | 用途 |
|-------|------|
| `Theme.background` | 工具条底色 |
| `Theme.panel` | 选中芯片弱底（或 8% 黑叠加） |
| `Theme.divider` | KPI / 芯片 / 动作区间 1pt 竖线 |
| `Theme.busy` / `idle` / `stale` | 状态点颜色（Busy 用现有 `PulseDotView` 呼吸） |
| 数字 | `Theme.titleFont` 13–14 pt；标签 `Theme.monoFont` 10 pt 次色 |

刻意不做：胶囊堆、多层阴影、emoji、系统 Dark 强制切换（App 仍强制 aqua）。

### 5.2 相对用户初稿的增强建议（已纳入拍板）

1. **半透明时悬停回实色**  
   固定 50% 时 Busy 色与文字对比不足，且难确认点中了哪颗芯片。悬停临时 100% 成本低、体验稳。

2. **项目溢出：滚动 + +N**  
   只做「全挤在一条」在多开 8+ 项目时必崩。芯片区 `NSScrollView` 横向 + 不可见项进菜单，保证动作区永远可见。

3. **独立 frame autosave**  
   避免工具条高度写回 Portal autosave，导致下次启动变成一条细缝。

4. **半透明仅限工具条**  
   回到 Portal 强制不透明，避免大屏半透明误触与可读性崩溃。

5. **历史用 NSMenu 而非内联列表**  
   符合「工具条」信息密度；与用户「弹出菜单」一致；实现简单、系统原生键盘导航。

6. **KPI 第三项改为「历史数」**  
   工具条场景下「会话数」价值低于「还有多少历史可开」；Portal Header 仍保留会话 KPI，两套语义各司其职。

7. **选中态与 Portal 过滤同步**  
   工具条芯片高亮跟随 `filteredProjectID`，避免「以为切了项目其实只是开了窗」。

8. **不默认强制钉住**  
   进入工具条时**不**自动改 pin；尊重用户已有钉住偏好。可在首次进入时用一次性 tip（后续可选，P0 不做引导气泡）。

9. **Busy 优先排序（P1）**  
   芯片顺序默认与 Portal 项目墙一致；P1 可将 Busy / Stale 排到最前，Idle 靠后，扫描时减少跳动（稳定排序键：activity 权重 + label）。

10. **与 strip 缩窗并存但不混淆**  
    文档与 UI 文案统一叫「工具条模式」；不要把极窄 Portal 称作工具条。

### 5.3 可选后续（明确不在 P0/P1）

- 贴边磁吸（拖到屏顶自动吸附）  
- 菜单栏额外精简角标（`design.md` 二期项，与本模式独立）  
- 透明度滑杆（多档）；P0 仅双态足够  
- 工具条内嵌迷你提示词发送（空间不够，继续用完整 Portal）  

---

## 6. 技术设计

### 6.1 显示模式

```swift
enum DisplayMode: String {
    case portal
    case toolbar
}
```

`Preferences.displayMode` 读写 UserDefaults；启动时 `MainWindowController` 按偏好进入对应形态。

新增偏好键（建议）：

| Key | 含义 | 默认 |
|-----|------|------|
| `meocursor.displayMode` | `portal` / `toolbar` | `portal` |
| `meocursor.toolbarTransparent` | 工具条半透明开关 | `false` |

复用：`meocursor.windowPinnedOnTop`。

### 6.2 窗口 chrome

| 属性 | Portal | Toolbar |
|------|--------|---------|
| styleMask | 现有 titled / closable / miniaturizable / resizable / fullSizeContentView | 保持 titled + fullSizeContentView（交通灯可保留在左侧；内容 leading inset ≈ `HeaderKPIView.trafficLightClearance`）；**禁止**进全屏（`collectionBehavior` 去掉 fullScreenPrimary 或忽略全屏） |
| minSize | 52×120 | 约 320×44（保证 KPI+动作可见） |
| maxSize | 无 | 高度锁定为条高（`contentMaxSize.height = contentMinSize.height`），宽度可拉 |
| alphaValue | 恒 1.0 | 1.0 或 0.5 |
| level | normal / floating（pin） | 同左 |
| autosaveName | `MeoCursor.MainPortal` | 切换时临时 `MeoCursor.ToolbarMode`；或不用 setFrameAutosaveName 切换，而手写 `Preferences` CGRect——**推荐手写 Preferences 存 toolbar frame**，避免 autosaveName 热切换踩坑 |

**推荐 frame 策略（降低坑）：**

- Portal：继续 `setFrameAutosaveName("MeoCursor.MainPortal")`  
- Toolbar：`Preferences.toolbarFrame` 存 `String`/`Data`（`NSStringFromRect`）；进入时 `setFrame`；拖动结束 / 退出时写入  
- 进入工具条前：`window.saveFrame(usingName: "MeoCursor.MainPortal")` 并内存保留 `portalFrameBeforeToolbar`

### 6.3 视图结构

```text
PortalWindow
└── contentView 容器（或直接切换 contentView）
    ├── PortalRootView          // displayMode == .portal
    └── ToolbarModeView         // displayMode == .toolbar
```

推荐：**单一容器 NSView** 内两个子视图互斥 `isHidden`，避免反复替换 `contentView` 丢约束。`MainWindowController` 持有两者，`viewModel.onChange` 同时 `apply` 到可见视图（或仅可见者）。

新建：

- `Sources/MeoCursor/UI/ToolbarModeView.swift`  
  - KPI 三列  
  - `NSScrollView` + 横向 `NSStackView` 放项目芯片  
  - `ToolbarProjectChipView`（可文件内 private）  
  - 历史 / 半透明 / 钉住 / 展开按钮  
  - callbacks：`onSelectProject` / `onOpenHistorical` / `onToggleTransparent` / `onTogglePin` / `onExpand` / `onHistoryMenu`  

### 6.4 与 ViewModel 接线

```text
ToolbarModeView.onSelectProject ──► viewModel.selectProject
ToolbarModeView.onOpenHistorical ──► viewModel.openHistoricalProject
Header / Toolbar onTogglePin ──► MainWindowController.applyPinnedOnTop
Toolbar onToggleTransparent ──► MainWindowController.applyToolbarTransparency
Toolbar onExpand / menu ⌘⇧T ──► enter/exitToolbarMode
viewModel.onChange ──► portalView.apply + toolbarView.apply(snapshot)
```

工具条 KPI 映射：

```text
open   = snapshot.kpi.projectCount
busy   = snapshot.kpi.busyCount
history = snapshot.historicalProjects.count
```

无需改 `PortalKPI` 结构（避免 Portal Header 语义漂移）；仅在 `ToolbarModeView.apply` 内组合。

### 6.5 历史菜单

```swift
let menu = NSMenu()
for project in snapshot.historicalProjects {
    let item = NSMenuItem(title: project.label, action: #selector(...), keyEquivalent: "")
    item.representedObject = project
    // toolTip / 次级标题可用 path 末段
    menu.addItem(item)
}
if historicalProjects.isEmpty {
    let empty = NSMenuItem(title: "暂无历史项目", action: nil, keyEquivalent: "")
    empty.isEnabled = false
    menu.addItem(empty)
}
menu.popUp(positioning:nil, at:point, in:historyButton)
```

上限仍遵循 `MCConfig.maxHistoricalProjects`（当前 16）。

### 6.6 半透明与命中测试

- 使用 `window.alphaValue`（整窗透明），不要只改 layer opacity（子视图易不一致）  
- `ignoresMouseEvents = false` 始终可点  
- Tracking：在 `ToolbarModeView` 上加 `NSTrackingArea(options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect])`  
- 注意：alpha 较低时系统仍可命中；悬停回 1.0 主要是**可读性**，不是修命中  

### 6.7 与窄窗 strip 的边界

- 工具条模式下 **不**走 `PortalRootView.layout` 的 `toolbarCollapseWidth` 逻辑（Portal 已隐藏）  
- 文档与代码注释标明：`toolbarCollapseWidth` ≠ 工具条模式  

---

## 7. 文件落点

```text
Sources/MeoCursor/
  App/
    MainWindowController.swift   // enter/exit、透明、frame、同步 pin
    AppDelegate.swift            // 显示菜单 ⌘⇧T、转发 toggle
    PortalWindow.swift           // 若需条高锁定，可加 mode 感知的 constrainFrameRect
  UI/
    ToolbarModeView.swift        // 新建
    HeaderKPIView.swift          // 入口按钮「工具条」
    PortalRootView.swift         // 无强制改动；可被容器显隐
  Support/
    Preferences.swift            // displayMode、toolbarTransparent、toolbarFrame
  Domain/
    （一般不改 Models；KPI 在视图层组合）

docs/
  toolbar-mode-plan.md           // 本文件
README.md                        // 文档索引 + 使用表一行
```

`project.yml` / XcodeGen：新 Swift 文件落在 `Sources/MeoCursor` 下通常自动收录；实现时跑一次 `./Scripts/generate.sh` 确认。

---

## 8. 实现阶段

### P0 — 可切换的工具条 MVP

1. `Preferences` + `DisplayMode`  
2. `ToolbarModeView`：KPI（开/忙/史）、项目芯片、历史菜单、钉住、半透明 toggle、展开  
3. `MainWindowController` 模式切换与 frame 恢复  
4. Header 入口 + 菜单 ⌘⇧T  
5. 复用 `selectProject` / `openHistoricalProject` / pin  
6. 启动按 `displayMode` 还原  

**P0 验收：** 第 3.2 节除「溢出滚动 / +N」「悬停回实色」外全部通过。

### P1 — 溢出与半透明打磨

1. 芯片区横向滚动 + **+N** 溢出菜单  
2. 半透明悬停临时实色  
3. Busy 优先稳定排序（可选）  
4. 工具条错误反馈（聚焦失败短 tint）  

### P2 — 体验增强（非必须）

1. 贴边磁吸  
2. 首次进入一次性说明  
3. 与通知「Busy→Idle」联动角标（若未来做通知）  

---

## 9. 风险与对策

| 风险 | 影响 | 对策 |
|------|------|------|
| autosaveName 热切换污染 Portal 尺寸 | 启动后窗口变成细条 | Toolbar frame 用手写 Preferences；Portal 继续独立 autosave |
| 半透明对比度差 | 看不清 Busy | P1 悬停实色；数字与状态点保持高对比色 |
| 全屏 Portal 时进工具条 | frame 怪异 | 进入前若 `styleMask.contains(.fullScreen)` 先退出全屏再切 |
| 项目名过长 | 条被撑爆 | 芯片 `maxWidth`（如 140）+ truncate middle；完整名 tooltip |
| 双视图同时 apply 浪费 | 轻微 | 仅对 `!isHidden` 的根视图 apply；或两者都 apply（快照小，可接受） |
| 与手动 strip 用户心智混淆 | 支持成本 | README 写清两种用法；工具条用明确按钮进入 |

---

## 10. 非目标

- 不做菜单栏常驻 Agent / Dock 角标（可另开方案）  
- 不做第二监控窗或多工具条实例  
- 工具条内不做 Activity Feed / 自进化 / 提示词发送  
- 不做透明度连续滑杆、主题切换、竖向工具条（本方案只做水平）  
- 不删除现有窄窗 strip 能力  

---

## 11. 交叉引用清单（实现时同步）

| 文档 | 动作 |
|------|------|
| [`README.md`](../README.md) | 文档表加本方案；「使用」表增加工具条模式一行 |
| [`design.md`](./design.md) | §10 后续演进中「菜单栏精简模式」旁注明：工具条模式见本文件（形态不同） |
| [`phase1-plan.md`](./phase1-plan.md) | 无需改一期验收；本能力属一期后增量 |

---

## 12. 成功标准（功能 Done）

1. 用户能在 1 秒内从 Portal 进入工具条，编码区大部分屏幕被让出。  
2. Busy 项目状态点在工具条上清晰可辨，点击可切到对应 Cursor。  
3. 历史菜单能打开未打开工作区。  
4. 半透明 + 钉住可组合使用，且恢复 Portal 后大屏不透明、尺寸正确。  
5. 重启后记住上次是 Portal 还是工具条。  

---

## 13. 实现前无需再拍板的点

下列已在 §2 拍板，开发按表执行即可。若要改，先改本文件再动代码：

- 同一窗口 / 水平条 / KPI 开·忙·史 / 半透明 50% + 悬停实色 / 共享钉住 / ⌘⇧T / +N 溢出  
