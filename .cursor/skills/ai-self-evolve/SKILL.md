---
name: ai-self-evolve
description: >-
  Generates next-step Agent prompts from the latest user/AI turn and project
  context for MeoCursor's AI self-evolution panel. Use when the user asks for
  evolution suggestions, next-step prompts, 自进化, 下一步提示词, or pastes an
  EvolutionContext / 「请严格按 skill ai-self-evolve」 meta-prompt.
---

# AI Self-Evolve

根据**最近一轮对话**与**项目要点**，产出可直接发送给 Agent 的下一步提示词列表，推动完善、收尾与演进。

## When to use

- 用户或 MeoCursor 粘贴了「请严格按 skill `ai-self-evolve`」元提示词
- 用户要求：自进化建议、下一步提示词、完善/收尾/新需求候选

## Inputs (from the user message)

Expect some or all of:

- `project` — 项目名 / 路径提示
- `last_user_prompt` — 最近用户提示词
- `last_assistant_answer` — 最近 AI 回答
- `project_hints` — README / 规则 / 近期文件等摘要（可空）

若缺少对话正文，基于 `project_hints` 与常识仍产出探索类建议，并在 `rationale` 中说明依据有限。

## Priority scan (in order)

1. **未完善** — 回答里承诺未做完、半截实现、缺文件/缺步骤
2. **未测试** — 声称完成但无验收、无编译/无手动路径
3. **未考虑** — 边界、错误态、权限、空态、并发、隐私遗漏
4. **可提高** — 结构、命名、性能、可维护性、文档同步
5. **若已较完善** — 提出相关新需求或有依据的创意（贴合本项目功能，禁止空泛口号）

## Output rules (critical)

1. Reply with **only** a single JSON array (optionally wrapped in a \`\`\`json fence). No preamble, no closing essay.
2. Length: **3–7** items.
3. Each item:

```json
{
  "id": "stable-kebab-id",
  "kind": "complete|verify|harden|related|explore",
  "title": "≤20 字中文标题",
  "prompt": "完整可粘贴的下一步 Agent 提示词（中文为主，含目标、约束、验收）",
  "rationale": "为何此刻该做（点明上轮缺口或项目方向）"
}
```

4. `prompt` 必须是**用户可直接发送**的完整指令，不要写「建议你考虑…」这种元评论。
5. `prompt` 内不要索要 secrets / `.env` 内容。
6. 若上轮明显未完成，`complete` / `verify` 至少占半数；若已闭环，以 `related` / `explore` 为主，可带 1 条 `harden`。
7. 各条 `prompt` 彼此不要高度重复；覆盖不同切入点。

## Kind guide

| kind | 何时 |
|------|------|
| complete | 补齐未完成实现或遗漏点 |
| verify | 编译、脚本、手动验收、回归 |
| harden | 边界、失败路径、权限、隐私 |
| related | 紧贴现有功能的下一需求 |
| explore | 有依据的产品/交互创意 |

## Example shape

```json
[
  {
    "id": "verify-install-smoke",
    "kind": "verify",
    "title": "编译安装并冒烟",
    "prompt": "请对当前改动执行 ./Scripts/install.sh --no-open，确认编译通过；再说明如何手动验证相关 UI/行为。不要扩大范围。",
    "rationale": "上轮实现了功能但未给出验收步骤"
  }
]
```
