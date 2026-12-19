# Changelog

## v0.1.0

首个公开版本。

### 功能

- 支持 OpenAI Codex、Claude Code、DeepSeek Harness 三个 Windows 本地 Agent 的 API 一键切换。
- 内置 DeepSeek、火山方舟 Ark、Kimi / Moonshot、智谱 GLM、OpenAI、Anthropic 和自定义供应商。
- 支持交互式菜单、单 Agent 切换、`primary` 主用识别、`auto` 全部切换、`-DryRun` 预览和 `-Transactional` 事务回滚。
- 支持 Key 库（DPAPI 加密、多标签）、Key 前缀辅助识别、备份加密、自动保留最近 5 个备份及精确回滚。
- 支持 `-Prepare` 只读预检、`-Detect` 评分识别，并列出已识别但暂未纳入一键切换范围的其他常见 Agent。

### 安全

- 备份回滚与旧备份迁移均严格校验目录归属、来源路径和文件名，防止路径穿越写入。
- 配置写入增加控制字符与 Base URL 校验，避免破坏 TOML / YAML / JSON 配置。
- 终端与日志仅输出掩码 Key；发布前提供 `audit-release.bat` 自动审计脚本。
- 增加 GitHub Actions 自动审计工作流。