$ErrorActionPreference = 'Stop'

function Get-ApiSwitchRoot {
    return (Split-Path -Parent $PSScriptRoot)
}

function Get-Providers {
    $path = Join-Path (Get-ApiSwitchRoot) 'providers.json'
    $raw = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
    $json = $raw | ConvertFrom-Json
    return $json.providers
}

function Get-ProviderDef {
    param([string]$Id)
    $providers = Get-Providers
    foreach ($p in $providers.PSObject.Properties) {
        if ($p.Name -ieq $Id) { return $p.Value }
    }
    return $null
}

function Get-ProviderIdList {
    $providers = Get-Providers
    $list = @()
    foreach ($p in $providers.PSObject.Properties) { $list += $p.Name }
    return $list
}

function Get-ProtocolNames {
    param($ProviderDef)
    $names = @()
    foreach ($p in $ProviderDef.protocols.PSObject.Properties) { $names += $p.Name }
    return $names
}

function Get-ProtocolEndpoint {
    param($ProviderDef, [string]$Protocol)
    $prop = $ProviderDef.protocols.PSObject.Properties[$Protocol]
    if ($null -eq $prop) { return $null }
    return [string]$prop.Value
}

function Get-ProviderModels {
    param($ProviderDef)
    if ($null -eq $ProviderDef.models) { return @() }
    return @($ProviderDef.models | ForEach-Object { [string]$_ })
}

function Get-SafeId {
    param([string]$Text)
    return ($Text -replace '[^A-Za-z0-9_-]', '-').ToLowerInvariant()
}

function Mask-ApiKey {
    param([string]$Key)
    if ([string]::IsNullOrEmpty($Key)) { return '' }
    if ($Key.Length -le 4) { return '****' }
    return '****' + $Key.Substring($Key.Length - 4)
}

