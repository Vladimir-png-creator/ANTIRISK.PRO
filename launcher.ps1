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

$ScriptVersion = '4.7'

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
  --navy-700:#1B3A5C; --navy-600:#2E5C8A; --blue-600:#256E9F; --blue-500:#2E7FB8;
  --ink:#16202B; --muted:#5B6B7C; --line:#E1E7EE;
  --font:"Segoe UI Variable Text","Segoe UI",Tahoma,"Helvetica Neue",sans-serif;
}
*{box-sizing:border-box}
html,body{height:100%}
body{margin:0;font-family:var(--font);color:var(--ink);background:#0d2c46;display:flex;flex-direction:column;min-height:100vh;-webkit-font-smoothing:antialiased}
.topbar{position:relative;z-index:5;display:flex;align-items:center;justify-content:space-between;gap:24px;padding:16px 32px;
  background:linear-gradient(180deg,#FAFBFC 0%,#F1F4F7 100%);border-bottom:1px solid rgba(20,55,90,.10);box-shadow:0 1px 0 rgba(255,255,255,.9) inset}
.brand{display:flex;align-items:center;gap:14px}
.shield-tile{width:52px;height:52px;border-radius:12px;background:#EEF2F6;display:grid;place-items:center;box-shadow:0 1px 2px rgba(20,55,90,.14),0 0 0 1px rgba(20,55,90,.06)}
.shield-tile svg{width:32px;height:32px;display:block}
.brand-line{display:flex;align-items:baseline;gap:10px;line-height:1}
.brand-name{font-size:27px;font-weight:800;letter-spacing:.2px;color:var(--navy-700)}
.brand-pro{font-size:27px;font-weight:800;letter-spacing:.2px;color:var(--blue-500)}
.brand-sub{font-size:10.5px;font-weight:700;letter-spacing:2.2px;color:var(--navy-600);margin-top:6px;text-transform:uppercase}
.topbar-right{display:flex;align-items:center;gap:10px}
.chip{font-size:12px;font-weight:600;padding:7px 12px;border-radius:999px;background:#fff;color:var(--navy-600);border:1px solid rgba(46,92,138,.22);white-space:nowrap}
.chip.dot::before{content:"";display:inline-block;width:6px;height:6px;border-radius:50%;background:#3FA0D4;margin-right:7px;vertical-align:1px}

.hero{position:relative;flex:1;display:grid;place-items:center;padding:56px 24px 96px;overflow:hidden;
  background:radial-gradient(1100px 640px at 18% -10%, rgba(105,196,232,.55) 0%, rgba(105,196,232,0) 62%),
             radial-gradient(900px 560px at 88% 8%, rgba(88,176,220,.42) 0%, rgba(88,176,220,0) 60%),
             radial-gradient(1200px 700px at 60% 118%, rgba(9,41,68,.72) 0%, rgba(9,41,68,0) 66%),
             linear-gradient(172deg,#4CABDA 0%, #3E9CD2 20%, #2E82BC 46%, #1F6396 72%, #14527E 100%)}
.hero::before{content:"";position:absolute;inset:0;pointer-events:none;
  background-image:linear-gradient(rgba(255,255,255,.055) 1px,transparent 1px),linear-gradient(90deg,rgba(255,255,255,.055) 1px,transparent 1px);
  background-size:64px 64px;
  -webkit-mask-image:radial-gradient(900px 620px at 50% 42%, #000 0%, transparent 78%);
  mask-image:radial-gradient(900px 620px at 50% 42%, #000 0%, transparent 78%);}
.hero::after{content:"";position:absolute;width:820px;height:820px;right:-180px;bottom:-360px;opacity:.07;pointer-events:none;
  background:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='white' stroke-width='0.7'><path d='M12 2.6 20.4 5.8v6.1c0 5-3.5 8.5-8.4 9.9-4.9-1.4-8.4-4.9-8.4-9.9V5.8L12 2.6Z'/><path d='m8.3 12.1 2.6 2.6 4.9-5.1'/></svg>") center/contain no-repeat}
.inner{position:relative;z-index:2;width:100%;max-width:1080px;text-align:center}
.eyebrow{margin:0 0 14px;font-size:12px;font-weight:700;letter-spacing:3.2px;text-transform:uppercase;color:rgba(255,255,255,.82)}
h1{margin:0 0 34px;font-size:38px;line-height:1.18;font-weight:700;letter-spacing:-.4px;color:#fff;text-shadow:0 2px 18px rgba(6,28,48,.28)}
.searchrow{display:flex;align-items:stretch;gap:12px;margin:0 auto;max-width:900px}
.searchbox{flex:1;display:flex;align-items:center;background:#fff;border-radius:14px;
  box-shadow:0 24px 60px -20px rgba(8,32,58,.55),0 2px 6px rgba(8,32,58,.18);padding:6px 6px 6px 18px;min-width:0;transition:box-shadow .22s ease,transform .22s ease}
.searchbox:focus-within{box-shadow:0 0 0 3px rgba(255,255,255,.55),0 24px 60px -20px rgba(8,32,58,.55);transform:translateY(-1px)}
.searchbox .lens{width:21px;height:21px;flex:none;color:#8C9BAB;margin-right:12px}
#q{flex:1;min-width:0;border:0;outline:0;background:transparent;font-family:var(--font);font-size:16px;color:var(--ink);padding:14px 8px 14px 0}
#q::placeholder{color:#8C9BAB;font-size:15.5px}
.btn{font-family:var(--font);font-size:15px;font-weight:700;letter-spacing:.3px;border-radius:10px;cursor:pointer;white-space:nowrap;
  transition:transform .18s ease,background .18s ease,box-shadow .18s ease,border-color .18s ease;border:1px solid transparent}
.btn:active{transform:translateY(1px)}
.btn-primary{padding:0 34px;background:#1E2733;color:#fff;box-shadow:0 8px 20px -8px rgba(16,24,34,.55)}
.btn-primary:hover{background:#111925}
.btn-ghost{padding:0 26px;background:rgba(255,255,255,.06);color:#fff;border:1.5px solid rgba(255,255,255,.62)}
.btn-ghost:hover{background:rgba(255,255,255,.16);border-color:#fff}
.btn-ghost[aria-expanded="true"]{background:#fff;color:var(--navy-700);border-color:#fff}
.under{margin:22px auto 0;max-width:900px;display:flex;align-items:center;justify-content:center;flex-wrap:wrap;gap:8px 10px;color:rgba(255,255,255,.9);font-size:13.5px}
.under .label{opacity:.72;margin-right:2px}
.example{background:rgba(255,255,255,.14);border:1px solid rgba(255,255,255,.22);border-radius:999px;padding:5px 12px;font-size:13px;font-weight:600;color:#fff;cursor:pointer;transition:background .16s ease,border-color .16s ease}
.example:hover{background:rgba(255,255,255,.26);border-color:rgba(255,255,255,.5)}
.modes{margin-top:30px;display:flex;justify-content:center;gap:26px;flex-wrap:wrap;font-size:13px;color:rgba(255,255,255,.78)}
.mode-item{display:flex;align-items:center;gap:7px}
.mode-item svg{width:15px;height:15px;opacity:.85}
.hint{margin:14px auto 0;max-width:900px;font-size:13.5px;font-weight:600;color:#FFE3B0;height:0;opacity:0;transition:opacity .2s ease}
.hint.show{height:auto;opacity:1}

.panel{position:relative;z-index:3;max-width:900px;margin:26px auto 0;text-align:left;background:#fff;border-radius:16px;
  box-shadow:0 30px 70px -24px rgba(8,32,58,.55);overflow:hidden;display:none}
.panel.open{display:block;animation:pop .26s cubic-bezier(.2,.8,.3,1) both}
@keyframes pop{from{opacity:0;transform:translateY(-10px) scale(.99)}to{opacity:1;transform:none}}
.panel-head{display:flex;align-items:center;justify-content:space-between;padding:18px 24px;border-bottom:1px solid var(--line);background:linear-gradient(180deg,#FBFCFD,#F5F7FA)}
.panel-head h2{margin:0;font-size:15px;font-weight:700;color:var(--navy-700)}
.panel-head .sub{font-size:12.5px;color:var(--muted);font-weight:500;margin-top:3px}
.close{border:0;background:#EEF2F6;color:#5B6B7C;width:32px;height:32px;border-radius:9px;cursor:pointer;font-size:17px;display:grid;place-items:center}
.close:hover{background:#E1E7EE;color:var(--navy-700)}
.panel-body{padding:22px 24px 8px;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:16px 18px}
.field{display:flex;flex-direction:column;gap:7px}
.field label{font-size:11.5px;font-weight:700;letter-spacing:.6px;text-transform:uppercase;color:#7A8A99}
.field input,.field select{font-family:var(--font);font-size:14px;color:var(--ink);padding:11px 13px;border:1px solid var(--line);border-radius:9px;background:#FBFCFD;outline:0;width:100%;transition:border-color .16s,box-shadow .16s,background .16s}
.field input:focus,.field select:focus{border-color:var(--blue-500);background:#fff;box-shadow:0 0 0 3px rgba(46,127,184,.14)}
.field input::placeholder{color:#AAB7C3}
.segmented{display:flex;border:1px solid var(--line);border-radius:9px;overflow:hidden;background:#FBFCFD}
.segmented button{flex:1;border:0;background:transparent;cursor:pointer;font-family:var(--font);font-size:13.5px;font-weight:600;color:#5B6B7C;padding:11px 8px;transition:background .16s,color .16s}
.segmented button+button{border-left:1px solid var(--line)}
.segmented button[aria-pressed="true"]{background:var(--navy-700);color:#fff}
.panel-foot{display:flex;align-items:center;justify-content:space-between;gap:14px;flex-wrap:wrap;padding:16px 24px;margin-top:14px;border-top:1px solid var(--line);background:#FBFCFD}
.panel-foot .note{font-size:12.5px;color:var(--muted)}
.btn-sm{padding:10px 20px;font-size:14px;border-radius:9px}
.btn-navy{background:var(--navy-700);color:#fff}
.btn-navy:hover{background:#14375A}
.btn-line{background:#fff;color:var(--navy-600);border:1px solid rgba(46,92,138,.32)}
.btn-line:hover{border-color:var(--navy-600);background:#F3F7FB}

.foot{position:relative;z-index:2;padding:16px 32px;display:flex;align-items:center;justify-content:space-between;gap:16px;flex-wrap:wrap;
  font-size:12px;color:rgba(255,255,255,.6);background:rgba(9,32,53,.42);border-top:1px solid rgba(255,255,255,.10)}
.foot .sources{display:flex;gap:14px;flex-wrap:wrap}
.foot b{color:rgba(255,255,255,.82);font-weight:600}
.foot-links a{color:rgba(255,255,255,.78);text-decoration:none;border-bottom:1px solid rgba(255,255,255,.35);transition:color .16s,border-color .16s}
.foot-links a:hover{color:#fff;border-color:#fff}
.foot-links .sep{opacity:.4;margin:0 8px}
.foot-shutdown{background:rgba(255,255,255,.12);color:#fff;border:1px solid rgba(255,255,255,.5);border-radius:8px;padding:7px 16px;font-family:inherit;font-size:12.5px;font-weight:700;cursor:pointer;transition:background .16s,border-color .16s}
.foot-shutdown:hover{background:rgba(255,255,255,.22);border-color:#fff}
.foot-shutdown:active{transform:translateY(1px)}

/* прогресс */
.overlay{position:fixed;inset:0;background:rgba(9,32,53,.72);backdrop-filter:blur(3px);display:none;place-items:center;z-index:50}
.overlay.show{display:grid}
.spinner{width:46px;height:46px;border-radius:50%;border:3px solid rgba(255,255,255,.22);border-top-color:#fff;animation:spin 1s linear infinite;margin:0 auto 18px}
@keyframes spin{to{transform:rotate(360deg)}}
.progress{background:#fff;border-radius:16px;padding:30px 40px;text-align:center;max-width:420px;box-shadow:0 30px 70px -20px rgba(0,0,0,.5)}
.progress h3{margin:0 0 8px;font-size:17px;color:var(--navy-700)}
.progress p{margin:0;font-size:13px;color:var(--muted);line-height:1.5}

.rise{opacity:0;transform:translateY(14px);animation:rise .6s cubic-bezier(.2,.75,.3,1) forwards}
@keyframes rise{to{opacity:1;transform:none}}
.d1{animation-delay:.05s}.d2{animation-delay:.14s}.d3{animation-delay:.23s}.d4{animation-delay:.32s}
@media (max-width:860px){.searchrow{flex-direction:column}.btn-primary{padding:16px 28px}.btn-ghost{padding:14px 20px}.panel-body{grid-template-columns:1fr 1fr}h1{font-size:29px}.topbar{padding:14px 18px}.topbar-right{display:none}}
@media (max-width:560px){.panel-body{grid-template-columns:1fr}.brand-name,.brand-pro{font-size:22px}}
</style>
</head>
<body>

<header class="topbar">
  <div class="brand">
    <div class="shield-tile">
      <svg viewBox="0 0 24 24" aria-hidden="true">
        <defs><linearGradient id="sh" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2E5C8A"/><stop offset="1" stop-color="#1B3A5C"/></linearGradient></defs>
        <path d="M12 1.9 21 5.3v6.5c0 5.4-3.8 9.1-9 10.5-5.2-1.4-9-5.1-9-10.5V5.3L12 1.9Z" fill="url(#sh)"/>
        <path d="m7.8 12 2.9 2.9 5.5-5.7" fill="none" stroke="#fff" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"/>
      </svg>
    </div>
    <div>
      <div class="brand-line"><span class="brand-name">АНТИРИСК</span><span class="brand-pro">PRO</span></div>
      <div class="brand-sub">Сервис проверки контрагента</div>
    </div>
  </div>
  <div class="topbar-right">
    <span class="chip dot">Юридические лица · ИП</span>
    <span class="chip">v __VERSION__</span>
  </div>
</header>

<main class="hero">
  <div class="inner">
    <p class="eyebrow rise d1">Проверка контрагента</p>
    <h1 class="rise d2">Анализ юрлица или ИП<br>по ключевым параметрам</h1>

    <form method="get" action="/check" id="searchForm" class="rise d3">
      <div class="searchrow">
        <div class="searchbox">
          <svg class="lens" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true">
            <circle cx="11" cy="11" r="7"/><path d="m16.5 16.5 4.2 4.2"/>
          </svg>
          <input id="q" name="q" type="text" autocomplete="off" spellcheck="false" placeholder="Введите ОГРН, ИНН, ОКПО, название, ФИО или ОКВЭД">
          <button class="btn btn-primary" type="submit" id="go">Поиск</button>
        </div>
        <button class="btn btn-ghost" type="button" id="adv" aria-expanded="false">Расширенный поиск</button>
      </div>
    </form>

    <div class="hint" id="hint">Введите ИНН, ОГРН или название компании — не менее 3 символов.</div>

    <div class="under rise d4">
      <span class="label">Например:</span>
      <button class="example" type="button">3665824691</button>
      <button class="example" type="button">ООО Камышинка</button>
      <button class="example" type="button">10.39.1</button>
    </div>

    <div class="modes rise d4">
      <span class="mode-item">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 20V9l8-5 8 5v11"/><path d="M9 20v-6h6v6"/></svg>
        Реквизиты из ЕГРЮЛ / ЕГРИП
      </span>
      <span class="mode-item">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 3v18M3 12h18"/></svg>
        Бухотчётность, налоги, суды
      </span>
      <span class="mode-item">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="6" cy="6" r="2.4"/><circle cx="18" cy="18" r="2.4"/><path d="M8 8l8 8"/></svg>
        Связи и лизинг
      </span>
    </div>

    <div class="panel" id="panel">
      <div class="panel-head">
        <div>
          <h2>Расширенный поиск</h2>
          <div class="sub">Ищем не по одному идентификатору, а по совокупности признаков</div>
        </div>
        <button class="close" type="button" id="closePanel" aria-label="Закрыть">✕</button>
      </div>

      <div class="panel-body">
        <div class="field">
          <label>Страна</label>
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
          <label>Регион</label>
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
          <label>ОКВЭД</label>
          <input type="text" id="okved" placeholder="Например, 10.39.1">
        </div>
        <div class="field">
          <label>ОКПО</label>
          <input type="text" id="okpo" placeholder="ОКПО организации">
        </div>
        <div class="field">
          <label>Название</label>
          <input type="text" id="name" placeholder="Часть названия">
        </div>
        <div class="field">
          <label>ИНН</label>
          <input type="text" id="inn" placeholder="10 или 12 цифр">
        </div>
      </div>

      <div class="panel-foot">
        <div class="note">Заполните любое поле — остальные можно не трогать</div>
        <div class="actions">
          <button class="btn btn-sm btn-line" type="button" id="reset">Сбросить</button>
          <button class="btn btn-sm btn-navy" type="button" id="apply">Применить и найти</button>
        </div>
      </div>
    </div>

  </div>
</main>

<footer class="foot">
  <div class="sources">
    <span>Источники: <b>ЕГРЮЛ / ЕГРИП</b></span>
    <span><b>ФНС</b></span>
    <span><b>ГИР БО</b></span>
    <span><b>ФССП</b></span>
    <span><b>ЕФРСБ</b></span>
    <span><b>Росфинмониторинг</b></span>
  </div>
  <div class="foot-links"><a href="/legal">Правовая информация</a><span class="sep">·</span><a href="/about">Сведения о продукте</a><span class="sep">·</span><a href="/history">История поиска</a></div>
  <div class="shutdown">
    <span class="update-msg" id="updateMsg"></span>
    <span class="update-confirm" id="updateConfirm" style="display:none">
      <button type="button" class="foot-shutdown" id="updateGo">Скачать сейчас</button>
      <button type="button" class="foot-shutdown" id="updateLater">Позже</button>
    </span>
    <button type="button" class="foot-shutdown" id="updateBtn">Проверка обновлений</button>
    <button type="button" class="foot-shutdown" id="shutdownBtn">Завершить работу</button>
  </div>
  <div>Локальная проверка · данные не покидают ваш компьютер</div>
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
          updateConfirm.style.display = 'inline-flex';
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
