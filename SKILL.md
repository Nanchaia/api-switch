---
name: api-switch
description: 在 Windows 上检测本机已安装的 AI 编程 Agent（OpenAI Codex / Claude Code / DeepSeek Harness），并将其 API 供应商一键切换到 DeepSeek、火山方舟 Ark、Kimi、智谱等兼容端点。支持备份、回读校验和回滚。当用户要求给某个 Agent 换 API、换 Key、切换模型、恢复上次配置或查看当前 API 配置时使用。
---

# api-switch：本地 AI Agent API 一键切换

## 工具位置

- 入口：本 Skill 目录下的 `switch-api.bat`
- 公共逻辑：`core\Switch-Api.ps1`、`core\Common.ps1`
- 适配器：`adapters\Codex.ps1`、`adapters\ClaudeCode.ps1`、`adapters\DeepSeekHarness.ps1`
- 供应商注册表：`providers.json`（新增供应商只改这里，不改脚本）

## 标准流程

0. **装载后先做只读预检**（不写配置、不联网）：执行一次 `switch-api.bat -Prepare`，了解本机已安装的 Agent、适配范围、当前配置和 Key 库状态，再决定如何切换。

```bat
switch-api.bat -Prepare
```

1. 再看状态与支持范围：

```bat
switch-api.bat -List
switch-api.bat -Detect
switch-api.bat -Status
switch-api.bat -Backups
```

`-Prepare` 会列出当前适配范围内 Agent 的可切换协议、当前配置、Key 库和备份目录状态，并列出“检测到其他常见 Agent（已识别，暂未纳入一键切换范围，配置保持原样）”。`-Detect` 会按“进程运行中 + 已有配置 + 配置近期修改 + 已检测到程序”评分（含 Claude Code 的 node 进程命令行线索），给出主用参考及判断依据，同时列出已识别的其他常见 Agent；`-Status` 显示配置完整性检查；`-Backups` 列出备份、旧配置摘要和回滚命令。

不确定切换结果时先用 `-DryRun` 预览（只打印将修改的文件与当前/目标配置，不写配置、不建备份、不保存 Key）：

```bat
switch-api.bat codex deepseek -Model deepseek-flash -DryRun
switch-api.bat auto deepseek -Model deepseek-flash -DryRun
```

**路由优先级（必须严格遵守）：**

1. **用户明确指定的 Agent 永远最高优先级**：只要用户点名了 Codex / Claude Code / DeepSeek Harness（或上下文已明确正在讨论某个 Agent / 配置文件路径），就直接对该 Agent 使用单 Agent 命令，禁止用 `primary`、`auto` 或检测评分擅自替换用户选择。
2. 用户明确说“全部 / 所有 Agent / 都换”时，才使用 `auto`：
   ```bat
   switch-api.bat auto deepseek -Model deepseek-flash
   ```
3. 用户明确说“当前这个 / 我正在用的 / 主用 Agent”且没有点名具体 Agent 时，才使用 `primary`（`current`、`active` 为等价别名）：
   ```bat
   switch-api.bat primary deepseek -Model deepseek-flash
   ```
   `primary` 的安全规则：**不会仅凭启发式评分自动切换**；总是先输出候选评分与已有配置情况，用户必须明确指定 Agent，或显式加 `-ConfirmPrimary` 确认使用评分最高项。
4. 用户没有指定 Agent，也没有说“全部 / 当前”时，先执行 `switch-api.bat -Detect`，把识别结果交给用户确认或按用户后续指定执行；不能凭评分擅自覆盖或猜测。

`auto` 会自动识别本机全部已安装的受支持 Agent，逐个切换并按 Agent 选择可用默认协议；每个 Agent 独立备份、校验，失败不影响其他 Agent 继续执行，最后逐 Agent 输出成功/失败、退出码、备份路径和汇总。需要“要么全部成功、要么全部回滚”时加 `-Transactional`：任一失败会回滚本次已成功的 Agent，且不保存 Key。