function Read-ApiKeyHidden {
    param([string]$Prompt = '请输入 API Key: ')
    $sec = Read-Host -Prompt $Prompt -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

function Get-NodeProcessCommandLines {
    if ($null -ne $script:NodeCommandLinesCache) { return $script:NodeCommandLinesCache }
    $lines = @()
    try {
        $procs = Get-CimInstance -ClassName Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue
        foreach ($p in @($procs)) {
            if ($p -and $p.CommandLine) { $lines += [string]$p.CommandLine }
        }
    } catch { }
    $script:NodeCommandLinesCache = $lines
    return $lines
}

function Test-PathWithinRoot {
    param([string]$Path, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Path) -or [string]::IsNullOrWhiteSpace($Root)) { return $false }
    try {
        $p = [IO.Path]::GetFullPath($Path)
        $r = [IO.Path]::GetFullPath($Root)
        $r = $r.TrimEnd([char[]]@('\', '/'))
        if ([string]::IsNullOrEmpty($r)) { return $false }
        $prefix = $r + [IO.Path]::DirectorySeparatorChar
        return ($p.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase))
    } catch {
        return $false
    }
}

function Write-BytesAtomic {
    param([string]$Path, [byte[]]$Bytes)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $tmp = $Path + '.tmp-' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    try {
        [IO.File]::WriteAllBytes($tmp, $Bytes)
        Move-Item -LiteralPath $tmp -Destination $Path -Force
    } finally {
        if (Test-Path -LiteralPath $tmp) {
            try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { }
        }
    }
}

function Write-TextFileAtomic {
    param([string]$Path, [string]$Text)
    Write-BytesAtomic -Path $Path -Bytes ([Text.Encoding]::UTF8.GetBytes($Text))
}

function Initialize-Dpapi {
    try { Add-Type -AssemblyName System.Security -ErrorAction Stop } catch { }
}

function Protect-DataBytes {
    param([byte[]]$Bytes)
    Initialize-Dpapi
    return [System.Security.Cryptography.ProtectedData]::Protect($Bytes, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
}

function Unprotect-DataBytes {
    param([byte[]]$Bytes)
    Initialize-Dpapi
    return [System.Security.Cryptography.ProtectedData]::Unprotect($Bytes, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
}

function Get-ApiSwitchDataRoot {
    if ($env:API_SWITCH_DATA_DIR) { return $env:API_SWITCH_DATA_DIR }
    if ([string]::IsNullOrWhiteSpace($env:USERPROFILE)) { throw 'USERPROFILE 为空，无法定位数据目录' }
    return (Join-Path $env:USERPROFILE '.api-switch')
}

function Get-VaultPath {
    if ($env:API_SWITCH_VAULT_PATH) { return $env:API_SWITCH_VAULT_PATH }
    return (Join-Path (Get-ApiSwitchDataRoot) 'keys.dat')
}

function Get-BackupKeep {
    param([int]$Override = 0)
    if ($Override -gt 0) { return $Override }
    $parsed = 0
    if ($env:API_SWITCH_KEEP_BACKUPS -and [int]::TryParse($env:API_SWITCH_KEEP_BACKUPS, [ref]$parsed) -and $parsed -ge 1) {
        return $parsed
    }
    return 5
}

function Read-KeyVault {
    $path = Get-VaultPath
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    try {
        $enc = [IO.File]::ReadAllBytes($path)
        $plain = Unprotect-DataBytes -Bytes $enc
        $json = [Text.Encoding]::UTF8.GetString($plain) | ConvertFrom-Json
    } catch {
        throw "Key 库无法解密: $path（可能不是当前 Windows 用户创建，或文件已损坏）"
    }
    if ($null -eq $json -or $null -eq $json.keys) { return @() }
    return @($json.keys)
}

function Write-KeyVault {
    param([object[]]$Entries)
    $items = @()
    foreach ($e in @($Entries)) {
        if ($null -eq $e) { continue }
        $items += [ordered]@{
            provider = [string]$e.provider
            label = [string]$e.label
            key = [string]$e.key
            updated = [string]$e.updated
        }
    }
    $json = ([ordered]@{ version = 1; keys = $items }) | ConvertTo-Json -Depth 6
    $enc = Protect-DataBytes -Bytes ([Text.Encoding]::UTF8.GetBytes($json))
    $path = Get-VaultPath
    Write-BytesAtomic -Path $path -Bytes $enc
    if ($env:API_SWITCH_STRICT_ACL -eq '1') { Set-PrivateAcl -Path (Split-Path -Parent $path) }
}

function Get-VaultKeyEntries {
    param([string]$ProviderId)
    $all = @(Read-KeyVault)
    return @($all | Where-Object { $_.provider -ieq $ProviderId })
}

function Save-KeyVaultEntry {
    param([string]$ProviderId, [string]$Label, [string]$Key)
    if ([string]::IsNullOrWhiteSpace($ProviderId)) { throw '供应商不能为空' }
    if ([string]::IsNullOrWhiteSpace($Key)) { throw 'Key 不能为空' }
    if ([string]::IsNullOrWhiteSpace($Label)) { $Label = '默认' }
    if ($Label -match '[\x00-\x1F\x7F]') { throw 'Key 标签不能包含控制字符' }
    $now = (Get-Date).ToString('o')
    $all = @(Read-KeyVault)
    $next = @()
    $updated = $false
    foreach ($e in $all) {
        if ($e.provider -ieq $ProviderId -and [string]$e.label -eq $Label) {
            $next += [pscustomobject]@{ provider = $ProviderId; label = $Label; key = $Key; updated = $now }
            $updated = $true
        } else {
            $next += $e
        }
    }
    if (-not $updated) {
        $next += [pscustomobject]@{ provider = $ProviderId; label = $Label; key = $Key; updated = $now }
    }
    Write-KeyVault -Entries $next
}

function Remove-KeyVaultEntry {
    param([string]$ProviderId, [string]$Label)
    $all = @(Read-KeyVault)
    $kept = @()
    $removed = 0
    foreach ($e in $all) {
        $matchProvider = ($e.provider -ieq $ProviderId)
        $matchLabel = ([string]::IsNullOrWhiteSpace($Label) -or [string]$e.label -eq $Label)
        if ($matchProvider -and $matchLabel) { $removed++ } else { $kept += $e }
    }
    if ($removed -gt 0) { Write-KeyVault -Entries $kept }
    return $removed
}

function Set-PrivateAcl {
    param([string]$Path)
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return }
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        & icacls.exe $Path '/inheritance:r' '/grant:r' "$($me):(OI)(CI)F" '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '/T' '/C' '/Q' 2>$null | Out-Null
    } catch { }
}

function Get-BackupRoot {
    if ($env:API_SWITCH_BACKUP_DIR) { return $env:API_SWITCH_BACKUP_DIR }
    if ([string]::IsNullOrWhiteSpace($env:USERPROFILE)) { throw 'USERPROFILE 为空，无法定位备份目录' }
    return (Join-Path $env:USERPROFILE '.api-switch\backups')
}

function New-AgentBackup {
    param([string]$AgentId, [string[]]$Files, [string]$Summary = '')
    $root = Get-BackupRoot
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dir = Join-Path $root ("{0}-{1}" -f $stamp, $AgentId)
    if (Test-Path -LiteralPath $dir) {
        $dir = $dir + '-' + (Get-Random -Minimum 100 -Maximum 999)
    }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null

    $entries = @()
    $used = @{}
    foreach ($file in $Files) {
        if (-not $file) { continue }
        $existed = Test-Path -LiteralPath $file
        if (-not $existed) {
            $entries += [ordered]@{ name = ''; source = $file; existed = $false; encrypted = $false }
            continue
        }
        $leaf = Split-Path -Leaf $file
        if ($used.ContainsKey($leaf)) {
            $leaf = $leaf + '.' + ($used.Count + 1)
        }
        $used[$leaf] = $true
        $plain = [IO.File]::ReadAllBytes($file)
        $cipher = Protect-DataBytes -Bytes $plain
        Write-BytesAtomic -Path (Join-Path $dir $leaf) -Bytes $cipher
        $entries += [ordered]@{ name = $leaf; source = $file; existed = $true; encrypted = $true }
    }
    $manifest = [ordered]@{
        agent = $AgentId
        created = (Get-Date).ToString('o')
        encrypted = $true
        summary = $Summary
        files = $entries
    } | ConvertTo-Json -Depth 6
    Write-TextFileAtomic -Path (Join-Path $dir 'manifest.json') -Text $manifest
    if ($env:API_SWITCH_STRICT_ACL -eq '1') { Set-PrivateAcl -Path $dir }

    try { Invoke-BackupMaintenance -AgentId $AgentId -Keep (Get-BackupKeep) | Out-Null } catch {
        Write-Warning ("备份清理失败: " + $_.Exception.Message)
    }
    return $dir
}

function Get-AllowedBackupSourcePaths {
    param([string]$AgentId)
    $list = @()
    switch ($AgentId) {
        'codex' {
            $codexHome = Get-CodexHome
            $list += (Join-Path $codexHome 'config.toml')
            $list += (Join-Path $codexHome 'auth.json')
        }
        'claude-code' {
            $list += (Join-Path (Get-ClaudeHome) 'settings.json')
        }
        'deepseek-harness' {
            $dsh = Get-DshHome
            $list += (Join-Path $dsh 'profiles\desktop\cordis.patch.yml')
            $list += (Join-Path $dsh '.credentials.yaml')
        }
    }
    $resolved = @()
    foreach ($p in $list) { $resolved += [IO.Path]::GetFullPath($p) }
    return @($resolved)
}

function Restore-AgentBackup {
    param([string]$BackupDir, [string]$ExpectedAgent)
    if (-not (Test-Path -LiteralPath $BackupDir)) { throw "备份目录不存在: $BackupDir" }
    $backupRoot = Get-BackupRoot
    if (-not (Test-PathWithinRoot -Path $BackupDir -Root $backupRoot)) {
        throw "备份目录不在备份根目录内: $BackupDir"
    }
    $backupFull = [IO.Path]::GetFullPath($BackupDir)
    $mp = Join-Path $backupFull 'manifest.json'
    if (-not (Test-Path -LiteralPath $mp)) { throw "备份清单不存在: $mp" }
    $manifest = [IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $agentId = [string]$manifest.agent
    if ([string]::IsNullOrWhiteSpace($agentId)) { throw '备份清单缺少 agent' }
    if ($ExpectedAgent -and $agentId -ine $ExpectedAgent) {
        throw "备份属于 $agentId，不是 $ExpectedAgent"
    }
    $allowed = @(Get-AllowedBackupSourcePaths -AgentId $agentId)
    if ($allowed.Count -eq 0) { throw "备份清单包含未知 Agent: $agentId" }
    if ($null -eq $manifest.PSObject.Properties['files'] -or $null -eq $manifest.files -or @($manifest.files).Count -eq 0) {
        throw '备份清单缺少文件列表'
    }
    $manifestEncrypted = ($null -ne $manifest.PSObject.Properties['encrypted'] -and [bool]$manifest.encrypted)
    foreach ($entry in @($manifest.files)) {
        if ($null -eq $entry -or $null -eq $entry.PSObject.Properties['source']) { throw '备份清单条目缺少 source' }
        $sourceFull = [IO.Path]::GetFullPath([string]$entry.source)
        if ($allowed -notcontains $sourceFull) {
            throw "备份清单包含不允许的恢复路径: $sourceFull"
        }
        $existed = $true
        if ($null -ne $entry.PSObject.Properties['existed']) { $existed = [bool]$entry.existed }
        if (-not $existed) {
            if (Test-Path -LiteralPath $sourceFull) {
                Remove-Item -LiteralPath $sourceFull -Force -ErrorAction Stop
                if (Test-Path -LiteralPath $sourceFull) { throw "回滚删除新建文件失败: $sourceFull" }
            }
            continue
        }
        if ($null -eq $entry.PSObject.Properties['name']) { throw '备份清单条目缺少文件名' }
        $leaf = [string]$entry.name
        if ([string]::IsNullOrWhiteSpace($leaf) -or $leaf -ne (Split-Path -Leaf $leaf) -or $leaf -match '\.\.') {
            throw "备份清单包含非法文件名: $leaf"
        }
        $src = [IO.Path]::GetFullPath((Join-Path $backupFull $leaf))
        if (-not $src.StartsWith($backupFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
            throw "备份文件路径越界: $leaf"
        }
        if (-not (Test-Path -LiteralPath $src)) {
            throw "备份文件缺失: $src"
        }
        $bytes = [IO.File]::ReadAllBytes($src)
        $entryEncrypted = ($null -ne $entry.PSObject.Properties['encrypted'] -and [bool]$entry.encrypted)
        if ($manifestEncrypted -or $entryEncrypted) {
            try {
                $bytes = Unprotect-DataBytes -Bytes $bytes
            } catch {
                throw "备份解密失败（需使用创建备份时的同一 Windows 用户）: $src"
            }
        }
        $destDir = Split-Path -Parent $sourceFull
        if ($destDir -and -not (Test-Path -LiteralPath $destDir)) {
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        }
        Write-BytesAtomic -Path $sourceFull -Bytes $bytes
    }
    return $manifest
}

function Get-BackupEntries {
    param([string]$AgentId)
    $root = [IO.Path]::GetFullPath((Get-BackupRoot))
    $result = @()
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory)) {
        try {
            if (($d.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        } catch { continue }
        if (-not (Test-PathWithinRoot -Path $d.FullName -Root $root)) { continue }
        $mp = Join-Path $d.FullName 'manifest.json'
        if (-not (Test-Path -LiteralPath $mp)) { continue }
        try {
            $m = [IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8) | ConvertFrom-Json
        } catch { continue }
        if ([string]::IsNullOrWhiteSpace($m.agent)) { continue }
        if ($AgentId -and $m.agent -ne $AgentId) { continue }
        $result += [pscustomobject]@{
            Dir = $d.FullName
            Agent = [string]$m.agent
            Created = [string]$m.created
            SortKey = $d.Name
            Manifest = $m
        }
    }
    return @($result)
}

function Remove-OldBackups {
    param([string]$AgentId, [int]$Keep)
    $root = [IO.Path]::GetFullPath((Get-BackupRoot))
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    $removed = @()
    $groups = @{}
    foreach ($item in @(Get-BackupEntries -AgentId $AgentId)) {
        if (-not $groups.ContainsKey($item.Agent)) { $groups[$item.Agent] = @() }
        $groups[$item.Agent] += $item
    }
    foreach ($agent in $groups.Keys) {
        $sorted = @($groups[$agent] | Sort-Object @{Expression = { $_.Created }; Descending = $true }, @{Expression = { $_.SortKey }; Descending = $true })
        for ($i = $Keep; $i -lt $sorted.Count; $i++) {
            $full = [IO.Path]::GetFullPath($sorted[$i].Dir)
            if ($full -eq $root -or -not $full.StartsWith($root + [IO.Path]::DirectorySeparatorChar)) { continue }
            if (-not (Test-Path -LiteralPath $full)) { continue }
            Remove-Item -LiteralPath $full -Recurse -Force
            $removed += $full
        }
    }
    return @($removed)
}

function Protect-LegacyBackupDir {
    param([string]$Dir)
    $backupRoot = Get-BackupRoot
    if (-not (Test-PathWithinRoot -Path $Dir -Root $backupRoot)) { return $false }
    $dirFull = [IO.Path]::GetFullPath($Dir)
    $mp = Join-Path $dirFull 'manifest.json'
    if (-not (Test-Path -LiteralPath $mp)) { return $false }
    $manifest = [IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($manifest.PSObject.Properties['encrypted'] -and [bool]$manifest.encrypted) { return $false }
    $agentId = [string]$manifest.agent
    $allowed = @(Get-AllowedBackupSourcePaths -AgentId $agentId)
    if ([string]::IsNullOrWhiteSpace($agentId) -or $allowed.Count -eq 0) { return $false }
    if ($null -eq $manifest.PSObject.Properties['files'] -or $null -eq $manifest.files) { return $false }
    $entries = @($manifest.files)
    if ($entries.Count -eq 0) { return $false }
    foreach ($entry in $entries) {
        if ($null -eq $entry -or $null -eq $entry.PSObject.Properties['source']) { return $false }
        $sourceFull = [IO.Path]::GetFullPath([string]$entry.source)
        if ($allowed -notcontains $sourceFull) { return $false }
        $existed = $true
        if ($null -ne $entry.PSObject.Properties['existed']) { $existed = [bool]$entry.existed }
        if (-not $existed) { continue }
        if ($null -eq $entry.PSObject.Properties['name']) { return $false }
        $leaf = [string]$entry.name
        if ([string]::IsNullOrWhiteSpace($leaf) -or $leaf -ne (Split-Path -Leaf $leaf) -or $leaf -match '\.\.') { return $false }
        $file = [IO.Path]::GetFullPath((Join-Path $dirFull $leaf))
        if (-not $file.StartsWith($dirFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { return $false }
        if (-not (Test-Path -LiteralPath $file)) { return $false }
    }
    foreach ($entry in $entries) {
        $existed = $true
        if ($null -ne $entry.PSObject.Properties['existed']) { $existed = [bool]$entry.existed }
        if (-not $existed) { continue }
        $already = ($null -ne $entry.PSObject.Properties['encrypted'] -and [bool]$entry.encrypted)
        if (-not $already) {
            $file = [IO.Path]::GetFullPath((Join-Path $dirFull ([string]$entry.name)))
            $cipher = Protect-DataBytes -Bytes ([IO.File]::ReadAllBytes($file))
            Write-BytesAtomic -Path $file -Bytes $cipher
        }
        $entry | Add-Member -NotePropertyName encrypted -NotePropertyValue $true -Force
    }
    $manifest | Add-Member -NotePropertyName encrypted -NotePropertyValue $true -Force
    Write-TextFileAtomic -Path $mp -Text ($manifest | ConvertTo-Json -Depth 8)
    return $true
}

function Convert-LegacyBackups {
    $protected = 0
    foreach ($item in @(Get-BackupEntries)) {
        try {
            if (Protect-LegacyBackupDir -Dir $item.Dir) { $protected++ }
        } catch { }
    }
    return $protected
}

function Invoke-BackupCleanup {
    param([int]$Keep = 0)
    if ($Keep -le 0) { $Keep = Get-BackupKeep }
    $removed = @()
    $agents = @(Get-BackupEntries | ForEach-Object { $_.Agent } | Sort-Object -Unique)
    foreach ($a in $agents) {
        $removed += @(Remove-OldBackups -AgentId $a -Keep $Keep)
    }
    $protected = Convert-LegacyBackups
    return [pscustomobject]@{ Removed = @($removed); Protected = $protected; Keep = $Keep }
}

function Invoke-BackupMaintenance {
    param([string]$AgentId, [int]$Keep = 0)
    if ($Keep -le 0) { $Keep = Get-BackupKeep }
    $removed = @(Remove-OldBackups -AgentId $AgentId -Keep $Keep)
    $protected = Convert-LegacyBackups
    return [pscustomobject]@{ Removed = $removed; Protected = $protected }
}

function Get-CodexHome {
    if ($env:API_SWITCH_CODEX_HOME) { return $env:API_SWITCH_CODEX_HOME }
    if ($env:CODEX_HOME) { return $env:CODEX_HOME }
    return (Join-Path $env:USERPROFILE '.codex')
}

function Get-ClaudeHome {
    if ($env:API_SWITCH_CLAUDE_DIR) { return $env:API_SWITCH_CLAUDE_DIR }
    if ($env:CLAUDE_CONFIG_DIR) { return $env:CLAUDE_CONFIG_DIR }
    return (Join-Path $env:USERPROFILE '.claude')
}

function Get-DshHome {
    if ($env:API_SWITCH_DSH_HOME) { return $env:API_SWITCH_DSH_HOME }
    if ($env:DSH_HOME) { return $env:DSH_HOME }
    return (Join-Path $env:USERPROFILE '.dsh')
}