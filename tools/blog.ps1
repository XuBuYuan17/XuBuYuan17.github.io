#requires -Version 7.2
<#
.SYNOPSIS
    青鸢之亭 Hexo 博客轻量化 CLI
.DESCRIPTION
    单文件命令行工具，收口文章写作、本地预览、图床上传与发布。
    发布模型：本地 commit + push main，由 GitHub Actions 构建并发布到 GitHub Pages（EdgeOne 加速）。
.LINK
    仓库内 AGENTS.md / README.md
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Command,
    [Parameter(Position = 1)][string]$Title,
    [string[]]$Path,
    [string]$Message,
    [string]$Alt,
    [int]$Port = 4000,
    [switch]$Clean,
    [switch]$Draft,
    [switch]$NoEdit,
    [switch]$NoBuild,
    [switch]$NoFetch,
    [switch]$IncludeUntracked,
    [switch]$Html,
    [switch]$DryRun,
    [switch]$Keep,
    [switch]$Fix,
    [switch]$InitConfig,
    [switch]$CheckNet,
    [switch]$Force
)

# ---------- 常量与环境 ----------

$Script:RepoRoot = Split-Path $PSScriptRoot -Parent
$Script:ConfigDir = Join-Path $HOME '.blog'
$Script:ConfigPath = Join-Path $Script:ConfigDir 'config.json'
$Script:ExampleConfig = Join-Path $PSScriptRoot 'blog.config.example.json'
$Script:MarkerBegin = '# >>> blog-cli >>>'
$Script:MarkerEnd = '# <<< blog-cli <<<'
$Script:ImageExtensions = @('.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg')

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

class BlogException : Exception {
    [int]$Code
    BlogException([string]$message, [int]$code) : base($message) { $this.Code = $code }
}

# ---------- 输出与退出 ----------

function Write-Info { param([string]$Text) Write-Host "[信息] $Text" -ForegroundColor Cyan }
function Write-Ok { param([string]$Text) Write-Host "[OK] $Text" -ForegroundColor Green }
function Write-Warn { param([string]$Text) Write-Host "[警告] $Text" -ForegroundColor Yellow }
function Write-Fail { param([string]$Text) Write-Host "[错误] $Text" -ForegroundColor Red }

# ---------- 配置 ----------

function Get-BlogConfig {
    param([switch]$AllowExample)
    $source = $Script:ConfigPath
    if (-not (Test-Path $source)) {
        if ($AllowExample -and (Test-Path $Script:ExampleConfig)) {
            $source = $Script:ExampleConfig
            Write-Warn "用户配置不存在，DryRun 使用仓库示例配置：$source"
        } else {
            throw [BlogException]::new("找不到用户配置 $Script:ConfigPath，请先执行：blog doctor -InitConfig", 3)
        }
    }
    try {
        $cfg = Get-Content -LiteralPath $source -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        throw [BlogException]::new("配置文件 JSON 解析失败：$($_.Exception.Message)", 3)
    }
    if (-not $cfg.provider) { throw [BlogException]::new('配置缺少 provider 字段', 3) }
    if (-not $cfg.providers -or -not $cfg.providers.($cfg.provider)) {
        throw [BlogException]::new("配置的 provider '$($cfg.provider)' 在 providers 中没有对应配置块", 3)
    }
    if (-not $cfg.allowBranch) { $cfg | Add-Member -NotePropertyName allowBranch -NotePropertyValue 'main' }
    if (-not $cfg.editor) {
        $cfg | Add-Member -NotePropertyName editor -NotePropertyValue ([pscustomobject]@{ command = 'code'; args = @('{file}') })
    }
    return $cfg
}

# ---------- 通用封装 ----------

function Assert-RepoRoot {
    if (-not (Test-Path (Join-Path $Script:RepoRoot '_config.yml')) -or
        -not (Test-Path (Join-Path $Script:RepoRoot 'package.json'))) {
        throw [BlogException]::new("脚本定位的仓库根无效：$Script:RepoRoot", 3)
    }
}

function Test-NodeModules {
    Test-Path (Join-Path $Script:RepoRoot 'node_modules/hexo/package.json')
}

function Invoke-Git {
    param([Parameter(ValueFromRemainingArguments)][string[]]$GitArgs)
    & git -C $Script:RepoRoot @GitArgs
    if ($LASTEXITCODE -ne 0) {
        throw [BlogException]::new("git $($GitArgs -join ' ') 失败（退出码 $LASTEXITCODE）", 4)
    }
}

function Invoke-Hexo {
    param([Parameter(ValueFromRemainingArguments)][string[]]$HexoArgs)
    if (-not (Test-NodeModules)) {
        throw [BlogException]::new('未安装依赖（node_modules 不存在），请先在仓库根执行：npm ci', 3)
    }
    Push-Location $Script:RepoRoot
    try {
        & npx hexo @HexoArgs
        $code = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($code -ne 0) {
        throw [BlogException]::new("hexo $($HexoArgs -join ' ') 执行失败（退出码 $code）", 4)
    }
}

function Get-PostList {
    $dir = Join-Path $Script:RepoRoot 'source/_posts'
    if (-not (Test-Path $dir)) { return @() }
    Get-ChildItem -LiteralPath $dir -Filter '*.md' -File | Sort-Object LastWriteTime -Descending
}

function Get-StatusEntries {
    # quotepath=false 保证中文路径不被转义成八进制
    $lines = & git -C $Script:RepoRoot -c core.quotepath=false status --porcelain=v1 --untracked-files=all
    if ($LASTEXITCODE -ne 0) { throw [BlogException]::new('git status 失败', 4) }
    $entries = @()
    foreach ($line in $lines) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $x = $line.Substring(0, 1)
        $y = $line.Substring(1, 1)
        $rawPath = $line.Substring(3)
        if ($rawPath -match ' -> ') { $rawPath = ($rawPath -split ' -> ')[-1] }
        $entries += [pscustomobject]@{
            X      = $x
            Y      = $y
            Status = ($x + $y).Trim()
            Path   = $rawPath
        }
    }
    return $entries
}

