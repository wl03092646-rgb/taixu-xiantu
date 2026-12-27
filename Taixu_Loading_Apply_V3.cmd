@echo off
setlocal
set "TAIXU_LOADING_TOOL=%~f0"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$raw=[IO.File]::ReadAllText($env:TAIXU_LOADING_TOOL); $marker=[Environment]::NewLine+'#===TAIXU_LOADING_POWERSHELL==='; $i=$raw.IndexOf($marker); if($i -lt 0){throw 'Missing script payload'}; & ([ScriptBlock]::Create($raw.Substring($i+$marker.Length)))"
set "TAIXU_EXIT=%ERRORLEVEL%"
echo.
pause
exit /b %TAIXU_EXIT%
#===TAIXU_LOADING_POWERSHELL===
$ErrorActionPreference = 'Stop'
try {
    $root = Split-Path -Parent $env:TAIXU_LOADING_TOOL
    $htmlPath = Join-Path $root 'index.html'
    $imagePath = Join-Path $root 'index.loading.png'
    $logoPath = Join-Path $root 'index.loading.logo.png'
    if (-not (Test-Path -LiteralPath $htmlPath -PathType Leaf)) {
        throw 'Missing index.html. Place this tool in the exported Web game repository.'
    }
    if (-not (Test-Path -LiteralPath $imagePath -PathType Leaf)) {
        throw 'Missing index.loading.png. Put the background next to index.html.'
    }
    if (-not (Test-Path -LiteralPath $logoPath -PathType Leaf)) {
        throw 'Missing index.loading.logo.png. Put the transparent logo next to index.html.'
    }
    $original = [IO.File]::ReadAllText($htmlPath)
    if ($original -notmatch '(?i)id\s*=\s*["'']status-progress["'']' -or $original -notmatch '(?i)id\s*=\s*["'']status["'']') {
        throw 'The original Godot loading overlay was not found. No files changed.'
    }
    $block = @'
<!-- TAIXU_LOADING_START -->
<style>
/* Decorative artwork extends into safe areas; only interactive elements are inset. */
html body #status {
    position: fixed !important;
    inset: 0 !important;
    width: 100vw !important;
    height: 100vh !important;
    max-width: none !important;
    max-height: none !important;
    margin: 0 !important;
    padding: 0 !important;
    border: 0 !important;
    box-sizing: border-box !important;
    overflow: hidden;
    background-color: #151515;
    background-image: linear-gradient(to bottom, transparent 55%, rgba(10, 12, 15, .72) 100%), url("index.loading.png") !important;
    background-size: cover !important;
    background-position: center center !important;
    background-repeat: no-repeat !important;
}
@supports (height: 100dvh) {
    html body #status { height: 100dvh !important; }
}
/* Fill any exposed browser viewport edges while loading or entering credentials.
   No background image remains behind the active 3D world. */
