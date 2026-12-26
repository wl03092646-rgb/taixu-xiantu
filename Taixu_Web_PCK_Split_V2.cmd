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
      - name: Verify and publish split game files
        shell: bash
        run: |
          python3 - <<'PY'
          import hashlib, json, pathlib, re, shutil
          root = pathlib.Path('.')
          parts = root / 'index.pck.parts'
          out = pathlib.Path('_taixu_site')
          out.mkdir()
          meta = json.loads((parts / 'manifest.json').read_text(encoding='utf-8-sig'))
          count = int(meta['count'])
          assert 0 < count <= 20
          assert {p.name for p in parts.glob('part-*')} == {f'part-{i:04d}' for i in range(count)}
          digest = hashlib.sha256()
          size = 0
          part_sizes = []
          for i in range(count):
              p = parts / f'part-{i:04d}'
              pl = p.stat().st_size
              assert 0 < pl <= 64 * 1024 * 1024
              part_sizes.append(pl)
              with p.open('rb') as src:
                  for block in iter(lambda: src.read(1024 * 1024), b''):
                      digest.update(block)
                      size += len(block)
          assert size == meta['size'], 'PCK size mismatch'
          version = digest.hexdigest()
          assert version == meta['sha256'].lower(), 'PCK SHA-256 mismatch'
          part_path = 'index.pck.parts/' + version + '/'
          dest = out / part_path
          dest.mkdir(parents=True)
          for i in range(count):
              shutil.copy2(parts / f'part-{i:04d}', dest / f'part-{i:04d}')
          for p in root.iterdir():
              if p.is_file() and (p.name.startswith('index.') or p.name in {'reset-password.html','CNAME','robots.txt','favicon.ico'}) and p.name != 'index.pck':
                  shutil.copy2(p, out / p.name)
          for name in ('index.html','index.js','index.wasm'):
              assert (out / name).is_file(), f'Missing required export: {name}'
          # The normal Godot startup performs a fetch for index.pck. Intercept only that
          # same-origin URL and stream the verified parts as one synthetic HTTP response.
          html_file = out / 'index.html'
          html = html_file.read_text(encoding='utf-8-sig')
          config = json.dumps({'path':part_path,'size':size,'sizes':part_sizes},separators=(',',':'))
          js = r"""
          (() => {
            'use strict';
            const cfg = __CFG__;
            const originalFetch = window.fetch.bind(window);
            const base = new URL('.', document.baseURI);
            const target = new URL('index.pck', base);
            const partBase = new URL(cfg.path, base);
            window.fetch = function(input, init) {
              const req = input instanceof Request ? input : null;
              const url = new URL(req ? req.url : String(input), document.baseURI);
              const method = String((init && init.method) || (req && req.method) || 'GET').toUpperCase();
              if (url.origin !== target.origin || url.pathname !== target.pathname || method !== 'GET') {
                return originalFetch(input, init);
              }
              const signal = (init && init.signal) || (req && req.signal) || undefined;
              let index = 0, reader = null, received = 0, partReceived = 0, cancelled = false;
              const stream = new ReadableStream({
                async pull(controller) {
                  if (cancelled) return;
                  try {
                    for (;;) {
                      if (!reader) {
                        if (index >= cfg.sizes.length) {
                          if (received !== cfg.size) throw new Error('Game package size mismatch.');
                          controller.close();
                          return;
                        }
                        const partUrl = new URL('part-' + String(index).padStart(4, '0'), partBase);
                        const response = await originalFetch(partUrl.href, {credentials: 'same-origin', signal});
                        if (!response.ok || !response.body) throw new Error('Game package part ' + (index+1) + ' failed: HTTP ' + response.status);
                        if (cancelled) { await response.body.cancel(); return; }
                        reader = response.body.getReader();
                        partReceived = 0;
                      }
                      const chunk = await reader.read();
                      if (cancelled) return;
                      if (chunk.done) {
                        reader.releaseLock(); reader = null;
                        if (partReceived !== cfg.sizes[index]) throw new Error('Game package part size mismatch: ' + (index+1));
                        index++;
                        continue;
                      }
                      partReceived += chunk.value.byteLength;
                      received += chunk.value.byteLength;
                      if (partReceived > cfg.sizes[index] || received > cfg.size) throw new Error('Game package contains unexpected bytes.');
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
              return Promise.resolve(new Response(stream, {
                status:200,
                headers:{'Content-Type':'application/octet-stream','Content-Length':String(cfg.size)}
              }));
            };
          })();
          """.replace('__CFG__', config)
          pattern = r"""<script\b[^>]*\bsrc\s*=\s*["'](?:\./)?index\.js(?:\?[^"']*)?["'][^>]*>"""
          match = re.search(pattern, html, re.I)
          assert match, 'Cannot find Godot index.js script in index.html'
          html = html[:match.start()] + '<script>\n' + js + '\n</script>\n' + html[match.start():]
          html_file.write_text(html,encoding='utf-8')
          files = [p for p in out.rglob('*') if p.is_file()]
          total = sum(p.stat().st_size for p in files)
          assert total < 1_000_000_000, 'Site exceeds 1 GB limit'
          assert all(p.stat().st_size < 100*1024*1024 for p in files), 'A published file exceeds 100 MiB'
          print(f'Verified {count} split parts: {size:,} bytes; published site: {total:,} bytes; no combined PCK')
          PY
      - uses: actions/upload-pages-artifact@v4
        with:
          path: _taixu_site
      - name: Publish game
        id: deployment
        uses: actions/deploy-pages@v4
'@
    $upgrade = $false
    if (Test-Path -LiteralPath $workflow) {
        $existing = ((Get-Content -LiteralPath $workflow -Raw) -replace "`r`n","`n").Trim()
        if ($existing -ne ($workflowText -replace "`r`n","`n").Trim()) {
            if ($existing.Contains('name: Taixu Pages') -and $existing.Contains('Assemble and verify exported game') -and $existing.Contains("with (out / 'index.pck').open('wb')")) {
                $upgrade = $true
            } else {
                throw 'A different taixu-pages.yml already exists. No files changed; ask before replacing it.'
            }
        }
    }
    Write-Host "Game PCK: $([Math]::Round($size/1MB,2)) MiB"
    Write-Host "The original will be MOVED to a backup folder outside the Git repository."
    Write-Host 'V2: Verified chunks will remain separate on Pages. Your browser will stream them. No game code or save data will be modified.'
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
    if ($upgrade) {
        Copy-Item -LiteralPath $workflow -Destination (Join-Path $backup 'taixu-pages-v1.yml')
    }
    if ($upgrade -or -not (Test-Path -LiteralPath $workflow)) {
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
    Write-Host 'Keep GitHub Settings -> Pages -> Source set to GitHub Actions.'
    Write-Host 'Next: GitHub Desktop -> Commit to main -> Push origin.'
    Write-Host 'If you see any file over 100 MiB in Changes, DO NOT COMMIT.'
    exit 0
} catch {
    Write-Host ''
    Write-Host "STOP: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Do not commit until the problem is resolved. Keep any PCK backup.'
    exit 1
}
