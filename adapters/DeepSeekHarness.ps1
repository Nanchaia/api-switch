$ErrorActionPreference = 'Stop'

function Get-DshPatchPath { return (Join-Path (Get-DshHome) 'profiles\desktop\cordis.patch.yml') }
function Get-DshCredentialsPath { return (Join-Path (Get-DshHome) '.credentials.yaml') }

function Test-DeepSeekHarnessInstalled {
    $patch = Get-DshPatchPath
    if (Test-Path -LiteralPath $patch) { return $true }
    $exe = Join-Path $env:LOCALAPPDATA 'Programs\DeepSeek Harness\DeepSeek Harness.exe'
    if (Test-Path -LiteralPath $exe) { return $true }
    $cmd = Get-Command dsh -ErrorAction SilentlyContinue
    if ($cmd) { return $true }
    return $false
}

function Get-DeepSeekHarnessStatus {
    $patch = Get-DshPatchPath
    $result = [ordered]@{ Agent = 'deepseek-harness'; Path = $patch; Installed = (Test-DeepSeekHarnessInstalled) }
    if (-not (Test-Path -LiteralPath $patch)) { return [pscustomobject]$result }
    try {
        $text = [IO.File]::ReadAllText($patch, [Text.Encoding]::UTF8)
        $m = [regex]::Match($text, '(?ms)^- id:\s*agent-default-model\s*\r?\n(?<body>.*?)(?=^- |\z)')
        if ($m.Success) {
            $body = $m.Groups['body'].Value
            $pm = [regex]::Match($body, '(?m)^\s+provider:\s*(.+?)\s*$')
            $mm = [regex]::Match($body, '(?m)^\s+model:\s*(.+?)\s*$')
            if ($pm.Success) { $result.Provider = $pm.Groups[1].Value.Trim('"', "'") }
            if ($mm.Success) { $result.Model = $mm.Groups[1].Value.Trim('"', "'") }
        }
        $bm = [regex]::Match($text, '(?ms)api-switch managed >>>.*?baseURL:\s*(\S+)')
        if ($bm.Success) { $result.BaseUrl = $bm.Groups[1].Value.Trim('"', "'") }
        if ($result.Contains('Provider') -and ([string]$result.Provider) -like 'api-switch-*') {
            $provId = ([string]$result.Provider).Substring('api-switch-'.Length)
            $refName = 'API_SWITCH_' + (($provId -replace '[^A-Za-z0-9]', '_').ToUpperInvariant()) + '_KEY'
            $credPath = Get-DshCredentialsPath
            if (Test-Path -LiteralPath $credPath) {
                $val = Get-DshCredentialValue -Path $credPath -RefName $refName
                if ($val) { $result.KeyMasked = Mask-ApiKey $val }
            }
        }
    } catch { $result.ParseError = $_.Exception.Message }
    return [pscustomobject]$result
}

