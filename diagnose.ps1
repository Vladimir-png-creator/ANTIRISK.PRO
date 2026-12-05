<#
  diagnose.ps1 - проверка окружения перед работой программы.

  Запуск: правой кнопкой по diagnose.bat -> "Запустить от имени администратора"
  не нужен. Просто двойной клик по diagnose.bat.

  Скрипт проверяет по очереди:
    1) версию PowerShell и разрядность;
    2) наличие curl.exe и то, что он работает;
    3) доступность интернета и конкретных сайтов;
    4) умение .NET отправлять POST с телом;
    5) наличие браузера для PDF;
    6) делает тестовый поиск в ЕГРЮЛ по ИНН 3665824691.
  Итог: список "OK" и "ПРОБЛЕМА" с готовыми действиями.
#>

$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot
$script:problems = 0

# Веб-режим: -Web -> не открываем Блокнот, а пишем отчёт в temp-файл и печатаем только путь.
$webMode = $false
foreach ($arg in $args) { if ($arg -eq '-Web') { $webMode = $true } }

# Всё, что печатаем, одновременно копим в буфер: в конце сохраним в файл.
$script:LogLines = New-Object System.Collections.ArrayList
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function Line-Txt {
    param([string]$Text)
    [void]$script:LogLines.Add([string]$Text)
}

function Write-Head {
    param([string]$Text)
    Write-Host ''
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host ('  ' + ('-' * 58)) -ForegroundColor DarkGray
    Line-Txt ''
    Line-Txt "  $Text"
    Line-Txt ('  ' + ('-' * 58))
}

function Write-Ok {
    param([string]$Text)
    Write-Host "  [OK]      $Text" -ForegroundColor Green
    Line-Txt "  [OK]      $Text"
}

function Write-Bad {
    param([string]$Text, [string]$Fix)
    $script:problems++
    Write-Host "  [ПРОБЛЕМА] $Text" -ForegroundColor Red
    if ($Fix) { Write-Host "            -> $Fix" -ForegroundColor Yellow }
    Line-Txt "  [ПРОБЛЕМА] $Text"
    if ($Fix) { Line-Txt "            -> $Fix" }
}

function Write-Info {
    param([string]$Text)
    Write-Host "  [i]       $Text" -ForegroundColor Gray
    Line-Txt "  [i]       $Text"
}

Write-Host ''
Write-Host '  АНТИРИСК PRO - диагностика окружения' -ForegroundColor White
Write-Host '  Проверяем, всё ли готово к работе' -ForegroundColor Gray

# ── 1. PowerShell
Write-Head '1. PowerShell'
$psv = $PSVersionTable.PSVersion
$edition = if ($PSVersionTable.PSEdition) { $PSVersionTable.PSEdition } else { 'Desktop' }
Write-Info "Версия: $psv ($edition), редакция $($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)"
if ($psv.Major -lt 5) {
    Write-Bad "PowerShell слишком старый ($psv). Нужна версия 5.1 или новее." 'Обновите Windows или поставьте PowerShell 5.1.'
} else {
    Write-Ok 'PowerShell подходит'
}
Write-Info "Разрядность процесса: $(if ([Environment]::Is64BitProcess) { '64-бит' } else { '32-бит' })"
if (-not [Environment]::Is64BitProcess -and [Environment]::Is64BitOperatingSystem) {
    Write-Info 'Процесс 32-битный на 64-битной системе - это нормально, но curl путь берётся через Sysnative'
}

# ── 2. curl
Write-Head '2. curl.exe (нужен для обхода проблем с TLS)'
$curlCandidates = @()
if ($env:SystemRoot) {
    $curlCandidates += (Join-Path $env:SystemRoot 'System32\curl.exe')
    $curlCandidates += (Join-Path $env:SystemRoot 'Sysnative\curl.exe')
}
$curlPath = $null
foreach ($c in $curlCandidates) { if ($c -and (Test-Path $c)) { $curlPath = $c; break } }
if (-not $curlPath) {
    $cmd = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($cmd) { $curlPath = $cmd.Source }
}
if ($curlPath) {
    Write-Ok "Найден: $curlPath"
    try {
        $ver = & $curlPath --version 2>&1 | Select-Object -First 1
        Write-Info $ver
    } catch {
        Write-Bad 'curl.exe найден, но не запускается' 'Проверьте антивирус - он может блокировать curl.'
    }
} else {
    Write-Bad 'curl.exe не найден' 'Windows 10 1803+ содержит curl. Если его нет - обновите Windows или положите curl.exe рядом с программой.'
}

