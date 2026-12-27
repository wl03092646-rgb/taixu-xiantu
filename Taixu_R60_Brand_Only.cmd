@echo off
setlocal
set "TAIXU_TOOL=%~f0"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$raw=[IO.File]::ReadAllText($env:TAIXU_TOOL); $marker=[Environment]::NewLine+'#===TAIXU_POWERSHELL==='; $i=$raw.IndexOf($marker); if($i -lt 0){throw 'Missing script payload'}; & ([ScriptBlock]::Create($raw.Substring($i+$marker.Length)))"
set "TAIXU_EXIT=%ERRORLEVEL%"
echo.
pause
exit /b %TAIXU_EXIT%
#===TAIXU_POWERSHELL===
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$utf8 = New-Object System.Text.UTF8Encoding($false)
$backup = $null
function TextWrite([string]$path, [string]$value) {
    [IO.File]::WriteAllText($path, $value, $utf8)
}
function Apply-TaixuBrand([string]$html,[string]$root) {
    foreach ($name in @('index.loading.png','index.taixu-logo.png','index.taixu-icon-180.png','index.taixu-icon-192.png','index.taixu-icon-512.png','index.taixu.webmanifest')) {
        if (-not (Test-Path -LiteralPath (Join-Path $root $name) -PathType Leaf)) { throw "Missing R60 brand asset: $name" }
    }
    $html = [regex]::Replace($html,'(?is)<!-- TAIXU_R60_BRAND_START -->.*?<!-- TAIXU_R60_BRAND_END -->','')
    $html = [regex]::Replace($html,'(?is)<link\b(?=[^>]*\brel\s*=\s*["''](?:icon|shortcut icon|apple-touch-icon(?:-precomposed)?|manifest)["''])[^>]*>','')
    $html = [regex]::Replace($html,'(?is)<meta\b(?=[^>]*\bname\s*=\s*["'']apple-mobile-web-app-title["''])[^>]*>','')
    $html = [regex]::Replace($html,'(?is)<title>.*?</title>','<title>太虛仙途</title>')
    $splash = [regex]::Match($html,'(?is)<img\b(?=[^>]*\bid\s*=\s*["'']status-splash["''])[^>]*>')
    if (-not $splash.Success) { throw 'Cannot locate Godot splash image.' }
    $tag = [regex]::Replace($splash.Value,'(?i)\bsrc\s*=\s*["''][^"'']*["'']','src="index.loading.png"')
    $html = $html.Remove($splash.Index,$splash.Length).Insert($splash.Index,$tag)
    $html = $html.Replace('mobile ? 1.5 : 2','mobile ? 1 : 2')
    $html = $html.Replace('format(cfg.size) + " MB)";','format(cfg.size) + " MB) · " + (received / cfg.size * 100).toFixed(1) + "%";')
    $html = $html.Replace('資料讀取完成，正在啟動遊戲…','資料讀取完成 (100%)，正在啟動遊戲…')
    $brand = @'
<!-- TAIXU_R60_BRAND_START -->
<link rel="icon" type="image/png" href="index.taixu-icon-192.png">
<link rel="apple-touch-icon" sizes="180x180" href="index.taixu-icon-180.png">
<link rel="manifest" href="index.taixu.webmanifest">
<meta name="apple-mobile-web-app-title" content="太虛仙途">
<style>
#status {background:#151515!important;isolation:isolate;}
#status-splash {display:block!important;position:absolute!important;inset:0!important;width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;object-fit:cover!important;margin:0!important;z-index:0;}
#status::after {content:"";position:absolute;top:max(6%,env(safe-area-inset-top));left:50%;transform:translateX(-50%);width:min(48%,560px);height:26%;background:url("index.taixu-logo.png") center/contain no-repeat;pointer-events:none;z-index:1;}
#status-progress {z-index:2;bottom:max(9%,calc(env(safe-area-inset-bottom) + 36px));width:min(72%,720px);}
#taixu-r2-progress {z-index:2;bottom:max(4%,calc(env(safe-area-inset-bottom) + 8px))!important;padding:0 12px;box-sizing:border-box;}
#status-notice {z-index:3;position:relative;}
@media (orientation:portrait) {#status::after {width:78%;height:20%;top:max(9%,env(safe-area-inset-top));}}
</style>
<!-- TAIXU_R60_BRAND_END -->
'@
    if ($html -notmatch '(?i)</head>') { throw 'Invalid HTML head.' }
    return [regex]::Replace($html,'(?i)</head>',[System.Text.RegularExpressions.MatchEvaluator]{param($m) $brand + [Environment]::NewLine + $m.Value},1)
}

try {
    $root = Split-Path -Parent $env:TAIXU_TOOL
    $htmlPath = Join-Path $root 'index.html'
    if (-not (Test-Path -LiteralPath (Join-Path $root '.git'))) { throw 'Place this CMD beside .git in the GitHub repository.' }
    $html = [IO.File]::ReadAllText($htmlPath)
    if (-not $html.Contains('id="taixu-r2-loader"')) { throw 'No R2 loader. Use R2 Deploy V3 for a fresh export.' }
    if (Test-Path -LiteralPath (Join-Path $root 'index.pck')) { throw 'Raw PCK exists; use R2 Deploy V3 for a fresh export.' }
    $meta = Get-Content -LiteralPath (Join-Path $root 'taixu-r2.json') -Raw | ConvertFrom-Json
    $m = [regex]::Match($html,'(?s)\bconst\s+GODOT_CONFIG\s*=\s*(\{.*?\})\s*;')
    if (-not $m.Success) { throw 'Missing Godot config.' }
    $godot = $m.Groups[1].Value | ConvertFrom-Json
    if ([long]$godot.fileSizes.'index.pck' -ne [long]$meta.size -or [long]$godot.fileSizes.'index.wasm' -ne (Get-Item -LiteralPath (Join-Path $root 'index.wasm')).Length) { throw 'Export and R2 manifest mismatch.' }
    $newHtml = Apply-TaixuBrand $html $root
    if ((Read-Host 'Type Y to patch HTML only (no R2 download or upload)') -notmatch '^[Yy]$') { exit 0 }
    $backup = Join-Path (Split-Path -Parent $root) ((Split-Path -Leaf $root)+'_R60_brand_backup')
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    $bak = Join-Path $backup ('index.'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'.'+[Guid]::NewGuid().ToString('N').Substring(0,8)+'.html')
    Copy-Item -LiteralPath $htmlPath -Destination $bak
    TextWrite $htmlPath $newHtml
    Write-Host "SUCCESS: HTML patched. Backup: $bak" -ForegroundColor Green
    Write-Host 'Commit index.html and the six index.* brand assets, then Push origin. No R2 changes.'
    exit 0
} catch {
    Write-Host "STOP: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