html:has(body #status), body:has(#status),
html:has(body #taixu-account-dialog), body:has(#taixu-account-dialog) {
    background: #151515 url("index.loading.png") center center / cover no-repeat !important;
}
/* Original title artwork, upper center of the loading landscape only. */
#status::before {
    content: "";
    position: absolute;
    left: 50%;
    top: max(7%, calc(env(safe-area-inset-top, 0px) + 12px));
    transform: translateX(-50%);
    width: min(46%, 650px);
    height: 29%;
    background: url("index.loading.logo.png") center top / contain no-repeat;
    filter: drop-shadow(0 5px 8px rgba(0, 0, 0, .38));
    pointer-events: none;
    z-index: 1;
}
@media (orientation: portrait) {
    #status::before {
        width: 82%;
        top: max(10%, calc(env(safe-area-inset-top, 0px) + 12px));
        height: 28%;
    }
}
#status-splash {
    display: none !important;
}
#status-progress {
    left: env(safe-area-inset-left, 0px) !important;
    right: env(safe-area-inset-right, 0px) !important;
    bottom: max(10%, calc(env(safe-area-inset-bottom, 0px) + 35px)) !important;
    z-index: 1;
}
#taixu-loading-count {
    position: absolute;
    bottom: max(calc(10% - 29px), calc(env(safe-area-inset-bottom, 0px) + 6px));
    left: env(safe-area-inset-left, 0px);
    right: env(safe-area-inset-right, 0px);
    display: none;
    text-align: center;
    color: #fff;
    font: 500 clamp(13px, 2.2vw, 17px)/1.25 "Microsoft JhengHei", "Noto Sans TC", sans-serif;
    text-shadow: 0 2px 5px #000, 0 1px 2px #000;
    font-variant-numeric: tabular-nums;
    pointer-events: none;
    z-index: 1;
}
</style>
<script id="taixu-loading-readout">
(function () {
    "use strict";
    function install() {
        const overlay = document.getElementById("status");
        const progress = document.getElementById("status-progress");
        if (!overlay || !progress || document.getElementById("taixu-loading-count")) return;
        const label = document.createElement("div");
        label.id = "taixu-loading-count";
        label.textContent = "資料讀取中（正在確認資料大小…）";
        progress.insertAdjacentElement("afterend", label);
        function update() {
            // Godot's own loading progress attributes contain actual loaded and total bytes.
            // 1 MB = 1,000,000 bytes. Never synthesize a fixed 1000-unit progress counter.
            const currentAttr = progress.getAttribute("value");
            const totalAttr = progress.getAttribute("max");
            let text = "資料讀取中（正在確認資料大小…）";
            let exact = "";
            if (currentAttr !== null && totalAttr !== null) {
                const current = Number(currentAttr);
                const total = Number(totalAttr);
                if (Number.isFinite(current) && Number.isFinite(total) && total > 0 && current >= 0) {
                    const percent = Math.max(0, Math.min(100, current / total * 100));
                    text = "資料讀取中 (" + (current / 1000000).toFixed(2) + " / " + (total / 1000000).toFixed(2) + " MB) · " + percent.toFixed(1) + "%";
                    exact = Math.round(current).toLocaleString("en-US") + " / " + Math.round(total).toLocaleString("en-US") + " Bytes";
                }
            }
            if (label.textContent !== text) label.textContent = text;
            label.title = exact;
            const visible = getComputedStyle(progress).display !== "none";
            label.style.display = visible ? "block" : "none";
        }
        const observer = new MutationObserver(update);
        observer.observe(progress, { attributes: true, attributeFilter: ["value", "max", "style", "class", "hidden"] });
        update();
    }
    if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", install, { once: true });
    } else {
        install();
    }
})();
</script>
<!-- TAIXU_LOADING_END -->
'@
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
    "#canvas{position:fixed!important;inset:auto!important;left:var(--taixu-x,0px)!important;top:var(--taixu-y,0px)!important;width:var(--taixu-w,100vw)!important;height:var(--taixu-h,100vh)!important;max-width:none!important;max-height:none!important;margin:0!important;padding:0!important;border:0!important;box-sizing:border-box!important;}",
    "#canvas{display:block!important;outline:none;touch-action:none;}",
    "@supports(height:100dvh){#canvas{height:var(--taixu-h,100dvh)!important;}}",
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
    const dpr = Math.min(positive(window.devicePixelRatio,1),mobile ? 1.5 : 2);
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
    $withViewport = [regex]::Replace($original,$headPattern,[System.Text.RegularExpressions.MatchEvaluator]{param($m) $head})
    if ($withViewport -eq $original -and -not $original.Contains('__taixuViewportR52')) {
        if ($original.Contains('__taixuViewport')) { throw 'Unknown viewport customization. No files changed.' }
        if ($original -notmatch '(?i)</head>') { throw 'Invalid HTML head.' }
        $withViewport = [regex]::Replace($original,'(?i)</head>',[System.Text.RegularExpressions.MatchEvaluator]{param($m) $head + [Environment]::NewLine + $m.Value},1)
    }
    $pattern = '(?is)<!-- TAIXU_LOADING_START -->.*?<!-- TAIXU_LOADING_END -->'
    if ($withViewport -match $pattern) {
        $updated = [regex]::Replace($withViewport,$pattern,[System.Text.RegularExpressions.MatchEvaluator]{param($m) $block})
    } else {
        if ($withViewport -notmatch '(?i)</head>') { throw 'Invalid HTML head.' }
        $updated = [regex]::Replace($withViewport,'(?i)</head>',[System.Text.RegularExpressions.MatchEvaluator]{param($m) $block + [Environment]::NewLine + $m.Value},1)
    }
    if ($original -ne $updated) {
        $backupDir = Join-Path ([IO.Path]::GetTempPath()) ('TaixuLoading-' + [Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($backupDir)
        Copy-Item -LiteralPath $htmlPath -Destination (Join-Path $backupDir 'index.html')
        [IO.File]::WriteAllText($htmlPath,$updated,(New-Object System.Text.UTF8Encoding($false)))
        Write-Host ('Original HTML backup: ' + $backupDir)
    }
    Write-Host 'SUCCESS: Full-screen artwork, safe UI, game logo and live loading counter installed.' -ForegroundColor Green
    Write-Host 'The original engine config, loading bar and PCK files were preserved.'
    Write-Host 'Run this tool again after each fresh Godot Web export and PCK split.'
    Write-Host 'Next: GitHub Desktop -> Commit to main -> Push origin.'
    exit 0
} catch {
    Write-Host ('STOP: ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