2. 根据用户意图确定 `agent`、`provider`、`model`：
   - Agent：`codex`、`claude-code`、`deepseek-harness`
   - 供应商：`deepseek`、`ark`、`moonshot`、`zhipu`、`openai`、`anthropic`、`custom`
3. 不要在聊天里索要或回显完整 Key。优先让用户在终端隐藏输入，或提前用 `switch-api.bat -VaultAdd <provider>` 存入本机 DPAPI 加密的 Key 库，也可由用户只在本机环境变量 `API_SWITCH_KEY` 中提供。
4. 执行切换：

```bat
switch-api.bat codex deepseek -Model deepseek-flash -Protocol openai-responses
switch-api.bat claude-code deepseek -Model deepseek-flash -Protocol anthropic
switch-api.bat deepseek-harness ark -Model <模型名> -Protocol openai-chat
```

不带参数运行 `switch-api.bat` 会进入交互式菜单，自动列出检测到的 Agent 和供应商。

5. 报告结果时只输出：Agent、供应商、模型、接口地址、掩码 Key、Key 来源、备份路径、回滚命令。
6. 用户要撤销时：

```bat
switch-api.bat -RollbackTo "<备份目录>"
switch-api.bat -RollbackLast -Agent codex
switch-api.bat -RollbackLast -Agent codex -DryRun
```

`-RollbackLast` 回滚指定 Agent 最近一次备份（不指定 `-Agent` 则回滚全局最新备份）；`-DryRun` 只预览将恢复的旧配置摘要，不写文件。

7. Key 库与备份维护：

```bat
switch-api.bat -Vault
switch-api.bat -VaultAdd deepseek
switch-api.bat -VaultAdd auto
switch-api.bat -VaultRemove deepseek -KeyLabel 备用
switch-api.bat codex deepseek -Model deepseek-flash -RememberKey
switch-api.bat -CleanupBackups
```

`-VaultAdd auto` 会隐藏输入 Key 后按高置信度前缀识别供应商：`sk-ant-*` → `anthropic`，`ark-*` → `ark`，`sk-proj-*` / `sk-svcacct-*` / `sk-admin-*` → `openai`；普通 `sk-*` 可能属于 DeepSeek / Moonshot / 智谱 / OpenAI，交互式会让用户选择，非交互式会要求用 `-VaultAdd <provider>` 明确指定，避免误配。

