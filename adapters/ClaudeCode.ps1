$ErrorActionPreference = 'Stop'

function Get-ClaudeSettingsPath { return (Join-Path (Get-ClaudeHome) 'settings.json') }

function Test-ClaudeCodeInstalled {
    if (Test-Path -LiteralPath (Get-ClaudeSettingsPath)) { return $true }
    $exe = Get-Command claude -ErrorAction SilentlyContinue
    if ($exe) { return $true }
    try {
        foreach ($cl in @(Get-NodeProcessCommandLines)) {
            if ($cl -match '(?i)(@anthropic-ai[\\/]+claude-code|claude-code[\\/]+cli\.js|(^|[\\/\s"''=])claude(\.js)?(["''\s]|$))') { return $true }
        }
    } catch { }
    return $false
}

function Get-ClaudeCodeStatus {
    $path = Get-ClaudeSettingsPath
    $result = [ordered]@{ Agent = 'claude-code'; Path = $path; Installed = (Test-ClaudeCodeInstalled) }
    if (-not (Test-Path -LiteralPath $path)) { return [pscustomobject]$result }
    try {
        $raw = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
        $json = $raw | ConvertFrom-Json
        if ($null -ne $json.env) {
            $envObj = $json.env
            $result.BaseUrl = [string]$envObj.ANTHROPIC_BASE_URL
            $result.Model = [string]$envObj.ANTHROPIC_MODEL
            $result.KeyMasked = Mask-ApiKey ([string]$envObj.ANTHROPIC_AUTH_TOKEN)
        }
    } catch { $result.ParseError = $_.Exception.Message }
    return [pscustomobject]$result
}

function Invoke-ClaudeCodeApply {
    param($Config)
    if ([string]::IsNullOrWhiteSpace($Config.Model)) { throw 'Claude Code 必须指定模型名（-Model）' }
    if ([string]::IsNullOrWhiteSpace($Config.ApiKey)) { throw '缺少 API Key' }
    if ($Config.Protocol -ne 'anthropic') { throw "Claude Code 只支持 anthropic 协议，当前为: $($Config.Protocol)" }

    $dir = Get-ClaudeHome
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $path = Get-ClaudeSettingsPath
    $pre = Get-ClaudeCodeStatus
    $oldSummary = '未配置'
    if ($pre.Model -or $pre.BaseUrl) {
        $oldSummary = "model=$($pre.Model); base_url=$($pre.BaseUrl); key=$($pre.KeyMasked)"
    }
    $backup = New-AgentBackup -AgentId 'claude-code' -Files @($path) -Summary $oldSummary
    try {
        $obj = $null
        if (Test-Path -LiteralPath $path) {
            $raw = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
            if (-not [string]::IsNullOrWhiteSpace($raw)) { $obj = $raw | ConvertFrom-Json }
        }
        if ($null -eq $obj) { $obj = New-Object psobject }
        if ($obj -is [array]) { throw 'Claude Code settings.json 根节点不是 JSON 对象，拒绝覆盖' }
        if ($null -eq $obj.PSObject.Properties['env']) {
            $obj | Add-Member -MemberType NoteProperty -Name 'env' -Value (New-Object psobject)
        }
        $envObj = $obj.env
        if ($null -eq $envObj) {
            $envObj = New-Object psobject
            $obj.env = $envObj
        }

        function Set-EnvProp {
            param($EnvObject, [string]$Name, [string]$Value)
            if ($null -eq $EnvObject.PSObject.Properties[$Name]) {
                $EnvObject | Add-Member -MemberType NoteProperty -Name $Name -Value $Value
            } else {
                $EnvObject.$Name = $Value
            }
        }

        Set-EnvProp -EnvObject $envObj -Name 'ANTHROPIC_BASE_URL' -Value $Config.BaseUrl
        Set-EnvProp -EnvObject $envObj -Name 'ANTHROPIC_AUTH_TOKEN' -Value $Config.ApiKey
        foreach ($name in @('ANTHROPIC_MODEL', 'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL', 'ANTHROPIC_DEFAULT_HAIKU_MODEL', 'ANTHROPIC_SMALL_FAST_MODEL', 'CLAUDE_CODE_SUBAGENT_MODEL')) {
            Set-EnvProp -EnvObject $envObj -Name $name -Value $Config.Model
        }

        $jsonText = $obj | ConvertTo-Json -Depth 20
        Write-TextFileAtomic -Path $path -Text ($jsonText + "`r`n")

        $check = Get-ClaudeCodeStatus
        if ($check.Model -ne $Config.Model) { throw 'Claude Code 配置回读校验失败: model 不一致' }
        if ($check.BaseUrl -ne $Config.BaseUrl) { throw 'Claude Code 配置回读校验失败: base_url 不一致' }
    } catch {
        try { Restore-AgentBackup -BackupDir $backup -ExpectedAgent 'claude-code' | Out-Null } catch { }
        throw
    }
    return [pscustomobject]@{ Backup = $backup; Summary = "model=$($Config.Model) base_url=$($Config.BaseUrl) key=$(Mask-ApiKey $Config.ApiKey)" }
}

function Restore-ClaudeCodeBackup {
    param([string]$BackupDir)
    $m = Restore-AgentBackup -BackupDir $BackupDir -ExpectedAgent 'claude-code'
    return $m
}