function Test-Interactive { -not [Console]::IsInputRedirected }

function New-RandomHex {
    param([int]$Length = 8)
    -join (1..$Length | ForEach-Object { '{0:x}' -f (Get-Random -Maximum 16) })
}

function Resolve-JsonPath {
    param($Object, [string]$JsonPath)
    $cur = $Object
    foreach ($seg in $JsonPath.Split('.')) {
        if ($null -eq $cur) { return $null }
        $cur = $cur.$seg
    }
    return $cur
}

function Get-MimeType {
    param([string]$Extension)
    switch ($Extension.ToLowerInvariant()) {
        '.png' { 'image/png' }
        '.jpg' { 'image/jpeg' }
        '.jpeg' { 'image/jpeg' }
        '.gif' { 'image/gif' }
        '.webp' { 'image/webp' }
        '.bmp' { 'image/bmp' }
        '.svg' { 'image/svg+xml' }
        default { 'application/octet-stream' }
    }
}

function Get-PostTitle {
    param([string]$RelativePath)
    $full = Join-Path $Script:RepoRoot $RelativePath
    if (Test-Path $full) {
        $raw = Get-Content -LiteralPath $full -Raw -Encoding UTF8
        $m = [regex]::Match($raw, '(?m)^title\s*:\s*(.+?)\s*$')
        if ($m.Success) { return $m.Groups[1].Value.Trim('"') }
    }
    return [IO.Path]::GetFileNameWithoutExtension($RelativePath)
}

# ---------- 编辑器 ----------

function Open-Editor {
    param([string]$FilePath)
    $cfg = Get-BlogConfig -AllowExample
    $commandName = if ($cfg.editor.command) { $cfg.editor.command } else { 'code' }
    $template = if ($cfg.editor.args) { $cfg.editor.args } else { @('{file}') }
    $realArgs = $template | ForEach-Object { $_.Replace('{file}', $FilePath) }
    $found = Get-Command $commandName -ErrorAction SilentlyContinue
    if (-not $found) {
        Write-Warn "编辑器 '$commandName' 不可用，回退到记事本"
        Start-Process notepad.exe -ArgumentList $FilePath
        return
    }
    try {
        Start-Process -FilePath $found.Source -ArgumentList $realArgs
        Write-Ok "已用 $commandName 打开：$FilePath"
    } catch {
        Write-Warn "编辑器启动失败：$($_.Exception.Message)，回退到记事本"
        Start-Process notepad.exe -ArgumentList $FilePath
    }
}

# ---------- blog new ----------

function Invoke-BlogNew {
    param([string]$Title, [switch]$NoEdit)
    if ([string]::IsNullOrWhiteSpace($Title)) {
        throw [BlogException]::new('用法：blog new "文章标题"', 2)
    }
    $invalid = [IO.Path]::GetInvalidFileNameChars() + @('/', '\')
    foreach ($ch in $Title.ToCharArray()) {
        if ($invalid -contains $ch) {
            throw [BlogException]::new("标题包含非法文件名字符 '$ch'，请修改后重试", 2)
        }
    }
    Assert-RepoRoot
    $before = Get-PostList
    Invoke-Hexo new $Title
    $after = Get-PostList
    $created = $after | Where-Object { $_.FullName -notin $before.FullName } | Select-Object -First 1
    if (-not $created) { $created = $after | Select-Object -First 1 }
    if (-not $created) { throw [BlogException]::new('hexo new 未生成文章文件', 4) }
    Write-Ok "已创建文章：$($created.FullName)"
    if (-not $NoEdit) { Open-Editor $created.FullName }
}

# ---------- blog edit ----------

function Invoke-BlogEdit {
    param([string]$Keyword)
    Assert-RepoRoot
    $posts = Get-PostList
    if ($posts.Count -eq 0) { throw [BlogException]::new('source/_posts 下没有文章', 3) }
    if ([string]::IsNullOrWhiteSpace($Keyword)) {
        $target = $posts | Select-Object -First 1
        Write-Info "打开最近修改的文章：$($target.Name)"
        Open-Editor $target.FullName
        return
    }
    $matched = @($posts | Where-Object { $_.Name -like "*$Keyword*" })
    if ($matched.Count -eq 1) {
        Open-Editor $matched[0].FullName
    } elseif ($matched.Count -gt 1) {
        Write-Fail "关键词 '$Keyword' 匹配到 $($matched.Count) 篇文章，请使用更精确的关键词："
        $matched | ForEach-Object { Write-Host "  - $($_.Name)" }
        throw [BlogException]::new('匹配不唯一', 2)
    } else {
        $rel = Join-Path $Script:RepoRoot $Keyword
        if (Test-Path -LiteralPath $rel -PathType Leaf) {
            Open-Editor ((Resolve-Path -LiteralPath $rel).Path)
        } else {
            throw [BlogException]::new("没有找到与 '$Keyword' 匹配的文章或文件", 3)
        }
    }
}

# ---------- blog preview ----------

function Invoke-BlogPreview {
    param([int]$Port, [switch]$Clean, [switch]$Draft)
    Assert-RepoRoot
    if ($Clean) { Invoke-Hexo clean }
    $hexoArgs = @('server', '--port', "$Port")
    if ($Draft) { $hexoArgs += '--drafts' }
    Write-Info "启动本地预览：http://localhost:$Port/ （Ctrl+C 停止）"
    Invoke-Hexo @hexoArgs
}

# ---------- 图床 adapter ----------

function Get-HmacSha256 {
    param([byte[]]$Key, [string]$Message)
    $h = [System.Security.Cryptography.HMACSHA256]::new($Key)
    return $h.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Message))
}

