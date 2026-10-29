# MeoCursor Phase 1 — 最小原型开发计划

> 权威设计：[`design.md`](./design.md)  
> 代码落点：`/Users/meetrice/Projects/meocursor`  
> 目标：可运行的大屏 Portal，展示 **打开项目 + 忙碌/空闲 + 最近活跃 transcript**  
> 状态：**Phase 1 完成**（2026-10-29）

---

## 1. 拍板（默认，可在开发前改）

| # | 决策 | 选择 |
|---|------|------|
| 1 | 语言 / UI | **Swift + AppKit** |
| 2 | 工程 | **XcodeGen `project.yml`** |
| 3 | 沙盒 | **关闭** |
| 4 | 刷新 | **1.0 s** + FSEvents 唤醒 |
| 5 | 布局 | **固定双栏 Portal**（不可拖拽编辑） |
| 6 | 正文隐私 | **不展示对话文本** |
| 7 | OCR / 截窗 | **不做** |
| 8 | 交付 | 本地 `.app`，`Scripts/build.sh` 可编译运行 |

---

## 2. 验收清单

- [x] `./Scripts/generate.sh && ./Scripts/build.sh` 成功  
- [x] 启动后大屏布局：Header KPI + 左项目墙 + 右 Activity  
- [x] Cursor 多项目打开时，左栏 label 正确  
- [x] Agent 运行时对应项目 **BUSY**；结束后变 **IDLE/STALE**（Busy 以 transcript 增长为准，见 `signals.md`）  
- [x] 右栏按 `modifiedAt` 倒序显示最近会话  
- [x] 点击行可在 Finder 中定位 jsonl  
- [x] Cursor 退出后 UI 进入空态，不崩溃  
- [x] 日志 / UI 不出现 api-key  

---

## 3. 阶段拆分

### Phase 1.0 — 工程骨架 ✅

### Phase 1.1 — Domain + ProcessScanner ✅

### Phase 1.2 — TranscriptIndexer ✅

### Phase 1.3 — FusionEngine + 定时泵 ✅

### Phase 1.4 — Portal UI ✅

### Phase 1.5 — 打磨与文档 ✅

---

## 4. 实现文件（落地）

```text
Sources/MeoCursor/
  App/AppDelegate.swift
  App/MainWindowController.swift
  Domain/Models.swift
  Domain/FusionEngine.swift
  Domain/PortalViewModel.swift
  Data/ProcessScanner.swift
  Data/PathSlug.swift
  Data/TranscriptTailReader.swift
  Data/TranscriptIndexer.swift
  Support/MCConfig.swift, Theme.swift, Preferences.swift, Clock.swift
  UI/PortalRootView.swift, HeaderKPIView.swift,
     ProjectWallView.swift, ProjectCardView.swift,
     ActivityFeedView.swift, FooterStatusView.swift
```

---

## 5. 关键常量

见 `Support/MCConfig.swift`。

---

## 6. 手工测试剧本

1. 只开 MeoCursor → 应显示 Cursor 未运行或无工作区。  
2. 打开 Cursor 两个项目 → 左栏两项 Idle（或短暂 Stale）。  
3. 在某项目发起 Agent → 该项目 Busy；Feed 顶部会话 streaming。  
4. 等待结束后数秒 → Idle/Stale→Idle；会话 ended。  
5. 点击该行 → Finder 选中对应 jsonl。  
6. 退出 Cursor → 空态。  
7. 全屏观察 KPI 与卡片对比度。  

---

## 7. 完成定义

Phase 1 在验收清单全部勾选后结束。  
不包含：菜单栏、OCR、对话正文、可编辑栅格、Cloud worker 深挖。
