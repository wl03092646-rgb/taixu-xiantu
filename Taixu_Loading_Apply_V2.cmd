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
/* Only the initial Godot overlay is affected. Keep the existing loading bar. */
#status {
    background-image: linear-gradient(to bottom, transparent 55%, rgba(10, 12, 15, .72) 100%), url("index.loading.png") !important;
    background-size: cover !important;
    background-position: center center !important;
    background-repeat: no-repeat !important;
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
    bottom: max(10%, calc(env(safe-area-inset-bottom, 0px) + 35px)) !important;
    z-index: 1;
}
#taixu-loading-count {
    position: absolute;
    bottom: max(calc(10% - 29px), calc(env(safe-area-inset-bottom, 0px) + 6px));
    left: 0;
    right: 0;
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
        label.textContent = "資料讀取中 (0/1000)";
        progress.insertAdjacentElement("afterend", label);
        let displayed = 0;
        function update() {
            // Reflect the original engine's progress, not a synthetic timer.
            // A total of 1000 represents 100.0% of bytes reported by the engine.
            const currentAttr = progress.getAttribute("value");
            const totalAttr = progress.getAttribute("max");
            if (currentAttr !== null && totalAttr !== null) {
                const current = Number(currentAttr);
                const total = Number(totalAttr);
                if (Number.isFinite(current) && Number.isFinite(total) && total > 0 && current >= 0) {
                    displayed = Math.max(0, Math.min(1000, Math.floor(current / total * 1000)));
                }
            }
            const text = "資料讀取中 (" + displayed + "/1000)";
            if (label.textContent !== text) label.textContent = text;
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
    $pattern = '(?is)<!-- TAIXU_LOADING_START -->.*?<!-- TAIXU_LOADING_END -->'
    if ($original -match $pattern) {
        $updated = [regex]::Replace($original,$pattern,[System.Text.RegularExpressions.MatchEvaluator]{param($m) $block})
    } else {
        if ($original -notmatch '(?i)</head>') { throw 'Invalid HTML head.' }
        $updated = [regex]::Replace($original,'(?i)</head>',[System.Text.RegularExpressions.MatchEvaluator]{param($m) $block + [Environment]::NewLine + $m.Value},1)
    }
    if ($original -ne $updated) {
        $backupDir = Join-Path ([IO.Path]::GetTempPath()) ('TaixuLoading-' + [Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($backupDir)
        Copy-Item -LiteralPath $htmlPath -Destination (Join-Path $backupDir 'index.html')
        [IO.File]::WriteAllText($htmlPath,$updated,(New-Object System.Text.UTF8Encoding($false)))
        Write-Host ('Original HTML backup: ' + $backupDir)
    }
    Write-Host 'SUCCESS: Background, game logo and live loading counter installed.' -ForegroundColor Green
    Write-Host 'The original engine config, loading bar and PCK files were preserved.'
    Write-Host 'Run this tool again after each fresh Godot Web export and PCK split.'
    Write-Host 'Next: GitHub Desktop -> Commit to main -> Push origin.'
    exit 0
} catch {
    Write-Host ('STOP: ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
