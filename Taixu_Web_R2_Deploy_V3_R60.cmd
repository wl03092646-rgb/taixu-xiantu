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

function FileHash([string]$path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Header($response,[string]$key) {
    return [string]($response.Headers[$key])
}

function HashText([string]$value) {
    $hash = [System.Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($hash.ComputeHash($utf8.GetBytes($value))).Replace('-','').ToLowerInvariant() }
    finally { $hash.Dispose() }
}
# Re-read the whole R2 object body from the developer PC, not the Actions runner.
# Only one 64 MiB temporary file at once; no re-upload, no credentials, no change to game data.
function Verify-R2Locally($meta,[string]$manifestHash) {
    $base = [string]$meta.baseUrl
    [Uri]$remote = $null
    if (-not [Uri]::TryCreate($base,[UriKind]::Absolute,[ref]$remote) -or $remote.Scheme -ne 'https' -or $remote.UserInfo -or $remote.Query -or $remote.Fragment -or $remote.AbsolutePath -ne '/') {
        throw 'Invalid public HTTPS R2 endpoint in taixu-r2.json.'
    }
    if ([string]$meta.pageOrigin -ne 'https://wl03092646-rgb.github.io' -or [int]$meta.schema -ne 1 -or [string]$meta.version -notmatch '^[0-9a-f]{64}$') {
        throw 'Unexpected R2 release metadata.'
    }
    $items = @($meta.chunks)
    if ($items.Count -le 0 -or $items.Count -ne [int]$meta.count) { throw 'R2 manifest count mismatch.' }
    $sum = [long]0
    $expected = [long]$meta.size
    for ($i=0; $i -lt $items.Count; $i++) {
        $item = $items[$i]
        $expectedName = 'pck-{0}-part-{1:D4}.bin' -f $meta.version,$i
        if ($item.name -cne $expectedName -or [long]$item.size -le 0 -or [long]$item.size -gt 64MB -or [string]$item.sha256 -notmatch '^[a-f0-9]{64}$') { throw 'Invalid R2 part metadata.' }
        $sum += [long]$item.size
    }
    if ($sum -ne $expected -or $expected -le 0) { throw 'R2 manifest total mismatch.' }
    Write-Host ''
    Write-Host "Local GET and SHA-256 verification: $($items.Count) objects, $([Math]::Round($expected/1MB,2)) MiB." -ForegroundColor Cyan
    Write-Host 'This downloads the package once for verification, but DOES NOT upload it again.'
    $whole = [System.Security.Cryptography.SHA256]::Create()
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('taixu-r2-' + [Guid]::NewGuid().ToString('N') + '.bin')
    $bytes = New-Object byte[] (1MB)
    $total = [long]0
    try {
        for ($i=0; $i -lt $items.Count; $i++) {
            $part = $items[$i]
            $uri = $base.TrimEnd('/') + '/' + $part.name
            Write-Host "Downloading $($i+1)/$($items.Count) for SHA-256 check..."
            try {
                $response = Invoke-WebRequest -Uri $uri -Method Get -UseBasicParsing -OutFile $temp -PassThru -TimeoutSec 300 -Headers @{Origin=[string]$meta.pageOrigin}
            } catch {
                throw "R2 GET failed at part $($i+1): $($_.Exception.Message). Public download is not verified. Do not deploy until fixed."
            }
            $allowed = Header $response 'Access-Control-Allow-Origin'
            if ([int]$response.StatusCode -ne 200 -or ($allowed -ne [string]$meta.pageOrigin -and $allowed -ne '*')) { throw "R2 GET/CORS denied at part $($i+1)." }
            if ((Get-Item -LiteralPath $temp).Length -ne [long]$part.size -or (FileHash $temp) -cne [string]$part.sha256) { throw "R2 part $($i+1) SHA-256 or length mismatch." }
            $reader = [IO.File]::OpenRead($temp)
            try {
                while (($n=$reader.Read($bytes,0,$bytes.Length)) -gt 0) {
                    [void]$whole.TransformBlock($bytes,0,$n,$bytes,0)
                    $total += $n
                }
            } finally { $reader.Dispose() }
            Remove-Item -LiteralPath $temp -Force
            Write-Host "R2 verified part $($i+1)/$($items.Count)" -ForegroundColor Green
        }
        [void]$whole.TransformFinalBlock([byte[]]@(),0,0)
        $digest = [BitConverter]::ToString($whole.Hash).Replace('-','').ToLowerInvariant()
        if ($total -ne $expected -or $digest -cne [string]$meta.version) { throw 'Full remote PCK SHA-256 mismatch.' }
    } finally {
        $whole.Dispose()
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
    }
    Write-Host 'All R2 bytes and hashes match the original locally.' -ForegroundColor Green
    return [ordered]@{schema=1;version=$meta.version;size=$expected;count=$items.Count;baseUrl=$base;manifestSha256=$manifestHash;verifiedUtc=[DateTime]::UtcNow.ToString('o')}
}

$workflowText = @'
name: Taixu Pages
on:
  push:
    branches: [main]
  workflow_dispatch:
permissions:
  contents: read
  pages: write
  id-token: write
concurrency:
  group: taixu-pages
  cancel-in-progress: false
jobs:
  deploy:
    runs-on: ubuntu-latest
    environment:
      name: github-pages
      url: ${{ steps.deployment.outputs.page_url }}
    steps:
      - uses: actions/checkout@v6
      - uses: actions/configure-pages@v5
      - name: Verify locally checked R2 release
        shell: bash
        run: |
          python3 - <<'PYVERIFY'
          import hashlib, json, pathlib, re, shutil, urllib.parse
          root = pathlib.Path('.')
          out = root / '_taixu_site'
          conf = json.loads((root / 'taixu-r2.json').read_text(encoding='utf-8-sig'))
          assert conf['schema'] == 1
          base = urllib.parse.urlsplit(conf['baseUrl'])
          assert base.scheme == 'https' and base.netloc and not base.username and not base.password and not base.query and not base.fragment and base.path in ('','/')
          version = conf['version']
          assert re.fullmatch(r'[a-f0-9]{64}',version)
          assert conf['count'] == len(conf['chunks']) > 0
          assert all(0 < int(c['size']) <= 64 * 1024 * 1024 for c in conf['chunks'])
          assert sum(int(c['size']) for c in conf['chunks']) == int(conf['size'])
          html = (root / 'index.html').read_text(encoding='utf-8-sig')
          config_match = re.search(r'const\s+GODOT_CONFIG\s*=\s*(\{.*?\})\s*;',html,re.S)
          assert config_match, 'Missing Godot export config'
          godot = json.loads(config_match.group(1))
          assert godot['fileSizes']['index.pck'] == conf['size'], 'PCK and web export mismatch'
          assert godot['fileSizes']['index.wasm'] == (root/'index.wasm').stat().st_size, 'WASM and web export mismatch'
          loader_match = re.search(r'<script id="taixu-r2-loader">\s*\(\(\) => \{\s*"use strict";\s*const cfg = (\{.*?\});',html,re.S)
          assert loader_match and json.loads(loader_match.group(1)) == conf, 'Remote loader does not match manifest'
          receipt = json.loads((root / 'taixu-r2-verified.json').read_text(encoding='utf-8-sig'))
          assert receipt['schema'] == 1 and receipt['version'] == version
          assert receipt['size'] == conf['size'] and receipt['count'] == conf['count']
          assert receipt['baseUrl'] == conf['baseUrl']
          assert receipt['manifestSha256'] == hashlib.sha256((root / 'taixu-r2.json').read_bytes()).hexdigest(), 'Run the V2 local verification tool for this manifest'
          for i,c in enumerate(conf['chunks']):
              assert c['name'] == f'pck-{version}-part-{i:04d}.bin'
              assert re.fullmatch(r'[a-f0-9]{64}',c['sha256'])
          total = conf['size']
          print(f'Local verification receipt matches R2 release {version}. No automated remote downloads in GitHub Actions.')
          out.mkdir()
          allowed = {'reset-password.html','CNAME','robots.txt','favicon.ico'}
          for p in root.iterdir():
              if p.is_file() and (p.name.startswith('index.') or p.name in allowed) and p.name != 'index.pck' and not p.name.startswith('index.pck.'):
                  shutil.copy2(p,out/p.name)
          for name in ('index.html','index.js','index.wasm'):
              assert (out/name).is_file(), f'Missing game entry: {name}'
          files = [p for p in out.rglob('*') if p.is_file()]
          assert all(p.stat().st_size < 100*1024*1024 for p in files)
          assert sum(p.stat().st_size for p in files) < 1_000_000_000
          print(f'R2: {total:,} bytes locally verified; GitHub Pages: {sum(p.stat().st_size for p in files):,} bytes; no PCK published in Pages.')
          PYVERIFY
      - uses: actions/upload-pages-artifact@v4
        with:
          path: _taixu_site
      - name: Publish game
        id: deployment
        uses: actions/deploy-pages@v4
'@

try {
    $root = Split-Path -Parent $env:TAIXU_TOOL
    Set-Location -LiteralPath $root
    $pck = Join-Path $root 'index.pck'
    $htmlPath = Join-Path $root 'index.html'
    $workflowDir = Join-Path $root '.github\workflows'
    $workflow = Join-Path $workflowDir 'taixu-pages.yml'
    $manifestPath = Join-Path $root 'taixu-r2.json'
    $receiptPath = Join-Path $root 'taixu-r2-verified.json'
    $oldParts = Join-Path $root 'index.pck.parts'
    $origin = 'https://wl03092646-rgb.github.io'
    if (-not (Test-Path -LiteralPath (Join-Path $root '.git'))) {
        throw 'Put this CMD in your actual GitHub Desktop repository (beside .git).'
    }
    if (Test-Path -LiteralPath $workflow) {
        $existing = [IO.File]::ReadAllText($workflow)
        if (-not ($existing.Contains('name: Taixu Pages') -and (
            $existing.Contains('Assemble and verify exported game') -or
            $existing.Contains('Verify and publish split game files') -or
            $existing.Contains('Verify remote R2 game package') -or
            $existing.Contains('Verify locally checked R2 release')))) {
            throw 'Unknown taixu-pages.yml; refusing to replace it.'
        }
    }
    # Repair the already-uploaded V1 release without requiring a fresh Godot export.
    if (-not (Test-Path -LiteralPath $pck) -and (Test-Path -LiteralPath $manifestPath)) {
        foreach ($file in @($htmlPath,(Join-Path $root 'index.js'),(Join-Path $root 'index.wasm'))) {
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing required entry file: $file" }
        }
        $meta = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        $html = [IO.File]::ReadAllText($htmlPath)
        if (-not $html.Contains('id="taixu-r2-loader"')) { throw 'Existing HTML is not the R2 export. Use a fresh export.' }
        $godotMatch = [regex]::Match($html,'(?s)\bconst\s+GODOT_CONFIG\s*=\s*(\{.*?\})\s*;')
        if (-not $godotMatch.Success) { throw 'Missing Godot export config.' }
        $godot = $godotMatch.Groups[1].Value | ConvertFrom-Json
        if ([long]$godot.fileSizes.'index.pck' -ne [long]$meta.size -or [long]$godot.fileSizes.'index.wasm' -ne (Get-Item -LiteralPath (Join-Path $root 'index.wasm')).Length) {
            throw 'Existing web export and R2 manifest do not match.'
        }
        $brandedHtml = Apply-TaixuBrand $html $root
        Write-Host 'REPAIR MODE: existing R2 objects will be verified locally. No new export or re-upload.'
        if ((Read-Host 'Type Y to verify the existing R2 release') -notmatch '^[Yy]$') { Write-Host 'Cancelled.'; exit 0 }
        $manifestHash = FileHash $manifestPath
        $receipt = Verify-R2Locally $meta $manifestHash
        if ((FileHash $manifestPath) -cne $manifestHash) { throw 'Manifest changed during verification.' }
        $backup = Join-Path (Join-Path (Split-Path -Parent $root) ((Split-Path -Leaf $root) + '_PCK_backup')) ((Get-Date -Format 'yyyyMMdd_HHmmss') + '_R2_fix_' + [Guid]::NewGuid().ToString('N').Substring(0,8))
        New-Item -ItemType Directory -Path $backup -Force | Out-Null
        New-Item -ItemType Directory -Path $workflowDir -Force | Out-Null
        if (Test-Path -LiteralPath $workflow) { Copy-Item -LiteralPath $workflow -Destination (Join-Path $backup 'taixu-pages.before-r2-v2.yml') }
        if (Test-Path -LiteralPath $receiptPath) { Copy-Item -LiteralPath $receiptPath -Destination (Join-Path $backup 'taixu-r2-verified.before.json') }
        Copy-Item -LiteralPath $htmlPath -Destination (Join-Path $backup 'index.before-r60.html')
        TextWrite $htmlPath $brandedHtml
        TextWrite $receiptPath ($receipt | ConvertTo-Json -Depth 3 -Compress)
        TextWrite $workflow $workflowText
        Write-Host 'SUCCESS: existing R2 release verified, GitHub workflow repaired.' -ForegroundColor Green
        Write-Host 'No model, PCK, or database changes. Commit and Push the updated HTML, assets, workflow, receipt, and V3 tool.'
        exit 0
    }
    foreach ($name in @('index.html','index.js','index.wasm','index.pck')) {
        if (-not (Test-Path -LiteralPath (Join-Path $root $name) -PathType Leaf)) {
            throw "Missing $name. Export the game to index.html in this directory first."
        }
    }
    $siteSize = [long]0
    Get-ChildItem -LiteralPath $root -File | Where-Object {
        $_.Name -ne 'index.pck' -and ($_.Name.StartsWith('index.') -or $_.Name -in @('reset-password.html','CNAME','robots.txt','favicon.ico'))
    } | ForEach-Object {
        if ($_.Length -ge 100MB) { throw "Non-PCK file exceeds GitHub's 100 MiB limit: $($_.Name)" }
        $siteSize += $_.Length
    }
    if ($siteSize -ge 1000000000) { throw 'The web entry files alone exceed the Pages limit.' }
    $size = (Get-Item -LiteralPath $pck).Length
    if ($size -le 0) { throw 'Empty PCK file.' }
    $originalHtml = [IO.File]::ReadAllText($htmlPath)
    $oldLoader = '(?is)<script\b[^>]*\bid=["'']taixu-r2-loader["''][^>]*>.*?</script>'
    $originalHtml = [regex]::Replace($originalHtml,$oldLoader,'')
    if ($originalHtml.Contains('Game package part size mismatch') -or $originalHtml.Contains('Game package contains unexpected bytes')) {
        throw 'Old injected PCK loader detected; export a fresh index.html before using this tool.'
    }
    $configMatch = [regex]::Match($originalHtml,'(?s)\bconst\s+GODOT_CONFIG\s*=\s*(\{.*?\})\s*;')
    if (-not $configMatch.Success) { throw 'Cannot find the Godot export config in index.html.' }
    $config = $configMatch.Groups[1].Value | ConvertFrom-Json
    if ([long]$config.fileSizes.'index.pck' -ne $size) { throw 'index.html and index.pck do not belong to the same export.' }
    if ([long]$config.fileSizes.'index.wasm' -ne (Get-Item -LiteralPath (Join-Path $root 'index.wasm')).Length) {
        throw 'index.html and index.wasm do not belong to the same export.'
    }
    $head = @'
<script>
(function () {
  "use strict";
  if (window.__taixuViewportR52) return;
  window.__taixuViewportR52 = true;
  const doc = document;
  const root = doc.documentElement;
  function meta(name, content) {
    let node = doc.querySelector('meta[name="' + name + '"]');
    if (!node) { node = doc.createElement("meta"); node.name = name; doc.head.appendChild(node); }
    node.content = content;
  }
  // The canvas covers the visible screen. Godot receives independent UI insets.
  meta("viewport", "width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover");
  meta("apple-mobile-web-app-capable", "yes");
  meta("apple-mobile-web-app-status-bar-style", "black-translucent");
  meta("theme-color", "#151515");
  const css = doc.createElement("style");
  css.textContent = [
    "html,body{margin:0!important;padding:0!important;border:0!important;width:100%;height:100%;overflow:hidden!important;overscroll-behavior:none;background:#151515;}",
    "body{position:fixed!important;inset:0!important;-webkit-tap-highlight-color:transparent;}",
    "#canvas,#status{position:fixed!important;inset:auto!important;left:var(--taixu-x,0px)!important;top:var(--taixu-y,0px)!important;width:var(--taixu-w,100vw)!important;height:var(--taixu-h,100vh)!important;max-width:none!important;max-height:none!important;margin:0!important;padding:0!important;border:0!important;box-sizing:border-box!important;}",
    "#canvas{display:block!important;outline:none;touch-action:none;}",
    "@supports(height:100dvh){#canvas,#status{height:var(--taixu-h,100dvh)!important;}}",
    "#status-notice{background:#252525;border-color:#b49a65;color:#eee;}",
    "#taixu-native-text-editor,#taixu-account-dialog{padding-top:max(12px,env(safe-area-inset-top,0px))!important;padding-right:max(12px,env(safe-area-inset-right,0px))!important;padding-bottom:max(12px,env(safe-area-inset-bottom,0px))!important;padding-left:max(12px,env(safe-area-inset-left,0px))!important;}",
    "#taixu-safe-probe{position:fixed;inset:0;visibility:hidden;pointer-events:none;box-sizing:border-box;padding-top:env(safe-area-inset-top,0px);padding-right:env(safe-area-inset-right,0px);padding-bottom:env(safe-area-inset-bottom,0px);padding-left:env(safe-area-inset-left,0px);}"
  ].join("\n");
  doc.head.appendChild(css);
  const mobile = /Android|iPhone|iPad|iPod/i.test(navigator.userAgent) ||
    (navigator.maxTouchPoints > 1 && /Mac/i.test(navigator.platform)) ||
    (navigator.maxTouchPoints > 0 && matchMedia("(pointer: coarse)").matches);
  let probe = null, queued = false, lastRect = "", observer = null;
  let settleTimers = [];
  function ensureProbe() {
    if (probe && probe.isConnected) return;
    if (!doc.body) return;
    probe = doc.createElement("div");
    probe.id = "taixu-safe-probe";
    probe.setAttribute("aria-hidden", "true");
    doc.body.appendChild(probe);
  }
  function nativeInputActive() {
    const el = doc.activeElement;
    return !!(mobile && el && (el.tagName === "INPUT" || el.tagName === "TEXTAREA" || el.isContentEditable));
  }
  function positive(value, fallback) {
    return Number.isFinite(value) && value > 0 ? value : fallback;
  }
  function safeInset(style, name) {
    const value = style ? parseFloat(style[name]) : 0;
    return Number.isFinite(value) ? Math.max(0,value) : 0;
  }
  function fit() {
    const canvas = doc.getElementById("canvas");
    if (!canvas) return;
    if (observer) { observer.disconnect(); observer = null; }
    // Keyboard opening must not continually resize the game or interrupt text entry.
    if (nativeInputActive()) return;
    ensureProbe();
    const layoutW = positive(window.innerWidth,root.clientWidth);
    const layoutH = positive(window.innerHeight,root.clientHeight);
    if (!(layoutW > 0 && layoutH > 0)) return;
    const vv = window.visualViewport;
    const normal = vv && Number.isFinite(vv.scale) && Math.abs(vv.scale-1)<0.05;
    const viewW = normal ? positive(vv.width,layoutW) : layoutW;
    const viewH = normal ? positive(vv.height,layoutH) : layoutH;
    const viewX = normal && Number.isFinite(vv.offsetLeft) ? Math.max(0,vv.offsetLeft) : 0;
    const viewY = normal && Number.isFinite(vv.offsetTop) ? Math.max(0,vv.offsetTop) : 0;
    const safe = probe ? getComputedStyle(probe) : null;
    // Canvas bounds are the entire visible browser rectangle, including notch margins.
    const x = Math.ceil(viewX);
    const y = Math.ceil(viewY);
    const right = Math.floor(Math.min(viewX+viewW,layoutW));
    const bottom = Math.floor(Math.min(viewY+viewH,layoutH));
    const width = right-x, height = bottom-y;
    if (width < 64 || height < 64) return;
    const key = [x,y,width,height].join(",");
    if (key !== lastRect) {
      root.style.setProperty("--taixu-x",x+"px");
      root.style.setProperty("--taixu-y",y+"px");
      root.style.setProperty("--taixu-w",width+"px");
      root.style.setProperty("--taixu-h",height+"px");
      lastRect = key;
    }
    // Return normalized insets relative to the canvas, regardless of DPR or Godot scaling.
    const l = Math.max(0,Math.ceil(safeInset(safe,"paddingLeft")-x));
    const t = Math.max(0,Math.ceil(safeInset(safe,"paddingTop")-y));
    const r = Math.max(0,Math.ceil(right-layoutW+safeInset(safe,"paddingRight")));
    const b = Math.max(0,Math.ceil(bottom-layoutH+safeInset(safe,"paddingBottom")));
    if (l+r<width-32 && t+b<height-32)
      window.__taixuSafeR52 = [l/width,t/height,r/width,b/height];
    // Canvas Resize Policy=None: own CSS size AND backing buffer together.
    // Limit mobile Retina rendering to 1.5x display pixels to reduce GPU load.
    const dpr = Math.min(positive(window.devicePixelRatio,1),mobile ? 1 : 2);
    const bw = Math.max(1,Math.round(width*dpr));
    const bh = Math.max(1,Math.round(height*dpr));
    if (canvas.width !== bw) canvas.width = bw;
    if (canvas.height !== bh) canvas.height = bh;
  }
  function schedule() {
    if (queued) return;
    queued = true;
    requestAnimationFrame(function () { queued = false; fit(); });
  }
  function settle() {
    schedule();
    for (const timer of settleTimers) clearTimeout(timer);
    settleTimers = [150,400,850].map(delay => setTimeout(schedule,delay));
  }
  // Set the initial buffer as soon as the parser creates the canvas, before game startup.
  if (doc.getElementById("canvas")) fit();
  else {
    observer = new MutationObserver(function () {
      if (doc.getElementById("canvas")) fit();
    });
    observer.observe(root,{childList:true,subtree:true});
  }
  if (window.visualViewport) {
    window.visualViewport.addEventListener("resize",schedule,{passive:true});
    window.visualViewport.addEventListener("scroll",schedule,{passive:true});
  }
  window.addEventListener("resize",schedule,{passive:true});
  window.addEventListener("orientationchange",settle,{passive:true});
  window.addEventListener("pageshow",settle);
  doc.addEventListener("fullscreenchange",settle);
  doc.addEventListener("focusout",settle);
  doc.addEventListener("visibilitychange",function () { if (!doc.hidden) settle(); });
  if (doc.readyState === "loading") doc.addEventListener("DOMContentLoaded",function () { fit(); settle(); },{once:true});
  else { fit(); settle(); }
})();
</script>
'@
    $headPattern = '(?is)<script>\s*\(function\s*\(\)\s*\{\s*"use strict";\s*if\s*\(window\.__taixuViewport(?:V123R1|R52)\).*?</script>'
    $newHtml = [regex]::Replace($originalHtml,$headPattern,[System.Text.RegularExpressions.MatchEvaluator]{param($m) $head},1)
    if ($newHtml -eq $originalHtml -and -not $originalHtml.Contains('__taixuViewportR52')) {
        if ($originalHtml.Contains('__taixuViewport')) { throw 'Unknown viewport customization; keep a fresh export and contact support.' }
        if ($originalHtml -notmatch '(?i)</head>') { throw 'Invalid Godot HTML head.' }
        $newHtml = [regex]::Replace($originalHtml,'(?i)</head>',[System.Text.RegularExpressions.MatchEvaluator]{param($m) $head + [Environment]::NewLine + $m.Value},1)
    }

    $newHtml = Apply-TaixuBrand $newHtml $root
    $assetBase = ''
    if (Test-Path -LiteralPath $manifestPath) {
        try {
            $previous = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
            $assetBase = [string]$previous.baseUrl
        } catch { $assetBase = '' }
    }
    Write-Host "PCK size: $([Math]::Round($size/1MB,2)) MiB; GitHub entry files: $([Math]::Round($siteSize/1MB,2)) MiB"
    Write-Host 'Use R2 Deploy V3 R60 instead of previous tools.'
    Write-Host 'PCK data will be uploaded to the R2 bucket, NOT to GitHub.'
    Write-Host 'No API keys or passwords are needed. Nothing deployed until you commit.'
    $inputBase = (Read-Host "Public HTTPS R2 bucket root URL [$assetBase]").Trim()
    if ($inputBase) { $assetBase = $inputBase }
    [Uri]$uri = $null
    if (-not [Uri]::TryCreate($assetBase,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or $uri.AbsolutePath -ne '/') {
        throw 'Paste only the public HTTPS root URL, e.g. https://pub-xxx.r2.dev (no path, token, or S3 API endpoint).'
    }
    if ($uri.Host -like '*.r2.cloudflarestorage.com' -or $uri.Host -eq 'r2.cloudflarestorage.com') {
        throw 'Use the PUBLIC bucket URL, not the private S3 API endpoint.'
    }
    $assetBase = $uri.GetLeftPart([UriPartial]::Authority).TrimEnd('/')
    Write-Host "Public asset endpoint: $assetBase"
    Write-Host "Allowed browser origin: $origin"
    if ((Read-Host 'Type Y to prepare upload files') -notmatch '^[Yy]$') { Write-Host 'Cancelled.'; exit 0 }

    # Versioned names keep every release immutable; an older game can still load during a rollout.
    $digest = FileHash $pck
    $parent = Split-Path -Parent $root
    $name = Split-Path -Leaf $root
    $uploadRoot = Join-Path $parent ($name + '_R2_upload')
    $stage = Join-Path $uploadRoot $digest.Substring(0,16)
    if (-not (Test-Path -LiteralPath $stage)) {
        New-Item -ItemType Directory -Path $stage -Force | Out-Null
    }
    $chunkSize = [long]64MB
    $buffer = New-Object byte[] (1MB)
    $chunks = New-Object System.Collections.Generic.List[Object]
    $src = [IO.File]::Open($pck,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $total = [long]0
    $index = 0
    try {
        while ($total -lt $size) {
            $key = 'pck-{0}-part-{1:D4}.bin' -f $digest,$index
            $dest = Join-Path $stage $key
            $tmp = $dest + '.tmp'
            $length = [Math]::Min($chunkSize,$size-$total)
            $remaining = $length
            $writer = [IO.File]::Create($tmp)
            try {
                while ($remaining -gt 0) {
                    $n = $src.Read($buffer,0,[int][Math]::Min([long]$buffer.Length,$remaining))
                    if ($n -le 0) { throw 'Unexpected end of local PCK.' }
                    $writer.Write($buffer,0,$n)
                    $total += $n
                    $remaining -= $n
                }
            } finally { $writer.Dispose() }
            if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
            Move-Item -LiteralPath $tmp -Destination $dest
            if ((Get-Item -LiteralPath $dest).Length -ne $length) { throw 'Local split size mismatch.' }
            $chunks.Add([ordered]@{name=$key;size=$length;sha256=(FileHash $dest)})
            Write-Host "Prepared $($index+1): $([Math]::Round($length/1MB,2)) MiB"
            $index++
        }
    } finally { $src.Dispose() }
    if ($total -ne $size -or (FileHash $pck) -ne $digest) { throw 'Source PCK changed while splitting.' }
    $manifest = [ordered]@{schema=1;baseUrl=$assetBase;pageOrigin=$origin;version=$digest;size=$size;count=$chunks.Count;chunks=@($chunks.ToArray())}
    $manifestJson = $manifest | ConvertTo-Json -Depth 6 -Compress
    Write-Host ''
    Write-Host "Upload ALL $($chunks.Count) .bin files inside this folder to your R2 bucket ROOT:" -ForegroundColor Cyan
    Write-Host $stage
    Start-Process explorer.exe -ArgumentList ('"' + $stage + '"')
    Write-Host 'Use the Cloudflare dashboard R2 bucket -> Upload.'
    Write-Host 'Do not put these files in a folder inside the bucket.'
    Write-Host 'CORS must allow GET and HEAD from the GitHub Pages origin.'
    Write-Host 'Keep this window open until all uploads finish.'
    if ((Read-Host 'When upload is complete, type Y to verify and prepare GitHub files') -notmatch '^[Yy]$') {
        Write-Host 'Cancelled; local export and existing deployment are unchanged.'
        exit 0
    }
    $receipt = Verify-R2Locally $manifest (HashText $manifestJson)

    # Patch only the PCK request. No changes to existing Godot canvas, loading art, authentication or other network requests.
    $loader = @'
<script id="taixu-r2-loader">
(() => {
  "use strict";
  const cfg = __TAIXU_R2_CONFIG__;
  const originalFetch = window.fetch.bind(window);
  const wanted = new URL("index.pck", document.baseURI);
  const remote = new URL(cfg.baseUrl + "/");
  const format = n => (n / 1000000).toFixed(1);
  function showBytes(received) {
    const status = document.getElementById("status");
    if (!status) return;
    let label = document.getElementById("taixu-r2-progress");
    if (!label) {
      label = document.createElement("div");
      label.id = "taixu-r2-progress";
      label.style.cssText = "position:absolute;bottom:4%;left:0;right:0;text-align:center;color:#fff;font:15px sans-serif;text-shadow:0 1px 3px #000;pointer-events:none;";
      status.appendChild(label);
    }
    label.textContent = "資料讀取中 (" + format(received) + " / " + format(cfg.size) + " MB) · " + (received / cfg.size * 100).toFixed(1) + "%";
    if (received === cfg.size) label.textContent = "資料讀取完成 (100%)，正在啟動遊戲…";
  }
  window.fetch = function(input, init) {
    const req = input instanceof Request ? input : null;
    const url = new URL(req ? req.url : String(input), document.baseURI);
    const method = String((init && init.method) || (req && req.method) || "GET").toUpperCase();
    if (url.origin !== wanted.origin || url.pathname !== wanted.pathname || method !== "GET") {
      return originalFetch(input, init);
    }
    const signal = (init && init.signal) || (req && req.signal) || undefined;
    let index = 0, reader = null, received = 0, partReceived = 0, cancelled = false, lastUI = 0;
    const stream = new ReadableStream({
      async pull(controller) {
        if (cancelled) return;
        try {
          for (;;) {
            if (!reader) {
              if (index >= cfg.chunks.length) {
                if (received !== cfg.size) throw new Error("遊戲資料容量不符");
                showBytes(received);
                controller.close();
                return;
              }
              const part = cfg.chunks[index];
              const partUrl = new URL(part.name, remote);
              const response = await originalFetch(partUrl.href, {mode:"cors",credentials:"omit",signal,cache:"default"});
              if (!response.ok || !response.body) throw new Error("R2 遊戲資料第 " + (index+1) + " 段下載失敗：HTTP " + response.status);
              if (cancelled) { await response.body.cancel(); return; }
              reader = response.body.getReader();
              partReceived = 0;
            }
            const chunk = await reader.read();
            if (cancelled) return;
            if (chunk.done) {
              reader.releaseLock(); reader = null;
              if (partReceived !== cfg.chunks[index].size) throw new Error("R2 遊戲資料第 " + (index+1) + " 段長度不符");
              index++;
              continue;
            }
            partReceived += chunk.value.byteLength;
            received += chunk.value.byteLength;
            if (partReceived > cfg.chunks[index].size || received > cfg.size) throw new Error("R2 遊戲資料長度異常");
            const now = performance.now();
            if (now - lastUI > 120 || received === cfg.size) { lastUI = now; showBytes(received); }
            controller.enqueue(chunk.value);
            return;
          }
        } catch (error) {
          if (reader) { try { await reader.cancel(error); } catch (_) {} reader = null; }
          if (!cancelled) controller.error(error);
        }
      },
      async cancel(reason) {
        cancelled = true;
        if (reader) { try { await reader.cancel(reason); } catch (_) {} reader = null; }
      }
    });
    showBytes(0);
    return Promise.resolve(new Response(stream, {
      status:200,
      headers:{"Content-Type":"application/octet-stream","Content-Length":String(cfg.size)}
    }));
  };
})();
</script>
'@
    $loader = $loader.Replace('__TAIXU_R2_CONFIG__',$manifestJson)
    $enginePattern = '<script\b[^>]*\bsrc\s*=\s*["''](?:\./)?index\.js(?:\?[^"'']*)?["''][^>]*>'
    $engineMatch = [regex]::Match($newHtml,$enginePattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $engineMatch.Success) { throw 'Cannot locate the index.js script tag.' }
    $newHtml = $newHtml.Insert($engineMatch.Index,$loader + [Environment]::NewLine)
    $newHtml = Apply-TaixuBrand $newHtml $root

    if ((FileHash $pck) -ne $digest) { throw 'PCK changed after upload; export again.' }
    Write-Host ''
    Write-Host 'All remote object contents, SHA-256 hashes and CORS headers are confirmed.' -ForegroundColor Green
    Write-Host 'The next step backs up the original PCK and replaces only the known Taixu web deployment files.'
    if ((Read-Host 'Type Y to prepare GitHub repository') -notmatch '^[Yy]$') { Write-Host 'Cancelled; no deployment files changed.'; exit 0 }

    $backupRoot = Join-Path $parent ($name + '_PCK_backup')
    $backup = Join-Path $backupRoot ((Get-Date -Format 'yyyyMMdd_HHmmss') + '_R2_' + [Guid]::NewGuid().ToString('N').Substring(0,8))
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    New-Item -ItemType Directory -Path $workflowDir -Force | Out-Null
    # Save an exact copy of the previous entry before mutating anything.
    Copy-Item -LiteralPath $htmlPath -Destination (Join-Path $backup 'index.before-r2.html')
    if (Test-Path -LiteralPath $workflow) { Copy-Item -LiteralPath $workflow -Destination (Join-Path $backup 'taixu-pages.before-r2.yml') }
    if (Test-Path -LiteralPath $manifestPath) { Copy-Item -LiteralPath $manifestPath -Destination (Join-Path $backup 'taixu-r2.before.json') }
    if (Test-Path -LiteralPath $receiptPath) { Copy-Item -LiteralPath $receiptPath -Destination (Join-Path $backup 'taixu-r2-verified.before.json') }
    $ignore = Join-Path $root '.gitignore'
    if (Test-Path -LiteralPath $ignore) { Copy-Item -LiteralPath $ignore -Destination (Join-Path $backup 'gitignore.before-r2') }
    # Backup old tracked chunks and raw export, without deleting the only copy.
    if (Test-Path -LiteralPath $oldParts) { Move-Item -LiteralPath $oldParts -Destination (Join-Path $backup 'previous_parts') }
    Move-Item -LiteralPath $pck -Destination (Join-Path $backup 'index.pck')
    TextWrite $htmlPath $newHtml
    TextWrite $manifestPath $manifestJson
    TextWrite $receiptPath ($receipt | ConvertTo-Json -Depth 3 -Compress)
    TextWrite $workflow $workflowText
    $ignoreText = if (Test-Path -LiteralPath $ignore) { [IO.File]::ReadAllText($ignore) } else { '' }
    $ignoreLines = @($ignoreText -split '\r?\n')
    foreach ($rule in @('/index.pck','/index.pck.parts/','/_taixu_site/')) {
        if ($ignoreLines -notcontains $rule) { $ignoreText += "`r`n$rule`r`n" }
    }
    TextWrite $ignore $ignoreText
    Write-Host ''
    Write-Host 'SUCCESS: Repository is ready for GitHub Desktop.' -ForegroundColor Green
    Write-Host "Raw PCK and old files backup: $backup"
    Write-Host 'Keep old R2 objects until the new Pages deployment works. Delete old release objects manually only when no longer needed.'
    Write-Host 'GitHub Desktop: commit all required changes including deleted old index.pck.parts files, then Push origin.'
    Write-Host 'GitHub Actions will check the local verification receipt and deploy the small entry site without remote GET requests.'
    Write-Host 'Do not commit any index.pck, R2 upload folder, or file over 100 MiB.'
    exit 0
} catch {
    Write-Host ''
    Write-Host "STOP: $($_.Exception.Message)" -ForegroundColor Red
    if ($backup -and (Test-Path -LiteralPath $backup)) { Write-Host "Original files backup: $backup" -ForegroundColor Yellow }
    Write-Host 'Do not commit until the issue is resolved. Keep any backups and the R2 upload folder.'
    exit 1
}
