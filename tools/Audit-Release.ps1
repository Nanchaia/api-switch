$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$self = [IO.Path]::GetFullPath($PSCommandPath)

$allowedExt = @('.bat', '.ps1', '.json', '.md', '.txt', '.yml', '.yaml')
$allowedNames = @('LICENSE', '.gitignore', '.gitattributes')
$issues = New-Object System.Collections.Generic.List[string]
$files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force | Where-Object {
    $rel = $_.FullName.Substring($root.Length).TrimStart('\')
    -not ($rel -eq '.git' -or $rel.StartsWith('.git\'))
} | Sort-Object FullName)

$execPattern = 'Invoke-WebRequest|Invoke-RestMethod|System\.Net\.Http|HttpClient|WebClient|Net\.Sockets|TcpClient|Start-BitsTransfer|Send-MailMessage|FromBase64String|Invoke-Expression|\bIEX\b|EncodedCommand|(?:curl|wget)\s+https?://|https?://'
$secretPattern = 'ark-[0-9a-f]{8}-[0-9a-f]{4}-|sk-[A-Za-z0-9_-]{20,}|Bearer\s+[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{30,}|xox[baprs]-[A-Za-z0-9-]{10,}'

foreach ($f in $files) {
    $full = [IO.Path]::GetFullPath($f.FullName)
    $rel = $full.Substring($root.Length).TrimStart('\')
    if (($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        $issues.Add("不允许的符号链接/重解析点: $rel")
        continue
    }
    if (($allowedExt -notcontains $f.Extension.ToLowerInvariant()) -and ($allowedNames -notcontains $f.Name)) {
        $issues.Add("不允许的文件类型: $rel")
        continue
    }
    $bytes = [IO.File]::ReadAllBytes($full)
    if ($bytes -contains 0) {
        $issues.Add("疑似二进制文件: $rel")
        continue
    }
    $text = [Text.Encoding]::UTF8.GetString($bytes)
    if ($text -match $secretPattern) {
        $issues.Add("疑似真实 Key/凭据明文: $rel")
    }
    $isExecutable = ($f.Extension -ieq '.ps1' -or $f.Extension -ieq '.bat')
    if ($isExecutable -and $full -ne $self -and $rel -notlike 'tools\Audit-Release.ps1') {
        $m = [regex]::Match($text, $execPattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m.Success) {
            $issues.Add("可执行文件包含网络/远程执行/URL 模式 [$($m.Value)]: $rel")
        }
    }
}

function Get-Sha256Hex {
    param([string]$Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [IO.File]::ReadAllBytes($Path)
        $hashBytes = $sha.ComputeHash($bytes)
        return (($hashBytes | ForEach-Object { $_.ToString('x2') }) -join '')
    } finally {
        $sha.Dispose()
    }
}

Write-Host ("审计目录: {0}" -f $root)
Write-Host ("文件数: {0}" -f $files.Count)
Write-Host ''
Write-Host 'SHA256:'
foreach ($f in $files) {
    $hash = Get-Sha256Hex -Path $f.FullName
    $rel = [IO.Path]::GetFullPath($f.FullName).Substring($root.Length).TrimStart('\')
    Write-Host ("  {0}  {1}" -f $hash, $rel)
}
Write-Host ''
if ($issues.Count -gt 0) {
    Write-Host '审计未通过:' -ForegroundColor Red
    foreach ($i in $issues) { Write-Host ("  - {0}" -f $i) -ForegroundColor Red }
    exit 1
}
Write-Host '审计通过：没有发现真实 Key 明文、二进制文件、网络请求或远程执行代码。' -ForegroundColor Green
exit 0