# ── 3. Сеть
Write-Head '3. Доступность источников'
$hosts = @(
    @{ Name = 'ЕГРЮЛ'; Url = 'https://egrul.nalog.ru/index.html' },
    @{ Name = 'ГИР БО'; Url = 'https://bo.nalog.gov.ru/' },
    @{ Name = 'Прозрачный бизнес'; Url = 'https://pb.nalog.ru/search.html' },
    @{ Name = 'Реестры ФНС'; Url = 'https://service.nalog.ru/disqualified.html' },
    @{ Name = 'Реестр МСП'; Url = 'https://rmsp.nalog.ru/' }
)
foreach ($h in $hosts) {
    try {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $req = [Net.HttpWebRequest]::Create($h.Url)
        $req.Method = 'GET'
        $req.Timeout = 12000
        $req.UserAgent = 'Mozilla/5.0'
        $req.AllowAutoRedirect = $true
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
        $resp = $req.GetResponse()
        $code = [int]$resp.StatusCode
        $resp.Close()
        $sw.Stop()
        Write-Ok ("{0} - код {1}, {2:N0} мс" -f $h.Name, $code, $sw.ElapsedMilliseconds)
    } catch {
        $msg = $_.Exception.Message
        if ($msg.Length -gt 70) { $msg = $msg.Substring(0, 70) + '...' }
        Write-Bad ("{0} недоступен: {1}" -f $h.Name, $msg) 'Проверьте интернет, прокси и настройки антивируса.'
    }
}

# ── 4. .NET POST с телом
Write-Head '4. Отправка POST с телом (главная причина ошибки "код 400")'
$postOk = $false
try {
    $body = 'query=3665824691&page=1&pageSize=3&nameEq=&vyp3CaptchaToken=&region='
    $req = [Net.HttpWebRequest]::Create('https://egrul.nalog.ru/')
    $req.Method = 'POST'
    $req.Timeout = 20000
    $req.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
    $req.ContentType = 'application/x-www-form-urlencoded; charset=UTF-8'
    $req.Headers['X-Requested-With'] = 'XMLHttpRequest'
    $req.Headers['Referer'] = 'https://egrul.nalog.ru/index.html'
    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
    $req.ContentLength = $bytes.Length
    $st = $req.GetRequestStream()
    $st.Write($bytes, 0, $bytes.Length)
    $st.Close()
    $resp = $req.GetResponse()
    $sr = New-Object IO.StreamReader($resp.GetResponseStream())
    $text = $sr.ReadToEnd()
    $sr.Close(); $resp.Close()

    if ($text -match '"t"\s*:') {
        Write-Ok 'POST уходит с телом - ЕГРЮЛ вернул токен поиска'
        $postOk = $true
    } elseif ($text -match 'query') {
        Write-Bad 'ЕГРЮЛ ответил "не заполнено поле Поисковый запрос" - тело POST теряется' 'Программа обойдёт это через curl. Если ошибка повторится - запустите diagnose.bat и пришлите вывод.'
    } else {
        Write-Bad "Неожиданный ответ: $($text.Substring(0, [Math]::Min(120, $text.Length)))" ''
    }
} catch {
    Write-Bad ("POST не выполнился: {0}" -f $_.Exception.Message) 'Скорее всего дело в TLS. Программа переключится на curl - проверьте пункт 2.'
}

# если .NET не смог - проверяем, выручает ли curl
if (-not $postOk -and $curlPath) {
    Write-Info 'Проверяю резервный канал через curl...'
    $tmpIn = [IO.Path]::GetTempFileName()
    $tmpOut = [IO.Path]::GetTempFileName()
    try {
        [IO.File]::WriteAllText($tmpIn, 'query=3665824691&page=1&pageSize=3&nameEq=&vyp3CaptchaToken=&region=', (New-Object Text.UTF8Encoding($false)))
        $out = & $curlPath -k -s --max-time 20 -o $tmpOut -w '%{http_code}' -X POST `
            -H 'X-Requested-With: XMLHttpRequest' -H 'Referer: https://egrul.nalog.ru/index.html' `
            --data-binary "@$tmpIn" 'https://egrul.nalog.ru/' 2>&1
        $txt = if (Test-Path $tmpOut) { [IO.File]::ReadAllText($tmpOut) } else { '' }
        if ($txt -match '"t"\s*:') {
            Write-Ok 'Резервный канал через curl работает - программа использует его автоматически'
            $script:problems--
        } else {
            Write-Bad "curl тоже не смог (код $out)" 'Проверьте антивирус и прокси.'
        }
    } catch {
        Write-Bad "curl не сработал: $($_.Exception.Message)" ''
    } finally {
        Remove-Item $tmpIn, $tmpOut -Force -ErrorAction SilentlyContinue
    }
}

