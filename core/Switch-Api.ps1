param(
    [string]$Agent,
    [string]$Provider,
    [string]$Model,
    [string]$Protocol,
    [string]$BaseUrl,
    [string]$ApiKey,
    [string]$RollbackTo,
    [switch]$RollbackLast,
    [switch]$Vault,
    [string]$VaultAdd,
    [string]$VaultRemove,
    [string]$KeyLabel,
    [switch]$RememberKey,
    [switch]$CleanupBackups,
    [switch]$Backups,
    [switch]$Detect,
    [switch]$Prepare,
    [switch]$ConfirmPrimary,
    [switch]$DryRun,
    [switch]$Transactional,
    [int]$KeepBackups = 0,
    [switch]$List,
    [switch]$Status,
    [switch]$Help
)

$ErrorActionPreference = 'Stop'
trap {
    Write-Host ("错误: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
$core = $PSScriptRoot
$script:SwitchScriptPath = $PSCommandPath
$root = Split-Path -Parent $core
. (Join-Path $core 'Common.ps1')
. (Join-Path $root 'adapters\Codex.ps1')
. (Join-Path $root 'adapters\ClaudeCode.ps1')
. (Join-Path $root 'adapters\DeepSeekHarness.ps1')

$script:AgentDefs = @(
    [pscustomobject]@{ Id = 'codex'; Name = 'OpenAI Codex'; Aliases = @('codex', 'openai-codex'); Protocols = @('openai-responses', 'openai-chat'); DefaultProtocol = 'openai-responses'; Detect = { Test-CodexInstalled }; StatusFn = { Get-CodexStatus }; ApplyFn = 'Invoke-CodexApply'; RestoreFn = 'Restore-CodexBackup' },
    [pscustomobject]@{ Id = 'claude-code'; Name = 'Claude Code'; Aliases = @('claude', 'claude-code'); Protocols = @('anthropic'); DefaultProtocol = 'anthropic'; Detect = { Test-ClaudeCodeInstalled }; StatusFn = { Get-ClaudeCodeStatus }; ApplyFn = 'Invoke-ClaudeCodeApply'; RestoreFn = 'Restore-ClaudeCodeBackup' },
    [pscustomobject]@{ Id = 'deepseek-harness'; Name = 'DeepSeek Harness'; Aliases = @('dsh', 'deepseek-harness'); Protocols = @('openai-chat', 'openai-responses', 'anthropic'); DefaultProtocol = 'openai-chat'; Detect = { Test-DeepSeekHarnessInstalled }; StatusFn = { Get-DeepSeekHarnessStatus }; ApplyFn = 'Invoke-DeepSeekHarnessApply'; RestoreFn = 'Restore-DeepSeekHarnessBackup' }
)

function Write-Usage {
    Write-Host @"
用法:
  switch-api.bat                                 交互式选择 Agent / 供应商
  switch-api.bat <agent> <provider> [选项]       一键切换
  switch-api.bat auto <provider> [选项]          自动识别全部已安装 Agent 并逐个切换
  switch-api.bat primary <provider> [选项]       按检测评分推荐主用 Agent；需明确指定或加 -ConfirmPrimary
  switch-api.bat -Prepare                        装载后只读预检：检测已安装 Agent、适配范围、配置与 Key 库
  switch-api.bat -Detect                         快速检测本机 Agent、主用参考与当前配置
  switch-api.bat -Status                         查看各 Agent 当前配置
  switch-api.bat -List                           列出已支持 Agent 与供应商
  switch-api.bat -RollbackTo <备份目录>          回滚指定备份（可加 -DryRun 预览）
  switch-api.bat -RollbackLast                   回滚最近一次备份（可加 -Agent）
  switch-api.bat -Backups                        查看备份列表（可加 -Agent 过滤）
  switch-api.bat -Vault                          查看已保存的 Key 库（掩码）
  switch-api.bat -VaultAdd <provider>            添加/更新 Key（默认隐藏输入；传 auto 可按前缀识别）
  switch-api.bat -VaultRemove <provider>         删除该供应商的 Key（可加 -KeyLabel）
  switch-api.bat -CleanupBackups                 按保留策略清理旧备份并加密遗留备份

Agent: codex | claude-code | deepseek-harness
选项:
  -Model <名称>        指定模型
  -Protocol <协议>     anthropic | openai-responses | openai-chat
  -BaseUrl <地址>      覆盖供应商默认接口地址
  -ApiKey <Key>        指定 Key（不推荐，优先用环境变量 API_SWITCH_KEY、Key 库或隐藏输入）
  -RememberKey         切换成功后把本次 Key 保存到 Key 库（可配 -KeyLabel）
  -DryRun              只预览修改计划，不写配置、不建备份、不保存 Key
  -ConfirmPrimary      仅在 primary 时：确认使用评分最高的推荐 Agent
  -Transactional       仅用于 auto：任一 Agent 失败时回滚本次已成功的 Agent
  -KeepBackups <数量>  每个 Agent 保留的最近备份数（默认 5）
"@
}

function Find-AgentDef {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $null }
    foreach ($a in $script:AgentDefs) {
        if ($a.Id -ieq $Name) { return $a }
        foreach ($alias in $a.Aliases) { if ($alias -ieq $Name) { return $a } }
    }
    return $null
}

function Get-AgentInstalled {
    param($AgentDef)
    try { return [bool](& $AgentDef.Detect) } catch { return $false }
}

function Read-MenuChoice {
    param([string]$Title, $Options, [string]$DisplayProp = 'Label')
    Write-Host ''
    Write-Host $Title
    for ($i = 0; $i -lt $Options.Count; $i++) {
        $label = if ($Options[$i].PSObject.Properties[$DisplayProp]) { $Options[$i].$DisplayProp } else { [string]$Options[$i] }
        Write-Host ("  [{0}] {1}" -f ($i + 1), $label)
    }
    while ($true) {
        $ans = Read-Host '请输入序号'
        if ($ans -match '^\d+$') {
            $idx = [int]$ans - 1
            if ($idx -ge 0 -and $idx -lt $Options.Count) { return $Options[$idx] }
        }
        Write-Host '输入无效，请重新输入序号。'
    }
}

function Get-ProviderDisplayList {
    $providers = Get-Providers
    $list = @()
    foreach ($p in $providers.PSObject.Properties) {
        $list += [pscustomobject]@{ Id = $p.Name; Name = [string]$p.Value.name; Def = $p.Value }
    }
    return $list
}

function Resolve-Protocol {
    param($AgentDef, $ProviderId, $ProviderDef, [string]$Requested)
    $providerProtocols = @(Get-ProtocolNames $ProviderDef)
    $allowed = @()
    if ($ProviderId -ieq 'custom') {
        $allowed = @($AgentDef.Protocols)
    } else {
        foreach ($ap in $AgentDef.Protocols) {
            if ($providerProtocols -contains $ap) { $allowed += $ap }
        }
    }
    if ($allowed.Count -eq 0) {
        throw "Agent $($AgentDef.Id) 不支持供应商 $ProviderId 的任何协议"
    }
    if ($Requested) {
        if ($allowed -notcontains $Requested) {
            throw "协议 $Requested 不适用于 $($AgentDef.Id) + $ProviderId；可选: $($allowed -join ', ')"
        }
        return $Requested
    }
    if ($allowed.Count -eq 1) { return $allowed[0] }
    if ($allowed -contains $AgentDef.DefaultProtocol) { return $AgentDef.DefaultProtocol }
    return $allowed[0]
}

function Show-List {
    Write-Host '已支持的 Agent:'
    foreach ($a in $script:AgentDefs) {
        $installed = if (Get-AgentInstalled $a) { '已安装' } else { '未检测到' }
        Write-Host ("  - {0} ({1}) [{2}] 协议: {3}" -f $a.Id, $a.Name, $installed, ($a.Protocols -join ', '))
    }
    Write-Host ''
    Write-Host '已支持的供应商:'
    foreach ($p in Get-ProviderDisplayList) {
        $protos = @(Get-ProtocolNames $p.Def)
        $protoText = if ($protos.Count -gt 0) { $protos -join ', ' } else { '自定义' }
        Write-Host ("  - {0} ({1}) 协议: {2}" -f $p.Id, $p.Name, $protoText)
    }
}

function Get-StatusProp {
    param($Obj, [string]$Name)
    if ($null -ne $Obj -and $null -ne $Obj.PSObject.Properties[$Name]) { return $Obj.$Name }
    return $null
}

function Get-StatusHealth {
    param($St)
    if (Get-StatusProp $St 'ParseError') { return '配置文件解析失败' }
    if (-not (Test-Path -LiteralPath ([string]$St.Path))) { return '配置文件不存在（尚未配置）' }
    $missing = @()
    if (-not (Get-StatusProp $St 'Model')) { $missing += 'model' }
    if (-not (Get-StatusProp $St 'BaseUrl')) { $missing += 'base_url' }
    if (-not (Get-StatusProp $St 'KeyMasked')) { $missing += 'key' }
    if ([string]$St.Agent -eq 'codex' -and -not (Get-StatusProp $St 'WireApi')) { $missing += 'wire_api' }
    if ([string]$St.Agent -eq 'deepseek-harness' -and -not (Get-StatusProp $St 'Provider')) { $missing += 'provider' }
    if ($missing.Count -gt 0) { return '配置不完整，缺少: ' + ($missing -join ', ') }
    return '配置完整'
}

function Show-Status {
    foreach ($a in $script:AgentDefs) {
        try {
            $st = & $a.StatusFn
            $installed = if ($st.Installed) { '已安装' } else { '未检测到' }
            Write-Host ("[{0}] {1} ({2})" -f $a.Id, $a.Name, $installed)
            if ($st.Installed) {
                Write-Host ("  配置: {0}" -f $st.Path)
                if ($st.PSObject.Properties['Model'] -and $st.Model) { Write-Host ("  模型: {0}" -f $st.Model) }
                if ($st.PSObject.Properties['BaseUrl'] -and $st.BaseUrl) { Write-Host ("  地址: {0}" -f $st.BaseUrl) }
                if ($st.PSObject.Properties['Provider'] -and $st.Provider) { Write-Host ("  供应商: {0}" -f $st.Provider) }
                if ($st.PSObject.Properties['WireApi'] -and $st.WireApi) { Write-Host ("  协议: {0}" -f $st.WireApi) }
                if ($st.PSObject.Properties['KeyMasked'] -and $st.KeyMasked) { Write-Host ("  Key : {0}" -f $st.KeyMasked) }
                if ($st.PSObject.Properties['ParseError'] -and $st.ParseError) { Write-Host ("  解析失败: {0}" -f $st.ParseError) }
                Write-Host ("  检查: {0}" -f (Get-StatusHealth $st))
            }
        } catch {
            Write-Host ("[{0}] 状态读取失败: {1}" -f $a.Id, $_.Exception.Message)
        }
    }
}

function Show-Backups {
    $entries = @(Get-BackupEntries -AgentId $Agent)
    Write-Host ("备份目录: {0}" -f (Get-BackupRoot))
    Write-Host ("当前保留策略: 每个 Agent 最近 {0} 个" -f (Get-BackupKeep))
    if ($entries.Count -eq 0) {
        Write-Host '  （暂无备份）'
        return
    }
    $sorted = @($entries | Sort-Object @{Expression = { $_.Created }; Descending = $true }, @{Expression = { $_.SortKey }; Descending = $true })
    Write-Host ("共 {0} 个备份:" -f $sorted.Count)
    foreach ($b in $sorted) {
        $enc = ($null -ne $b.Manifest.PSObject.Properties['encrypted'] -and [bool]$b.Manifest.encrypted)
        $encText = if ($enc) { '已加密' } else { '明文（运行 -CleanupBackups 可加密）' }
        $created = if ($b.Created) { $b.Created } else { '-' }
        $summary = ''
        if ($null -ne $b.Manifest.PSObject.Properties['summary']) { $summary = [string]$b.Manifest.summary }
        if ([string]::IsNullOrWhiteSpace($summary)) { $summary = '（旧备份无摘要）' }
        Write-Host ("  - {0} | {1} | {2}" -f $b.SortKey, $created, $encText)
        Write-Host ("    备份内容: {0}" -f $summary)
        Write-Host ("    回滚: switch-api.bat -RollbackTo `"{0}`"" -f $b.Dir)
    }
}

function Invoke-Rollback {
    param([string]$BackupDir, [switch]$DryRun)
    $backupRoot = Get-BackupRoot
    if (-not (Test-PathWithinRoot -Path $BackupDir -Root $backupRoot)) {
        throw "备份目录不在备份根目录内: $BackupDir"
    }
    $mp = Join-Path $BackupDir 'manifest.json'
    if (-not (Test-Path -LiteralPath $mp)) { throw "备份目录缺少 manifest.json: $BackupDir" }
    $manifest = [IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $agentDef = Find-AgentDef $manifest.agent
    if ($null -eq $agentDef) { throw "未知的备份 Agent: $($manifest.agent)" }
    $summary = ''
    if ($null -ne $manifest.PSObject.Properties['summary']) { $summary = [string]$manifest.summary }
    if ([string]::IsNullOrWhiteSpace($summary)) { $summary = '（无摘要）' }
    if ($DryRun) {
        Write-Host ("DryRun 回滚预览: {0} <- {1}" -f $agentDef.Name, $BackupDir)
        Write-Host ("将恢复的旧配置: {0}" -f $summary)
        Write-Host 'DryRun: 未修改任何配置文件。'
        return
    }
    & $agentDef.RestoreFn $BackupDir | Out-Null
    Write-Host ("已回滚: {0} <- {1}" -f $agentDef.Name, $BackupDir)
    Write-Host ("恢复的旧配置: {0}" -f $summary)
}

function Invoke-RollbackLast {
    $entries = @(Get-BackupEntries -AgentId $Agent)
    if ($entries.Count -eq 0) { throw '没有可回滚的备份' }
    $sorted = @($entries | Sort-Object @{Expression = { $_.Created }; Descending = $true }, @{Expression = { $_.SortKey }; Descending = $true })
    $latest = $sorted[0]
    Invoke-Rollback -BackupDir $latest.Dir -DryRun:$DryRun
}

function Resolve-ProviderId {
    param([string]$InputId)
    if ([string]::IsNullOrWhiteSpace($InputId)) { throw '供应商不能为空' }
    $providers = Get-Providers
    foreach ($p in $providers.PSObject.Properties) {
        if ($p.Name -ieq $InputId -or ([string]$p.Value.name) -ieq $InputId) { return $p.Name }
    }
    throw "未知供应商: $InputId（可用 -List 查看）"
}

function Test-AgentProcessRunning {
    param([string]$AgentId)
    $names = @()
    switch ($AgentId) {
        'codex' { $names = @('codex', 'OpenAI.Codex', 'Codex') }
        'claude-code' { $names = @('claude', 'claude-code') }
        'deepseek-harness' { $names = @('DeepSeek Harness', 'DeepSeekHarness', 'dsh') }
    }
    foreach ($n in $names) {
        try {
            $p = Get-Process -Name $n -ErrorAction SilentlyContinue
            if ($p) { return $true }
        } catch { }
    }
    if ($AgentId -eq 'claude-code') {
        foreach ($cl in @(Get-NodeProcessCommandLines)) {
            if ($cl -match '(?i)(@anthropic-ai[\\/]+claude-code|claude-code[\\/]+cli\.js|(^|[\\/\s"''=])claude(\.js)?(["''\s]|$))') { return $true }
        }
    }
    return $false
}

function Get-UnsupportedAgentReport {
    $user = $env:USERPROFILE
    $local = $env:LOCALAPPDATA
    $app = $env:APPDATA
    $defs = @(
        @{ Id = 'cursor'; Name = 'Cursor'; Paths = @("$user\.cursor", "$local\Programs\cursor", "$app\Cursor"); Commands = @('cursor'); Processes = @('Cursor') },
        @{ Id = 'qwen-code'; Name = 'Qwen Code'; Paths = @("$user\.qwen"); Commands = @('qwen'); Processes = @('qwen') },
        @{ Id = 'opencode'; Name = 'OpenCode'; Paths = @("$user\.opencode", "$app\opencode", "$local\opencode"); Commands = @('opencode'); Processes = @('opencode') },
        @{ Id = 'windsurf'; Name = 'Windsurf'; Paths = @("$user\.windsurf", "$local\Programs\Windsurf"); Commands = @('windsurf'); Processes = @('Windsurf') },
        @{ Id = 'aider'; Name = 'Aider'; Paths = @("$user\.aider.conf.yml", "$user\.aider.conf.yaml"); Commands = @('aider'); Processes = @() },
        @{ Id = 'gemini-cli'; Name = 'Gemini CLI'; Paths = @("$user\.gemini"); Commands = @('gemini'); Processes = @() },
        @{ Id = 'github-copilot-cli'; Name = 'GitHub Copilot CLI'; Paths = @("$user\.copilot", "$user\.config\github-copilot"); Commands = @('copilot'); Processes = @() },
        @{ Id = 'continue'; Name = 'Continue'; Paths = @("$user\.continue"); Commands = @(); Processes = @(); Extensions = @(@{ Root = "$user\.vscode\extensions"; Pattern = 'continue.continue-*' }) },
        @{ Id = 'cline'; Name = 'Cline'; Paths = @("$app\Code\User\globalStorage\saoudrizwan.claude-dev"); Commands = @(); Processes = @(); Extensions = @(@{ Root = "$user\.vscode\extensions"; Pattern = 'saoudrizwan.claude-dev-*' }) },
        @{ Id = 'roo-code'; Name = 'Roo Code'; Paths = @("$app\Code\User\globalStorage\rooveterinaryinc.roo-cline"); Commands = @(); Processes = @(); Extensions = @(@{ Root = "$user\.vscode\extensions"; Pattern = 'rooveterinaryinc.roo-cline-*' }) },
        @{ Id = 'trae'; Name = 'Trae'; Paths = @("$user\.trae", "$app\Trae"); Commands = @('trae'); Processes = @('Trae') },
        @{ Id = 'kiro'; Name = 'Kiro'; Paths = @("$user\.kiro", "$local\Programs\Kiro"); Commands = @('kiro'); Processes = @('Kiro') }
    )
    $found = @()
    foreach ($d in $defs) {
        $evidence = @()
        foreach ($p in @($d.Paths)) {
            if ($p -and (Test-Path -LiteralPath $p)) { $evidence += ("配置/目录: " + $p) }
        }
        foreach ($c in @($d.Commands)) {
            if ($c) {
                try {
                    $cmd = Get-Command $c -ErrorAction SilentlyContinue
                    if ($cmd) { $evidence += ("命令: " + $cmd.Source) }
                } catch { }
            }
        }
        foreach ($pr in @($d.Processes)) {
            if ($pr) {
                try {
                    $proc = Get-Process -Name $pr -ErrorAction SilentlyContinue
                    if ($proc) { $evidence += '进程运行中' }
                } catch { }
            }
        }
        if ($d.ContainsKey('Extensions') -and $d.Extensions) {
            foreach ($ext in @($d.Extensions)) {
                $extRoot = $ext.Root
                if ($extRoot -and (Test-Path -LiteralPath $extRoot)) {
                    try {
                        $hit = Get-ChildItem -LiteralPath $extRoot -Directory -Filter $ext.Pattern -ErrorAction SilentlyContinue | Select-Object -First 1
                        if ($hit) { $evidence += ("VS Code 扩展: " + $hit.Name) }
                    } catch { }
                }
            }
        }
        if ($evidence.Count -gt 0) {
            $found += [pscustomobject]@{
                Id = $d.Id
                Name = $d.Name
                Evidence = @($evidence | Select-Object -Unique)
            }
        }
    }
    return @($found)
}

function Write-UnsupportedAgents {
    param([object[]]$List = @())
    if ($null -eq $List -or @($List).Count -eq 0) { $List = @(Get-UnsupportedAgentReport) }
    Write-Host ''
    if (@($List).Count -eq 0) {
        Write-Host '其他常见 Agent（已识别范围）: 未发现额外 Agent'
        return
    }
    Write-Host '检测到其他常见 Agent（已识别，暂未纳入一键切换范围，配置保持原样）:'
    foreach ($u in $List) {
        Write-Host ("  - {0} ({1}) | 发现: {2}" -f $u.Name, $u.Id, ($u.Evidence -join '; '))
    }
    Write-Host '  说明: 这些 Agent 暂未纳入当前适配范围，不会对其配置做任何修改；后续可按需扩展。'
}

function Get-AgentDetectionReport {
    $report = @()
    foreach ($a in $script:AgentDefs) {
        $installed = Get-AgentInstalled $a
        if (-not $installed) { continue }
        $st = $null
        try { $st = & $a.StatusFn } catch { }
        $configPath = ''
        if ($st -and $st.PSObject.Properties['Path']) { $configPath = [string]$st.Path }
        $hasConfig = $false
        $lastWrite = [datetime]::MinValue
        if ($configPath -and (Test-Path -LiteralPath $configPath)) {
            $hasConfig = $true
            try { $lastWrite = (Get-Item -LiteralPath $configPath).LastWriteTime } catch { }
        }
        $recent = $false
        if ($hasConfig -and $lastWrite -gt [datetime]::MinValue) {
            $recent = (((Get-Date) - $lastWrite).TotalDays -le 14)
        }
        $running = Test-AgentProcessRunning -AgentId $a.Id
        $score = 10
        if ($hasConfig) { $score += 50 }
        if ($running) { $score += 30 }
        if ($recent) { $score += 20 }
        $reasons = @()
        if ($running) { $reasons += '进程运行中' }
        if ($hasConfig) { $reasons += '已有配置' }
        if ($recent) { $reasons += '配置近期修改' }
        if ($reasons.Count -eq 0) { $reasons += '仅检测到程序' }
        $report += [pscustomobject]@{
            Def = $a
            Id = $a.Id
            Name = $a.Name
            Status = $st
            ConfigPath = $configPath
            HasConfig = $hasConfig
            Running = $running
            Recent = $recent
            LastWrite = $lastWrite
            Score = $score
            Reasons = $reasons
        }
    }
    return @($report | Sort-Object @{Expression = { $_.Score }; Descending = $true }, @{Expression = { $_.LastWrite }; Descending = $true })
}

function Show-Detect {
    $report = @(Get-AgentDetectionReport)
    Write-Host '快速检测本机 Agent:'
    if ($report.Count -eq 0) {
        Write-Host '  （未检测到已安装的受支持 Agent）'
        return
    }
    $idx = 0
    foreach ($r in $report) {
        $idx++
        $tag = if ($idx -eq 1 -and $r.HasConfig) { '主用推荐' } elseif ($r.HasConfig) { '已有配置' } else { '已检测到程序' }
        $parts = @()
        if ($r.Status) {
            foreach ($prop in @('Provider', 'Model', 'BaseUrl', 'KeyMasked')) {
                $v = Get-StatusProp $r.Status $prop
                if ($v) { $parts += ("{0}={1}" -f $prop, $v) }
            }
        }
        $suffix = if ($parts.Count -gt 0) { ' | ' + ($parts -join ' | ') } else { '' }
        Write-Host ("  - {0} ({1}) [{2}] 评分={3} 依据: {4}{5}" -f $r.Id, $r.Name, $tag, $r.Score, ($r.Reasons -join ' + '), $suffix)
    }
    Write-UnsupportedAgents
    $configured = @($report | Where-Object { $_.HasConfig })
    Write-Host ''
    Write-Host '注意: 以上评分仅作识别参考；用户已明确指定 Agent 时，始终以用户指定的 Agent 为最高优先级。'
    $primary = $report[0]
    Write-Host ("检测推荐（仅当用户未指定 Agent 时参考）: {0} ({1})" -f $primary.Id, $primary.Name)
    if ($configured.Count -gt 0) {
        Write-Host ("已有配置的 Agent: {0}" -f (($configured | ForEach-Object { $_.Id }) -join ', '))
    } else {
        Write-Host '已有配置的 Agent: 暂无'
    }
    Write-Host '主用判定: primary 不会自动猜测；请明确指定 Agent，或加 -ConfirmPrimary 确认使用评分最高的推荐项。'
    Write-Host ("只切换推荐 Agent: switch-api.bat primary <provider> -Model <模型> -ConfirmPrimary")
    Write-Host ("切换全部已检测 Agent: switch-api.bat auto <provider> -Model <模型>")
}

function Resolve-PrimaryTarget {
    param([bool]$ConfirmPrimary)
    $report = @(Get-AgentDetectionReport)
    if ($report.Count -eq 0) { throw '未检测到任何已安装的受支持 Agent' }
    Write-Host '主用 Agent 候选评分（启发式，仅供参考）:'
    foreach ($r in $report) {
        Write-Host ("  - {0} ({1}) 评分={2} | 已有配置={3} 运行中={4} 近期修改={5} | 依据: {6}" -f $r.Id, $r.Name, $r.Score, $r.HasConfig, $r.Running, $r.Recent, ($r.Reasons -join ' + '))
    }
    $configured = @($report | Where-Object { $_.HasConfig })
    Write-Host ''
    $top = $report[0]
    if ($configured.Count -gt 0) {
        Write-Host ("已有配置的 Agent: {0}" -f (($configured | ForEach-Object { $_.Id }) -join ', '))
    } else {
        Write-Host '已有配置的 Agent: 暂无'
    }
    if ($ConfirmPrimary) {
        Write-Host ("已通过 -ConfirmPrimary 确认使用推荐 Agent: {0} ({1})，评分={2}" -f $top.Id, $top.Name, $top.Score)
        return $top
    }
    throw ("primary 不会自动猜测主用 Agent；请明确指定，例如 switch-api.bat {0} <provider> -Model <模型>，或加 -ConfirmPrimary 确认推荐 Agent" -f $top.Id)
}

function Show-Prepare {
    Write-Host '装载预检（只读，不修改任何配置、不联网）:'
    $report = @(Get-AgentDetectionReport)
    if ($report.Count -eq 0) {
        Write-Host '  （未检测到已安装的受支持 Agent）'
    } else {
        foreach ($r in $report) {
            $tag = if ($r.HasConfig) { '已有配置' } else { '仅检测到程序' }
            $state = @()
            if ($r.Running) { $state += '运行中' }
            if ($r.Recent) { $state += '近期修改' }
            $stateText = if ($state.Count -gt 0) { ' | ' + ($state -join '/') } else { '' }
            Write-Host ("  - {0} ({1}) [{2}] 评分={3}{4}" -f $r.Id, $r.Name, $tag, $r.Score, $stateText)
            Write-Host ("    可切换协议: {0}（默认 {1}）" -f (($r.Def.Protocols) -join ', '), $r.Def.DefaultProtocol)
            if ($r.Status) {
                $cur = @()
                foreach ($prop in @('Provider', 'Model', 'BaseUrl', 'KeyMasked')) {
                    $v = Get-StatusProp $r.Status $prop
                    if ($v) { $cur += ("{0}={1}" -f $prop, $v) }
                }
                if ($cur.Count -gt 0) { Write-Host ("    当前配置: " + ($cur -join ' | ')) }
            }
            if (-not $r.HasConfig) { Write-Host '    当前配置: 未配置' }
        }
    }
    Write-UnsupportedAgents
    Write-Host ''
    $vaultPath = Get-VaultPath
    if (Test-Path -LiteralPath $vaultPath) {
        try {
            $keys = @(Read-KeyVault)
            $providers = @($keys | ForEach-Object { [string]$_.provider } | Select-Object -Unique)
            Write-Host ("Key 库: 已存在（{0} 个 Key；供应商: {1}；标签不在此处展开）" -f $keys.Count, $(if ($providers.Count -gt 0) { $providers -join ', ' } else { '无' }))
        } catch {
            Write-Host ('Key 库: 文件存在但当前用户无法解密（可能不是创建者）')
        }
    } else {
        Write-Host 'Key 库: 尚未创建（可用 -VaultAdd <provider> 预先准备，或切换时隐藏输入）'
    }
    Write-Host ("备份目录: {0}（{1}）" -f (Get-BackupRoot), $(if (Test-Path -LiteralPath (Get-BackupRoot)) { '已存在' } else { '尚未创建' }))
    $configured = @($report | Where-Object { $_.HasConfig })
    Write-Host ''
    if ($configured.Count -gt 0) {
        Write-Host ("切换准备: 当前已有配置的 Agent 为 {0}；请让用户明确要切换哪个，切换前可先用 -DryRun 预览。" -f (($configured | ForEach-Object { $_.Id }) -join ', '))
        Write-Host ("示例: switch-api.bat {0} <provider> -Model <模型> -DryRun" -f $configured[0].Id)
    } elseif ($report.Count -gt 0) {
        Write-Host '切换准备: 已检测到已适配的 Agent，但暂无已有配置；请明确指定 Agent，primary 不会自动猜测。'
        Write-Host ("示例: switch-api.bat {0} <provider> -Model <模型> -DryRun" -f $report[0].Id)
    } else {
        Write-Host '切换准备: 未检测到当前适配范围内的 Agent，无法切换；可向用户说明目前适配 Codex / Claude Code / DeepSeek Harness。'
    }
    if ($report.Count -gt 0) {
        Write-Host ("如需按评分推荐主用 Agent，可运行: switch-api.bat primary <provider> -Model <模型> -ConfirmPrimary（确认推荐项: {0}）" -f $report[0].Id)
    }
    Write-Host '说明: 本预检不会写入任何配置；真正切换前建议先加 -DryRun 预览。'
}

function Get-ProviderCandidatesFromKey {
    param([string]$Key)
    if ([string]::IsNullOrWhiteSpace($Key)) { return @() }
    $k = $Key.Trim()
    $known = @(Get-ProviderIdList)
    $list = @()
    if ($k -like 'sk-ant-*') { $list = @('anthropic') }
    elseif ($k -like 'ark-*') { $list = @('ark') }
    elseif ($k -like 'sk-proj-*' -or $k -like 'sk-svcacct-*' -or $k -like 'sk-admin-*') { $list = @('openai') }
    elseif ($k -like 'sk-*') { $list = @('deepseek', 'moonshot', 'zhipu', 'openai') }
    return @($list | Where-Object { $known -contains $_ })
}

function Resolve-ApiKeyInput {
    param([string]$ProviderId, [string]$ProviderDisplayName, [string]$ApiKeyValue, [string]$Label, [bool]$NonInteractive)
    $resolved = ''
    $source = ''
    if (-not [string]::IsNullOrWhiteSpace($ApiKeyValue)) {
        $resolved = $ApiKeyValue
        $source = '参数'
    } elseif (-not [string]::IsNullOrWhiteSpace($env:API_SWITCH_KEY)) {
        $resolved = $env:API_SWITCH_KEY
        $source = '环境变量'
    } else {
        $vaultEntries = @(Get-VaultKeyEntries -ProviderId $ProviderId)
        if (-not [string]::IsNullOrWhiteSpace($Label)) {
            $match = @($vaultEntries | Where-Object { [string]$_.label -eq $Label })
            if ($match.Count -gt 0) {
                $resolved = [string]$match[0].key
                $source = "Key 库/$Label"
            } else {
                throw "Key 库中未找到 $ProviderDisplayName 标签为 $Label 的 Key"
            }
        } elseif ($vaultEntries.Count -eq 1) {
            $resolved = [string]$vaultEntries[0].key
            $source = "Key 库/$($vaultEntries[0].label)"
        } elseif ($vaultEntries.Count -gt 1) {
            if ($NonInteractive) {
                $labels = @($vaultEntries | ForEach-Object { [string]$_.label }) -join ', '
                throw "Key 库中 $ProviderDisplayName 有多个 Key；非交互模式请用 -KeyLabel 指定（可用标签: $labels）"
            } else {
                $opts = @()
                foreach ($v in $vaultEntries) {
                    $opts += [pscustomobject]@{ Label = ("{0} ({1})" -f $v.label, (Mask-ApiKey $v.key)); Entry = $v }
                }
                $chosen = (Read-MenuChoice -Title ("选择 $ProviderDisplayName 的 Key:") -Options $opts -DisplayProp 'Label').Entry
                $resolved = [string]$chosen.key
                $source = "Key 库/$($chosen.label)"
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        if ($NonInteractive) {
            throw '缺少 API Key，请用 -ApiKey、环境变量 API_SWITCH_KEY，或先运行 switch-api.bat -VaultAdd <provider>'
        }
        $resolved = Read-ApiKeyHidden ("请输入 $ProviderDisplayName 的 API Key: ")
        $source = '手工输入'
    }
    $resolved = $resolved.Trim()
    if ([string]::IsNullOrWhiteSpace($resolved)) { throw 'API Key 不能为空' }
    if ($resolved -match '[\x00-\x1F\x7F]') { throw 'API Key 包含非法控制字符' }
    return [pscustomobject]@{ Key = $resolved; Source = $source }
}

function Get-AgentWritePaths {
    param([string]$AgentId)
    switch ($AgentId) {
        'codex' { return @((Join-Path (Get-CodexHome) 'config.toml')) }
        'claude-code' { return @((Join-Path (Get-ClaudeHome) 'settings.json')) }
        'deepseek-harness' {
            $dsh = Get-DshHome
            return @((Join-Path $dsh 'profiles\desktop\cordis.patch.yml'), (Join-Path $dsh '.credentials.yaml'))
        }
    }
    return @()
}

function Write-DryRunPlan {
    param($AgentDef, $Config, [string]$KeySource)
    Write-Host ''
    Write-Host ("DryRun 切换预览: {0} -> {1}" -f $AgentDef.Name, $Config.ProviderName)
    Write-Host ("协议: {0}   模型: {1}   地址: {2}" -f $Config.Protocol, $Config.Model, $Config.BaseUrl)
    Write-Host ("Key: {0} ({1})" -f (Mask-ApiKey $Config.ApiKey), $KeySource)
    Write-Host '将修改的文件:'
    foreach ($p in @(Get-AgentWritePaths -AgentId $AgentDef.Id)) { Write-Host ("  - {0}" -f $p) }
    try {
        $before = & $AgentDef.StatusFn
        $curModel = Get-StatusProp $before 'Model'
        $curBase = Get-StatusProp $before 'BaseUrl'
        $curKey = Get-StatusProp $before 'KeyMasked'
        if ($curModel -or $curBase) {
            Write-Host ("当前配置: model={0} | base_url={1} | key={2}" -f $curModel, $curBase, $curKey)
        } else {
            Write-Host '当前配置: 未配置或缺少关键字段'
        }
    } catch { }
    Write-Host 'DryRun: 仅预览，未修改任何配置、未创建备份、未保存 Key。'
}

function Invoke-AutoSwitch {
    param(
        [string]$ProviderName,
        [string]$ModelName,
        [string]$ProtocolName,
        [string]$BaseUrlName,
        [string]$KeyValue,
        [string]$KeyLabelValue,
        [bool]$Remember,
        [bool]$DryRunMode,
        [bool]$Transactional
    )
    $nonInteractive = $false
    if ([string]::IsNullOrWhiteSpace($ProviderName)) {
        if ($env:API_SWITCH_NONINTERACTIVE -eq '1') { throw '自动模式需要指定供应商' }
        $picked = Read-MenuChoice -Title '请选择 API 供应商（将应用到全部已安装 Agent）:' -Options (Get-ProviderDisplayList) -DisplayProp 'Name'
        $providerId = [string]$picked.Id
        $providerDisplayName = [string]$picked.Name
    } else {
        $providerId = Resolve-ProviderId $ProviderName
        $providerDisplayName = [string](Get-ProviderDef $providerId).name
        $nonInteractive = $true
    }

    $targets = @($script:AgentDefs | Where-Object { Get-AgentInstalled $_ })
    if ($targets.Count -eq 0) { throw '未检测到任何已安装的受支持 Agent' }

    $providerDef = Get-ProviderDef $providerId
    $resolvedModel = $ModelName
    if ([string]::IsNullOrWhiteSpace($resolvedModel)) {
        $defaultModel = [string]$providerDef.default_model
        if (-not [string]::IsNullOrWhiteSpace($defaultModel)) {
            $resolvedModel = $defaultModel
        } elseif ($nonInteractive) {
            throw '该供应商没有默认模型，请用 -Model 指定模型'
        } else {
            $resolvedModel = Read-Host '请输入模型名'
        }
    }
    if ([string]::IsNullOrWhiteSpace($resolvedModel)) { throw '缺少模型名，请用 -Model 指定' }

    $keyInfo = Resolve-ApiKeyInput -ProviderId $providerId -ProviderDisplayName $providerDisplayName -ApiKeyValue $KeyValue -Label $KeyLabelValue -NonInteractive $nonInteractive

    $modeLabel = if ($DryRunMode) { '预览' } else { '切换' }
    Write-Host ("检测到已安装 Agent: {0}" -f (($targets | ForEach-Object { $_.Name }) -join ', '))
    Write-Host ("目标: {0} | 模型: {1} | Key: {2} ({3}){4}" -f $providerDisplayName, $resolvedModel, (Mask-ApiKey $keyInfo.Key), $keyInfo.Source, $(if ($DryRunMode) { ' | DryRun' } else { '' }))

    $oldKeyExists = Test-Path Env:API_SWITCH_KEY
    $oldKeyValue = $env:API_SWITCH_KEY
    $env:API_SWITCH_KEY = $keyInfo.Key
    $results = @()
    try {
        foreach ($t in $targets) {
            Write-Host ''
            Write-Host ("=== 自动{0}: {1} ({2}) ===" -f $modeLabel, $t.Name, $t.Id)
            $childArgs = @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass',
                '-File', $script:SwitchScriptPath,
                $t.Id, $providerId, '-Model', $resolvedModel
            )
            if (-not [string]::IsNullOrWhiteSpace($ProtocolName)) { $childArgs += @('-Protocol', $ProtocolName) }
            if (-not [string]::IsNullOrWhiteSpace($BaseUrlName)) { $childArgs += @('-BaseUrl', $BaseUrlName) }
            if (-not [string]::IsNullOrWhiteSpace($KeyLabelValue)) { $childArgs += @('-KeyLabel', $KeyLabelValue) }
            if ($DryRunMode) { $childArgs += '-DryRun' }
            $lines = @(& powershell.exe @childArgs 2>&1 | ForEach-Object { [string]$_ })
            $code = $LASTEXITCODE
            foreach ($line in $lines) { Write-Host $line }
            $backupPath = $null
            $failMsg = ''
            foreach ($line in $lines) {
                if ($line -match '^备份:\s*(.+)$') { $backupPath = $Matches[1].Trim() }
                if ($line -match '^切换失败[:：]\s*(.+)$') { $failMsg = $Matches[1].Trim() }
                if ($line -match '^错误[:：]\s*(.+)$') { $failMsg = $Matches[1].Trim() }
            }
            $ok = ($code -eq 0)
            $results += [pscustomobject]@{
                Def = $t
                Id = $t.Id
                Name = $t.Name
                Success = $ok
                Code = $code
                Backup = $backupPath
                Error = $failMsg
            }
        }
    } finally {
        if ($oldKeyExists) { $env:API_SWITCH_KEY = $oldKeyValue }
        else { Remove-Item Env:API_SWITCH_KEY -ErrorAction SilentlyContinue }
    }

    $successList = @($results | Where-Object { $_.Success })
    $failList = @($results | Where-Object { -not $_.Success })
    Write-Host ''
    if ($DryRunMode) { Write-Host 'DryRun 自动切换预览结果:' } else { Write-Host '自动切换结果:' }
    foreach ($r in $results) {
        if ($r.Success) {
            if ($DryRunMode) {
                Write-Host ("  - {0} ({1}): 预览通过" -f $r.Id, $r.Name)
            } elseif ($r.Backup) {
                Write-Host ("  - {0} ({1}): 成功    备份: {2}" -f $r.Id, $r.Name, $r.Backup)
            } else {
                Write-Host ("  - {0} ({1}): 成功" -f $r.Id, $r.Name)
            }
        } else {
            $errText = if ($r.Error) { ' | ' + $r.Error } else { '' }
            Write-Host ("  - {0} ({1}): 失败 (exit {2}){3}" -f $r.Id, $r.Name, $r.Code, $errText)
        }
    }
    $summaryWord = if ($DryRunMode) { '预览通过' } else { '成功' }
    Write-Host ("汇总: {0} {1} / {2}，失败 {3}" -f $summaryWord, $successList.Count, $results.Count, $failList.Count)

    if ($failList.Count -gt 0) {
        if ($Transactional -and -not $DryRunMode) {
            Write-Host ''
            Write-Host '检测到失败，按 -Transactional 回滚本次已成功的 Agent...'
            $rollbackFailed = @()
            foreach ($r in $successList) {
                if (-not $r.Backup) { continue }
                Write-Host ("回滚 {0}: {1}" -f $r.Id, $r.Backup)
                $rArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:SwitchScriptPath, '-RollbackTo', $r.Backup)
                $rout = @(& powershell.exe @rArgs 2>&1 | ForEach-Object { [string]$_ })
                foreach ($line in $rout) { Write-Host $line }
                if ($LASTEXITCODE -ne 0) { $rollbackFailed += $r.Id }
            }
            if ($rollbackFailed.Count -gt 0) {
                Write-Host ("事务回滚失败: {0}（请查看上方错误并手动回滚）" -f ($rollbackFailed -join ', '))
            } else {
                Write-Host '事务回滚完成，本次已成功的 Agent 已恢复原配置。'
            }
        }
        Write-Host ("失败: {0}" -f (($failList | ForEach-Object { "{0}(exit {1})" -f $_.Id, $_.Code }) -join ', '))
        exit 1
    }

    if ($Remember -and -not $DryRunMode) {
        try {
            $saveLabel = if ([string]::IsNullOrWhiteSpace($KeyLabelValue)) { '默认' } else { $KeyLabelValue }
            Save-KeyVaultEntry -ProviderId $providerId -Label $saveLabel -Key $keyInfo.Key
            Write-Host ("Key 已保存到 Key 库: provider={0} label={1} key={2}" -f $providerId, $saveLabel, (Mask-ApiKey $keyInfo.Key))
        } catch {
            Write-Warning ("Key 库保存失败: " + $_.Exception.Message)
        }
    }
    exit 0
}

function Show-Vault {
    $path = Get-VaultPath
    $entries = @(Read-KeyVault)
    Write-Host ("Key 库: {0}（DPAPI，当前 Windows 用户加密）" -f $path)
    if ($entries.Count -eq 0) {
        Write-Host '  （空）'
        return
    }
    foreach ($e in $entries) {
        Write-Host ("  - {0} [{1}] {2}  更新于 {3}" -f $e.provider, $e.label, (Mask-ApiKey $e.key), $e.updated)
    }
}

function Invoke-VaultAdd {
    $autoInfer = ($VaultAdd -ieq 'auto' -or $VaultAdd -eq '?')
    $key = $ApiKey
    if ([string]::IsNullOrWhiteSpace($key)) { $key = $env:API_SWITCH_KEY }
    $keyFromInput = $false
    if ([string]::IsNullOrWhiteSpace($key)) {
        if ($env:API_SWITCH_NONINTERACTIVE -eq '1') {
            throw '自动识别 Key 前缀需要隐藏输入，或通过 -ApiKey / API_SWITCH_KEY 提供 Key'
        }
        $key = Read-ApiKeyHidden '请输入 API Key（将按前缀识别供应商）: '
        $keyFromInput = $true
    }
    if ([string]::IsNullOrWhiteSpace($key)) { throw 'API Key 不能为空' }

    if ($autoInfer) {
        $candidates = @(Get-ProviderCandidatesFromKey $key)
        if ($candidates.Count -eq 0) {
            throw '无法根据该 Key 前缀识别供应商，请用 -VaultAdd <provider> 明确指定（可用 -List 查看）'
        }
        if ($candidates.Count -eq 1) {
            $providerId = $candidates[0]
            Write-Host ("已根据 Key 前缀识别供应商: {0}" -f $providerId)
        } else {
            $nonInteractive = (-not $keyFromInput) -or ($env:API_SWITCH_NONINTERACTIVE -eq '1')
            if ($nonInteractive) {
                throw ("无法仅凭 Key 前缀唯一识别供应商，请用 -VaultAdd <provider> 指定；候选: " + ($candidates -join ', '))
            }
            $opts = @()
            foreach ($cid in $candidates) {
                $name = [string](Get-ProviderDef $cid).name
                $opts += [pscustomobject]@{ Label = ("{0} ({1})" -f $cid, $name); Id = $cid }
            }
            $providerId = [string](Read-MenuChoice -Title '该 Key 前缀对应多个供应商，请选择:' -Options $opts -DisplayProp 'Label').Id
        }
    } else {
        $providerId = Resolve-ProviderId $VaultAdd
    }

    $label = if ([string]::IsNullOrWhiteSpace($KeyLabel)) { '默认' } else { $KeyLabel }
    $key = $key.Trim()
    if ($key -match '[\x00-\x1F\x7F]') { throw 'API Key 包含非法控制字符' }
    if ($DryRun) {
        Write-Host ("DryRun: 将保存到 Key 库 provider={0} label={1} key={2}（未实际写入）" -f $providerId, $label, (Mask-ApiKey $key))
        return
    }
    Save-KeyVaultEntry -ProviderId $providerId -Label $label -Key $key
    Write-Host ("已保存到 Key 库: provider={0} label={1} key={2}" -f $providerId, $label, (Mask-ApiKey $key))
}

function Invoke-VaultRemove {
    $providerId = Resolve-ProviderId $VaultRemove
    $removed = Remove-KeyVaultEntry -ProviderId $providerId -Label $KeyLabel
    if ($removed -gt 0) {
        Write-Host ("已从 Key 库删除 {0} 个条目: provider={1}" -f $removed, $providerId)
    } else {
        Write-Host ("Key 库中未找到: provider={0}" -f $providerId)
    }
}

function Invoke-BackupCleanupCommand {
    $keep = Get-BackupKeep -Override $KeepBackups
    $r = Invoke-BackupCleanup -Keep $keep
    Write-Host ("备份目录: {0}" -f (Get-BackupRoot))
    Write-Host ("保留策略: 每个 Agent 最近 {0} 个备份" -f $keep)
    Write-Host ("已删除旧备份: {0} 个" -f @($r.Removed).Count)
    foreach ($d in @($r.Removed)) { Write-Host ("  - {0}" -f $d) }
    Write-Host ("已加密遗留明文备份: {0} 个" -f $r.Protected)
}

if ($Help) { Write-Usage; exit 0 }
if ($KeepBackups -gt 0) { $env:API_SWITCH_KEEP_BACKUPS = [string]$KeepBackups }
if ($List) { Show-List; exit 0 }
if ($Prepare) { Show-Prepare; exit 0 }
if ($Detect) { Show-Detect; exit 0 }
if ($Status) { Show-Status; exit 0 }
if ($Backups) { Show-Backups; exit 0 }
if ($Vault) { Show-Vault; exit 0 }
if ($VaultAdd) { Invoke-VaultAdd; exit 0 }
if ($VaultRemove) { Invoke-VaultRemove; exit 0 }
if ($CleanupBackups) { Invoke-BackupCleanupCommand; exit 0 }
if ($RollbackTo) { Invoke-Rollback -BackupDir $RollbackTo -DryRun:$DryRun; exit 0 }
if ($RollbackLast) { Invoke-RollbackLast; exit 0 }

if ($Agent -ieq 'auto' -or $Agent -ieq 'all') {
    Invoke-AutoSwitch -ProviderName $Provider -ModelName $Model -ProtocolName $Protocol -BaseUrlName $BaseUrl -KeyValue $ApiKey -KeyLabelValue $KeyLabel -Remember ([bool]$RememberKey) -DryRunMode ([bool]$DryRun) -Transactional ([bool]$Transactional)
    exit 0
}

$script:NonInteractive = (-not [string]::IsNullOrWhiteSpace($Provider)) -or ($env:API_SWITCH_NONINTERACTIVE -eq '1')

if ($Agent -ieq 'primary' -or $Agent -ieq 'current' -or $Agent -ieq 'active') {
    $selected = Resolve-PrimaryTarget -ConfirmPrimary ([bool]$ConfirmPrimary)
    $Agent = $selected.Id
}

# 选择 Agent
$agentDef = Find-AgentDef $Agent
if ($null -eq $agentDef) {
    if ($Agent) { throw "未知 Agent: $Agent" }
    if ($script:NonInteractive) { throw '非交互切换需要指定 Agent（codex / claude-code / deepseek-harness）' }
    $installedOptions = @()
    foreach ($a in $script:AgentDefs) {
        if (Get-AgentInstalled $a) {
            $installedOptions += [pscustomobject]@{ Label = ("{0} ({1})" -f $a.Name, $a.Id); Def = $a }
        }
    }
    if ($installedOptions.Count -eq 0) { throw '未检测到任何受支持的 Agent（Codex / Claude Code / DeepSeek Harness）' }
    $choice = Read-MenuChoice -Title '检测到以下 Agent，请选择要切换的对象:' -Options $installedOptions -DisplayProp 'Label'
    $agentDef = $choice.Def
}

# 选择供应商
$providerEntry = $null
if ($Provider) {
    $providers = Get-Providers
    foreach ($p in $providers.PSObject.Properties) {
        if ($p.Name -ieq $Provider -or ([string]$p.Value.name) -ieq $Provider) {
            $providerEntry = [pscustomobject]@{ Id = $p.Name; Name = [string]$p.Value.name; Def = $p.Value }
            break
        }
    }
    if ($null -eq $providerEntry) { throw "未知供应商: $Provider（可用 -List 查看）" }
} else {
    if ($script:NonInteractive) { throw '非交互切换需要指定供应商' }
    $providerEntry = Read-MenuChoice -Title '请选择 API 供应商:' -Options (Get-ProviderDisplayList) -DisplayProp 'Name'
}

$providerId = $providerEntry.Id
$providerDef = $providerEntry.Def

# 协议
$resolvedProtocol = Resolve-Protocol -AgentDef $agentDef -ProviderId $providerId -ProviderDef $providerDef -Requested $Protocol
if (-not $Protocol -and $providerId -ine 'custom') {
    $candidates = @()
    foreach ($ap in $agentDef.Protocols) {
        if (@(Get-ProtocolNames $providerDef) -contains $ap) { $candidates += $ap }
    }
    if ($candidates.Count -gt 1) {
        if ($script:NonInteractive) {
            $defaultP = [string]$agentDef.DefaultProtocol
            if ($candidates -contains $defaultP) { $resolvedProtocol = $defaultP } else { $resolvedProtocol = [string]$candidates[0] }
        } else {
            $picked = Read-MenuChoice -Title ("选择 $($agentDef.Name) 使用 $($providerEntry.Name) 的协议:") -Options $candidates
            $resolvedProtocol = [string]$picked
        }
    }
} elseif (-not $Protocol -and $providerId -ieq 'custom') {
    if ($script:NonInteractive) { throw '自定义供应商需要用 -Protocol 指定协议（anthropic / openai-responses / openai-chat）' }
    $picked = Read-MenuChoice -Title '选择协议:' -Options @($agentDef.Protocols)
    $resolvedProtocol = [string]$picked
}

# 接口地址
$resolvedBaseUrl = $BaseUrl
if ([string]::IsNullOrWhiteSpace($resolvedBaseUrl)) {
    if ($providerId -ieq 'custom') {
        if ($script:NonInteractive) { throw '自定义供应商需要用 -BaseUrl 指定接口地址' }
        $resolvedBaseUrl = Read-Host '请输入 Base URL'
    } else {
        $resolvedBaseUrl = Get-ProtocolEndpoint -ProviderDef $providerDef -Protocol $resolvedProtocol
    }
}
if ([string]::IsNullOrWhiteSpace($resolvedBaseUrl)) { throw '缺少 Base URL' }

# 模型
$resolvedModel = $Model
$models = @(Get-ProviderModels $providerDef)
if ([string]::IsNullOrWhiteSpace($resolvedModel)) {
    if ($models.Count -gt 0) {
        $defaultModel = [string]$providerDef.default_model
        if ([string]::IsNullOrWhiteSpace($defaultModel)) { $defaultModel = $models[0] }
        if ($script:NonInteractive) {
            $resolvedModel = $defaultModel
        } else {
            $labels = @()
            foreach ($m in $models) {
                if ($m -eq $defaultModel) { $labels += ($m + ' (默认)') } else { $labels += $m }
            }
            $picked = Read-MenuChoice -Title '请选择模型:' -Options $labels
            $idx = [array]::IndexOf($labels, $picked)
            $resolvedModel = $models[$idx]
        }
    } else {
        if ($script:NonInteractive) { throw '该供应商没有默认模型，请用 -Model 指定模型' }
        $hint = '请输入模型名'
        if ($providerDef.default_model) { $hint = "请输入模型名（默认 $($providerDef.default_model)）" }
        $resolvedModel = Read-Host $hint
        if ([string]::IsNullOrWhiteSpace($resolvedModel) -and $providerDef.default_model) { $resolvedModel = [string]$providerDef.default_model }
    }
}
if ([string]::IsNullOrWhiteSpace($resolvedModel)) { throw '缺少模型名，请用 -Model 指定' }
if ($resolvedModel -match '[\x00-\x1F\x7F]') { throw '模型名包含非法控制字符' }
$resolvedBaseUrl = $resolvedBaseUrl.Trim()
if ($resolvedBaseUrl -match '[\x00-\x1F\x7F\s]') { throw 'Base URL 不能包含空白或控制字符' }
$resolvedBaseUrl = $resolvedBaseUrl.TrimEnd('/')
if ($resolvedBaseUrl -notmatch '^https?:/{2}[^/\s]+') { throw 'Base URL 必须以 http 或 https 协议开头并包含主机名' }

# Key（优先级：-ApiKey > 环境变量 API_SWITCH_KEY > Key 库 > 隐藏输入）
$keyInfo = Resolve-ApiKeyInput -ProviderId $providerId -ProviderDisplayName $providerEntry.Name -ApiKeyValue $ApiKey -Label $KeyLabel -NonInteractive $script:NonInteractive
$resolvedKey = $keyInfo.Key
$keySource = $keyInfo.Source

$config = [pscustomobject]@{
    AgentId = $agentDef.Id
    ProviderId = $providerId
    ProviderName = $providerEntry.Name
    Protocol = $resolvedProtocol
    BaseUrl = $resolvedBaseUrl
    ApiKey = $resolvedKey
    Model = $resolvedModel
}

if ($DryRun) {
    Write-DryRunPlan -AgentDef $agentDef -Config $config -KeySource $keySource
    exit 0
}

Write-Host ''
Write-Host ("即将切换: {0} -> {1}" -f $agentDef.Name, $providerEntry.Name)
Write-Host ("协议: {0}   模型: {1}   Key: {2}" -f $config.Protocol, $config.Model, (Mask-ApiKey $config.ApiKey))
Write-Host ("Key 来源: {0}" -f $keySource)
Write-Host ("地址: {0}" -f $config.BaseUrl)

try {
    $result = & $agentDef.ApplyFn $config
    Write-Host ''
    Write-Host '切换完成。'
    Write-Host ("摘要: {0}" -f $result.Summary)
    Write-Host ("备份: {0}" -f $result.Backup)
    Write-Host ("回滚: switch-api.bat -RollbackTo `"{0}`"" -f $result.Backup)
    Write-Host ("快捷回滚: switch-api.bat -RollbackLast -Agent {0}" -f $agentDef.Id)
    if ($RememberKey) {
        try {
            $saveLabel = if ([string]::IsNullOrWhiteSpace($KeyLabel)) { '默认' } else { $KeyLabel }
            Save-KeyVaultEntry -ProviderId $providerId -Label $saveLabel -Key $resolvedKey
            Write-Host ("Key 已保存到 Key 库: provider={0} label={1} key={2}" -f $providerId, $saveLabel, (Mask-ApiKey $resolvedKey))
        } catch {
            Write-Warning ("Key 库保存失败: " + $_.Exception.Message)
        }
    }
    exit 0
} catch {
    Write-Host ''
    Write-Host ("切换失败: {0}" -f $_.Exception.Message)
    exit 1
}