function Get-Sha256Hex {
    param([byte[]]$Bytes)
    $h = [System.Security.Cryptography.SHA256]::Create()
    return ([BitConverter]::ToString($h.ComputeHash($Bytes)) -replace '-', '').ToLowerInvariant()
}

function Adapter-Lsky {
    param([IO.FileInfo]$File, $Cfg)
    foreach ($field in 'endpoint', 'token') {
        if (-not $Cfg.$field) { throw "lsky 配置不完整：$field 为空" }
    }
    $headerName = if ($Cfg.authHeader) { $Cfg.authHeader } else { 'Authorization' }
    $scheme = if ($null -ne $Cfg.authScheme) { [string]$Cfg.authScheme } else { 'Bearer' }
    $headers = @{
        $headerName = if ([string]::IsNullOrEmpty($scheme)) { [string]$Cfg.token } else { "$scheme $($Cfg.token)" }
    }
    $fieldName = if ($Cfg.fileField) { $Cfg.fileField } else { 'file' }
    $form = @{ $fieldName = Get-Item -LiteralPath $File.FullName }
    if ($Cfg.formFields) {
        foreach ($p in $Cfg.formFields.PSObject.Properties) {
            if ($p.Name -notlike '_*') { $form[$p.Name] = [string]$p.Value }
        }
    }
    $resp = Invoke-RestMethod -Method Post -Uri $Cfg.endpoint -Headers $headers -Form $form -ErrorAction Stop
    # SM.MS 重复上传返回 image_repeated，URL 在 images 数组
    if ($resp.code -eq 'image_repeated' -and $resp.images) {
        return [string]$resp.images[0]
    }
    $jsonPath = if ($Cfg.urlJsonPath) { $Cfg.urlJsonPath } else { 'data.url' }
    $url = Resolve-JsonPath $resp $jsonPath
    if (-not $url) { throw "上传响应中未找到图片 URL（JSON 路径：$jsonPath）" }
    return [string]$url
}

function Get-S3SignedHeaders {
    param([string]$Method, [string]$CanonicalUri, [string]$PayloadHash, $Cfg)
    $now = [DateTime]::UtcNow
    $amzDate = $now.ToString('yyyyMMddTHHmmssZ')
    $shortDate = $now.ToString('yyyyMMdd')
    $hostHeader = ([Uri]$Cfg.endpoint).Host
    $headers = [ordered]@{
        'host'                 = $hostHeader
        'x-amz-content-sha256' = $PayloadHash
        'x-amz-date'           = $amzDate
    }
    $names = @($headers.Keys | Sort-Object)
    $canonicalHeaders = -join ($names | ForEach-Object { "$_`:$($headers[$_].Trim())`n" })
    $signedHeaders = $names -join ';'
    $canonicalRequest = "$Method`n$CanonicalUri`n`n$canonicalHeaders`n$signedHeaders`n$PayloadHash"
    $scope = "$shortDate/$($Cfg.region)/s3/aws4_request"
    $stringToSign = "AWS4-HMAC-SHA256`n$amzDate`n$scope`n$(Get-Sha256Hex ([Text.Encoding]::UTF8.GetBytes($canonicalRequest)))"
    $kDate = Get-HmacSha256 ([Text.Encoding]::UTF8.GetBytes("AWS4$($Cfg.secretAccessKey)")) $shortDate
    $kRegion = Get-HmacSha256 $kDate $Cfg.region
    $kService = Get-HmacSha256 $kRegion 's3'
    $kSigning = Get-HmacSha256 $kService 'aws4_request'
    $signature = ([BitConverter]::ToString((Get-HmacSha256 $kSigning $stringToSign)) -replace '-', '').ToLowerInvariant()
    return @{
        'Authorization'        = "AWS4-HMAC-SHA256 Credential=$($Cfg.accessKeyId)/$scope, SignedHeaders=$signedHeaders, Signature=$signature"
        'x-amz-content-sha256' = $PayloadHash
        'x-amz-date'           = $amzDate
    }
}

