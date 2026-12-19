# api-switch

[![Platform](https://img.shields.io/badge/platform-Windows-0078D6)](#)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE)](#)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![Privacy](https://img.shields.io/badge/keys-local%20only-brightgreen)](SECURITY.md)

Windows 上给本地 AI 编程 Agent 一键切换 API 供应商的小工具：检测已安装 Agent、预览并写入配置、自动备份、回读校验，一步回滚。

A lightweight Windows PowerShell tool that switches API providers for local AI coding agents in one command — with dry-run preview, encrypted backups, rollback and no network calls.

---

## 特性

- **三个 Agent 适配器**：OpenAI Codex、Claude Code、DeepSeek Harness。
- **国内主流供应商内置**：DeepSeek、火山方舟 Ark、Kimi / Moonshot、智谱 GLM，也支持 OpenAI、Anthropic 和自定义端点。
- **预检与识别**：`-Prepare` 只读预检；`-Detect` 按配置、进程、修改时间和程序综合评分，并列出已识别的其他常见 Agent。
- **安全可控**：`-DryRun` 只预览不落盘；`primary` 永不自动猜测；`auto -Transactional` 失败自动回滚。
- **Key 库**：当前 Windows 用户 DPAPI 加密，支持多标签；终端只显示 `****` + 末 4 位。
- **备份与回滚**：写入前自动加密备份，默认每个 Agent 保留最近 5 个；`-RollbackLast` 快捷回滚。
- **纯文本可审计**：不联网、无遥测、无二进制；附带 `audit-release.bat` 发布审计脚本。

## 快速开始

环境要求：Windows 10/11，PowerShell 5.1 或更高版本。

```bat
:: 1. 装载后先做只读预检（不写任何配置、不联网）
switch-api.bat -Prepare

:: 2. 进入交互式菜单，按提示选择 Agent、供应商、模型和 Key
switch-api.bat

:: 3. 或者先预览一次切换计划
switch-api.bat codex deepseek -Model deepseek-flash -DryRun

:: 4. 确认无误后执行切换
switch-api.bat codex deepseek -Model deepseek-flash
```

首次使用建议先运行 `switch-api.bat -VaultAdd <provider>` 将 Key 隐藏输入并保存到本机加密 Key 库，或临时设置环境变量 `API_SWITCH_KEY`。不建议在命令行使用 `-ApiKey`，以免 Key 留在终端历史。

## 支持的 Agent

| Agent | 命令 ID | 配置文件 | 可用协议 |
|---|---|---|---|
| OpenAI Codex | `codex` | `%USERPROFILE%\.codex\config.toml` | `openai-responses`、`openai-chat` |
| Claude Code | `claude-code` | `%USERPROFILE%\.claude\settings.json` | `anthropic` |
| DeepSeek Harness | `deepseek-harness` | `%USERPROFILE%\.dsh\profiles\desktop\cordis.patch.yml`、`%USERPROFILE%\.dsh\.credentials.yaml` | `openai-chat`、`openai-responses`、`anthropic` |

> 其他常见 Agent（Cursor、Qwen Code、OpenCode、Windsurf、Aider、Gemini CLI、Copilot CLI、Continue、Cline、Roo Code、Trae、Kiro 等）会被识别并提示，但**暂未纳入一键切换范围，不会修改其配置**。

## 支持的供应商

| 供应商 ID | 名称 | 协议 |
|---|---|---|
| `deepseek` | DeepSeek | `anthropic`、`openai-responses`、`openai-chat` |
| `ark` | 火山方舟 Ark（Coding Plan） | `anthropic`、`openai-responses`、`openai-chat` |
| `moonshot` | Kimi / Moonshot | `anthropic`、`openai-chat` |
| `zhipu` | 智谱 GLM | `anthropic`、`openai-chat` |
| `openai` | OpenAI | `openai-responses`、`openai-chat` |
| `anthropic` | Anthropic | `anthropic` |
| `custom` | 自定义端点 | 需通过 `-Protocol` 和 `-BaseUrl` 指定 |

所有接口地址集中在 `providers.json`，新增供应商只需修改该文件。

## 常用命令

| 命令 | 说明 |
|---|---|
| `switch-api.bat` | 交互式选择 Agent / 供应商 / 模型 / Key |
| `switch-api.bat -Prepare` | 只读预检：已安装 Agent、适配范围、Key 库与切换建议 |
| `switch-api.bat -Detect` | 检测候选 Agent、评分与判断依据 |
| `switch-api.bat -Status` | 查看当前配置和完整性检查 |
| `switch-api.bat -Backups` | 查看备份列表、旧配置摘要和回滚命令 |
| `switch-api.bat <agent> <provider> -Model <模型> -DryRun` | 预览单个 Agent 的切换计划 |
| `switch-api.bat <agent> <provider> -Model <模型>` | 切换指定 Agent |
| `switch-api.bat auto <provider> -Model <模型>` | 切换全部检测到的已适配 Agent |
| `switch-api.bat auto <provider> -Model <模型> -Transactional` | 任一 Agent 失败时回滚本次已成功项 |
| `switch-api.bat primary <provider> -Model <模型> -ConfirmPrimary` | 确认使用评分最高的推荐 Agent |
| `switch-api.bat -RollbackLast -Agent <agent>` | 快捷回滚该 Agent 最近一次备份 |
| `switch-api.bat -RollbackTo "<备份目录>"` | 回滚到指定备份 |
| `switch-api.bat -Vault` / `-VaultAdd` / `-VaultRemove` | 管理本机加密 Key 库 |
| `switch-api.bat -CleanupBackups -KeepBackups 3` | 手动清理旧备份并迁移明文旧备份 |

更多示例：

```bat
:: 切换全部已适配 Agent
switch-api.bat auto deepseek -Model deepseek-flash

:: 保存本次 Key 到 Key 库
switch-api.bat codex deepseek -Model deepseek-flash -RememberKey -KeyLabel 默认

:: Key 库多标签（同一供应商多个 Key 时，非交互模式必须用 -KeyLabel 指定）
switch-api.bat -VaultAdd deepseek -KeyLabel 备用
switch-api.bat codex deepseek -Model deepseek-flash -KeyLabel 备用

:: 不落盘预览回滚
switch-api.bat -RollbackLast -Agent codex -DryRun
```

## Agent 识别规则

- **用户明确指定的 Agent 始终优先级最高**，不会被检测评分或 `auto` 覆盖。
- `-Detect` 评分参考：已有配置 +50、进程运行中 +30、配置 14 天内修改 +20、仅检测到程序 +10；Claude Code 还会检查 `node.exe` 命令行中的 Claude Code 线索。
- `primary` **不会仅凭启发式评分自动切换**：总是先输出候选评分，需明确指定 Agent，或显式加 `-ConfirmPrimary` 确认推荐项。
- `-Prepare`、`-Detect`、`-Status` 均只读，不写配置、不建备份、不保存 Key。
- 已识别的其他常见 Agent 仅作提示，配置保持原样。

## Key 库与安全机制

- **Key 优先级**：`-ApiKey` > 环境变量 `API_SWITCH_KEY` > Key 库 > 隐藏输入。
- **Key 库位置**：`%USERPROFILE%\.api-switch\keys.dat`，使用当前 Windows 用户 DPAPI 加密。
- **备份位置**：`%USERPROFILE%\.api-switch\backups\<时间戳>-<agent>\`，备份文件同样 DPAPI 加密，清单只保存掩码 Key 摘要。
- **自动保留**：每次备份后按 Agent 只保留最近 5 个（可用 `-KeepBackups` 或 `API_SWITCH_KEEP_BACKUPS` 调整）。
- **回读校验**：写入后重新读取配置校验；失败自动使用本次备份回滚。
- **路径安全**：回滚仅接受备份根目录内的备份，并校验 Agent、来源路径和文件名，拒绝路径穿越和篡改清单。
- **跨用户限制**：Key 库和备份只能由创建它们的同一 Windows 用户解密；换用户或换电脑后无法回滚旧备份。

## 隐私声明

**作者没有任何方式获取或窃取用户的 Key 库。** 本工具不会窃取用户 API Key：

- 全部代码只在用户本机运行，不包含联网上传、远程下载执行、遥测、统计或后门代码。
- 作者没有接收 Key 的服务器或接口，无法读取用户本机的 `keys.dat`、环境变量、Agent 配置或备份。
- `providers.json` 中的 URL 只是供应商公开接口地址，脚本不会主动访问；只写入 Agent 配置供 Agent 自己使用。
- 发布包仅包含文本文件，可自行审计；请只使用本仓库原版，避免使用第三方篡改版本。

完整说明见 [SECURITY.md](SECURITY.md)。

## 项目结构

```text
api-switch/
├─ .github/workflows/audit.yml   # GitHub Actions 发布审计
├─ adapters/                     # Agent 适配器
│  ├─ ClaudeCode.ps1
│  ├─ Codex.ps1
│  └─ DeepSeekHarness.ps1
├─ core/
│  ├─ Common.ps1                 # DPAPI、Key 库、备份、路径校验
│  └─ Switch-Api.ps1             # 主入口、菜单、检测、切换与回滚
├─ tools/Audit-Release.ps1       # 发布审计实现
├─ providers.json                # 供应商与端点配置
├─ switch-api.bat                # 主入口
├─ audit-release.bat             # 发布审计入口
├─ SKILL.md                      # 作为 Skill 使用时的操作规范
├─ SECURITY.md                   # 隐私与安全说明
├─ CHANGELOG.md
├─ CONTRIBUTING.md
├─ LICENSE
└─ README.md
```

## 开发与测试

发布前运行审计脚本，扫描真实 Key 明文、二进制文件、网络请求、远程执行模式并输出 SHA256：

```bat
audit-release.bat --no-pause
```

测试时建议使用以下环境变量把配置、Key 库和备份指向隔离临时目录，避免碰到真实配置：

```text
API_SWITCH_CODEX_HOME
API_SWITCH_CLAUDE_DIR
API_SWITCH_DSH_HOME
API_SWITCH_BACKUP_DIR
API_SWITCH_VAULT_PATH
API_SWITCH_DATA_DIR
API_SWITCH_KEY
API_SWITCH_KEEP_BACKUPS
API_SWITCH_NONINTERACTIVE=1
API_SWITCH_STRICT_ACL=1
```

贡献说明见 [CONTRIBUTING.md](CONTRIBUTING.md)，变更记录见 [CHANGELOG.md](CHANGELOG.md)。

## 已知限制

- 仅支持 Windows + PowerShell。
- Codex 只修改 `config.toml`；Claude Code 只修改 `settings.json`；DeepSeek Harness 不重启桌面端。
- 工具本身不联网，不做接口可用性或订阅状态测试；切换后由用户在自己的 Agent 中实际调用验证。
- 目前仅内置三个 Agent 适配器，其他 Agent 仅识别提示，不写入配置。
- 若电脑本身已被恶意软件入侵、被远程控制，或使用被篡改的版本，本工具无法防御。

## License

[MIT](LICENSE)