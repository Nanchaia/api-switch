$ErrorActionPreference = 'Stop'

function ConvertTo-TomlString {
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
        elseif ($code -lt 32 -or $code -eq 127) { [void]$sb.Append(('\u{0:x4}' -f $code)) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Set-TomlTopLevelValue {
    param($Lines, [string]$Key, [string]$TomlValue)
    $firstSection = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^\s*\[') { $firstSection = $i; break }
    }
    $limit = $Lines.Count
    if ($firstSection -ge 0) { $limit = $firstSection }
    $pattern = '^\s*' + [regex]::Escape($Key) + '\s*='
    for ($i = 0; $i -lt $limit; $i++) {
        if ($Lines[$i] -match $pattern) {
            $Lines[$i] = "$Key = $TomlValue"
            return
        }
    }
    $insertAt = $limit
    $Lines.Insert($insertAt, "$Key = $TomlValue")
}

function Get-TomlSectionRange {
    param($Lines, [string]$Header)
    $start = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i].Trim() -ieq $Header) { $start = $i; break }
    }
    if ($start -lt 0) { return $null }
    $end = $Lines.Count
    for ($i = $start + 1; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^\s*\[') { $end = $i; break }
    }
    return @{ Start = $start; End = $end }
}

function Set-TomlSectionValue {
    param($Lines, [string]$Header, [string]$Key, [string]$TomlValue)
    $range = Get-TomlSectionRange -Lines $Lines -Header $Header
    if ($null -eq $range) {
        if ($Lines.Count -gt 0 -and $Lines[$Lines.Count - 1].Trim() -ne '') { $Lines.Add('') | Out-Null }
        $Lines.Add($Header) | Out-Null
        $Lines.Add("$Key = $TomlValue") | Out-Null
        return
    }
    $pattern = '^\s*' + [regex]::Escape($Key) + '\s*='
    for ($i = $range.Start + 1; $i -lt $range.End; $i++) {
        if ($Lines[$i] -match $pattern) {
            $Lines[$i] = "$Key = $TomlValue"
            return
        }
    }
    $insertAt = $range.End
    while ($insertAt -gt $range.Start + 1 -and $Lines[$insertAt - 1].Trim() -eq '') { $insertAt-- }
    $Lines.Insert($insertAt, "$Key = $TomlValue")
}

function Remove-TomlSectionKey {
    param($Lines, [string]$Header, [string]$Key)
    $range = Get-TomlSectionRange -Lines $Lines -Header $Header
    if ($null -eq $range) { return }
    $pattern = '^\s*' + [regex]::Escape($Key) + '\s*='
    for ($i = $range.End - 1; $i -gt $range.Start; $i--) {
        if ($Lines[$i] -match $pattern) { $Lines.RemoveAt($i) }
    }
}

function Get-CodexConfigPath { return (Join-Path (Get-CodexHome) 'config.toml') }

function Test-CodexInstalled {
    $cfg = Get-CodexConfigPath
    if (Test-Path -LiteralPath $cfg) { return $true }
    $exe = Get-Command codex -ErrorAction SilentlyContinue
    if ($exe) { return $true }
    $app = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue
    if ($app) { return $true }
    return $false
}

function Get-CodexStatus {
    $cfg = Get-CodexConfigPath
    $result = [ordered]@{ Agent = 'codex'; Path = $cfg; Installed = (Test-CodexInstalled) }
    if (-not (Test-Path -LiteralPath $cfg)) { return [pscustomobject]$result }
    $lines = [IO.File]::ReadAllLines($cfg, [Text.Encoding]::UTF8)
    $modelProvider = ''
    $model = ''
    foreach ($line in $lines) {
        if ($line -match '^\s*model_provider\s*=\s*"(.*)"') { $modelProvider = $Matches[1] }
        if ($line -match '^\s*model\s*=\s*"(.*)"') { $model = $Matches[1] }
        if ($line -match '^\s*\[') { break }
    }
    $range = Get-TomlSectionRange -Lines $lines -Header '[model_providers.custom]'
    $baseUrl = ''
    $wire = ''
    $name = ''
    $token = ''
    if ($null -ne $range) {
        for ($i = $range.Start + 1; $i -lt $range.End; $i++) {
            if ($lines[$i] -match '^\s*base_url\s*=\s*"(.*)"') { $baseUrl = $Matches[1] }
            if ($lines[$i] -match '^\s*wire_api\s*=\s*"(.*)"') { $wire = $Matches[1] }
            if ($lines[$i] -match '^\s*name\s*=\s*"(.*)"') { $name = $Matches[1] }
            if ($lines[$i] -match '^\s*experimental_bearer_token\s*=\s*"(.*)"') { $token = $Matches[1] }
        }
    }
    $result.ModelProvider = $modelProvider
    $result.Model = $model
    $result.ProviderName = $name
    $result.BaseUrl = $baseUrl
    $result.WireApi = $wire
    if ($token) { $result.KeyMasked = Mask-ApiKey $token }
    return [pscustomobject]$result
}