# ── 5. Браузер для PDF
Write-Head '5. Браузер для PDF-отчёта'
$browser = $null
foreach ($c in @(
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
        "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
        "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe")) {
    if ($c -and (Test-Path $c)) { $browser = $c; break }
}
if ($browser) {
    Write-Ok "Найден: $browser"
} else {
    Write-Bad 'Не найден Microsoft Edge или Google Chrome' 'PDF создаваться не будет. HTML-отчёт работает и без них. Edge входит в Windows 10.'
}

# ── 6. Тестовый поиск через саму программу
Write-Head '6. Тестовый поиск через программу'
$engine = Join-Path $root 'engine.ps1'
if (Test-Path $engine) {
    try {
        . $engine
        $t0 = Get-Date
        $s = New-CheckSubject -Query '3665824691'
        $valid = Test-CheckSubject -Subject $s
        if (-not $valid) {
            Write-Bad "Контрольная сумма ИНН не прошла: $($s.Error)" ''
        } else {
            $sess = Get-EgrulSession
            $s = Resolve-EgrulSubject -Subject $s -Session $sess
            if ($s.Inn) {
                $dt = ((Get-Date) - $t0).TotalSeconds
                Write-Ok ("Найдено: {0} (ИНН {1}), {2:N1} с" -f $s.ShortName, $s.Inn, $dt)
            } else {
                Write-Bad ("Поиск не дал результата: {0}" -f $s.Error) 'Смотрите журнал выше - там указан этап и причина.'
            }
        }
    } catch {
        Write-Bad ("Ошибка при тестовом поиске: {0}" -f $_.Exception.Message) ''
    }
} else {
    Write-Bad 'Не найден engine.ps1 - запускайте диагностику из папки программы' ''
}

# ── итог
Write-Host ''
Write-Host ('  ' + ('=' * 58)) -ForegroundColor DarkGray
if ($script:problems -eq 0) {
    Write-Host '  ВСЁ ГОТОВО. Можно работать.' -ForegroundColor Green
    Write-Host '  Запустите start-form.bat' -ForegroundColor Gray
} else {
    Write-Host ("  Найдено проблем: {0}" -f $script:problems) -ForegroundColor Yellow
    Write-Host '  Смотрите строки [ПРОБЛЕМА] выше - рядом написано, что делать.' -ForegroundColor Gray
}
Write-Host ''
Write-Host '  Пришлите этот вывод, если нужна помощь.' -ForegroundColor Gray
Write-Host ''

$enc = New-Object System.Text.UTF8Encoding($true)
$nl = [string][char]13 + [string][char]10
$reportText = [string]::Join($nl, $script:LogLines.ToArray())

# --- Веб-режим: сохраняем файл в temp и печатаем ТОЛЬКО путь.
# Вывод перекодируется родителем, поэтому пишем в файл и возвращаем путь;
# launcher.ps1 читает байты сам и отдаёт как скачивание.
if ($webMode) {
    $webPath = ''
    try {
        $webDate = (Get-Date).ToString('yyyyMMdd-HHmmss')
        $webPath = Join-Path ([System.IO.Path]::GetTempPath()) ('diag_' + $webDate + '.txt')
        [System.IO.File]::WriteAllText($webPath, $reportText, $enc)
    } catch {
        $webPath = ''
    }
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    Write-Output $webPath
    exit 0
}

# --- Обычный режим: сохраняем в файл, чтобы не копировать из окна вручную
try {
    $reportPath = Join-Path $root ('ДИАГНОСТИКА_' + (Get-Date).ToString('yyyyMMdd-HHmmss') + '.txt')
} catch {
    $reportPath = Join-Path ([System.IO.Path]::GetTempPath()) ('diagnose_' + (Get-Date).ToString('yyyyMMdd-HHmmss') + '.txt')
}

try {
    [System.IO.File]::WriteAllText($reportPath, $reportText, $enc)
    Write-Host ''
    Write-Host ('  Отчёт сохранён: ' + $reportPath) -ForegroundColor White
    Write-Host '  Сейчас откроется Блокнот с этим отчётом.' -ForegroundColor Gray
    Write-Host '  Скопируйте его содержимое целиком и пришлите разработчику.' -ForegroundColor Gray
    Write-Host ''
    try { Start-Process notepad.exe -ArgumentList ('"' + $reportPath + '"') } catch { }
} catch {
    Write-Host ''
    Write-Host ('  Не удалось сохранить диагностику: ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host '  Скопируйте вывод выше вручную и пришлите разработчику.' -ForegroundColor Yellow
}

