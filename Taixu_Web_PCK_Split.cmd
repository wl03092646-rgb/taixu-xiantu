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
try {
    $root = Split-Path -Parent $env:TAIXU_TOOL
    Set-Location -LiteralPath $root
    $pck = Join-Path $root 'index.pck'
    $parts = Join-Path $root 'index.pck.parts'
    $workflowDir = Join-Path $root '.github\workflows'
    $workflow = Join-Path $workflowDir 'taixu-pages.yml'
    foreach ($name in @('index.html','index.js','index.wasm','index.pck')) {
        if (-not (Test-Path -LiteralPath (Join-Path $root $name) -PathType Leaf)) {
            throw "Missing $name. Put this tool beside the newly exported Godot files."
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $root '.git'))) {
        throw 'This is not the GitHub Desktop repository folder. No files changed.'
    }
    $file = Get-Item -LiteralPath $pck
    if ($file.Length -le 0) { throw 'Empty PCK file.' }
    $size = [long]$file.Length
    $siteSize = $size
    Get-ChildItem -LiteralPath $root -File | Where-Object {
        $_.Name -ne 'index.pck' -and ($_.Name.StartsWith('index.') -or $_.Name -in @('reset-password.html','CNAME','robots.txt','favicon.ico'))
    } | ForEach-Object { $siteSize += $_.Length }
    if ($siteSize -ge 1000000000) { throw 'Site would exceed 1 GB. Optimize assets or change hosting.' }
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
      - name: Assemble and verify exported game
        shell: bash
        run: |
          python3 - <<'PY'
          import hashlib, json, pathlib, shutil
          root = pathlib.Path('.')
          parts = root / 'index.pck.parts'
          out = pathlib.Path('_taixu_site')
          out.mkdir()
          meta = json.loads((parts / 'manifest.json').read_text(encoding='utf-8-sig'))
          count = int(meta['count'])
          assert count > 0
          assert {p.name for p in parts.glob('part-*')} == {f'part-{i:04d}' for i in range(count)}
          digest = hashlib.sha256()
          size = 0
          with (out / 'index.pck').open('wb') as target:
              for i in range(count):
                  p = parts / f'part-{i:04d}'
                  assert 0 < p.stat().st_size <= 64 * 1024 * 1024
                  with p.open('rb') as src:
                      for block in iter(lambda: src.read(1024 * 1024), b''):
                          target.write(block)
                          digest.update(block)
                          size += len(block)
          assert size == meta['size'], 'PCK size mismatch'
          assert digest.hexdigest() == meta['sha256'].lower(), 'PCK SHA-256 mismatch'
          # Publish Godot's exported files and existing password-reset page, not the tool or split parts.
          for p in root.iterdir():
              if p.is_file() and (p.name.startswith('index.') or p.name in {'reset-password.html','CNAME','robots.txt','favicon.ico'}) and p.name != 'index.pck':
                  shutil.copy2(p, out / p.name)
          for name in ('index.html', 'index.js', 'index.wasm', 'index.pck'):
              assert (out / name).is_file(), f'Missing required export: {name}'
          total = sum(p.stat().st_size for p in out.iterdir())
          assert total < 1_000_000_000, 'Site exceeds 1 GB limit'
          print(f'Verified PCK: {size:,} bytes; site: {total:,} bytes')
          PY
      - uses: actions/upload-pages-artifact@v4
        with:
          path: _taixu_site
      - name: Publish game
        id: deployment
        uses: actions/deploy-pages@v4