function Adapter-S3 {
    param([IO.FileInfo]$File, $Cfg, [string]$ObjectKey)
    foreach ($field in 'endpoint', 'region', 'bucket', 'accessKeyId', 'secretAccessKey', 'publicBaseUrl') {
        if (-not $Cfg.$field) { throw "s3 配置不完整：$field 为空" }
    }
    $endpoint = $Cfg.endpoint.TrimEnd('/')
    $uri = "$endpoint/$($Cfg.bucket)/$ObjectKey"
    $bytes = [IO.File]::ReadAllBytes($File.FullName)
    $payloadHash = Get-Sha256Hex $bytes
    $canonicalUri = '/' + (($ObjectKey -split '/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
    $reqHeaders = Get-S3SignedHeaders -Method 'PUT' -CanonicalUri $canonicalUri -PayloadHash $payloadHash -Cfg $Cfg
    Invoke-RestMethod -Method Put -Uri $uri -Headers $reqHeaders -Body $bytes -ContentType (Get-MimeType $File.Extension) -ErrorAction Stop | Out-Null
    return "$($Cfg.publicBaseUrl.TrimEnd('/'))/$ObjectKey"
}

function New-ObjectKey {
    param([IO.FileInfo]$File)
    '{0}/{1}{2}' -f (Get-Date -Format 'yyyyMM'), (New-RandomHex 8), $File.Extension.ToLowerInvariant()
}

function Invoke-ImageUpload {
    param([IO.FileInfo]$File, $Cfg, [switch]$DryRun)
    $providerName = [string]$Cfg.provider
    $providerCfg = $Cfg.providers.$providerName
    if (-not $providerCfg) { throw "配置中找不到 provider：$providerName" }
    switch ($providerName) {
        'lsky' {
            if ($DryRun) {
                Write-Info "[DryRun] provider=lsky endpoint=$($providerCfg.endpoint) 文件=$($File.Name)（远端路径由图床服务分配）"
                return "https://example.com/dryrun/$([IO.Path]::GetFileName($File.Name))"
            }
            Adapter-Lsky -File $File -Cfg $providerCfg
        }
        's3' {
            $key = New-ObjectKey $File
            if ($providerCfg.keyPrefix) { $key = "$($providerCfg.keyPrefix.Trim('/'))/$key" }
            if ($DryRun) {
                Write-Info "[DryRun] provider=s3 endpoint=$($providerCfg.endpoint) bucket=$($providerCfg.bucket) 对象=$key"
                return "$($providerCfg.publicBaseUrl.TrimEnd('/'))/$key"
            }
            Adapter-S3 -File $File -Cfg $providerCfg -ObjectKey $key
        }
        default { throw "未实现的 provider：$providerName（当前支持：lsky、s3）" }
    }
}

# ---------- blog upload ----------

function Initialize-Clipboard {
    # PowerShell 7 的 Get-Clipboard 仅支持文本，图片/文件列表走 .NET Windows Forms
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
        throw [BlogException]::new('当前 PowerShell 运行在 MTA 模式，无法访问剪贴板；请用默认的 STA 模式启动 pwsh，或改用 -Path 上传', 3)
    }
}

function Save-ClipboardImage {
    # 返回临时文件路径；剪贴板没有图片时返回 $null
    $img = [System.Windows.Forms.Clipboard]::GetImage()
    if ($null -eq $img) { return $null }
    $tmp = Join-Path $env:TEMP ("blog-upload-{0}-{1}.png" -f (Get-Date -Format 'yyyyMMddHHmmss'), (New-RandomHex 6))
    $img.Save($tmp, [System.Drawing.Imaging.ImageFormat]::Png)
    $img.Dispose()
    return $tmp
}

function Resolve-UploadSources {
    param([string[]]$UploadPath)
    $files = @()
    $tempFiles = @()
    if ($UploadPath -and $UploadPath.Count -gt 0) {
        foreach ($p in $UploadPath) {
            $resolved = Resolve-Path -LiteralPath $p -ErrorAction SilentlyContinue
            if (-not $resolved) { throw [BlogException]::new("文件不存在：$p", 2) }
            foreach ($r in $resolved) {
                $item = Get-Item -LiteralPath $r.Path
                if ($item.PSIsContainer) {
                    $files += @(Get-ChildItem -LiteralPath $item.FullName -File | Where-Object { $Script:ImageExtensions -contains $_.Extension.ToLowerInvariant() })
                } else {
                    $files += $item
                }
            }
        }
    } else {
        if (-not $IsWindows) { throw [BlogException]::new('非 Windows 平台不支持剪贴板取图，请用 -Path 指定文件', 3) }
        Initialize-Clipboard
        $tmp = Save-ClipboardImage
        if ($tmp) {
            $files += Get-Item -LiteralPath $tmp
            $tempFiles += $tmp
        } else {
            $drop = [System.Windows.Forms.Clipboard]::GetFileDropList()
            if ($drop -and $drop.Count -gt 0) {
                foreach ($p in $drop) {
                    if (Test-Path -LiteralPath $p -PathType Leaf) {
                        $item = Get-Item -LiteralPath $p
                        if ($Script:ImageExtensions -contains $item.Extension.ToLowerInvariant()) { $files += $item }
                    }
                }
            }
        }
        if ($files.Count -eq 0) {
            throw [BlogException]::new('剪贴板中没有图片或图片文件（可先截图，或用 blog upload -Path <文件>）', 3)
        }
    }
    foreach ($f in $files) {
        if ($Script:ImageExtensions -notcontains $f.Extension.ToLowerInvariant()) {
            throw [BlogException]::new("不支持的图片类型：$($f.Name)（允许：$($Script:ImageExtensions -join ', ')）", 2)
        }
    }
    return [pscustomobject]@{ Files = $files; TempFiles = $tempFiles }
}

function Invoke-BlogUpload {
    param([string[]]$UploadPath, [switch]$Html, [switch]$DryRun, [switch]$Keep, [string]$Alt)
    Assert-RepoRoot
    $cfg = Get-BlogConfig -AllowExample:$DryRun
    $sources = Resolve-UploadSources -UploadPath $UploadPath
    $links = @()
    $failCount = 0
    foreach ($f in $sources.Files) {
        try {
            $url = Invoke-ImageUpload -File $f -Cfg $cfg -DryRun:$DryRun
            $altText = if ($Alt) { $Alt } else { [IO.Path]::GetFileNameWithoutExtension($f.Name) }
            $link = if ($Html) {
                '<img src="{0}" alt="{1}" loading="lazy">' -f $url, $altText
            } else {
                '![{0}]({1})' -f $altText, $url
            }
            $links += $link
            Write-Ok "$($f.Name) -> $url"
        } catch {
            $failCount++
            Write-Warn "$($f.Name) 上传失败：$($_.Exception.Message)"
        } finally {
            if ($sources.TempFiles -contains $f.FullName -and -not $Keep) {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    }
    if ($links.Count -gt 0) {
        $text = $links -join "`n"
        Write-Host ''
        Write-Host $text
        Write-Host ''
        try {
            Set-Clipboard -Value $text
            Write-Ok '链接已复制到剪贴板，可直接粘贴进文章'
        } catch {
            Write-Warn "剪贴板写入失败，请手动复制上面的链接：$($_.Exception.Message)"
        }
    }
    if ($failCount -gt 0) { throw [BlogException]::new("$failCount 个文件上传失败", 4) }
}

# ---------- 内容校验 ----------

function Test-ContentFile {
    param([string]$RelativePath)
    $full = Join-Path $Script:RepoRoot $RelativePath
    $problems = @()
    if (-not (Test-Path -LiteralPath $full)) { return $problems }
    $raw = Get-Content -LiteralPath $full -Raw -Encoding UTF8
    $fmMatch = [regex]::Match($raw, '(?s)^---\r?\n(.*?)\r?\n---')
    if (-not $fmMatch.Success) {
        $problems += [pscustomobject]@{ Severity = 'FAIL'; Message = '缺少 front-matter（--- 包裹的元数据块）' }
        return $problems
    }
    $fm = $fmMatch.Groups[1].Value
    if ($fm -notmatch '(?m)^title\s*:') { $problems += [pscustomobject]@{ Severity = 'FAIL'; Message = 'front-matter 缺少 title' } }
    if ($fm -notmatch '(?m)^date\s*:') { $problems += [pscustomobject]@{ Severity = 'FAIL'; Message = 'front-matter 缺少 date' } }
    if ($fm -notmatch '(?m)^tags\s*:') { $problems += [pscustomobject]@{ Severity = 'WARN'; Message = 'front-matter 缺少 tags' } }
    if ($fm -notmatch '(?m)^categories\s*:') { $problems += [pscustomobject]@{ Severity = 'WARN'; Message = 'front-matter 缺少 categories' } }
    if ($raw -match '\[\[') {
        $problems += [pscustomobject]@{ Severity = 'FAIL'; Message = '包含 Obsidian wikilink 语法 [[...]]，请改为标准 Markdown 链接' }
    }
    foreach ($m in [regex]::Matches($raw, '!\[[^\]]*\]\(([^)\s]+)')) {
        $u = $m.Groups[1].Value.Trim()
        if ($u -notmatch '^https?://' -and $u -notmatch '^/') {
            $problems += [pscustomobject]@{ Severity = 'FAIL'; Message = "包含本地相对路径图片：$u（文章图片必须使用图床远程 URL）" }
        }
    }
    return $problems
}

# ---------- blog publish ----------

function New-CommitMessage {
    param($Entries)
    $posts = @($Entries | Where-Object { $_.Path -like 'source/_posts/*.md' })
    if ($posts.Count -gt 0 -and $posts.Count -eq $Entries.Count) {
        $added = @($posts | Where-Object { $_.X -eq 'A' })
        $modified = @($posts | Where-Object { $_.X -eq 'M' })
        if ($added.Count -eq 1 -and $modified.Count -eq 0) {
            return "post: 新增《$(Get-PostTitle $added[0].Path)》"
        }
        if ($modified.Count -ge 1 -and $added.Count -eq 0) {
            if ($modified.Count -eq 1) { return "post: 更新《$(Get-PostTitle $modified[0].Path)》" }
            return "post: 更新 $($modified.Count) 篇文章"
        }
    }
    return "chore: 更新站点内容（$($Entries.Count) 项变更）"
}

function Get-ActionsUrl {
    $remote = (& git -C $Script:RepoRoot config --get remote.origin.url) -join ''
    if ($remote -match 'git@([^:]+):(.+?)(\.git)?$') {
        return "https://$($Matches[1])/$($Matches[2])/actions"
    }
    if ($remote -match '^(https://[^/]+/[^/]+/[^/]+?)(\.git)?$') {
        return "$($Matches[1])/actions"
    }
    return $null
}

function Invoke-BlogPublish {
    param([string]$Message, [switch]$NoBuild, [switch]$NoFetch, [switch]$IncludeUntracked, [switch]$DryRun)
    Assert-RepoRoot
    $cfg = Get-BlogConfig
    $branch = (& git -C $Script:RepoRoot rev-parse --abbrev-ref HEAD).Trim()
    if ($LASTEXITCODE -ne 0) { throw [BlogException]::new('无法获取当前分支', 4) }
    $allowBranch = if ($cfg.allowBranch) { [string]$cfg.allowBranch } else { 'main' }
    if ($branch -ne $allowBranch) {
        throw [BlogException]::new("当前分支为 '$branch'，发布仅允许在 '$allowBranch' 上进行", 3)
    }

    $entries = Get-StatusEntries
    if ($entries.Count -eq 0) {
        Write-Info '工作区干净，没有可发布的内容'
        return
    }

    if (-not $NoFetch) {
        Write-Info '同步远程引用（git fetch origin）...'
        Invoke-Git fetch origin
    } else {
        Write-Warn '已跳过 fetch，远程落后判断基于本地缓存引用'
    }
    $remoteRef = "origin/$branch"
    $remoteExists = $true
    & git -C $Script:RepoRoot rev-parse --verify $remoteRef *> $null
    if ($LASTEXITCODE -ne 0) { $remoteExists = $false }
    if ($remoteExists) {
        $behind = [int]((& git -C $Script:RepoRoot rev-list --count "HEAD..$remoteRef") -join '')
        if ($behind -gt 0) {
            throw [BlogException]::new("本地落后远程 $behind 个提交，请先处理（如 git pull --rebase）后再发布，本工具不会自动 pull", 3)
        }
    }

    $untracked = @($entries | Where-Object { $_.X -eq '?' })
    $allowUntracked = $false
    if ($untracked.Count -gt 0) {
        Write-Warn "存在 $($untracked.Count) 个未跟踪文件："
        $untracked | ForEach-Object { Write-Host "    $($_.Path)" }
        if ($IncludeUntracked) {
            $allowUntracked = $true
        } elseif (Test-Interactive) {
            Write-Host '是否把以上文件一并纳入本次提交？[y/N] ' -NoNewline
            $answer = Read-Host
            $allowUntracked = $answer -eq 'y' -or $answer -eq 'Y'
        }
        if (-not $allowUntracked) {
            throw [BlogException]::new('未跟踪文件未获纳入，发布中止；确认无误后可加 -IncludeUntracked 重试', 3)
        }
    }

    # 内容校验只针对 source/ 下的 Markdown（-like 的 * 可匹配路径分隔符）
    $failCount = 0
    foreach ($entry in ($entries | Where-Object { $_.Path -like 'source/*.md' })) {
        foreach ($p in (Test-ContentFile $entry.Path)) {
            if ($p.Severity -eq 'FAIL') {
                $failCount++
                Write-Fail "$($entry.Path)：$($p.Message)"
            } else {
                Write-Warn "$($entry.Path)：$($p.Message)"
            }
        }
    }
    if ($failCount -gt 0) { throw [BlogException]::new("内容校验发现 $failCount 个阻断问题，发布中止", 3) }

    if ($NoBuild) {
        Write-Warn '已跳过本地构建门禁（-NoBuild），风险自负'
    } else {
        Write-Info '执行本地构建门禁（npx hexo generate）...'
        Invoke-Hexo generate
        # 构建可能由 hexo-abbrlink 回填 front-matter，重新读取变更
        $entries = Get-StatusEntries
        $newUntracked = @($entries | Where-Object { $_.X -eq '?' })
        if ($newUntracked.Count -gt 0 -and -not $allowUntracked) {
            throw [BlogException]::new("构建后出现未跟踪文件：$($newUntracked[0].Path) 等，请确认后用 -IncludeUntracked 重试", 3)
        }
    }

    $stageEntries = if ($allowUntracked) { $entries } else { @($entries | Where-Object { $_.X -ne '?' }) }
    if ($stageEntries.Count -eq 0) {
        Write-Info '没有需要提交的已跟踪变更'
        return
    }
    $commitMessage = if ($Message) { $Message } else { New-CommitMessage $stageEntries }

    Write-Info "本次将提交 $($stageEntries.Count) 项变更："
    $stageEntries | ForEach-Object { Write-Host "    $($_.Status) $($_.Path)" }
    Write-Info "提交信息：$commitMessage"

    if ($DryRun) {
        Write-Info '[DryRun] 跳过 git add / commit / push，未做任何写入'
        return
    }

    Invoke-Git add -- @($stageEntries.Path)
    Invoke-Git commit -m $commitMessage

    try {
        Invoke-Git push origin $branch
    } catch {
        throw [BlogException]::new("push 失败，本地提交已保留：$($_.Exception.Message)。常见原因：认证失败、远程有新提交（可 git pull --rebase 后重试）、网络问题", 4)
    }
    Write-Ok "已推送到 origin/$branch，GitHub Actions 已触发自动构建部署"
    $actions = Get-ActionsUrl
    if ($actions) { Write-Info "查看进度：$actions" }
}

# ---------- blog status ----------

function Invoke-BlogStatus {
    Assert-RepoRoot
    $branch = (& git -C $Script:RepoRoot rev-parse --abbrev-ref HEAD).Trim()
    Write-Host '== Git ==' -ForegroundColor White
    Write-Host "分支：$branch"
    $entries = Get-StatusEntries
    if ($entries.Count -eq 0) {
        Write-Host '工作区：干净'
    } else {
        $groups = $entries | Group-Object Status | Sort-Object Name
        Write-Host ('工作区：{0}' -f (($groups | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', '))
    }
    & git -C $Script:RepoRoot rev-parse --verify "origin/$branch" *> $null
    if ($LASTEXITCODE -eq 0) {
        $counts = (& git -C $Script:RepoRoot rev-list --left-right --count "origin/$branch...HEAD") -join ''
        $parts = $counts -split "`t"
        if ($parts.Count -eq 2) {
            Write-Host "相对 origin/$branch（基于本地缓存，未 fetch）：落后 $($parts[0]) / 领先 $($parts[1])"
        }
    } else {
        Write-Warn "远程分支 origin/$branch 不存在，无法比较"
    }
    Write-Host "最近提交：$((& git -C $Script:RepoRoot log -1 --oneline) -join '')"

    Write-Host ''
    Write-Host '== 环境 ==' -ForegroundColor White
    foreach ($tool in 'git', 'node', 'npm', 'npx') {
        $c = Get-Command $tool -ErrorAction SilentlyContinue
        if ($c) { Write-Host "$tool：$($c.Source)" } else { Write-Warn "$tool 不在 PATH" }
    }
    if (Test-NodeModules) {
        $hexoPkg = Get-Content (Join-Path $Script:RepoRoot 'node_modules/hexo/package.json') -Raw | ConvertFrom-Json
        Write-Ok "node_modules 已安装（hexo $($hexoPkg.version)）"
    } else {
        Write-Warn 'node_modules 不存在，hexo 命令不可用（修复：npm ci）'
    }

    Write-Host ''
    Write-Host '== 博客 ==' -ForegroundColor White
    if (Test-Path $Script:ConfigPath) {
        try {
            $cfg = Get-Content $Script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            Write-Host "配置：$Script:ConfigPath（provider：$($cfg.provider)）"
        } catch {
            Write-Warn "配置存在但 JSON 解析失败：$Script:ConfigPath"
        }
    } else {
        Write-Warn "用户配置不存在：$Script:ConfigPath（blog doctor -InitConfig）"
    }
    Write-Host "文章数：$((Get-PostList).Count)"
    $public = Join-Path $Script:RepoRoot 'public'
    $db = Join-Path $Script:RepoRoot 'db.json'
    if (Test-Path $public) { Write-Host "public/ 最后构建：$((Get-Item $public).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))" }
    if (Test-Path $db) { Write-Host "db.json 最后写入：$((Get-Item $db).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))" }
}

# ---------- blog doctor ----------

function Add-CheckResult {
    param([System.Collections.ArrayList]$Bag, [string]$Item, [string]$State, [string]$Advice = '')
    $Bag.Add([pscustomobject]@{ 检查项 = $Item; 结果 = $State; 建议 = $Advice }) | Out-Null
}

function Install-BlogFunction {
    param([string]$ProfilePath = $PROFILE)
    $profilePath = $ProfilePath
    $block = "$Script:MarkerBegin`nfunction blog { & `"$PSCommandPath`" @args }`n$Script:MarkerEnd"
    if (Test-Path -LiteralPath $profilePath) {
        $content = Get-Content -LiteralPath $profilePath -Raw -Encoding UTF8
        $bak = "$profilePath.bak-$(Get-Date -Format 'yyyyMMddHHmmss')"
        Copy-Item -LiteralPath $profilePath -Destination $bak
        Write-Info "已备份原 profile：$bak"
        $begin = [regex]::Escape($Script:MarkerBegin)
        $end = [regex]::Escape($Script:MarkerEnd)
        if ($content -match $begin) {
            # 标记块内不含 $ 字符，替换字符串中反斜杠按字面量处理
            $content = [regex]::Replace($content, "(?s)$begin.*?$end", $block)
        } else {
            $content = $content.TrimEnd() + "`n`n$block`n"
        }
    } else {
        New-Item -ItemType Directory -Force -Path (Split-Path $profilePath) | Out-Null
        $content = "$block`n"
    }
    Set-Content -LiteralPath $profilePath -Value $content -Encoding UTF8
    Write-Ok "已写入 $profilePath"
    Write-Info '重启 PowerShell，或执行 . $PROFILE 后，blog 命令生效'
}

function Initialize-BlogConfig {
    param([switch]$Force)
    if (-not (Test-Path $Script:ExampleConfig)) {
        throw [BlogException]::new("仓库内示例配置不存在：$Script:ExampleConfig", 3)
    }
    if ((Test-Path $Script:ConfigPath) -and -not $Force) {
        throw [BlogException]::new("配置已存在：$Script:ConfigPath（加 -Force 可覆盖，覆盖前请自行备份）", 3)
    }
    New-Item -ItemType Directory -Force -Path $Script:ConfigDir | Out-Null
    Copy-Item -LiteralPath $Script:ExampleConfig -Destination $Script:ConfigPath
    Write-Ok "已创建配置：$Script:ConfigPath"
    Write-Info '请编辑该文件填入图床凭据，该文件位于仓库外、不会被提交'
}

function Test-ProviderConnectivity {
    param($Cfg)
    $providerName = [string]$Cfg.provider
    $p = $Cfg.providers.$providerName
    switch ($providerName) {
        'lsky' {
            if (-not $p.token) { return '未配置 token，跳过' }
            $apiBase = $p.endpoint -replace '/upload/?$', ''
            Invoke-RestMethod -Method Get -Uri "$apiBase/profile" -Headers @{ Authorization = "Bearer $($p.token)" } -ErrorAction Stop | Out-Null
            return '认证请求成功'
        }
        's3' {
            foreach ($field in 'endpoint', 'bucket', 'accessKeyId', 'secretAccessKey') {
                if (-not $p.$field) { return "配置缺 $field，跳过" }
            }
            $emptyHash = Get-Sha256Hex ([Text.Encoding]::UTF8.GetBytes(''))
            $headers = Get-S3SignedHeaders -Method 'HEAD' -CanonicalUri "/$($p.bucket)" -PayloadHash $emptyHash -Cfg $p
            Invoke-WebRequest -Method Head -Uri "$($p.endpoint.TrimEnd('/'))/$($p.bucket)" -Headers $headers -ErrorAction Stop | Out-Null
            return 'HEAD bucket 成功'
        }
        default { return "provider $providerName 无连通性检查" }
    }
}

function Invoke-BlogDoctor {
    param([switch]$Fix, [switch]$InitConfig, [switch]$CheckNet, [switch]$Force)
    Assert-RepoRoot
    if ($InitConfig) { Initialize-BlogConfig -Force:$Force }
    if ($Fix) { Install-BlogFunction }

    $results = [System.Collections.ArrayList]::new()

    if ($PSVersionTable.PSVersion -ge [version]'7.2') {
        Add-CheckResult $results 'PowerShell 版本' 'OK'
    } else {
        Add-CheckResult $results 'PowerShell 版本' 'FAIL' '需要 PowerShell 7.2 或更高版本'
    }

    foreach ($tool in 'git', 'node', 'npm', 'npx') {
        if (Get-Command $tool -ErrorAction SilentlyContinue) {
            Add-CheckResult $results "$tool 命令" 'OK'
        } else {
            Add-CheckResult $results "$tool 命令" 'FAIL' '安装对应工具并加入 PATH'
        }
    }

    if (Test-NodeModules) {
        Add-CheckResult $results 'Hexo 依赖（node_modules）' 'OK'
    } else {
        Add-CheckResult $results 'Hexo 依赖（node_modules）' 'WARN' '在仓库根执行 npm ci'
    }

    # blog 命令：检查 $PROFILE 标记块及指向的脚本是否存在
    if (Test-Path -LiteralPath $PROFILE) {
        $profileText = Get-Content -LiteralPath $PROFILE -Raw -Encoding UTF8
        $begin = [regex]::Escape($Script:MarkerBegin)
        $end = [regex]::Escape($Script:MarkerEnd)
        $m = [regex]::Match($profileText, "(?s)$begin(.*?)$end")
        if ($m.Success -and $m.Groups[1].Value -match [regex]::Escape($PSCommandPath)) {
            Add-CheckResult $results 'blog 全局命令' 'OK'
        } elseif ($m.Success) {
            Add-CheckResult $results 'blog 全局命令' 'WARN' 'profile 标记块指向的脚本路径已变化，执行 blog doctor -Fix 修复'
        } else {
            Add-CheckResult $results 'blog 全局命令' 'FAIL' '执行 blog doctor -Fix 写入 $PROFILE（会自动备份）'
        }
    } else {
        Add-CheckResult $results 'blog 全局命令' 'FAIL' '执行 blog doctor -Fix 创建 $PROFILE 并注册 blog 函数'
    }

    $policy = Get-ExecutionPolicy
    if ($policy -in @('Restricted', 'AllSigned', 'Undefined')) {
        Add-CheckResult $results '执行策略' 'WARN' "当前为 $policy，如 profile 无法加载可执行：Set-ExecutionPolicy -Scope CurrentUser RemoteSigned"
    } else {
        Add-CheckResult $results '执行策略' 'OK'
    }

    if (Test-Path $Script:ConfigPath) {
        try {
            $cfg = Get-Content $Script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($cfg.provider -and $cfg.providers.($cfg.provider)) {
                Add-CheckResult $results "用户配置（provider：$($cfg.provider)）" 'OK'
            } else {
                Add-CheckResult $results '用户配置' 'WARN' 'provider 字段或对应配置块缺失'
            }
        } catch {
            Add-CheckResult $results '用户配置' 'FAIL' "JSON 解析失败：$($_.Exception.Message)"
        }
    } else {
        Add-CheckResult $results '用户配置' 'FAIL' '执行 blog doctor -InitConfig 生成 ~/.blog/config.json 后填入凭据'
    }

    if (-not $IsWindows) {
        Add-CheckResult $results '剪贴板取图' 'WARN' '非 Windows 平台，仅支持 -Path 文件上传'
    } else {
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            if ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA') {
                Add-CheckResult $results '剪贴板取图' 'OK'
            } else {
                Add-CheckResult $results '剪贴板取图' 'WARN' 'MTA 模式无法访问剪贴板，请用默认 STA 模式启动 pwsh'
            }
        } catch {
            Add-CheckResult $results '剪贴板取图' 'WARN' "System.Windows.Forms 不可用：$($_.Exception.Message)"
        }
    }

    if ($CheckNet) {
        try {
            if (-not (Test-Path $Script:ConfigPath)) { throw '配置不存在' }
            $cfg = Get-Content $Script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $note = Test-ProviderConnectivity $Cfg
            Add-CheckResult $results '图床连通性' 'OK' $note
        } catch {
            Add-CheckResult $results '图床连通性' 'WARN' "探测失败：$($_.Exception.Message)"
        }
    }

    $results | Format-Table -AutoSize -Wrap
    $fail = @($results | Where-Object { $_.结果 -eq 'FAIL' })
    if ($fail.Count -gt 0) {
        throw [BlogException]::new("doctor 发现 $($fail.Count) 个 FAIL 项，请按建议修复", 3)
    }
    Write-Ok '检查完成，无阻断项'
}

# ---------- 分发 ----------

function Show-Usage {
    Write-Host @'
青鸢之亭博客 CLI 用法：
  blog new "标题"              创建文章（创建后自动打开编辑器，-NoEdit 跳过）
  blog edit [名称片段]         打开文章；无参数打开最近修改的一篇
  blog preview [-Port 4000] [-Clean] [-Draft]
                               本地预览，Ctrl+C 停止
  blog upload [-Path 文件...]  上传图片；无参数读剪贴板截图
                 [-Html] [-DryRun] [-Keep] [-Alt 文本]
  blog publish [-Message 文本] [-NoBuild] [-NoFetch] [-IncludeUntracked] [-DryRun]
                               检查、提交并推送（推送即触发线上部署）
  blog status                  查看仓库与环境状态（只读）
  blog doctor [-Fix] [-InitConfig] [-CheckNet]
                               诊断环境；-Fix 注册全局命令，-InitConfig 生成配置
'@
}

$dispatch = @{
    'new' = { Invoke-BlogNew -Title $Title -NoEdit:$NoEdit }
    'edit' = { Invoke-BlogEdit -Keyword $Title }
    'preview' = { Invoke-BlogPreview -Port $Port -Clean:$Clean -Draft:$Draft }
    'upload' = { Invoke-BlogUpload -UploadPath $Path -Html:$Html -DryRun:$DryRun -Keep:$Keep -Alt $Alt }
    'publish' = { Invoke-BlogPublish -Message $Message -NoBuild:$NoBuild -NoFetch:$NoFetch -IncludeUntracked:$IncludeUntracked -DryRun:$DryRun }
    'status' = { Invoke-BlogStatus }
    'doctor' = { Invoke-BlogDoctor -Fix:$Fix -InitConfig:$InitConfig -CheckNet:$CheckNet -Force:$Force }
}

# dot-source 时仅加载函数（供测试），不执行分发；直接运行才进入命令处理
if ($MyInvocation.InvocationName -ne '.') {
    try {
        if ([string]::IsNullOrWhiteSpace($Command) -or -not $dispatch.ContainsKey($Command)) {
            Show-Usage
            throw [BlogException]::new("未知或空命令：'$Command'", 2)
        }
        & $dispatch[$Command]
    } catch [BlogException] {
        Write-Fail $_.Exception.Message
        exit $_.Exception.Code
    } catch {
        Write-Fail "未预期的错误：$($_.Exception.Message)"
        exit 1
    }
}