Key 库位于 `%USERPROFILE%\.api-switch\keys.dat`，备份位于 `%USERPROFILE%\.api-switch\backups\`；两者均用当前 Windows 用户的 DPAPI 加密。每次切换自动只保留该 Agent 最近 5 个备份，并加密遗留的明文备份。同一供应商在 Key 库中有多个 Key 时，非交互模式必须用 `-KeyLabel <标签>` 明确选择，否则报错并列出可用标签。

## Agent 识别与 API 适配规则

- 不能把 Agent 当作同一种配置处理：必须按识别结果调用对应适配器，使用各自允许的协议和字段，禁止给 Codex 写 `anthropic`、给 Claude Code 写 `openai-*`。
- 识别依据依次参考：进程是否运行（Claude Code 额外检查 node 进程命令行）、配置文件是否存在、配置近期是否修改、是否检测到程序；`-Detect` 会输出评分与依据。评分是启发式的，不等于用户真实意图。
- 检测时会额外列出本机发现的其他常见 Agent（如 Cursor、Qwen Code、OpenCode、Windsurf、Aider、Gemini CLI、Copilot CLI、Continue、Cline、Roo Code、Trae、Kiro），描述为“已识别，暂未纳入一键切换范围，配置保持原样”，避免用户误以为完全没有识别到。不要把这些 Agent 当作本次可切换目标。
- `primary` 永远不会仅凭评分自动切换；必须向用户展示候选评分并要求明确指定 Agent（或由用户显式加 `-ConfirmPrimary` 确认推荐项）。
- 识别后先用 `-Status` 或检测摘要中的当前配置确认现状；切换由适配器自动完成协议映射、字段更新、回读校验和备份。
- 用户只说“换 API”未指明 Agent 时，先走 `-Detect` 展示识别结果，等待用户指定或确认；**用户明确指定的 Agent 优先级最高，不得用 `primary`/`auto` 或检测评分覆盖**，否则容易把 Key 写到错误的 Agent 配置里。

## 各适配器写入位置

| Agent | 文件 | 写入字段 |
|---|---|---|
| Codex | `%USERPROFILE%\.codex\config.toml` | 顶层 `model_provider="custom"`、`model`；`[model_providers.custom]` 下 `name`、`base_url`、`wire_api`、`requires_openai_auth=false`、`experimental_bearer_token` |
| Claude Code | `%USERPROFILE%\.claude\settings.json` | `env.ANTHROPIC_BASE_URL`、`env.ANTHROPIC_AUTH_TOKEN`、`ANTHROPIC_MODEL` 及默认/子 Agent 模型字段 |
| DeepSeek Harness | `%USERPROFILE%\.dsh\profiles\desktop\cordis.patch.yml`、`%USERPROFILE%\.dsh\.credentials.yaml` | `agent-default-model` 指向新 provider；追加托管块 `api-switch-<provider>-route`；凭据写入 `refs.API_SWITCH_<PROVIDER>_KEY` |

## 隐私与安全声明

**作者没有任何方式获取或窃取用户的 Key 库。** 本 Skill 不会窃取用户 API Key：

- 全部代码仅在用户本机运行，不包含联网上传、远程执行、遥测、统计或后门逻辑。
- 作者没有接收 Key 的服务器或接口，无法读取用户的 `keys.dat`、环境变量、Agent 配置或备份。
- `providers.json` 里的 URL 仅为供应商公开接口地址，脚本不会主动访问；只写入 Agent 配置供 Agent 自己使用。
- Key 只写入当前 Windows 用户 DPAPI 加密的 Key 库/备份，以及用户选择的 Agent 自身配置文件；终端只输出掩码。
- 发布目录仅包含文本文件（`.bat`、`.ps1`、`.json`、`.md`、`.yml`、`.txt` 及 `LICENSE`、`.gitignore` 等仓库元数据），可审计；请勿使用被第三方篡改的版本。

## 安全与回滚规则

- 修改前自动备份到 `%USERPROFILE%\.api-switch\backups\<时间戳>-<agent>\`，含 `manifest.json`（记录旧配置摘要，Key 只存掩码），备份文件使用 DPAPI 加密。
- 每次新备份后自动按每个 Agent 保留最近 5 个备份，可用 `API_SWITCH_KEEP_BACKUPS` 或 `-KeepBackups` 调整；`-CleanupBackups` 可手动清理并加密历史明文备份。
- 写入后立即回读校验；失败自动用本次备份回滚并返回非零退出码。
- 回滚时校验恢复路径必须属于对应 Agent 的合法配置路径，并拒绝备份清单中的非法文件名或路径穿越。
- Key 库和日志只输出掩码（`****` + Key 末 4 位）。
- 备份和 Key 库只能由创建它们时的同一 Windows 用户解密；不要承诺跨用户或跨电脑可回滚。
- 发布前运行 `audit-release.bat` 检查发布目录并生成 SHA256 清单。
- 不要在未备份的情况下手工覆盖上述配置文件。
- 新增 Agent 时：在 `adapters\` 增加适配器，并在 `core\Switch-Api.ps1` 的 `$script:AgentDefs` 注册检测、状态、应用、回滚函数。

## 当前限制

- 仅支持 Windows 与 PowerShell。
- 仅适配 Codex、Claude Code、DeepSeek Harness 三个 Agent；其他 Agent 属于“已识别，暂未纳入一键切换范围”，不要假称已切换。
- 不做联网可用性验证，只做本地配置回读校验；切换完成后需用户自己重启 Agent 并实测。
- Codex 适配器只改 `config.toml`，不同步 CC Switch 数据库与本地思考桥；Claude Code 只改 `settings.json`，不改 `.zshrc`。
- DeepSeek Harness 桌面端通常热加载；若不生效，请用户手动重启应用。