'@
    if ((Test-Path -LiteralPath $workflow) -and (
        ((Get-Content -LiteralPath $workflow -Raw) -replace "`r`n","`n").Trim() -ne ($workflowText -replace "`r`n","`n").Trim())) {
        throw 'A different taixu-pages.yml already exists. No files changed; ask before replacing it.'
    }
    Write-Host "Game PCK: $([Math]::Round($size/1MB,2)) MiB"
    Write-Host "The original will be MOVED to a backup folder outside the Git repository."
    Write-Host 'A verified set of 64-MiB chunks will be created. No game code or save data will be modified.'
    if ((Read-Host 'Type Y to continue') -notmatch '^[Yy]$') { Write-Host 'Cancelled.'; exit 0 }

    $backupRoot = Join-Path (Split-Path -Parent $root) ((Split-Path -Leaf $root) + '_PCK_backup')
    $backup = Join-Path $backupRoot ((Get-Date -Format 'yyyyMMdd_HHmmss') + '_' + [Guid]::NewGuid().ToString('N').Substring(0,8))
    $stage = Join-Path $backup 'new_parts'
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    $chunkSize = 64MB
    $buffer = New-Object byte[] (1MB)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $src = [System.IO.File]::Open($pck, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    $count = 0
    $total = [long]0
    try {
        while ($total -lt $size) {
            $partName = 'part-{0:D4}' -f $count
            $dest = [System.IO.File]::Create((Join-Path $stage $partName))
            try {
                $remaining = [Math]::Min([long]$chunkSize, $size - $total)
                while ($remaining -gt 0) {
                    $read = $src.Read($buffer, 0, [int][Math]::Min([long]$buffer.Length, $remaining))
                    if ($read -le 0) { throw 'Unexpected end of PCK.' }
                    $dest.Write($buffer, 0, $read)
                    $remaining -= $read
                    $total += $read
                }
            } finally { $dest.Dispose() }
            $count++
            Write-Host "Created $partName"
        }
        $src.Position = 0
        $originalDigest = [BitConverter]::ToString($sha.ComputeHash($src)).Replace('-','').ToLowerInvariant()
        $sha.Initialize()
        for ($i=0; $i -lt $count; $i++) {
            $partPath = Join-Path $stage ('part-{0:D4}' -f $i)
            $reader = [System.IO.File]::OpenRead($partPath)
            try {
                while (($read = $reader.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    [void]$sha.TransformBlock($buffer,0,$read,$buffer,0)
                }
            } finally { $reader.Dispose() }
        }
        [void]$sha.TransformFinalBlock([byte[]]@(),0,0)
        $newDigest = [BitConverter]::ToString($sha.Hash).Replace('-','').ToLowerInvariant()
        if ($newDigest -ne $originalDigest -or $total -ne $size) { throw 'Checksum verification failed.' }
    } finally { $src.Dispose(); $sha.Dispose() }
    $manifest = @{ count = $count; size = $size; sha256 = $originalDigest } | ConvertTo-Json
    [IO.File]::WriteAllText((Join-Path $stage 'manifest.json'), $manifest, (New-Object System.Text.UTF8Encoding($false)))
    New-Item -ItemType Directory -Path $workflowDir -Force | Out-Null
    if (-not (Test-Path -LiteralPath $workflow)) {
        [IO.File]::WriteAllText($workflow, $workflowText, (New-Object System.Text.UTF8Encoding($false)))
    }
    $attrs = Join-Path $root '.gitattributes'
    $rule = 'index.pck.parts/part-* -text -filter -diff -merge'
    if (-not (Test-Path -LiteralPath $attrs) -or -not (Select-String -LiteralPath $attrs -SimpleMatch $rule -Quiet)) {
        [IO.File]::AppendAllText($attrs, "`r`n$rule`r`n", (New-Object System.Text.UTF8Encoding($false)))
    }
    if (Test-Path -LiteralPath $parts) {
        Move-Item -LiteralPath $parts -Destination (Join-Path $backup 'previous_parts')
    }
    Move-Item -LiteralPath $stage -Destination $parts
    Move-Item -LiteralPath $pck -Destination (Join-Path $backup 'index.pck')
    Write-Host ''
    Write-Host "SUCCESS: $count verified chunks. SHA-256 = $originalDigest" -ForegroundColor Green
    Write-Host "Original backup: $backup"
    Write-Host 'First time only: GitHub repository -> Settings -> Pages -> Source -> GitHub Actions.'
    Write-Host 'Next: GitHub Desktop -> Commit to main -> Push origin.'
    Write-Host 'If you see any file over 100 MiB in Changes, DO NOT COMMIT.'
    exit 0
} catch {
    Write-Host ''
    Write-Host "STOP: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Do not commit until the problem is resolved. Keep any PCK backup.'
    exit 1
}