function Invoke-CodexApply {
    param($Config)
    if ([string]::IsNullOrWhiteSpace($Config.Model)) { throw 'Codex 必须指定模型名（-Model）' }
    if ([string]::IsNullOrWhiteSpace($Config.ApiKey)) { throw '缺少 API Key' }
    $wire = 'responses'
    if ($Config.Protocol -eq 'openai-chat') { $wire = 'chat' }
    elseif ($Config.Protocol -ne 'openai-responses') { throw "Codex 不支持协议: $($Config.Protocol)" }

    $cfg = Get-CodexConfigPath
    $pre = Get-CodexStatus
    $oldSummary = '未配置'
    if ($pre.Model -or $pre.BaseUrl -or $pre.ModelProvider) {
        $oldSummary = "model=$($pre.Model); provider=$($pre.ModelProvider); base_url=$($pre.BaseUrl); wire_api=$($pre.WireApi); key=$($pre.KeyMasked)"
    }
    $backup = New-AgentBackup -AgentId 'codex' -Files @($cfg, (Join-Path (Get-CodexHome) 'auth.json')) -Summary $oldSummary
    try {
        $lines = New-Object 'System.Collections.Generic.List[string]'
        if (Test-Path -LiteralPath $cfg) {
            foreach ($l in [IO.File]::ReadAllLines($cfg, [Text.Encoding]::UTF8)) { $lines.Add($l) | Out-Null }
        }

        Set-TomlTopLevelValue -Lines $lines -Key 'model_provider' -TomlValue (ConvertTo-TomlString 'custom')
        Set-TomlTopLevelValue -Lines $lines -Key 'model' -TomlValue (ConvertTo-TomlString $Config.Model)
        $header = '[model_providers.custom]'
        Remove-TomlSectionKey -Lines $lines -Header $header -Key 'env_key'
        Set-TomlSectionValue -Lines $lines -Header $header -Key 'name' -TomlValue (ConvertTo-TomlString $Config.ProviderId)
        Set-TomlSectionValue -Lines $lines -Header $header -Key 'base_url' -TomlValue (ConvertTo-TomlString $Config.BaseUrl)
        Set-TomlSectionValue -Lines $lines -Header $header -Key 'wire_api' -TomlValue (ConvertTo-TomlString $wire)
        Set-TomlSectionValue -Lines $lines -Header $header -Key 'requires_openai_auth' -TomlValue 'false'
        Set-TomlSectionValue -Lines $lines -Header $header -Key 'experimental_bearer_token' -TomlValue (ConvertTo-TomlString $Config.ApiKey)

        $content = ($lines -join "`r`n") + "`r`n"
        Write-TextFileAtomic -Path $cfg -Text $content

        $check = Get-CodexStatus
        if ($check.Model -ne $Config.Model) { throw 'Codex 配置回读校验失败: model 不一致' }
        if ($check.BaseUrl -ne $Config.BaseUrl) { throw 'Codex 配置回读校验失败: base_url 不一致' }
        if ($check.WireApi -ne $wire) { throw 'Codex 配置回读校验失败: wire_api 不一致' }
    } catch {
        try { Restore-AgentBackup -BackupDir $backup -ExpectedAgent 'codex' | Out-Null } catch { }
        throw
    }
    return [pscustomobject]@{ Backup = $backup; Summary = "model=$($Config.Model) base_url=$($Config.BaseUrl) wire_api=$wire key=$(Mask-ApiKey $Config.ApiKey)" }
}

function Restore-CodexBackup {
    param([string]$BackupDir)
    $m = Restore-AgentBackup -BackupDir $BackupDir -ExpectedAgent 'codex'
    return $m
}