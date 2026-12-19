# 贡献指南

感谢愿意改进 `api-switch`。提交前请阅读以下约定。

## 基本原则

- **不要提交任何真实 API Key、账号、Cookie、私密配置或个人信息。**
- 所有测试必须在隔离临时目录中进行，不要修改本机真实的 Agent 配置。
- 发布版只包含文本文件（`.bat`、`.ps1`、`.json`、`.md`、`.yml`、`.txt` 及仓库元数据文件），不要加入二进制或混淆代码。
- 工具本身不做网络请求；`providers.json` 中的 URL 只作为写入 Agent 配置的公开端点。

## 修改流程

1. Fork 仓库并创建分支。
2. 修改代码或文档。
3. 确保 `.ps1` 文件保持 UTF-8（PowerShell 5.1 建议带 BOM）。
4. 在隔离环境中验证：
   - 使用 `API_SWITCH_*` 环境变量把配置、Key 库和备份指向临时目录；
   - 至少测试 `-Help`、`-Prepare`、`-Detect`、`-Status`、`-DryRun`、单 Agent 切换与 `-RollbackLast`；
   - 涉及备份/回滚时，补充路径篡改、清单缺字段、非法文件名等安全测试。
5. 运行发布审计：

```bat
audit-release.bat --no-pause
```

6. 提交 Pull Request，说明改动内容、测试方式和安全影响。

## 新增供应商

只需要修改 `providers.json`，补充名称、协议、端点和可选默认模型，不要硬编码到脚本中。

## 新增 Agent 适配器

1. 在 `adapters/` 新增适配器文件，实现安装检测、状态读取、应用配置、回滚函数。
2. 在 `core/Switch-Api.ps1` 的 `$script:AgentDefs` 注册。
3. 在 `core/Common.ps1` 的 `Get-AllowedBackupSourcePaths` 增加允许恢复的配置路径。
4. 补充允许协议、回滚路径校验和隔离测试。