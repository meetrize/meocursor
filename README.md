# MeoCursor

本机 Cursor IDE 的 AI 活动监控大屏（旁路观测）。

列出当前打开的项目、每个项目的忙碌/空闲状态，以及最近活跃的 agent transcript。

## 状态

**Phase 1 MVP 已完成** — 可编译运行的 Portal 大屏。

| 文档 | 内容 |
|------|------|
| [`docs/design.md`](docs/design.md) | 产品 / 技术 / 数据源 / UI 方案 |
| [`docs/phase1-plan.md`](docs/phase1-plan.md) | 一期拆分与验收 |
| [`docs/signals.md`](docs/signals.md) | Cursor 信号实测备忘 |
| [`docs/evolution-plan.md`](docs/evolution-plan.md) | AI 自进化区方案（P0/P1） |
| [`docs/toolbar-mode-plan.md`](docs/toolbar-mode-plan.md) | 工具条模式升级方案 |
| [`docs/android-relay-plan.md`](docs/android-relay-plan.md) | Android 手机端 + 中转服务方案（开发中） |
| 相邻仓 [`meocursor_app`](../meocursor_app) | Relay（Node）+ Android 客户端 |
| [`.cursor/skills/ai-self-evolve/`](.cursor/skills/ai-self-evolve/) | 自进化 Skill（可迭代） |

## 构建 / 安装 / 运行

需要：Xcode（`xcodebuild`）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`xcodegen` 在 `PATH`）。

一键编译并安装到本机应用目录（默认 `/Applications/MeoCursor.app`，Release）：

```bash
cd /Users/meetrice/Projects/meocursor
./Scripts/install.sh
```

常用选项：

```bash
./Scripts/install.sh --no-open          # 装完不自动打开
./Scripts/install.sh --debug            # 安装 Debug 构建
INSTALL_DIR="$HOME/Applications" ./Scripts/install.sh
```

安装脚本会用固定本地证书「MeoCursor Local」签名（首次自动创建），升级后一般不必重新勾选「设备与数据访问 / 辅助功能 / 屏幕录制」。从临时签名切换到固定签名后，**需要重新勾选一次**。

仅编译（不安装）：

```bash
./Scripts/generate.sh
./Scripts/build.sh --open
```

信号自检（不打印 secret）：

```bash
./Scripts/smoke_scan.sh
```

## 使用

| 操作 | 行为 |
|------|------|
| 启动 | 打开 Portal，立即扫描，之后每 1s 刷新 |
| 点击项目卡 | 切换到对应 Cursor IDE 窗口，并用 ⌘L 聚焦 AI 输入框（跨项目最稳；偶发 @zsh 引用芯片可手动删）；过滤 Feed（再点取消） |
| 历史项目 | 打开项目列表下方显示已关闭但仍在 Cursor 最近记录中的工作区（按最近顺序）；点击用 Cursor 重新打开该文件夹 |
| 项目布局 | 标题旁切换 **列表 / 卡片 / 图标 / 看板**；右侧可选 **舒适 / 标准 / 紧凑** 密度；偏好会记住。卡片与图标按栏宽自适应列数；看板按忙碌/刚停/空闲分列（左栏过窄时降级为分组列表） |
| AI 自进化区 | 分两块：①固定提问（下一步/完善/创新等）点选发给 Cursor；②回答拆解为可点选提示词。支持「点选直发」「建议即发」「解析回答」（见 `docs/evolution-plan.md`） |
| 底部提示词 | 先点左侧项目，在自进化区下方输入框写提示词；Return / ⌘Return /「发送」→ 切到该项目 Cursor 窗口，粘贴到 AI 输入框并回车发送（需辅助功能权限） |
| 工具条模式 | Header「工具条」或 ⌘⇧T：收成水平监控条（开/忙/史 + 项目芯片 + 历史菜单 + 半透明/钉住/展开）；再按 ⌘⇧T 或「展开」恢复完整 Portal |
| 清除过滤 | Activity 标题旁「清除过滤」 |
| 悬停会话行 | 完整提示词 / AI 回答（tooltip） |
| 点击会话行 | Finder 定位对应 `.jsonl` |
| 顶部刷新 / ⌘R / 显示 → 立即刷新 | 清空增长基线并强制立即重扫（修复偶发卡住的忙碌/空闲） |
| ⌘W / 关窗 | 退出应用 |

切换 IDE 窗口需要 **辅助功能** 权限（系统设置 → 隐私与安全性 → 辅助功能 → 勾选 MeoCursor）。

## 技术要点

- Swift + AppKit（macOS 13+），零第三方依赖
- App Sandbox **关闭**（需读 `~/.cursor` 与同用户进程 env）
- 打开项目：`extension-host` 的 `CURSOR_WORKSPACE_LABEL`
- Busy：末行非 `turn_ended` 且近期有写入 / 文件增长（见 `docs/signals.md`）
- Feed：最近会话的**简略**提示词 + AI 回答；悬停看较全文
- 点项目：Accessibility `AXRaise` 匹配标题 `label - …` 的 Cursor 窗口

## 非目标（仍不做）

官方对话 API、截窗 OCR、控制 Cursor、菜单栏、可编辑栅格、完整对话回放 UI。
