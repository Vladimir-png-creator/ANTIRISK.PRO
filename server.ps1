# server.ps1 - локальный сервер АНТИРИСК PRO.
# Раздаёт стартовую страницу (web/start.html) и готовые карточки (out/),
# по GET /api/check?inn=X запускает run.ps1 и возвращает ссылку на карточку.
#
# Запуск:  powershell -NoProfile -ExecutionPolicy Bypass -File server.ps1   (или через start.bat)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$Root   = Split-Path -Parent $MyInvocation.MyCommand.Path
$WebDir = Join-Path $Root 'web'
$OutDir = Join-Path $Root 'out'
$StartHtml = Join-Path $WebDir 'start.html'
$RunScript = Join-Path $Root 'run.ps1'

$Port = 8690
$Prefix = 'http://127.0.0.1:' + $Port + '/'

if (-not (Test-Path -LiteralPath $StartHtml)) {
    Write-Host 'Не найдена стартовая страница web/start.html' -ForegroundColor Red
    exit 1
}
if (-not (Test-Path -LiteralPath $RunScript)) {
    Write-Host 'Не найден run.ps1' -ForegroundColor Red
    exit 1
}
if (-not (Test-Path -LiteralPath $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($Prefix)
try {
    $listener.Start()
} catch {
    Write-Host ("Не удалось запустить сервер на " + $Prefix + ": " + $_.Exception.Message) -ForegroundColor Red
    Write-Host 'Возможно, порт занят или другая копия уже запущена. Закройте её и повторите start.bat.' -ForegroundColor Yellow
    exit 1
}

Write-Host ''
Write-Host ('АНТИРИСК PRO — локальный сервер запущен') -ForegroundColor Cyan
Write-Host ('Стартовая страница: ' + $Prefix) -ForegroundColor Green
Write-Host 'Нажмите Ctrl+C, чтобы остановить.' -ForegroundColor DarkGray
Write-Host ''

function ConvertTo-Utf8Body {
    param([string]$Text)
    if ($null -eq $Text) { $Text = '' }
    return [System.Text.Encoding]::UTF8.GetBytes($Text)
}

function Send-Response {
    param($Context, [int]$Code, [string]$ContentType, [byte[]]$Body)
    $ctx = $Context
    try {
        $ctx.Response.StatusCode = $Code
        $ctx.Response.ContentType = $ContentType
        if ($null -ne $Body) {
            $ctx.Response.ContentLength64 = $Body.Length
            $ctx.Response.OutputStream.Write($Body, 0, $Body.Length)
        }
    } catch { }
    try { $ctx.Response.Close() } catch { }
}

function Send-Text {
    param($Context, [int]$Code, [string]$Text, [string]$ContentType = 'text/html; charset=utf-8')
    Send-Response -Context $Context -Code $Code -ContentType $ContentType -Body (ConvertTo-Utf8Body $Text)
}

function Send-Json {
    param($Context, [int]$Code, $Obj)
    $json = ($Obj | ConvertTo-Json -Compress -Depth 6)
    Send-Response -Context $Context -Code $Code -ContentType 'application/json; charset=utf-8' -Body (ConvertTo-Utf8Body $json)
}

function Invoke-Check {
    param([string]$Inn)
    $result = @{ error = ''; cardUrl = '' }

    # Запускаем run.ps1 и перехватываем вывод, чтобы найти путь к HTML-отчёту.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $RunScript + '" -Inn ' + $Inn
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $outText = $proc.StandardOutput.ReadToEnd()
        $errText = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit(240000) | Out-Null
        try { $proc.Dispose() } catch { }

        if ($proc.ExitCode -ne 0 -and -not $outText) {
            $result.error = if ($errText) { $errText.Trim() } else { 'Программа не выполнилась.' }
            return $result
        }

        # Самый надёжный путь: после успешного прогона берём последнюю карточку по ИНН.
        # Вывод дочернего процесса может содержать mojibake (кодировка OEM), поэтому
        # файл ищем по маске, а не парсим кириллическую строку «HTML-отчёт:».
        $latest = Get-ChildItem -LiteralPath $OutDir -Filter ('АНТИРИСК_' + $Inn + '_*.html') -ErrorAction SilentlyContinue |
                  Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($latest) {
            $result.cardUrl = '/out/' + [System.Uri]::EscapeDataString($latest.Name)
            return $result
        }

        # Пробуем всё же строку из вывода (если кодировка побочная оказалась корректной).
        $m = [regex]::Match($outText, 'HTML-\x{043e}\x{0442}\x{0447}\x{0451}\x{0442}:\s*(.+)')
        if ($m.Success) {
            $pathRaw = $m.Groups[1].Value.Trim()
            $fileName = [System.IO.Path]::GetFileName($pathRaw)
            $full = Join-Path $OutDir $fileName
            if (Test-Path -LiteralPath $full) {
                $result.cardUrl = '/out/' + [System.Uri]::EscapeDataString($fileName)
                return $result
            }
            $result.error = 'Карточка создана, но файл не найден на диске.'
            return $result
        }

        $result.error = 'Программа выполнилась, но карточка не найдена.'
        return $result
    } catch {
        $result.error = 'Ошибка запуска программы: ' + $_.Exception.Message
        return $result
    }
}

while ($listener.IsListening) {
    $ctx = $null
    try { $ctx = $listener.GetContext() } catch { break }
    if ($null -eq $ctx) { continue }

    $url = $ctx.Request.Url
    $path = $url.AbsolutePath
    try {
        if ($path -eq '/' -or $path -eq '/start.html' -or $path -eq '/index.html') {
            $content = [System.IO.File]::ReadAllText($StartHtml)
            Send-Text -Context $ctx -Code 200 -Text $content
        }
        elseif ($path -eq '/api/check') {
            $inn = $ctx.Request.QueryString['inn']
            if ([string]::IsNullOrWhiteSpace($inn) -or $inn -notmatch '^\d{10,12}$') {
                Send-Json -Context $ctx -Code 400 @{ error = 'Некорректный ИНН.' }
            } else {
                $res = Invoke-Check -Inn $inn
                if ($res.error) { Send-Json -Context $ctx -Code 500 $res }
                else { Send-Json -Context $ctx -Code 200 @{ cardUrl = $res.cardUrl } }
            }
        }
        elseif ($path -like '/out/*') {
            $fileName = [System.Uri]::UnescapeDataString($path.Substring('/out/'.Length))
            $filePath = Join-Path $OutDir $fileName
            $full = [System.IO.Path]::GetFullPath($filePath)
            $outFull = [System.IO.Path]::GetFullPath($OutDir)
            if ($full.StartsWith($outFull, [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $full)) {
                $bytes = [System.IO.File]::ReadAllBytes($full)
                $ext = [System.IO.Path]::GetExtension($fileName).ToLowerInvariant()
                $ct = if ($ext -eq '.pdf') { 'application/pdf' } else { 'text/html; charset=utf-8' }
                Send-Response -Context $ctx -Code 200 -ContentType $ct -Body $bytes
            } else {
                Send-Text -Context $ctx -Code 404 -Text 'Файл не найден.'
            }
        }
        else {
            Send-Text -Context $ctx -Code 404 -Text 'Не найдено.'
        }
    } catch {
        Send-Text -Context $ctx -Code 500 -Text ('Ошибка сервера: ' + $_.Exception.Message)
    }
}

$listener.Stop()
$listener.Close()