function ConvertTo-YamlQuoted {
    param([string]$Value)
    if ($null -eq $Value) { $Value = '' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $Value.ToCharArray()) {
        $code = [int]$ch
        if ($ch -eq '\') { [void]$sb.Append('\\') }
        elseif ($ch -eq '"') { [void]$sb.Append('\"') }
        elseif ($ch -eq "`r") { [void]$sb.Append('\r') }
        elseif ($ch -eq "`n") { [void]$sb.Append('\n') }
        elseif ($ch -eq "`t") { [void]$sb.Append('\t') }
        elseif ($code -lt 32 -or $code -eq 127) { [void]$sb.Append(('\x{0:x2}' -f $code)) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function ConvertFrom-YamlQuoted {
    param([string]$Inner)
    if ([string]::IsNullOrEmpty($Inner)) { return '' }
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    while ($i -lt $Inner.Length) {
        $ch = $Inner[$i]
        if ($ch -ne '\' -or ($i + 1) -ge $Inner.Length) {
            [void]$sb.Append($ch)
            $i++
            continue
        }
        $i++
        $e = $Inner[$i]
        if ($e -eq 'n') { [void]$sb.Append("`n"); $i++ }
        elseif ($e -eq 'r') { [void]$sb.Append("`r"); $i++ }
        elseif ($e -eq 't') { [void]$sb.Append("`t"); $i++ }
        elseif ($e -eq '\') { [void]$sb.Append('\'); $i++ }
        elseif ($e -eq '"') { [void]$sb.Append('"'); $i++ }
        elseif ($e -eq 'x' -and ($i + 2) -lt $Inner.Length) {
            $hex = $Inner.Substring($i + 1, 2)
            try {
                $val = [Convert]::ToInt32($hex, 16)
                [void]$sb.Append([char]$val)
                $i += 3
            } catch {
                [void]$sb.Append('\')
                [void]$sb.Append($e)
                $i++
            }
        } else {
            [void]$sb.Append('\')
            [void]$sb.Append($e)
            $i++
        }
    }
    return $sb.ToString()
}

function Set-DshCredentialRef {
    param([string]$Path, [string]$RefName, [string]$KeyValue)
    $lines = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path -LiteralPath $Path) {
        foreach ($l in [IO.File]::ReadAllLines($Path, [Text.Encoding]::UTF8)) { $lines.Add($l) | Out-Null }
    }
    if ($lines.Count -eq 0) { $lines.Add('version: 1') | Out-Null }

    $refLine = "  ${RefName}: $(ConvertTo-YamlQuoted $KeyValue)"
    $refHeader = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^refs:\s*$') { $refHeader = $i; break }
    }
    if ($refHeader -ge 0) {
        $end = $lines.Count
        for ($i = $refHeader + 1; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^\S') { $end = $i; break }
        }
        $pattern = '^\s+' + [regex]::Escape($RefName) + '\s*:'
        $replaced = $false
        for ($i = $refHeader + 1; $i -lt $end; $i++) {
            if ($lines[$i] -match $pattern) { $lines[$i] = $refLine; $replaced = $true; break }
        }
        if (-not $replaced) {
            $insertAt = $end
            while ($insertAt -gt $refHeader + 1 -and $lines[$insertAt - 1].Trim() -eq '') { $insertAt-- }
            $lines.Insert($insertAt, $refLine)
        }
    } else {
        $recordsHeader = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^records:\s*$') { $recordsHeader = $i; break }
        }
        if ($recordsHeader -ge 0) {
            $lines.Insert($recordsHeader, $refLine)
            $lines.Insert($recordsHeader, 'refs:')
        } else {
            $lines.Add('refs:') | Out-Null
            $lines.Add($refLine) | Out-Null
        }
    }
    $content = ($lines -join "`n")
    if (-not $content.EndsWith("`n")) { $content += "`n" }
    Write-TextFileAtomic -Path $Path -Text $content
}

function Get-DshCredentialValue {
    param([string]$Path, [string]$RefName)
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    $m = [regex]::Match($text, '(?m)^\s+' + [regex]::Escape($RefName) + ':\s*(.*?)\s*$')
    if (-not $m.Success) { return '' }
    $raw = $m.Groups[1].Value
    if ($raw.Length -ge 2 -and $raw.StartsWith('"') -and $raw.EndsWith('"')) {
        return (ConvertFrom-YamlQuoted -Inner $raw.Substring(1, $raw.Length - 2))
    }
    return $raw
}

function Invoke-DeepSeekHarnessApply {
    param($Config)
    if ([string]::IsNullOrWhiteSpace($Config.Model)) { throw 'DeepSeek Harness 必须指定模型名（-Model）' }
    if ([string]::IsNullOrWhiteSpace($Config.ApiKey)) { throw '缺少 API Key' }
    $apiMap = @{
        'openai-chat' = 'openai-completions'
        'openai-responses' = 'openai-responses'
        'anthropic' = 'anthropic-messages'
    }
    if (-not $apiMap.ContainsKey($Config.Protocol)) { throw "DeepSeek Harness 不支持协议: $($Config.Protocol)" }
    $api = $apiMap[$Config.Protocol]

    $homeDir = Get-DshHome
    $patch = Get-DshPatchPath
    $cred = Get-DshCredentialsPath
    if (-not (Test-Path -LiteralPath (Split-Path -Parent $patch))) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $patch) -Force | Out-Null
    }
    $pre = Get-DeepSeekHarnessStatus
    $oldSummary = '未配置'
    if ($pre.Provider -or $pre.Model -or $pre.BaseUrl) {
        $oldSummary = "provider=$($pre.Provider); model=$($pre.Model); base_url=$($pre.BaseUrl); key=$($pre.KeyMasked)"
    }
    $backup = New-AgentBackup -AgentId 'deepseek-harness' -Files @($patch, $cred) -Summary $oldSummary

    $providerKey = 'api-switch-' + (Get-SafeId $Config.ProviderId)
    $entryId = $providerKey + '-route'
    $refName = 'API_SWITCH_' + (($Config.ProviderId -replace '[^A-Za-z0-9]', '_').ToUpperInvariant()) + '_KEY'
    $displayName = if ($Config.ProviderName) { $Config.ProviderName } else { $Config.ProviderId }

    try {
        $text = ''
        if (Test-Path -LiteralPath $patch) { $text = [IO.File]::ReadAllText($patch, [Text.Encoding]::UTF8) }
        if ([string]::IsNullOrWhiteSpace($text)) { $text = "[]`n" }

        $newDefault = @"
- id: agent-default-model
  name: "@deepseek-ai/dsh-agent-default-model"
  config:
    provider: $providerKey
    model: $(ConvertTo-YamlQuoted $Config.Model)
    reasoningEffort: low
"@
        $defaultPattern = '(?ms)^- id:\s*agent-default-model\s*\r?\n.*?(?=^- |\z)'
        if ([regex]::IsMatch($text, $defaultPattern)) {
            $text = [regex]::Replace($text, $defaultPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $newDefault + "`n" })
        } else {
            $text = $newDefault + "`n" + $text
        }

        $managedPattern = '(?ms)\r?\n?# >>> api-switch managed >>>.*?# <<< api-switch managed <<<'
        $text = [regex]::Replace($text, $managedPattern, '')
        $text = $text.TrimEnd() + "`r`n`r`n"
        $managed = @"
# >>> api-switch managed >>>
- insert:
    - id: $entryId
      name: "@deepseek-ai/dsh-llm-pi-ai/provider"
      config:
        provider: $providerKey
        displayName: $(ConvertTo-YamlQuoted $displayName)
        apiKeyEnv: $refName
        api: $api
        baseURL: $(ConvertTo-YamlQuoted $Config.BaseUrl)
        models:
          - id: $(ConvertTo-YamlQuoted $Config.Model)
# <<< api-switch managed <<<
"@
        $text = $text + $managed.Replace("`r`n", "`n") + "`n"
        Write-TextFileAtomic -Path $patch -Text $text

        Set-DshCredentialRef -Path $cred -RefName $refName -KeyValue $Config.ApiKey

        $check = Get-DeepSeekHarnessStatus
        if ($check.Model -ne $Config.Model) { throw 'DeepSeek Harness 配置回读校验失败: model 不一致' }
        $saved = Get-DshCredentialValue -Path $cred -RefName $refName
        if ($saved -ne $Config.ApiKey) { throw 'DeepSeek Harness 凭据回读校验失败' }
    } catch {
        try { Restore-AgentBackup -BackupDir $backup -ExpectedAgent 'deepseek-harness' | Out-Null } catch { }
        throw
    }
    return [pscustomobject]@{ Backup = $backup; Summary = "provider=$providerKey model=$($Config.Model) baseURL=$($Config.BaseUrl) api=$api key=$(Mask-ApiKey $Config.ApiKey)" }
}

function Restore-DeepSeekHarnessBackup {
    param([string]$BackupDir)
    $m = Restore-AgentBackup -BackupDir $BackupDir -ExpectedAgent 'deepseek-harness'
    return $m
}