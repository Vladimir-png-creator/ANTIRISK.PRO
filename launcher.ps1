<#
  launcher.ps1 - веб-форма АНТИРИСК PRO: стартовая страница с поиском и отчёт.

  Почему TcpListener, а не HttpListener: на Windows без прав администратора
  HttpListener требует регистрации urlacl, а TcpListener на 127.0.0.1 работает
  из-под обычного пользователя.

  Маршруты:
    GET  /                - стартовая страница (поиск + расширенный поиск)
    GET/POST /check       - запуск проверки, редирект на /report?id=...
    GET  /report?id=<id>  - HTML-отчёт из памяти
    GET  /pdf?id=<id>     - PDF-отчёт (если есть браузер)
    GET  /logo.svg        - логотип
    GET  /favicon.ico     - заглушка
    GET  /exit            - остановка сервера
#>

[CmdletBinding()]
param(
    [int]$Port = 0,
    [int]$PortFrom = 8801,
    [int]$PortTo = 8820,
    [switch]$NoBrowser,
    [ValidateSet('demo', 'prod', 'off')][string]$FedresursMode = 'demo',
    [string]$OutDir = '',
    [switch]$Update,
    [string]$UpdateSource = '',
    [string]$UpdateUrl = 'https://api.github.com/repos/Vladimir-png-creator/ANTIRISK.PRO/releases/latest',
    [switch]$NoUpdateCheck
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. (Join-Path $root 'engine.ps1')
. (Join-Path $root 'report.ps1')
. (Join-Path $root 'pdf.ps1')

if (-not $OutDir) { $OutDir = Join-Path $root 'out' }
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

$script:Reports = @{}
$script:Counter = 0

$ScriptVersion = '4.8'

if ($Update) {
    # Автообновление на старте: сначала сетевой механизм (GitHub), локальная папка - запасной путь.
    $selfPath = $PSCommandPath
    if ([string]::IsNullOrEmpty($selfPath)) { $selfPath = (Join-Path $root 'launcher.ps1') }
    $updateFolder = $(if ([string]::IsNullOrEmpty($UpdateSource)) { Join-Path $root '_update' } else { $UpdateSource })
    $done = $false
    if (-not [string]::IsNullOrWhiteSpace($UpdateUrl)) {
        Write-Host ''
        Write-Host ('  Проверяю обновления (GitHub): ' + $UpdateUrl) -ForegroundColor DarkGray
        if (Invoke-GithubUpdate -Url $UpdateUrl) { $done = $true }
    }
    if (-not $done) {
        Write-Host ''
        Write-Host ('  Проверяю обновления в: ' + $updateFolder) -ForegroundColor DarkGray
        if (Invoke-LauncherUpdate -SelfPath $selfPath -Folder $updateFolder -CurrentVersion $ScriptVersion) { $done = $true }
    }
    if ($done) {
        Write-Host '  Перезапускаюсь...' -ForegroundColor Green
        if (Restart-Launcher -SelfPath $selfPath) { exit }
        Write-Host '  Не удалось перезапуститься - продолжаю работу.' -ForegroundColor Yellow
    }
}

# ─────────────────────────── обновление через GitHub Release ───────────────────────────

function Get-PowerShellExePath {
    if ($env:OS -eq 'Windows_NT') {
        $winPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if (Test-Path -LiteralPath $winPs) { return $winPs }
        return 'powershell.exe'
    }
    try { return (Get-Process -Id $PID).Path } catch { return 'pwsh' }
}

function Test-ScriptSyntax {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    try {
        $errs = $null; $tokens = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errs)
        return ($errs -eq $null -or $errs.Count -eq 0)
    } catch { return $false }
}

function Restart-Launcher {
    param([string]$SelfPath)
    if ([string]::IsNullOrEmpty($SelfPath)) { return $false }
    $exe = Get-PowerShellExePath
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $SelfPath + '"'))
    if ($Port -gt 0) { $argList += @('-Port', [string]$Port) }
    if ($NoBrowser) { $argList += '-NoBrowser' }
    try { Start-Process -FilePath $exe -ArgumentList $argList | Out-Null; return $true } catch { return $false }
}

function Get-GithubReleaseInfo {
    <# Опрашивает https://api.github.com/repos/.../releases/latest и возвращает
       { Ok, Version, Tag, Files, Error }.
       Version = tag_name без ведущей буквы 'v' (v4.4 -> 4.4).
       Files = список имён модулей, которые лежат в корне тега.
       Тихий вызов: сеть недоступна - Ok=false, программу не роняет. #>
    param([string]$Url)
    $out = [pscustomobject]@{ Ok = $false; Version = ''; Tag = ''; Files = @(); Error = 'не настроен' }
    if ([string]::IsNullOrWhiteSpace($Url)) { return $out }
    if (-not (Get-Command Invoke-HttpGet -ErrorAction SilentlyContinue)) { return $out }
    try {
        $r = Invoke-HttpGet -Url $Url -TimeoutSec 15
        if (-not $r.Ok) { $out.Error = $r.Error; return $out }
        $out.Ok = $true
        try { $j = $r.Content | ConvertFrom-Json } catch { $out.Ok = $false; $out.Error = 'некорректный JSON ответа GitHub'; return $out }
        $tag = [string]$j.tag_name
        if ([string]::IsNullOrWhiteSpace($tag)) {
            $out.Ok = $false; $out.Error = 'в ответе нет tag_name'; return $out
        }
        $out.Tag = $tag
        $ver = $tag
        if ($ver -match '^v(?<num>[0-9])') { $ver = $ver.Substring(1) }
        $out.Version = $ver
        $out.Files = @('launcher.ps1','check.ps1','core.ps1','engine.ps1','report.ps1','pdf.ps1','egrul.ps1','nalog.ps1','checko.ps1','fedresurs.ps1','fns_registry.ps1','sanctions.ps1','subject.ps1','bo.ps1','pdf_text.ps1','diagnose.ps1','favicon.png')
        $out.Error = ''
    } catch {
        $out.Ok = $false; $out.Error = $_.Exception.Message
    }
    return $out
}

function Test-RemoteUpdateAvailable {
    <# Только проверка: есть ли новая версия. Возвращает $true, если сервер новее. #>
    param([string]$Url)
    $info = Get-GithubReleaseInfo -Url $Url
    if (-not $info.Ok -or [string]::IsNullOrWhiteSpace($info.Version)) { return $false }
    $c = $null; $r = $null
    try { $c = [version]$ScriptVersion } catch { }
    try { $r = [version]$info.Version } catch { }
    return ($c -ne $null -and $r -ne $null -and $r -gt $c)
}

function Get-RawTagUrl {
    <# Собирает raw-URL файла по тегу: https://raw.githubusercontent.com/<repo>/<tag>/<file>.
       Извлекает 'repos/owner/repo' из API-URL релиза. #>
    param([string]$ApiUrl, [string]$Tag, [string]$FileName)
    $m = [regex]::Match($ApiUrl, 'repos/(?<repo>[^/]+/[^/]+)/')
    if (-not $m.Success) { return $null }
    return 'https://raw.githubusercontent.com/' + $m.Groups['repo'].Value + '/' + $Tag + '/' + $FileName
}

function Invoke-GithubUpdate {
    <# Сетевой механизм обновления через GitHub Release + git-тег, пофайлово.
       Версия берётся из tag_name релиза latest. Файлы качаются по raw-URL с тегом
       из корня репозитория, делаются резервные .bak и выкобываются рабочие версии.
       Каждый файл проверяется на синтаксис до замены. #>
    param([string]$Url)
    $info = Get-GithubReleaseInfo -Url $Url
    if (-not $info.Ok) {
        Write-Host ('  Не удалось получить релиз GitHub: ' + $info.Error) -ForegroundColor Yellow
        return $false
    }
    Write-Host ''
    Write-Host ('  Релиз: ' + $info.Tag + ' (версия ' + $info.Version + '), файлов: ' + $info.Files.Count) -ForegroundColor DarkGray

    $c = $null; $r = $null
    try { $c = [version]$ScriptVersion } catch { }
    try { $r = [version]$info.Version } catch { }
    if ($c -ne $null -and $r -ne $null -and $r -le $c) {
        Write-Host '  Версия актуальна, обновление не требуется.' -ForegroundColor Green
        return $false
    }

    if ($info.Files.Count -eq 0) {
        Write-Host '  В релизе нет списка файлов для обновления.' -ForegroundColor Yellow
        return $false
    }

    $downloaded = @(); $failed = @()
    foreach ($name in $info.Files) {
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        $target = Join-Path $root $name
        $remoteUrl = Get-RawTagUrl -ApiUrl $Url -Tag $info.Tag -FileName $name
        if ([string]::IsNullOrWhiteSpace($remoteUrl)) {
            Write-Host ('  Не удалось собрать URL для ' + $name) -ForegroundColor Yellow
            $failed += $name
            continue
        }
        Write-Host ('  Скачиваю: ' + $name) -ForegroundColor DarkGray
        # Бинарный файл (favicon.png): качаем как есть через curl, бинарник не текст,
        # проверка синтаксиса здесь неприменима — проверяем только PNG-сигнатуру.
        if ($name -eq 'favicon.png') {
            $curlPath = Get-CurlPath
            if (-not $curlPath) {
                Write-Host ('    не найден curl.exe - не качаю ' + $name) -ForegroundColor Red
                $failed += $name
                continue
            }
            $rqBin = Invoke-Curl -Url $remoteUrl -Binary -TimeoutSec 30
            if (-not $rqBin.Ok -or -not $rqBin.Bytes -or $rqBin.Bytes.Length -lt 8) {
                Write-Host ('    нет ответа: ' + $rqBin.Error) -ForegroundColor Red
                $failed += $name
                continue
            }
            $head = $rqBin.Bytes
            # PNG сигнатура: 89 50 4E 47 0D 0A 1A 0A
            if ($head[0] -ne 0x89 -or $head[1] -ne 0x50 -or $head[2] -ne 0x4E -or $head[3] -ne 0x47) {
                Write-Host ('    некорректный PNG - не ставлю.') -ForegroundColor Red
                $failed += $name
                continue
            }
            # резервная копия текущей версии (если файл есть)
            if (Test-Path -LiteralPath $target) {
                $backup = $target + '.bak'
                try { Copy-Item -LiteralPath $target -Destination $backup -Force -ErrorAction Stop }
                catch { Write-Host ('    не удалось сделать .bak: ' + $_.Exception.Message) -ForegroundColor Yellow }
            }
            try {
                [System.IO.File]::WriteAllBytes($target, $head)
                $downloaded += $name
            } catch {
                Write-Host ('    не удалось записать: ' + $_.Exception.Message) -ForegroundColor Red
                $failed += $name
            }
            continue
        }
        $rq = Invoke-HttpGet -Url $remoteUrl -TimeoutSec 30
        if (-not $rq.Ok) {
            Write-Host ('    нет ответа: ' + $rq.Error) -ForegroundColor Red
            $failed += $name
            continue
        }
        if (-not (Test-ScriptSyntax $rq.Content)) {
            Write-Host ('    не прошёл проверку синтаксиса - не ставлю.') -ForegroundColor Red
            $failed += $name
            continue
        }
        # резервная копия текущей версии (если файл есть)
        if (Test-Path -LiteralPath $target) {
            $backup = $target + '.bak'
            try { Copy-Item -LiteralPath $target -Destination $backup -Force -ErrorAction Stop }
            catch { Write-Host ('    не удалось сделать .bak: ' + $_.Exception.Message) -ForegroundColor Yellow }
        }
        try {
            [System.IO.File]::WriteAllText($target, $rq.Content, (New-Object System.Text.UTF8Encoding($true)))
            $downloaded += $name
        } catch {
            Write-Host ('    не удалось записать: ' + $_.Exception.Message) -ForegroundColor Red
            $failed += $name
        }
    }

    Write-Host ''
    if ($downloaded.Count -gt 0) {
        Write-Host ('  Обновлено файлов: ' + $downloaded.Count) -ForegroundColor Green
        Write-Host ('  Версия: ' + $ScriptVersion + ' -> ' + $info.Version) -ForegroundColor Green
        Write-Host '  Резервные копии (.bak) сохранены рядом с файлами.' -ForegroundColor DarkGray
    }
    if ($failed.Count -gt 0) {
        Write-Host ('  Не удалось обновить: ' + ($failed -join ', ')) -ForegroundColor Red
    }
    return ($downloaded.Count -gt 0 -and $failed.Count -eq 0)
}

function Invoke-LauncherUpdate {
    param([string]$SelfPath, [string]$Folder, [string]$CurrentVersion, [switch]$Silent)

    if ([string]::IsNullOrEmpty($SelfPath)) {
        if (-not $Silent) { Write-Host '  Не удалось определить свой файл.' -ForegroundColor Yellow }
        return $false
    }
    if (-not (Test-Path -LiteralPath $Folder)) {
        if (-not $Silent) { Write-Host ('  Папка обновлений не найдена: ' + $Folder) -ForegroundColor Yellow }
        return $false
    }
    $remoteFile = Join-Path $Folder 'launcher.ps1'
    if (-not (Test-Path -LiteralPath $remoteFile)) {
        if (-not $Silent) { Write-Host ('  В папке обновлений нет launcher.ps1') -ForegroundColor Yellow }
        return $false
    }

    $remoteText = $null
    try { $remoteText = [System.IO.File]::ReadAllText($remoteFile) } catch {
        if (-not $Silent) { Write-Host ('  Не удалось прочитать: ' + $_.Exception.Message) -ForegroundColor Yellow }
        return $false
    }
    $remoteVersion = Get-VersionFromText $remoteText
    if ([string]::IsNullOrEmpty($remoteVersion)) {
        if (-not $Silent) { Write-Host '  В новой версии нет строки с номером версии - пропускаю.' -ForegroundColor Yellow }
        return $false
    }

    $cur = $null; $rem = $null
    try { $cur = [version]$CurrentVersion } catch { }
    try { $rem = [version]$remoteVersion } catch { }
    if ($cur -ne $null -and $rem -ne $null -and $rem -le $cur) {
        if (-not $Silent) { Write-Host ('  Версия ' + $CurrentVersion + ' - последняя.') -ForegroundColor Green }
        return $false
    }
    if (-not (Test-ScriptSyntax $remoteText)) {
        if (-not $Silent) { Write-Host '  Новая версия не прошла проверку синтаксиса - не ставлю.' -ForegroundColor Red }
        return $false
    }

    $backup = $SelfPath + '.bak'
    try {
        Copy-Item -LiteralPath $SelfPath -Destination $backup -Force -ErrorAction Stop
        [System.IO.File]::WriteAllText($SelfPath, $remoteText, (New-Object System.Text.UTF8Encoding($true)))
    } catch {
        if (-not $Silent) { Write-Host ('  Не удалось записать: ' + $_.Exception.Message) -ForegroundColor Red }
        return $false
    }
    Write-Host ('  Обновлено: ' + $CurrentVersion + ' -> ' + $remoteVersion) -ForegroundColor Green
    return $true
}

function Get-VersionFromText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return $null }
    $m = [regex]::Match($Text, '\$ScriptVersion\s*=\s*[''"]?([0-9]+(?:\.[0-9]+)*)[''"]?')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

# ─────────────────────────── запуск сервера ───────────────────────────

function Start-Listener {
    param([int]$From, [int]$To, [int]$Exact)

    if ($Exact -gt 0) {
        $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Exact)
        $l.Start()
        return $l
    }
    for ($p = $From; $p -le $To; $p++) {
        try {
            $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $p)
            $l.Start()
            return $l
        } catch { continue }
    }
    throw "Не удалось занять ни один порт в диапазоне $From-$To"
}

$listener = Start-Listener -From $PortFrom -To $PortTo -Exact $Port
$actualPort = $listener.LocalEndpoint.Port
$baseUrl = "http://127.0.0.1:$actualPort/"

Write-Host ''
Write-Host '  АНТИРИСК PRO - веб-форма запущена' -ForegroundColor Cyan
Write-Host "  Адрес: $baseUrl" -ForegroundColor White
Write-Host '  Для остановки закройте это окно или нажмите Ctrl+C' -ForegroundColor Gray
Write-Host ''

if (-not $NoBrowser) {
    try { Start-Process $baseUrl | Out-Null } catch { Write-Host "  Откройте адрес вручную: $baseUrl" -ForegroundColor Yellow }
}

# ─────────────────────────── стартовая страница ───────────────────────────

function Get-StartPageHtml {
    return @'
<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<link rel="icon" href="/favicon.png" type="image/png">
<title>АНТИРИСК PRO — проверка юридических лиц и ИП</title>
<style>
:root{
  --brand-dark:#0F3460; --brand-accent:#2E86DE; --ink:#1A1A1A; --muted:#666666;
  --line:#E3E9EF; --line-soft:#EEF2F6; --bg:#0d2c46; --card:#FFFFFF;
  --ok:#1E8E4E; --warn:#C77700; --bad:#C62828; --blue:#2E86DE;
  --radius:12px;
  --font:'Segoe UI','Segoe UI Variable',Roboto,'Helvetica Neue',Arial,sans-serif;
}
*{box-sizing:border-box}
html,body{height:100%}
body{margin:0;background-color:var(--bg);
  background-image:
    radial-gradient(1100px 640px at 18% -10%, rgba(105,196,232,.55) 0%, rgba(105,196,232,0) 62%),
    radial-gradient(900px 560px at 88% 8%, rgba(88,176,220,.42) 0%, rgba(88,176,220,0) 60%),
    radial-gradient(1200px 700px at 60% 118%, rgba(9,41,68,.72) 0%, rgba(9,41,68,0) 66%),
    linear-gradient(172deg,#4CABDA 0%, #3E9CD2 20%, #2E82BC 46%, #1F6396 72%, #14527E 100%);
  background-attachment:fixed;
  color:var(--ink);font-family:var(--font);font-size:15px;line-height:1.5;-webkit-font-smoothing:antialiased}
.wrap{max-width:960px;margin:0 auto 60px;padding:0 20px}

/* ---------- шапка (по левому краю) ---------- */
.header{max-width:960px;margin:0 auto;padding:40px 20px 24px;text-align:left}
.logo{display:flex;align-items:center;gap:20px}
.logo .icon{width:104px;height:116px;display:block;flex:none}
.brand{display:flex;flex-direction:column;justify-content:center}
.title{color:#FFFFFF;font-family:var(--font);font-size:50px;font-weight:800;text-decoration:underline;letter-spacing:.5px;margin:0;line-height:1.05;text-shadow:0 2px 14px rgba(6,28,48,.35)}
.title .pro{color:#A8DBF4}
.subtitle{color:rgba(255,255,255,.92);font-family:Arial,'Helvetica Neue',sans-serif;font-size:14px;line-height:1.4;margin:8px 0 0;letter-spacing:.2px}
.subtitle .sub2{font-size:10px;display:block}

/* ---------- блок поиска (карточка до 600px) ---------- */
.search-block{max-width:600px;margin:0 auto 40px;padding:24px;background:var(--card);border-radius:var(--radius);box-shadow:0 4px 12px rgba(0,0,0,.08);border:1px solid #E6EBF1}
.section-title{font-size:18px;font-weight:700;color:var(--brand-dark);margin:0 0 4px}
.section-hint{font-size:13px;color:var(--muted);margin:0 0 20px}
.search-form{display:flex;flex-direction:column;gap:14px}
.input{width:100%;padding:12px 16px;border:1px solid var(--line);border-radius:8px;font-size:16px;font-family:inherit;color:var(--ink);background:var(--card);transition:.15s;box-sizing:border-box}
.input::placeholder{color:#9AA3AE}
.input:hover{border-color:#A7B4C2}
.input:focus{outline:none;border-color:var(--brand-accent);box-shadow:0 0 0 3px rgba(46,134,222,.16)}
.hint{font-size:12.5px;color:#B45309;font-weight:600;min-height:16px;transition:opacity .2s ease;opacity:0}
.hint.show{opacity:1}
.examples{display:flex;flex-wrap:wrap;gap:8px}
.example{background:#F5F7FA;border:1px solid var(--line);border-radius:999px;padding:5px 12px;font-size:13px;font-weight:600;color:var(--brand-dark);cursor:pointer;transition:background .16s,border-color .16s;font-family:inherit}
.example:hover{background:#EDF3FA;border-color:#C9DBEA}
.btn-row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.btn-primary{background:var(--brand-dark);color:#FFFFFF;padding:14px 26px;border-radius:8px;font-size:16px;font-family:inherit;font-weight:600;cursor:pointer;border:none;transition:.15s}
.btn-primary:hover{background:#14406e}
.btn-primary:active{transform:translateY(0)}
.btn-primary:disabled{background:#7d93af;cursor:default}
.btn-ghost{background:#fff;color:var(--brand-dark);border:1.5px solid rgba(46,134,222,.45);padding:12px 22px;border-radius:8px;font-size:14.5px;font-weight:700;cursor:pointer;font-family:inherit;transition:.15s}
.btn-ghost:hover{background:#F0F7FD;border-color:var(--brand-accent)}
.btn-ghost[aria-expanded="true"]{background:#EAF3F9;border-color:var(--brand-accent)}
.disclaimer{margin:20px 0 0;font-size:12px;color:#666666;line-height:1.5}
.disclaimer p{margin:4px 0}

/* ---------- расширенный поиск ---------- */
.panel{border-top:1px solid var(--line-soft);margin-top:2px;padding-top:16px;display:none}
.panel.open{display:block}
.panel-head{display:flex;align-items:center;justify-content:space-between;gap:10px;margin-bottom:12px}
.panel-head h2{margin:0;font-size:14px;font-weight:700;color:var(--brand-dark)}
.close{border:0;background:#EEF2F6;color:#5B6B7C;width:30px;height:30px;border-radius:8px;cursor:pointer;font-size:15px;display:grid;place-items:center}
.close:hover{background:#E1E7EE;color:var(--brand-dark)}
.panel-body{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px 14px}
.field{display:flex;flex-direction:column;gap:6px}
.field label{font-size:11px;font-weight:700;letter-spacing:.5px;text-transform:uppercase;color:#7A8A99}
.field input,.field select{font-family:inherit;font-size:13.5px;color:var(--ink);padding:10px 12px;border:1px solid var(--line);border-radius:8px;background:#FBFCFD;outline:0;width:100%;transition:border-color .16s,box-shadow .16s,background .16s;box-sizing:border-box}
.field input:focus,.field select:focus{border-color:var(--brand-accent);background:#fff;box-shadow:0 0 0 3px rgba(46,134,222,.14)}
.segmented{display:flex;border:1px solid var(--line);border-radius:8px;overflow:hidden;background:#FBFCFD}
.segmented button{flex:1;border:0;background:transparent;cursor:pointer;font-family:inherit;font-size:13px;font-weight:600;color:#5B6B7C;padding:10px 6px;transition:background .16s,color .16s}
.segmented button+button{border-left:1px solid var(--line)}
.segmented button[aria-pressed="true"]{background:var(--brand-dark);color:#fff}
.panel-foot{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap;padding:12px 0 0;margin-top:12px;border-top:1px solid var(--line-soft)}
.panel-foot .note{font-size:12px;color:var(--muted)}
.panel-foot .actions-row{display:flex;gap:8px}
.btn-sm{padding:9px 18px;font-size:13.5px;border-radius:8px;font-weight:700;cursor:pointer;font-family:inherit}
.btn-line{background:#fff;color:var(--brand-dark);border:1px solid rgba(46,134,222,.4)}
.btn-line:hover{border-color:var(--brand-accent);background:#F3F7FB}
.btn-navy{background:var(--brand-dark);color:#fff;border:none}
.btn-navy:hover{background:#14406e}

/* ---------- панель кнопок ---------- */
.actions-bar{max-width:600px;margin:0 auto 30px;display:flex;flex-direction:column;gap:10px}
.update-msg{color:rgba(255,255,255,.78);text-align:center;min-height:16px;font-size:13px}
.update-msg.warn{color:#FFD24A}
.update-msg.ok{color:#7FE08F}
.update-msg.err{color:#FF9B9B}
.update-confirm{display:flex;gap:8px;justify-content:center;align-items:center;flex-wrap:wrap}
.update-confirm .update-btn{padding:6px 14px;font-size:12px}
.action-row{display:flex;justify-content:center;gap:10px;flex-wrap:wrap}
.update-btn{background:#2F4360;color:#fff;border:1px solid rgba(255,255,255,.28);padding:10px 18px;font-size:12.5px;font-weight:700;letter-spacing:.04em;border-radius:10px;cursor:pointer;font-family:inherit;transition:.15s;white-space:nowrap;text-transform:uppercase}
.update-btn:hover{background:#3A5478;border-color:rgba(255,255,255,.45)}
.update-btn:disabled{opacity:.6;cursor:default}
.update-btn.shutdown-btn{background:#7A3131;border-color:#B46868}
.update-btn.shutdown-btn:hover{background:#8E3A3A}
.update-btn.up-yes{background:#1E6EA8;border-color:#2E86DE}
.update-btn.up-yes:hover{background:#26649A}

/* ---------- подвал ---------- */
.site-foot{max-width:960px;margin:0 auto;padding:0 20px 34px;text-align:center}
.site-foot .legal-link{font-size:13px;color:rgba(255,255,255,.85);text-decoration:none;border-bottom:1px solid rgba(255,255,255,.35);padding-bottom:1px;cursor:pointer}
.site-foot .legal-link:hover{color:#FFFFFF;border-bottom-color:#FFFFFF}
.site-foot .site-ver{display:block;margin-top:10px;font-size:12px;color:rgba(255,255,255,.55)}

/* ---------- прогресс ---------- */
.overlay{position:fixed;inset:0;background:rgba(9,32,53,.72);backdrop-filter:blur(3px);display:none;place-items:center;z-index:50}
.overlay.show{display:grid}
.spinner{width:46px;height:46px;border-radius:50%;border:3px solid rgba(255,255,255,.22);border-top-color:#fff;animation:spin 1s linear infinite;margin:0 auto 18px}
@keyframes spin{to{transform:rotate(360deg)}}
.progress{background:#fff;border-radius:16px;padding:30px 40px;text-align:center;max-width:420px;box-shadow:0 30px 70px -20px rgba(0,0,0,.5)}
.progress h3{margin:0 0 8px;font-size:17px;color:var(--brand-dark)}
.progress p{margin:0;font-size:13px;color:var(--muted);line-height:1.5}

@media(max-width:640px){
  .wrap{padding:0 14px}
  .header{padding:28px 14px 20px}
  .logo{gap:14px}
  .logo .icon{width:72px;height:82px}
  .title{font-size:36px}
  .subtitle{font-size:12px}
  .search-block{padding:18px}
  .panel-body{grid-template-columns:1fr 1fr}
}
@media(max-width:430px){
  .panel-body{grid-template-columns:1fr}
  .btn-row{flex-direction:column;align-items:stretch}
  .btn-primary,.btn-ghost{width:100%;text-align:center}
}
</style>
</head>
<body>

<header class="header">
  <div class="logo">
    <svg class="icon" width="104" height="116" viewBox="0 0 72 82" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
      <defs><linearGradient id="sg" x1="0" y1="0" x2="1" y2="1">
        <stop offset="0%" stop-color="#2E5C8A"/><stop offset="100%" stop-color="#1B3A5C"/>
      </linearGradient></defs>
      <path d="M36 2 L68 12 L68 42 C68 60 54 72 36 80 C18 72 4 60 4 42 L4 12 Z" fill="url(#sg)" stroke="#16304A" stroke-width="2"/>
      <path d="M36 8 L62 16 L62 42 C62 56 51 66 36 73 C21 66 10 56 10 42 L10 16 Z" fill="none" stroke="#7FA8CC" stroke-width="1.5" opacity="0.6"/>
      <path d="M22 40 L32 50 L50 30" fill="none" stroke="#FFFFFF" stroke-width="6" stroke-linecap="round" stroke-linejoin="round"/>
    </svg>
    <div class="brand">
      <h1 class="title">АНТИРИСК<span class="pro"> PRO</span></h1>
      <p class="subtitle"><span class="sub1">ПРОВЕРКА КОНТРАГЕНТА</span><br /><span class="sub2">ЮРИДИЧЕСКИЕ ЛИЦА И ИП</span></p>
    </div>
  </div>
</header>

<div class="wrap">
  <section class="search-block">
    <h2 class="section-title">Кого проверяем</h2>
    <p class="section-hint">Введите ОГРН, ИНН, ОКПО, название, ФИО или ОКВЭД — откроется подробный отчёт по автоматическим источникам.</p>
    <form id="searchForm" class="search-form" method="get" action="/check">
      <input id="q" name="q" type="text" class="input" autocomplete="off" spellcheck="false" placeholder="ОГРН, ИНН, название, ФИО или ОКВЭД">
      <p class="hint" id="hint" role="alert"></p>
      <div class="examples">
        <button class="example" type="button">3665824691</button>
        <button class="example" type="button">ООО Камышинка</button>
        <button class="example" type="button">10.39.1</button>
      </div>
      <div class="btn-row">
        <button class="btn-primary" type="submit" id="go">Проверить</button>
        <button class="btn-ghost" type="button" id="adv" aria-expanded="false">Расширенный поиск</button>
      </div>
      <div class="disclaimer">
        <p>Данные никуда не отправляются: сервер работает только на этом компьютере.</p>
        <p>Часть реестров закрыта капчей — по ним будет показан блок «требуется ручная проверка» со ссылками.</p>
      </div>
    </form>

    <div class="panel" id="panel">
      <div class="panel-head">
        <h2>Расширенный поиск</h2>
        <button class="close" type="button" id="closePanel" aria-label="Закрыть">✕</button>
      </div>
      <div class="panel-body">
        <div class="field">
          <label for="country">Страна</label>
          <select id="country" disabled>
            <option>Россия</option>
            <option>Беларусь — скоро</option>
            <option>Казахстан — скоро</option>
          </select>
        </div>
        <div class="field">
          <label>Тип контрагента</label>
          <div class="segmented" id="kindSeg" role="group">
            <button type="button" data-kind="Любой" aria-pressed="true">Все</button>
            <button type="button" data-kind="ЮЛ" aria-pressed="false">ЮЛ</button>
            <button type="button" data-kind="ИП" aria-pressed="false">ИП</button>
          </div>
        </div>
        <div class="field">
          <label for="region">Регион</label>
          <select id="region">
            <option>Любой регион</option>
            <option>г. Москва</option>
            <option>г. Санкт-Петербург</option>
            <option>Воронежская область</option>
            <option>Московская область</option>
            <option>Свердловская область</option>
            <option>Татарстан</option>
          </select>
        </div>
        <div class="field">
          <label for="okved">ОКВЭД</label>
          <input type="text" id="okved" placeholder="Например, 10.39.1">
        </div>
        <div class="field">
          <label for="okpo">ОКПО</label>
          <input type="text" id="okpo" placeholder="ОКПО организации">
        </div>
        <div class="field">
          <label for="name">Название</label>
          <input type="text" id="name" placeholder="Часть названия">
        </div>
        <div class="field">
          <label for="inn">ИНН</label>
          <input type="text" id="inn" placeholder="10 или 12 цифр">
        </div>
      </div>
      <div class="panel-foot">
        <div class="note">Заполните любое поле — остальные можно не трогать</div>
        <div class="actions-row">
          <button class="btn-sm btn-line" type="button" id="reset">Сбросить</button>
          <button class="btn-sm btn-navy" type="button" id="apply">Применить и найти</button>
        </div>
      </div>
    </div>
  </section>

  <div class="actions-bar">
    <span class="update-msg" id="updateMsg"></span>
    <span class="update-confirm" id="updateConfirm" style="display:none">
      <button type="button" class="update-btn up-yes" id="updateGo">Скачать сейчас</button>
      <button type="button" class="update-btn" id="updateLater">Позже</button>
    </span>
    <div class="action-row">
      <button type="button" class="update-btn" id="historyBtn">ИСТОРИЯ ПОИСКА</button>
      <button type="button" class="update-btn" id="updateBtn">ПРОВЕРКА ОБНОВЛЕНИЙ</button>
      <button type="button" class="update-btn shutdown-btn" id="shutdownBtn">ЗАВЕРШИТЬ РАБОТУ</button>
    </div>
  </div>
</div>

<footer class="site-foot">
  <a class="legal-link" href="/history">История поиска</a>
  <a class="legal-link" href="/legal">Правовая информация</a>
  <a class="legal-link" href="/about">Сведения о продукте</a>
  <span class="site-ver">__VERSION__</span>
</footer>

<div class="overlay" id="overlay">
  <div class="progress">
    <div class="spinner"></div>
    <h3>Проверяем контрагента</h3>
    <p>Опрашиваем ЕГРЮЛ, ФНС, ГИР БО и реестры.<br>Обычно это занимает 15–40 секунд.</p>
  </div>
</div>

<script>
(function(){
  var q = document.getElementById('q');
  var hint = document.getElementById('hint');
  var panel = document.getElementById('panel');
  var adv = document.getElementById('adv');
  var form = document.getElementById('searchForm');
  var overlay = document.getElementById('overlay');
  var kind = 'Любой';

  adv.addEventListener('click', function(){
    var open = panel.classList.toggle('open');
    adv.setAttribute('aria-expanded', open ? 'true' : 'false');
  });
  document.getElementById('closePanel').addEventListener('click', function(){
    panel.classList.remove('open'); adv.setAttribute('aria-expanded','false');
  });

  document.querySelectorAll('#kindSeg button').forEach(function(b){
    b.addEventListener('click', function(){
      document.querySelectorAll('#kindSeg button').forEach(function(x){ x.setAttribute('aria-pressed','false'); });
      b.setAttribute('aria-pressed','true');
      kind = b.getAttribute('data-kind');
    });
  });

  document.getElementById('reset').addEventListener('click', function(){
    ['okved','okpo','name','inn'].forEach(function(id){ document.getElementById(id).value = ''; });
    document.getElementById('region').selectedIndex = 0;
    document.querySelectorAll('#kindSeg button').forEach(function(b,i){ b.setAttribute('aria-pressed', i===0?'true':'false'); });
    kind = 'Любой';
  });

  function buildQuery(){
    var inn = document.getElementById('inn').value.trim();
    var okpo = document.getElementById('okpo').value.trim();
    var okved = document.getElementById('okved').value.trim();
    var name = document.getElementById('name').value.trim();
    // приоритет: ИНН -> ОКПО -> ОКВЭД -> название
    return inn || okpo || okved || name;
  }

  document.getElementById('apply').addEventListener('click', function(){
    var v = buildQuery();
    if (v.length < 3) { hint.textContent = 'Заполните хотя бы одно поле расширенного поиска.'; hint.classList.add('show'); return; }
    q.value = v;
    form.submit();
  });

  form.addEventListener('submit', function(e){
    var v = q.value.trim();
    if (v.length < 3) {
      e.preventDefault();
      hint.textContent = 'Введите ИНН, ОГРН или название компании — не менее 3 символов.';
      hint.classList.add('show');
      q.focus();
      return;
    }
    overlay.classList.add('show');
  });

  q.addEventListener('input', function(){ if (q.value.trim().length >= 3) hint.classList.remove('show'); });

  document.querySelectorAll('.example').forEach(function(ex){
    ex.addEventListener('click', function(){
      q.value = ex.textContent.trim();
      q.focus();
      hint.classList.remove('show');
    });
  });

  var historyBtn = document.getElementById('historyBtn');
  if (historyBtn) { historyBtn.addEventListener('click', function(){ location.href = '/history'; }); }

  var shutdownBtn = document.getElementById('shutdownBtn');
  if (shutdownBtn) {
    shutdownBtn.addEventListener('click', function(){
      if (!confirm('Завершить работу программы?')) { return; }
      shutdownBtn.disabled = true;
      shutdownBtn.textContent = 'Завершаю…';
      var f = document.createElement('form');
      f.method = 'POST'; f.action = '/shutdown'; f.style.display = 'none';
      document.body.appendChild(f); f.submit();
    });
  }

  // Кнопка «Проверка обновлений»: сначала только проверяем, затем спрашиваем — скачивать ли
  var updateBtn = document.getElementById('updateBtn');
  var updateMsg = document.getElementById('updateMsg');
  var updateConfirm = document.getElementById('updateConfirm');
  var updateGo = document.getElementById('updateGo');
  var updateLater = document.getElementById('updateLater');
  var pendingVersion = null;
  function applyUpdate(){
    updateConfirm.style.display = 'none';
    updateBtn.disabled = true;
    updateMsg.textContent = 'Доступна версия ' + pendingVersion + '. Скачиваю…';
    fetch('/update-apply', { method: 'POST' }).then(function(r){ return r.json(); }).then(function(a){
      if (a.ok) {
        updateMsg.textContent = 'Обновлено до ' + pendingVersion + '. Перезапускаю…';
        setTimeout(function(){ location.reload(); }, 2500);
      } else {
        updateMsg.textContent = a.error || 'Ошибка обновления.';
        updateBtn.disabled = false;
      }
    }).catch(function(){
      updateMsg.textContent = 'Сеть недоступна при скачивании обновления.';
      updateBtn.disabled = false;
    });
  }
  if (updateBtn) {
    updateBtn.addEventListener('click', function(){
      updateBtn.disabled = true;
      updateConfirm.style.display = 'none';
      updateMsg.textContent = 'Проверяю обновления…';
      fetch('/update-check', { method: 'POST' }).then(function(r){ return r.json(); }).then(function(j){
        if (j.ok && j.available) {
          pendingVersion = j.version;
          updateMsg.textContent = 'Доступна версия ' + j.version + '. Скачать сейчас?';
          updateConfirm.style.display = 'flex';
          updateBtn.disabled = false;
        } else {
          updateMsg.textContent = j.ok ? 'Версия актуальна (' + j.current + ').' : (j.error || 'Не удалось проверить.');
          updateBtn.disabled = false;
        }
      }).catch(function(){
        updateMsg.textContent = 'Сеть недоступна или сервер недоступен.';
        updateBtn.disabled = false;
      });
    });
    if (updateGo) { updateGo.addEventListener('click', applyUpdate); }
    if (updateLater) {
      updateLater.addEventListener('click', function(){
        updateConfirm.style.display = 'none';
        updateMsg.textContent = 'Новая версия ' + pendingVersion + ' доступна. Нажмите «Проверка обновлений», чтобы установить её позже.';
      });
    }
  }
})();
</script>
</body>
</html>
'@.Replace('__VERSION__', $ScriptVersion)
}


# ─────────────────────────── разбор запроса ───────────────────────────

function Read-HttpRequest {
    param([Net.Sockets.TcpClient]$Client)

    $stream = $Client.GetStream()
    $stream.ReadTimeout = 15000
    $buffer = New-Object byte[] 8192
    $sb = New-Object Text.StringBuilder

    while ($true) {
        $read = $stream.Read($buffer, 0, $buffer.Length)
        if ($read -le 0) { break }
        [void]$sb.Append([Text.Encoding]::UTF8.GetString($buffer, 0, $read))
        if ($sb.ToString() -match '\r\n\r\n') { break }
        if ($sb.Length -gt 65536) { break }
    }

    $raw = $sb.ToString()
    if (-not $raw) { return $null }

    $headerEnd = $raw.IndexOf("`r`n`r`n")
    $head = if ($headerEnd -ge 0) { $raw.Substring(0, $headerEnd) } else { $raw }
    $lines = $head -split "`r`n"
    if ($lines.Count -eq 0) { return $null }

    $requestLine = $lines[0]
    if ($requestLine -notmatch '^(GET|POST|HEAD)\s+(\S+)\s+HTTP') { return $null }
    $method = $Matches[1]
    $target = $Matches[2]

    $headers = @{}
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^([^:]+):\s*(.*)$') { $headers[$Matches[1].Trim().ToLower()] = $Matches[2].Trim() }
    }

    # тело
    $body = ''
    if ($headers.ContainsKey('content-length')) {
        $need = [int]$headers['content-length']
        $body = if ($headerEnd -ge 0) { $raw.Substring($headerEnd + 4) } else { '' }
        while ($body.Length -lt $need) {
            $read = $stream.Read($buffer, 0, $buffer.Length)
            if ($read -le 0) { break }
            $body += [Text.Encoding]::UTF8.GetString($buffer, 0, $read)
        }
    }

    # query string
    $path = $target
    $query = ''
    $qi = $target.IndexOf('?')
    if ($qi -ge 0) {
        $path = $target.Substring(0, $qi)
        $query = $target.Substring($qi + 1)
    }

    $params = @{}
    if ($query) {
        foreach ($pair in $query -split '&') {
            if (-not $pair) { continue }
            # ВАЖНО: -split '=', 2 в PowerShell понимает второй аргумент как
            # RegexOptions, а не как "максимум частей". Режем вручную.
            $eq = $pair.IndexOf('=')
            if ($eq -ge 0) {
                $k = [Uri]::UnescapeDataString($pair.Substring(0, $eq))
                # плюс в query string значит пробел; -replace выносим в
                # переменную, иначе PowerShell съедает запятую как лишний аргумент
                $rawVal = $pair.Substring($eq + 1)
                $rawVal = $rawVal -replace '\+', ' '
                $v = [Uri]::UnescapeDataString($rawVal)
            } else {
                $k = [Uri]::UnescapeDataString($pair)
                $v = ''
            }
            $params[$k] = $v
        }
    }

    return [pscustomobject]@{
        Method  = $method
        Path    = $path
        Query   = $params
        Headers = $headers
        Body    = $body
    }
}

function Send-Response {
    param(
        [Net.Sockets.TcpClient]$Client,
        [int]$Status = 200,
        [string]$ContentType = 'text/html; charset=utf-8',
        [byte[]]$Body = @(),
        [hashtable]$ExtraHeaders
    )

    $statusText = switch ($Status) {
        200 { 'OK' }
        302 { 'Found' }
        303 { 'See Other' }
        400 { 'Bad Request' }
        404 { 'Not Found' }
        500 { 'Internal Server Error' }
        default { 'OK' }
    }

    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("HTTP/1.1 $Status $statusText`r`n")
    [void]$sb.Append("Content-Type: $ContentType`r`n")
    [void]$sb.Append("Content-Length: $($Body.Length)`r`n")
    [void]$sb.Append("Cache-Control: no-store`r`n")
    [void]$sb.Append("Connection: close`r`n")
    if ($ExtraHeaders) {
        foreach ($k in $ExtraHeaders.Keys) { [void]$sb.Append("$k`: $($ExtraHeaders[$k])`r`n") }
    }
    [void]$sb.Append("`r`n")

    $headBytes = [Text.Encoding]::ASCII.GetBytes($sb.ToString())
    $stream = $Client.GetStream()
    $stream.Write($headBytes, 0, $headBytes.Length)
    if ($Body.Length -gt 0) { $stream.Write($Body, 0, $Body.Length) }
    $stream.Flush()
}

function Send-Html {
    param([Net.Sockets.TcpClient]$Client, [string]$Html, [int]$Status = 200)
    Send-Response -Client $Client -Status $Status -ContentType 'text/html; charset=utf-8' `
        -Body (ConvertTo-Utf8Bytes $Html)
}

function Send-Redirect {
    param([Net.Sockets.TcpClient]$Client, [string]$Location)
    Send-Response -Client $Client -Status 303 -ContentType 'text/html; charset=utf-8' `
        -Body (ConvertTo-Utf8Bytes "<html><body>Переход... <a href=`"$Location`">продолжить</a></body></html>") `
        -ExtraHeaders @{ Location = $Location }
}

# ─────────────────────────── страница ошибки и прогресса ───────────────────────────


function Get-ChoicePageHtml {
    param([object[]]$Candidates, [string]$Query)

    $safeQuery = Get-HtmlSafe $Query
    $rows = ''
    foreach ($c in $Candidates) {
        $name = Get-HtmlSafe $c.ShortName
        $full = Get-HtmlSafe $c.Name
        $inn = Get-HtmlSafe $c.Inn
        $ogrn = Get-HtmlSafe $c.Ogrn
        $region = Get-HtmlSafe $c.Region
        $regDate = if ($c.RegDate) { $c.RegDate } else { '' }
        $typeText = if ($c.Type -eq 'ip') { 'ИП' } else { 'ЮЛ' }
        $rows += @"
      <a class="row" href="/check?q=$inn">
        <div class="row-main">
          <div class="row-name">$name</div>
          <div class="row-full">$full</div>
        </div>
        <div class="row-meta">
          <span class="mtag">$typeText</span>
          <span>ИНН <b>$inn</b></span>
          <span>ОГРН $ogrn</span>
          <span>$region</span>
          <span>с $regDate</span>
        </div>
        <div class="arrow">→</div>
      </a>
"@
    }

    return @"
<!doctype html><html lang="ru"><head><meta charset="utf-8"><link rel="icon" href="/favicon.png" type="image/png"><title>АНТИРИСК PRO — выбор организации</title>
<style>
*{box-sizing:border-box}
body{margin:0;min-height:100vh;font-family:"Segoe UI",Tahoma,sans-serif;color:#16202B;
  background:linear-gradient(172deg,#4CABDA 0%,#2E82BC 46%,#14527E 100%);padding:36px 24px}
.wrap{max-width:820px;margin:0 auto}
h1{margin:0 0 6px;font-size:22px;color:#fff;font-weight:700}
.sub{margin:0 0 22px;font-size:13.5px;color:rgba(255,255,255,.82);line-height:1.6}
.sub b{color:#fff}
.card{background:#fff;border-radius:14px;overflow:hidden;box-shadow:0 30px 70px -20px rgba(0,0,0,.45)}
.row{display:flex;align-items:center;gap:16px;padding:15px 20px;text-decoration:none;color:inherit;
  border-bottom:1px solid #EFF3F7;transition:background .15s ease}
.row:last-child{border-bottom:0}
.row:hover{background:#F5FAFD}
.row-main{flex:1;min-width:0}
.row-name{font-size:15px;font-weight:700;color:#1B3A5C;margin-bottom:3px}
.row-full{font-size:11.5px;color:#8A98A6;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.row-meta{display:flex;align-items:center;gap:10px;flex-wrap:wrap;font-size:11.5px;color:#5E6E7E;flex:none;max-width:340px;justify-content:flex-end}
.row-meta b{color:#16202B}
.mtag{background:#E8F2F9;color:#256E9F;font-weight:700;padding:2px 7px;border-radius:999px;font-size:10.5px}
.arrow{color:#B3C0CC;font-size:18px;flex:none}
.note{background:rgba(255,255,255,.14);border:1px solid rgba(255,255,255,.24);border-radius:12px;
  padding:14px 18px;margin-bottom:18px;font-size:13px;color:#fff;line-height:1.6}
.note b{display:block;margin-bottom:4px}
.note.warn{background:rgba(255,236,179,.16);border-color:rgba(255,222,140,.45)}
.back{display:inline-block;margin-top:18px;padding:11px 24px;border-radius:9px;background:#fff;color:#1B3A5C;
  text-decoration:none;font-weight:700;font-size:13.5px}
@media(max-width:700px){.row{flex-wrap:wrap}.row-meta{justify-content:flex-start;max-width:none}.arrow{display:none}}
</style></head><body><div class="wrap">
<h1>Найдено несколько организаций</h1>
<p class="sub">По запросу <b>«$safeQuery»</b> в ЕГРЮЛ несколько компаний. Выберите нужную — проверю именно её.</p>
<div class="note"><b>Почему не выбрал сам</b>Поиск по названию возвращает до 20 похожих организаций, и точное совпадение может быть не первым. Ошибка здесь стоила бы проверки чужой компании.</div>
<div class="note warn"><b>Нужной компании нет в списке?</b>ЕГРЮЛ отдаёт по названию не больше 20 записей, даже если совпадений больше. Введите ИНН или ОГРН — так проверка всегда попадёт в нужную организацию и пройдёт быстрее.</div>
<div class="card">$rows</div>
<a class="back" href="/">← Вернуться к поиску</a>
</div></body></html>
"@
}

function Get-ErrorPageHtml {
    param([string]$Message, [string[]]$Details, [string]$Query, [string]$Back = '/')
    $safe = Get-HtmlSafe $Message

    $detailsHtml = ''
    if ($Details -and @($Details).Count -gt 0) {
        $items = (@($Details) | ForEach-Object { "<li>$(Get-HtmlSafe $_)</li>" }) -join ''
        $detailsHtml = "<div class=`"details`"><div class=`"dt`">Что ответили источники</div><ul>$items</ul></div>"
    }

    # подсказки под конкретную ситуацию
    $tips = @()
    if ($Message -match 'ничего не найдено|не найдена|не найден') {
        $tips += 'Проверьте ИНН: 10 цифр — юрлицо, 12 цифр — ИП. Опечатка в одной цифре даёт «не найдено».'
        $tips += 'Попробуйте поиск по названию — например, «Новый Мир» без кавычек и ОПФ.'
        $tips += 'Если компания зарегистрирована недавно, в ЕГРЮЛ она может появиться с задержкой до суток.'
    }
    if ($Message -match 'код 400|поисковый запрос') {
        $tips += 'Сервис ЕГРЮЛ не получил текст запроса. Проверьте, что установлен curl.exe (в Windows 10 он есть по пути C:\Windows\System32\curl.exe).'
        $tips += 'Запустите проверку ещё раз — программа повторит запрос через резервный канал.'
    }
    if ($Message -match 'код 5\d\d|недоступен|502|Timeout|таймаут') {
        $tips += 'Источник временно недоступен. Подождите минуту и повторите.'
        $tips += 'Проверьте, что компьютер имеет доступ в интернет и не блокирует сайты nalog.gov.ru.'
    }
    if (-not $tips) {
        $tips += 'Запустите проверку ещё раз. Если ошибка повторяется — посмотрите окно консоли, там подробный журнал.'
    }
    $tipsHtml = (@($tips) | ForEach-Object { "<li>$(Get-HtmlSafe $_)</li>" }) -join ''

    $queryLine = if ($Query) { "<div class=`"q`">Запрос: <b>$(Get-HtmlSafe $Query)</b></div>" } else { '' }

    return @"
<!doctype html><html lang="ru"><head><meta charset="utf-8"><link rel="icon" href="/favicon.png" type="image/png"><title>АНТИРИСК PRO — ошибка</title>
<style>
body{margin:0;min-height:100vh;display:grid;place-items:center;font-family:"Segoe UI",Tahoma,sans-serif;
  background:linear-gradient(172deg,#4CABDA 0%,#2E82BC 46%,#14527E 100%);color:#16202B;padding:32px}
.card{background:#fff;border-radius:16px;padding:34px 38px;max-width:640px;width:100%;box-shadow:0 30px 70px -20px rgba(0,0,0,.45)}
h1{margin:0 0 10px;font-size:21px;color:#1B3A5C}
.msg{margin:0 0 6px;font-size:14.5px;color:#5B6B7C;line-height:1.6}
.q{font-size:13px;color:#8A98A6;margin-bottom:18px}
.details{margin:18px 0;padding:13px 16px;background:#FCF6F5;border-left:3px solid #C8453B;border-radius:0 8px 8px 0}
.dt{font-size:13px;font-weight:700;color:#A9352C;margin-bottom:6px}
.details ul{margin:0;padding-left:18px;font-size:12.5px;color:#7A5B58;line-height:1.6}
h2{font-size:13px;font-weight:800;letter-spacing:.6px;text-transform:uppercase;color:#2E5C8A;margin:20px 0 8px}
ul.tips{margin:0 0 22px;padding-left:20px;font-size:13px;color:#5B6B7C;line-height:1.7}
ul.tips li{margin-bottom:6px}
a{display:inline-block;padding:12px 26px;border-radius:9px;background:#1B3A5C;color:#fff;text-decoration:none;font-weight:700;font-size:14px}
a:hover{background:#14375A}
</style></head><body><div class="card">
<h1>Не удалось выполнить проверку</h1>
<p class="msg">$safe</p>
$queryLine
$detailsHtml
<h2>Что можно сделать</h2>
<ul class="tips">$tipsHtml</ul>
<a href="$Back">Вернуться к поиску</a>
</div></body></html>
"@
}

# ─────────────────────────── страницы: правовая информация, сведения о продукте ───────────────────────────

function Get-LegalPageHtml {
    return @'
<!doctype html><html lang="ru"><head><meta charset="utf-8"><link rel="icon" href="/favicon.png" type="image/png"><title>АНТИРИСК PRO — правовая информация</title>
<style>
*{box-sizing:border-box}
body{margin:0;min-height:100vh;font-family:"Segoe UI",Tahoma,sans-serif;color:#16202B;
  background:linear-gradient(172deg,#4CABDA 0%,#2E82BC 46%,#14527E 100%);padding:40px 24px}
.wrap{max-width:820px;margin:0 auto;background:#fff;border-radius:16px;padding:36px 40px;box-shadow:0 30px 70px -20px rgba(0,0,0,.45)}
h2{margin:0 0 6px;font-size:21px;color:#1B3A5C}
.sub{margin:0 0 22px;font-size:13px;color:#5B6B7C}
.legal p{margin:0 0 14px;font-size:14px;line-height:1.7;color:#333}
.legal p:last-child{margin-bottom:0}
.back{display:inline-block;margin-top:24px;padding:11px 24px;border-radius:9px;background:#1B3A5C;color:#fff;text-decoration:none;font-weight:700;font-size:13.5px}
.back:hover{background:#14375A}
</style></head><body><div class="wrap">
<h2>Правовая информация</h2>
<p class="sub">Условия использования программы «АНТИРИСК PRO»</p>
<div class="legal">
<p>Исключительное право на программу «АНТИРИСК PRO» принадлежит Рождественскому Владимиру Анатольевичу.</p>
<p>Уведомление относится к программе «АНТИРИСК PRO», её собственному исходному коду и документации.</p>
<p>Без письменного разрешения правообладателя не допускаются копирование, изменение, распространение программы, передача её копий третьим лицам и развёртывание самостоятельных экземпляров, за исключением случаев, предусмотренных законом.</p>
<p>Обычная работа через предоставленный веб-интерфейс, включая необходимую для неё загрузку файлов браузером, а также сохранение и использование сформированных отчётов разрешены в пределах предоставленного доступа. Доступ к сервису не означает передачу исключительного права на программу.</p>
<p>Отдельное соглашение с правообладателем может разрешать дополнительные способы использования. Права, предоставленные законом и не допускающие ограничения договором, сохраняются.</p>
<p>Сторонние библиотеки, шрифты, модели и другие компоненты сохраняют собственные лицензии и указания правообладателей. Настоящее уведомление их не изменяет и не устанавливает исключительных прав на сведения государственных реестров и данные пользователей.</p>
<p>Проверки и использование полученных сведений допускаются только при наличии законных оснований.</p>
</div>
<a class="back" href="/">На главную</a>
</div></body></html>
'@
}

function Get-AboutPageHtml {
    $ver = 'v ' + $ScriptVersion
    return @'
<!doctype html><html lang="ru"><head><meta charset="utf-8"><link rel="icon" href="/favicon.png" type="image/png"><title>АНТИРИСК PRO — сведения о продукте</title>
<style>
*{box-sizing:border-box}
body{margin:0;min-height:100vh;font-family:"Segoe UI",Tahoma,sans-serif;color:#16202B;
  background:linear-gradient(172deg,#4CABDA 0%,#2E82BC 46%,#14527E 100%);padding:40px 24px}
.wrap{max-width:820px;margin:0 auto;background:#fff;border-radius:16px;padding:36px 40px;box-shadow:0 30px 70px -20px rgba(0,0,0,.45)}
h2{margin:0 0 6px;font-size:21px;color:#1B3A5C}
.about-ver{font-size:15px;font-weight:800;color:#2E5C8A;margin:18px 0 4px;letter-spacing:.4px}
.about-ver-sub{font-size:12.5px;color:#7A8A99;margin-bottom:18px}
.legal p{margin:0 0 14px;font-size:14px;line-height:1.7;color:#333}
.legal p:last-child{margin-bottom:0}
h3{padding-top:20px;margin:0 0 8px;font-size:15px;color:#1B3A5C;border-top:1px solid #EEF2F6}
.back{display:inline-block;margin-top:24px;padding:11px 24px;border-radius:9px;background:#1B3A5C;color:#fff;text-decoration:none;font-weight:700;font-size:13.5px}
.back:hover{background:#14375A}
.diag{display:inline-block;margin-top:6px;padding:10px 22px;border-radius:9px;background:#fff;color:#1B3A5C;border:1.5px solid #C2DBEF;text-decoration:none;font-weight:700;font-size:13.5px}
.diag:hover{background:#F3F7FB}
.foot{margin-top:16px;font-size:12px;color:#8A98A6;line-height:1.6}
</style></head><body><div class="wrap">
<h2>Сведения о продукте</h2>
<p class="legal">АНТИРИСК PRO — проверка юридических лиц и индивидуальных предпринимателей по публичным российским реестрам: ЕГРЮЛ / ЕГРИП, ФНС, ГИР БО, ФССП, ЕФРСБ, Росфинмониторинг и другие источники. Итог проверки сводится в риск-оценку и отчёт.</p>
<p class="legal">Всё выполняется локально на этом компьютере. Данные никуда не отправляются: сервер слушает только адрес 127.0.0.1.</p>
<div class="about-ver">АНТИРИСК PRO</div>
<div class="about-ver-sub">__VERSION__</div>

<h3>Поддержка</h3>
<p class="legal">Если возникла ошибка, скачайте диагностику и передайте файл разработчику.</p>
<p><a class="diag" href="/diagnostic">Скачать диагностику &#8595;</a></p>
<p class="foot">Диагностика собирает сведения об окружении и открытых данных, без паролей и содержимого отчётов.</p>

<a class="back" href="/">На главную</a>
</div></body></html>
'@.Replace('__VERSION__', $ver)
}

# ─────────────────────────── страница истории поиска ───────────────────────────

function Get-HistoryPageHtml {
    <# Список веб-отчётов из out\ (report_*.html), последние 14 дней. #>
    $cutoff = (Get-Date).AddDays(-14)
    $rows = @()
    if (Test-Path -LiteralPath $OutDir) {
        $files = Get-ChildItem -LiteralPath $OutDir -Filter 'report_*.html' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -ge $cutoff } |
            Sort-Object LastWriteTime -Descending
        foreach ($f in $files) {
            $rows += [pscustomobject]@{
                Stamp = $f.LastWriteTime
                Name  = $f.Name
            }
        }
    }

    $trHtml = ''
    if ($rows.Count -eq 0) {
        $trHtml = '<tr><td colspan="3" class="hist-empty">Отчётов за последние 14 дней нет.</td></tr>'
    } else {
        foreach ($row in $rows) {
            $stamp = $row.Stamp.ToString('dd.MM.yyyy HH:mm')
            $enc = [uri]::EscapeDataString($row.Name)
            $trHtml += @'
<tr data-name="__NAME__">
  <td class="hist-date">__STAMP__</td>
  <td class="hist-fio">__NAME__</td>
  <td class="hist-act"><a class="btn small" href="/report?file=__ENC__">Открыть</a></td>
</tr>
'@.Replace('__NAME__', (Get-HtmlSafe [System.IO.Path]::GetFileNameWithoutExtension($row.Name))).Replace('__STAMP__', (Get-HtmlSafe $stamp)).Replace('__ENC__', $enc)
        }
    }

    return @'
<!doctype html><html lang="ru"><head><meta charset="utf-8"><link rel="icon" href="/favicon.png" type="image/png"><title>АНТИРИСК PRO — история поиска</title>
<style>
*{box-sizing:border-box}
body{margin:0;min-height:100vh;font-family:"Segoe UI",Tahoma,sans-serif;color:#16202B;
  background:linear-gradient(172deg,#4CABDA 0%,#2E82BC 46%,#14527E 100%);padding:40px 24px}
.wrap{max-width:860px;margin:0 auto;background:#fff;border-radius:16px;padding:32px 36px;box-shadow:0 30px 70px -20px rgba(0,0,0,.45)}
h2{margin:0 0 6px;font-size:21px;color:#1B3A5C}
.sub{margin:0 0 6px;font-size:13px;color:#5B6B7C}
.search{margin:14px 0 16px;padding:11px 14px;border:1px solid #DCE3EB;border-radius:9px;font-family:inherit;font-size:14px;width:100%;outline:0}
.search:focus{border-color:#2E7FB8;box-shadow:0 0 0 3px rgba(46,127,184,.14)}
table{width:100%;border-collapse:collapse;font-size:14px}
th{text-align:left;font-size:11.5px;font-weight:700;letter-spacing:.5px;text-transform:uppercase;color:#7A8A99;padding:8px 10px;border-bottom:1px solid #EDF1F6}
td{padding:11px 10px;border-bottom:1px solid #F0F3F7;vertical-align:middle}
tr:last-child td{border-bottom:0}
.hist-date{white-space:nowrap;color:#5B6B7C}
.hist-fio{color:#16202B}
.hist-empty{text-align:center;color:#8A98A6;padding:26px 10px}
.hist-act{width:110px}
a.btn{display:inline-block;padding:8px 18px;border-radius:8px;background:#1B3A5C;color:#fff;text-decoration:none;font-weight:700;font-size:13px;white-space:nowrap}
a.btn:hover{background:#14375A}
.back{display:inline-block;margin-top:24px;padding:11px 24px;border-radius:9px;background:#1B3A5C;color:#fff;text-decoration:none;font-weight:700;font-size:13.5px}
.back:hover{background:#14375A}
</style></head><body><div class="wrap">
<h2>История поиска</h2>
<p class="sub">Сохранённые отчёты за последние 14 дней. Нажмите «Открыть», чтобы посмотреть отчёт.</p>
<input type="text" id="histSearch" class="search" autocomplete="off" placeholder="Поиск по ИНН или названию…">
<table class="hist-table">
<thead><tr><th>Дата и время</th><th>ИНН / организация</th><th style="width:110px"></th></tr></thead>
<tbody>
__ROWS__
</tbody>
</table>
<a class="back" href="/">На главную</a>
</div>
<script>
(function(){
  var inp=document.getElementById('histSearch');
  if(!inp){return;}
  var rows=document.querySelectorAll('.hist-table tbody tr');
  inp.addEventListener('input',function(){
    var q=inp.value.trim().toLowerCase();
    for(var i=0;i<rows.length;i++){
      var name=(rows[i].getAttribute('data-name')||'').toLowerCase();
      rows[i].style.display=(q==='' || name.indexOf(q)!==-1)?'':'none';
    }
  });
})();
</script>
</body></html>
'@.Replace('__ROWS__', $trHtml)
}

# ─────────────────────────── обработка запросов ───────────────────────────

function Invoke-CheckRequest {
    param([string]$Query, [string]$Kind)

    $script:Counter++
    $id = 'r' + $script:Counter + '_' + [guid]::NewGuid().ToString('N').Substring(0, 6)

    $d = Invoke-ContractorCheck -Query $Query -Kind $Kind -FedresursMode $FedresursMode

    # Поиск по названию может дать несколько организаций. Показываем выбор,
    # а не проверяем «первую похожую».
    if ($d -and $d.Subject -and $d.Subject.Ambiguous -gt 1 -and @($d.Subject.Candidates).Count -gt 1) {
        $script:Reports[$id] = [pscustomobject]@{
            Choice     = @($d.Subject.Candidates)
            Query      = $Query
            Created    = Get-Date
            Error      = ''
        }
        return $id
    }

    if (-not $d -or $d.Error -or -not $d.Subject.Inn) {
        $msg = if ($d -and $d.Error) { $d.Error }
               elseif ($d -and $d.Subject -and $d.Subject.Error) { $d.Subject.Error }
               else { 'Организация не найдена. Проверьте ИНН, ОГРН или название.' }

        # показываем человеку не только "не найдено", но и что именно сломалось:
        # иначе ошибка сети выглядит как "такой компании нет"
        $log = @()
        if ($d) { $log = @(Get-CheckLog) }
        $problems = @($log | Where-Object { $_.Level -eq 'error' -or $_.Level -eq 'warn' } |
                ForEach-Object { "$($_.Stage): $($_.Message)" } | Select-Object -Unique)

        $script:Reports[$id] = [pscustomobject]@{
            Error    = $msg
            Details  = $problems
            Query    = $Query
            Created  = Get-Date
        }
        return $id
    }

    $reportNumber = 'AP-' + (Get-Date -Format 'yyyyMMdd') + '-' + $script:Counter.ToString('0000')
    # ReportId включает в отчёт кнопки "Скачать PDF" и "Новая проверка":
    # они ведут на маршруты /pdf?id=... и /, которые есть только в веб-форме
    $html = Build-ReportHtml -Data $d -ReportNumber $reportNumber -ReportId $id

    # сохраняем копию в out
    try {
        $safeName = ($d.Subject.Inn + '_' + ($d.Subject.ShortName -replace '[^\w\-]', '_'))
        $file = Join-Path $OutDir ("report_$safeName.html")
        [IO.File]::WriteAllText($file, $html, (New-Object Text.UTF8Encoding($false)))
    } catch { }

    # Автоочистка отчётов старше 14 дней
    try {
        $cutoff = (Get-Date).AddDays(-14)
        Get-ChildItem -LiteralPath $OutDir -Filter 'report_*.html' -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $cutoff } |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Get-ChildItem -LiteralPath $OutDir -Filter 'report_*.pdf' -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $cutoff } |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Get-ChildItem -LiteralPath $OutDir -Filter 'ANTIRISK_*.pdf' -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $cutoff } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    } catch { }

    $script:Reports[$id] = [pscustomobject]@{
        Html    = $html
        Data    = $d
        Number  = $reportNumber
        Created = Get-Date
        Error   = ''
        PdfPath = $null
    }
    return $id
}

# ─────────────────────────── основной цикл ───────────────────────────

try {
    while ($true) {
        $client = $listener.AcceptTcpClient()
        try {
            $req = Read-HttpRequest -Client $client
            if (-not $req) { continue }

            switch -Regex ($req.Path) {

                '^/$' {
                    Send-Html -Client $client -Html (Get-StartPageHtml)
                }

                '^/check$' {
                    # Принимаем и GET (?q=...), и POST (тело application/x-www-form-urlencoded).
                    # Форма шлёт GET; поддержка POST оставлена, чтобы обещание в шапке
                    # файла не вводило в заблуждение и смена формы на POST не ломала путь.
                    $q = if ($req.Query.ContainsKey('q')) { $req.Query['q'] } else { '' }
                    $kind = if ($req.Query.ContainsKey('kind')) { $req.Query['kind'] } else { 'Любой' }
                    if (-not $q -and $req.Method -eq 'POST' -and $req.Body) {
                        # парсим q=...&kind=... из тела
                        foreach ($pair in ($req.Body -split '&')) {
                            $eq = $pair.IndexOf('=')
                            if ($eq -lt 0) { continue }
                            $k = [Uri]::UnescapeDataString($pair.Substring(0, $eq))
                            $v = [Uri]::UnescapeDataString(($pair.Substring($eq + 1) -replace '\+', ' '))
                            if ($k -eq 'q' -and -not $q) { $q = $v }
                            elseif ($k -eq 'kind' -and $kind -eq 'Любой') { $kind = $v }
                        }
                    }
                    if (-not $kind) { $kind = 'Любой' }
                    if (-not $q -or $q.Trim().Length -lt 3) {
                        Send-Html -Client $client -Html (Get-ErrorPageHtml -Message 'Запрос слишком короткий: нужно минимум 3 символа.')
                        break
                    }
                    $id = Invoke-CheckRequest -Query $q.Trim() -Kind $kind
                    Send-Redirect -Client $client -Location "/report?id=$id"
                }

                '^/report$' {
                    $id = if ($req.Query.ContainsKey('id')) { $req.Query['id'] } else { '' }
                    $download = if ($req.Query.ContainsKey('download')) { $req.Query['download'] } else { '' }
                    $rep = $script:Reports[$id]
                    if (-not $rep -and $req.Query.ContainsKey('file')) {
                        # Открытие сохранённого отчёта из истории (out/report_*.html)
                        $reffile = $req.Query['file']
                        $cand = Join-Path $OutDir ([System.IO.Path]::GetFileName($reffile))
                        if (Test-Path -LiteralPath $cand) {
                            if ($download -eq '1') {
                                # Скачать PDF отчёта из истории — имя по названию юрлица/ИП и дате отчёта
                                $histHtml = [System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($cand))
                                $histDate = (Get-Item -LiteralPath $cand).LastWriteTime
                                $pdfName = Get-ReportPdfNameFromHtml -Html $histHtml -Date $histDate
                                if (-not $pdfName) { $pdfName = 'report.pdf' }
                                $pdfPath = Join-Path $OutDir $pdfName
                                if (-not (Test-Path -LiteralPath $pdfPath)) {
                                    $ok = Save-HtmlToPdf -HtmlPath $cand -PdfPath $pdfPath -TimeoutSec 60
                                    if (-not $ok) {
                                        Send-Html -Client $client -Html (Get-ErrorPageHtml -Message 'PDF не создан: нужен Microsoft Edge или Google Chrome.')
                                        break
                                    }
                                }
                                $bytes = [System.IO.File]::ReadAllBytes($pdfPath)
                                Send-Response -Client $client -ContentType 'application/pdf' -Body $bytes `
                                    -ExtraHeaders @{ 'Content-Disposition' = ('attachment; filename*=UTF-8''''{0}' -f [uri]::EscapeDataString($pdfName)) }
                                break
                            }
                            # Открытие из истории: вставляем панель действий перед </body>, не меняя файл.
                            # Убираем верхние кнопки «Скачать PDF»/«Новая проверка» (блок .actions), чтобы
                            # не дублировать нижнюю панель действий.
                            $bytes = [System.IO.File]::ReadAllBytes($cand)
                            $html = [System.Text.Encoding]::UTF8.GetString($bytes)
                            $html = [regex]::Replace($html, '(?is)<div class="actions".*?</div>', '')
                            if ($html -match '(?i)</body>') {
                                $s0 = 'display:inline-block;background:#1B3A5C;color:#fff;text-decoration:none;padding:12px 24px;border-radius:9px;font-size:15px;font-weight:600;font-family:Segoe UI,Arial,sans-serif;margin:6px'
                                $s1 = 'display:inline-block;background:#fff;color:#1B3A5C;border:1.5px solid #C2DBEF;text-decoration:none;padding:12px 24px;border-radius:9px;font-size:15px;font-weight:600;font-family:Segoe UI,Arial,sans-serif;margin:6px'
                                $efname = [uri]::EscapeDataString([System.IO.Path]::GetFileName($cand))
                                $panel = '<div style="max-width:720px;margin:28px auto 64px;padding:20px;background:#fff;border:1px solid #E6EBF1;border-radius:12px;text-align:center;box-shadow:0 2px 8px rgba(0,0,0,.06)">'
                                $panel += '<a href="/" style="' + $s1 + '">На главную</a>'
                                $panel += '<a href="/" style="' + $s0 + '">Проверить заново</a>'
                                $panel += '<a href="/report?file=' + $efname + '&amp;download=1" style="' + $s1 + '">Скачать PDF</a>'
                                $panel += '<p style="font-size:12px;color:#666;margin:10px 0 0">Информация могла измениться. «Проверить заново» — актуальная проверка.</p>'
                                $panel += '</div>'
                                $html = $html -replace '(?i)</body>', ($panel + '</body>')
                                $bytes = [System.Text.Encoding]::UTF8.GetBytes($html)
                            }
                            Send-Response -Client $client -ContentType 'text/html; charset=utf-8' -Body $bytes
                            break
                        }
                    }
                    if (-not $rep) {
                        Send-Html -Client $client -Html (Get-ErrorPageHtml -Message 'Отчёт не найден или устарел — сервер был перезапущен. Запустите проверку заново.') -Status 404
                    } elseif ($rep.Choice) {
                        Send-Html -Client $client -Html (Get-ChoicePageHtml -Candidates $rep.Choice -Query $rep.Query)
                    } elseif ($rep.Error) {
                        Send-Html -Client $client -Html (Get-ErrorPageHtml -Message $rep.Error -Details $rep.Details -Query $rep.Query)
                    } else {
                        Send-Html -Client $client -Html $rep.Html
                    }
                }

                '^/pdf$' {
                    $id = if ($req.Query.ContainsKey('id')) { $req.Query['id'] } else { '' }
                    $rep = $script:Reports[$id]
                    if (-not $rep -or $rep.Error) {
                        Send-Html -Client $client -Html (Get-ErrorPageHtml -Message 'Отчёт не найден.') -Status 404
                        break
                    }
                    $pdfName = if ($rep.Data) { Get-ReportPdfName -Data $rep.Data } elseif ($rep.Html) { Get-ReportPdfNameFromHtml -Html $rep.Html } else { 'report.pdf' }
                    $pdfFile = Join-Path $OutDir $pdfName
                    if (-not $rep.PdfPath -or -not (Test-Path $rep.PdfPath)) {
                        $htmlFile = Join-Path $OutDir ("tmp_$id.html")
                        [IO.File]::WriteAllText($htmlFile, $rep.Html, (New-Object Text.UTF8Encoding($false)))
                        $ok = Save-HtmlToPdf -HtmlPath $htmlFile -PdfPath $pdfFile
                        Remove-Item -LiteralPath $htmlFile -Force -ErrorAction SilentlyContinue
                        if (-not $ok) {
                            Send-Html -Client $client -Html (Get-ErrorPageHtml -Message 'PDF не создан: нужен Microsoft Edge или Google Chrome.')
                            break
                        }
                        $rep.PdfPath = $pdfFile
                    }
                    $bytes = [IO.File]::ReadAllBytes($rep.PdfPath)
                    Send-Response -Client $client -ContentType 'application/pdf' -Body $bytes `
                        -ExtraHeaders @{ 'Content-Disposition' = ('attachment; filename*=UTF-8''''{0}' -f [uri]::EscapeDataString($pdfName)) }
                }

                '^/legal$' {
                    Send-Html -Client $client -Html (Get-LegalPageHtml)
                }

                '^/history$' {
                    Send-Html -Client $client -Html (Get-HistoryPageHtml)
                }

                '^/about$' {
                    Send-Html -Client $client -Html (Get-AboutPageHtml)
                }

                '^/diagnostic$' {
                    # Скачивание диагностики: запускаем diagnose.ps1 -Web, читаем путь к файлу
                    $diagPath = Join-Path $root 'diagnose.ps1'
                    $diagFile = ''
                    if (Test-Path -LiteralPath $diagPath) {
                        try {
                            $li = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $diagPath -Web 2>&1)
                            for ($idx = $li.Count - 1; $idx -ge 0; $idx--) {
                                $cand = ([string]$li[$idx]).Trim()
                                if ($cand -ne '' -and $cand -notlike '$*' -and $cand -notlike '*Ошиб*') { $diagFile = $cand; break }
                            }
                        } catch {
                            $diagFile = ''
                        }
                    }
                    $bytes = $null
                    if (-not [string]::IsNullOrEmpty($diagFile) -and (Test-Path -LiteralPath $diagFile)) {
                        try { $bytes = [System.IO.File]::ReadAllBytes($diagFile) } catch { $bytes = $null }
                        try { Remove-Item -LiteralPath $diagFile -Force -ErrorAction SilentlyContinue } catch { }
                    }
                    if ($null -eq $bytes) {
                        $errText = 'Не удалось собрать диагностику. Запустите diagnose.bat в папке программы и передайте вывод разработчику.'
                        $bytes = [System.Text.Encoding]::UTF8.GetBytes($errText)
                    }
                    $fname = 'ДИАГНОСТИКА_' + (Get-Date).ToString('yyyyMMdd-HHmmss') + '.txt'
                    $cd = 'attachment; filename*=UTF-8''''' + [uri]::EscapeDataString($fname) + ''''
                    Send-Response -Client $client -ContentType 'text/plain' -Body $bytes `
                        -ExtraHeaders @{ 'Content-Disposition' = $cd }
                }

                '^/favicon\.(png|ico)$' {
                    $icoPath = Join-Path $root 'favicon.png'
                    if (Test-Path -LiteralPath $icoPath) {
                        $icoBytes = [System.IO.File]::ReadAllBytes($icoPath)
                        Send-Response -Client $client -ContentType 'image/png' -Body $icoBytes
                    } else {
                        Send-Response -Client $client -Status 204 -ContentType 'image/png' -Body ([byte[]]@())
                    }
                }

                '^/exit$' {
                    Send-Html -Client $client -Html '<html><body style="font-family:sans-serif;padding:40px">Сервер остановлен. Окно можно закрыть.</body></html>'
                    $listener.Stop()
                    return
                }

                '^/update-check$' {
                    # POST: только проверка наличия новой версии на GitHub.
                    $avail = $false; $ver = ''; $err = ''
                    try {
                        $info = Get-GithubReleaseInfo -Url $UpdateUrl
                        if ($info.Ok -and -not [string]::IsNullOrWhiteSpace($info.Version)) {
                            $c = $null; $r = $null
                            try { $c = [version]$ScriptVersion } catch { }
                            try { $r = [version]$info.Version } catch { }
                            if ($c -ne $null -and $r -ne $null -and $r -gt $c) {
                                $avail = $true; $ver = $info.Version
                            }
                        } elseif (-not $info.Ok) { $err = $info.Error }
                    } catch { $err = $_.Exception.Message }
                    $j = @{ ok = $true; available = $avail; current = $ScriptVersion } 
                    if ($ver) { $j.version = $ver }
                    if ($err) { $j.ok = $false; $j.available = $false; $j.error = $err }
                    Send-Html -Client $client -Html (($j | ConvertTo-Json -Compress))
                }

                '^/update-apply$' {
                    # POST: скачивание и применение обновления, затем перезапуск.
                    $err = ''
                    $ok = $false
                    try {
                        $ok = Invoke-GithubUpdate -Url $UpdateUrl
                    } catch { $err = $_.Exception.Message }
                    $j = @{ ok = $ok }
                    if (-not $ok) { if (-not $err) { $err = 'Не удалось обновить программу.' }; $j.error = $err }
                    Send-Html -Client $client -Html (($j | ConvertTo-Json -Compress))
                }

                '^/shutdown$' {
                    $shutHtml = @'
<!doctype html><html lang="ru"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<link rel="icon" href="/favicon.png" type="image/png">
<title>АНТИРИСК PRO — работа завершена</title>
<style>
body{margin:0;background:#E9F1FA;color:#1A1A1A;font-family:'Segoe UI','Segoe UI Variable',Roboto,Arial,sans-serif;display:flex;align-items:center;justify-content:center;min-height:100vh}
.card{max-width:480px;margin:24px;padding:36px 32px;background:#fff;border-radius:14px;box-shadow:0 6px 18px rgba(0,0,0,.10);text-align:center;border:1px solid #E6EBF1}
.ico{font-size:52px;line-height:1}
h1{font-size:22px;margin:16px 0 8px;color:#0F3460}
p{font-size:15px;color:#555;margin:0 0 22px;line-height:1.5}
.btn{display:inline-block;background:#0F3460;color:#fff;border:0;border-radius:8px;padding:12px 26px;font-size:15px;font-weight:600;font-family:inherit;cursor:pointer}
.btn:hover{background:#14406e}
</style></head>
<body>
<div class="card">
  <div class="ico">&#10004;</div>
  <h1>Работа программы завершена</h1>
  <p>Программа «АНТИРИСК PRO» остановлена. Эту вкладку можно закрыть.</p>
  <button type="button" class="btn" onclick="window.close()">Закрыть вкладку</button>
</div>
</body></html>
'@
                    Send-Html -Client $client -Html $shutHtml
                    $listener.Stop()
                    return
                }

                default {
                    Send-Html -Client $client -Html (Get-ErrorPageHtml -Message "Страница не найдена: $($req.Path)") -Status 404
                }
            }
        } catch {
            try {
                Send-Html -Client $client -Html (Get-ErrorPageHtml -Message ("Ошибка сервера: " + $_.Exception.Message)) -Status 500
            } catch { }
        } finally {
            try { $client.Close() } catch { }
        }
    }
} finally {
    try { $listener.Stop() } catch { }
    Write-Host ''
    Write-Host '  Сервер остановлен.' -ForegroundColor Gray
}
