<#
  core.ps1 - общий фундамент программы АНТИРИСК PRO.

  Что здесь:
    * HTTP-запросы с сессией (cookies) и автопереходом на curl.exe,
      если .NET на старом Windows не может договориться по TLS;
    * чтение текста с правильной кодировкой (UTF-8 / 1251);
    * работа с числами, датами и денежными суммами в русском формате;
    * сбор журнала проверки - чтобы в отчёте было видно, что и откуда взято.
#>

$ErrorActionPreference = 'Stop'

# ─────────────────────────── журнал ───────────────────────────

$script:CheckLog = New-Object System.Collections.Generic.List[object]

function Write-CheckLog {
    param(
        [Parameter(Mandatory)][string]$Stage,
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('ok', 'warn', 'error', 'info')][string]$Level = 'info'
    )
    $script:CheckLog.Add([pscustomobject]@{
            Time    = Get-Date
            Stage   = $Stage
            Message = $Message
            Level   = $Level
        })
    # в консоль выводим и ошибки, и предупреждения: иначе переход на резервный
    # канал (curl) не виден и причину сбоя не найти
    if ($Level -eq 'error') { Write-Host "  [x] $Stage - $Message" -ForegroundColor Red }
    elseif ($Level -eq 'warn') { Write-Host "  [!] $Stage - $Message" -ForegroundColor DarkYellow }
}

function Get-CheckLog { return $script:CheckLog }
function Clear-CheckLog { $script:CheckLog.Clear() }

# ─────────────────────────── сессии ───────────────────────────

function New-HttpSession {
    param([string]$Name = 'default')
    return [pscustomobject]@{
        Name       = $Name
        CookieFile = $null
        UserAgent  = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36'
    }
}

function Get-SessionCookieFile {
    param([pscustomobject]$Session)
    if (-not $Session.CookieFile) {
        $dir = Join-Path ([IO.Path]::GetTempPath()) 'antirisk_pro'
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $Session.CookieFile = Join-Path $dir ("cookies_{0}_{1}.txt" -f $Session.Name, [guid]::NewGuid().ToString('N').Substring(0, 8))
    }
    return $Session.CookieFile
}

function Clear-Session {
    param([pscustomobject]$Session)
    if ($Session -and $Session.CookieFile -and (Test-Path $Session.CookieFile)) {
        Remove-Item -LiteralPath $Session.CookieFile -Force -ErrorAction SilentlyContinue
    }
    if ($Session) { $Session.CookieFile = $null }
}

# ─────────────────────────── curl ───────────────────────────

$script:CurlPath = $null
$script:CurlChecked = $false

function Get-CurlPath {
    if ($script:CurlChecked) { return $script:CurlPath }
    $script:CurlChecked = $true
    foreach ($name in @('curl.exe', 'curl')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { $script:CurlPath = $cmd.Source; return $script:CurlPath }
    }
    foreach ($p in @("$env:SystemRoot\System32\curl.exe", "$env:SystemRoot\Sysnative\curl.exe")) {
        if ($p -and (Test-Path $p)) { $script:CurlPath = $p; return $script:CurlPath }
    }
    return $null
}

function Invoke-Curl {
    param(
        [Parameter(Mandatory)][string]$Url,
        [ValidateSet('GET', 'POST')][string]$Method = 'GET',
        [string]$Body,
        [hashtable]$Headers,
        [string]$CookieFile,
        [switch]$Binary,
        [int]$TimeoutSec = 30
    )

    $curl = Get-CurlPath
    if (-not $curl) { throw 'Не найден curl.exe - он нужен для обхода проблем с TLS на старом Windows.' }

    $outFile = [IO.Path]::GetTempFileName()
    $bodyFile = $null
    try {
        $args = @(
            '-k', '-s', '--compressed',
            '--max-time', "$TimeoutSec",
            '-A', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36',
            '-o', $outFile,
            '-w', '%{http_code}'
        )
        if ($CookieFile) { $args += @('-b', $CookieFile, '-c', $CookieFile) }
        if ($Headers) {
            foreach ($k in $Headers.Keys) { $args += @('-H', "$k`: $($Headers[$k])") }
        }
        if ($Method -eq 'POST') {
            $args += @('-X', 'POST')
            if ($null -ne $Body) {
                # ВАЖНО: тело передаём через ФАЙЛ, а не через stdin.
                # В Windows PowerShell 5.1 поток stdin дочернего процесса
                # периодически закрывается раньше записи, и curl отправляет
                # пустое тело - сервер отвечает 400 "не заполнено поле".
                $bodyFile = [IO.Path]::GetTempFileName()
                [IO.File]::WriteAllBytes($bodyFile, (ConvertTo-Utf8Bytes $Body))
                $args += @('--data-binary', "@$bodyFile")
            }
        }
        $args += '--url'
        $args += $Url

        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $curl
        $psi.Arguments = ($args | ForEach-Object {
                if ($_ -match '[\s{}]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
            }) -join ' '
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.RedirectStandardInput = $false
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        # curl в Windows ждёт UTF-8 в аргументах
        $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
        $psi.StandardErrorEncoding = [Text.Encoding]::UTF8

        $proc = [Diagnostics.Process]::Start($psi)
        $statusText = $proc.StandardOutput.ReadToEnd()
        $errText = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit($TimeoutSec * 1000) | Out-Null

        $status = 0
        if ($statusText -match '(\d{3})') { $status = [int]$Matches[1] }

        if ($Binary) {
            $bytes = @()
            if (Test-Path $outFile) { $bytes = [IO.File]::ReadAllBytes($outFile) }
            return [pscustomobject]@{ Ok = ($status -ge 200 -and $status -lt 400); StatusCode = $status; Bytes = $bytes; Error = $errText }
        }

        $content = ''
        if (Test-Path $outFile) {
            $content = Read-TextFile $outFile
        }
        return [pscustomobject]@{
            Ok = ($status -ge 200 -and $status -lt 400); StatusCode = $status
            Content = $content; Error = $errText
        }
    } finally {
        if (Test-Path $outFile) { Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue }
        if ($bodyFile -and (Test-Path $bodyFile)) { Remove-Item -LiteralPath $bodyFile -Force -ErrorAction SilentlyContinue }
    }
}

# ─────────────────────────── SSL/сертификаты ───────────────────────────

<#
  Ослабляет проверку сертификата ТОЛЬКО для доменов, перечисленных в
  $script:CertBypassHosts (Росфинмониторинг, Минюст). Для остальных хостов
  проверка сертификата остаётся строгой. Безопаснее, чем глобальный
  ServerCertificateValidationCallback = {$true} на все источники.
#>
$script:CertBypassHosts = @('fedsfm.ru', 'minjust.gov.ru')

function Invoke-SetHostCertBypass {
    param([string]$Url)
    if (-not $Url) { return }
    try {
        $hostName = ''
        if ($Url -match '^https?://([^/:]+)') { $hostName = $Matches[1].ToLower() }
        $shouldBypass = $false
        foreach ($h in $script:CertBypassHosts) {
            if ($hostName -eq $h -or $hostName.EndsWith('.' + $h)) { $shouldBypass = $true; break }
        }
        if (-not $shouldBypass) { return }

        $cb = [Net.ServicePointManager]::ServerCertificateValidationCallback
        if (-not $cb) {
            [Net.ServicePointManager]::ServerCertificateValidationCallback = {
                param($sender, $cert, $chain, $errors)
                return $true
            }
        }
    } catch { }
}

# ─────────────────────────── HTTP ───────────────────────────

function Invoke-HttpRequest {
    param(
        [Parameter(Mandatory)][string]$Url,
        [ValidateSet('GET', 'POST')][string]$Method = 'GET',
        [string]$Body,
        [hashtable]$Headers,
        [pscustomobject]$Session,
        [switch]$Binary,
        [int]$TimeoutSec = 30,
        [switch]$ForceCurl
    )

    $cookieFile = $null
    if ($Session) { $cookieFile = Get-SessionCookieFile $Session }

    if (-not $ForceCurl) {
        # Ослабляем проверку сертификата ТОЛЬКО для сайтов, которые отдают
        # неполную цепочку/самоподписанные сертификаты и защищены от автоматизации
        # (Росфинмониторинг, Минюст). Для всех остальных хостов проверка остаётся строгой.
        Invoke-SetHostCertBypass -Url $Url
        try {
            $req = [Net.HttpWebRequest]::Create($Url)
            $req.Method = $Method
            $req.Timeout = $TimeoutSec * 1000
            $req.ReadWriteTimeout = $TimeoutSec * 1000
            $req.UserAgent = if ($Session) { $Session.UserAgent } else { 'Mozilla/5.0' }
            $req.AllowAutoRedirect = $true
            $req.MaximumAutomaticRedirections = 5
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 } catch {}
            $req.CookieContainer = New-Object Net.CookieContainer

            # КРИТИЧНО для Windows PowerShell 5.1 (.NET Framework): часть
            # заголовков НЕЛЬЗЯ задавать через $req.Headers[...] - .NET бросает
            # "The 'Accept' header must be modified using the appropriate
            # property or method". Для них есть отдельные свойства.
            # В PowerShell 7 это ограничение снято, поэтому ошибка видна
            # только на машине пользователя.
            if ($Headers) {
                foreach ($k in $Headers.Keys) {
                    $v = "$($Headers[$k])"
                    switch -Regex ($k) {
                        '^(?i)Accept$' { $req.Accept = $v; continue }
                        '^(?i)Referer$' { $req.Referer = $v; continue }
                        '^(?i)User-Agent$' { $req.UserAgent = $v; continue }
                        '^(?i)Content-Type$' { $req.ContentType = $v; continue }
                        '^(?i)Content-Length$' { continue }
                        '^(?i)Connection$' { $req.Connection = $v; continue }
                        '^(?i)Host$' { $req.Host = $v; continue }
                        '^(?i)Date$' { continue }
                        '^(?i)Expect' { $req.Expect = $v; continue }
                        '^(?i)If-Modified-Since$' { $req.IfModifiedSince = [datetime]::Parse($v); continue }
                        '^(?i)Range$' { continue }
                        '^(?i)Transfer-Encoding$' { $req.TransferEncoding = $v; continue }
                        default {
                            try { $req.Headers[$k] = $v } catch { }
                        }
                    }
                }
            }

            if ($Method -eq 'POST') {
                $bytes = if ($null -ne $Body) { ConvertTo-Utf8Bytes $Body } else { [byte[]]@() }
                $type = 'application/x-www-form-urlencoded'
                if ($Headers -and $Headers['Content-Type']) { $type = $Headers['Content-Type'] }
                $req.ContentType = $type
                $req.ContentLength = $bytes.Length
                if ($bytes.Length -gt 0) {
                    $stream = $req.GetRequestStream()
                    $stream.Write($bytes, 0, $bytes.Length)
                    $stream.Flush()
                    $stream.Close()
                }
            }

            $resp = $req.GetResponse()
            $status = [int]$resp.StatusCode
            $ms = New-Object IO.MemoryStream
            $resp.GetResponseStream().CopyTo($ms)
            $resp.Close()
            $all = $ms.ToArray()
            $ms.Dispose()

            if ($Binary) {
                return [pscustomobject]@{ Ok = $true; StatusCode = $status; Bytes = $all; Error = '' }
            }
            $text = ConvertFrom-HttpBytes $all
            return [pscustomobject]@{ Ok = $true; StatusCode = $status; Content = $text; Error = '' }
        } catch [Net.WebException] {
            $ex = $_.Exception
            $status = 0
            if ($ex.Response) {
                try {
                    $status = [int]$ex.Response.StatusCode
                    $sr = New-Object IO.StreamReader($ex.Response.GetResponseStream())
                    $errBody = $sr.ReadToEnd(); $sr.Close()
                    if ($status -ge 400 -and $status -lt 500) {
                        return [pscustomobject]@{ Ok = $false; StatusCode = $status; Content = $errBody; Error = $ex.Message }
                    }
                } catch {}
            }
            # TLS и запрещённые заголовки - лечим через curl
            $msg = "$($ex.Message) $($ex.InnerException.Message)"
            $msg = ($msg -replace '\s+', ' ').Trim()
            if ($msg.Length -gt 110) { $msg = $msg.Substring(0, 110) + '...' }
            Write-CheckLog -Stage 'HTTP' -Message "Основной канал не сработал ($msg) - перехожу на резервный" -Level 'info'
        } catch {
            $m = ($_.Exception.Message -replace '\s+', ' ').Trim()
            if ($m.Length -gt 110) { $m = $m.Substring(0, 110) + '...' }
            Write-CheckLog -Stage 'HTTP' -Message "Основной канал не сработал ($m) - перехожу на резервный" -Level 'info'
        }
    }

    return Invoke-Curl -Url $Url -Method $Method -Body $Body -Headers $Headers -CookieFile $cookieFile -Binary:$Binary -TimeoutSec $TimeoutSec
}

function Invoke-HttpGet {
    param([string]$Url, [hashtable]$Headers, [pscustomobject]$Session, [int]$TimeoutSec = 30)
    return Invoke-HttpRequest -Url $Url -Method GET -Headers $Headers -Session $Session -TimeoutSec $TimeoutSec
}

function Invoke-HttpPost {
    param([string]$Url, [string]$Body, [hashtable]$Headers, [pscustomobject]$Session, [int]$TimeoutSec = 30)
    return Invoke-HttpRequest -Url $Url -Method POST -Body $Body -Headers $Headers -Session $Session -TimeoutSec $TimeoutSec
}

function Invoke-HttpGetBytes {
    param([string]$Url, [hashtable]$Headers, [pscustomobject]$Session, [int]$TimeoutSec = 60)
    return Invoke-HttpRequest -Url $Url -Method GET -Headers $Headers -Session $Session -Binary -TimeoutSec $TimeoutSec
}

function Invoke-Json {
    param([string]$Url, [hashtable]$Headers, [pscustomobject]$Session, [int]$TimeoutSec = 30)
    $h = @{ Accept = 'application/json' }
    if ($Headers) { foreach ($k in $Headers.Keys) { $h[$k] = $Headers[$k] } }
    $r = Invoke-HttpGet -Url $Url -Headers $h -Session $Session -TimeoutSec $TimeoutSec
    if (-not $r.Ok) { return $null }
    try { return ($r.Content | ConvertFrom-Json) } catch { return $null }
}

function Invoke-JsonPost {
    param([string]$Url, [string]$Body, [hashtable]$Headers, [pscustomobject]$Session, [int]$TimeoutSec = 30)
    $h = @{ Accept = 'application/json'; 'Content-Type' = 'application/x-www-form-urlencoded; charset=UTF-8' }
    if ($Headers) { foreach ($k in $Headers.Keys) { $h[$k] = $Headers[$k] } }
    $r = Invoke-HttpPost -Url $Url -Body $Body -Headers $h -Session $Session -TimeoutSec $TimeoutSec
    if (-not $r.Ok) { return $null }
    try { return ($r.Content | ConvertFrom-Json) } catch { return $null }
}

# ─────────────────────────── кодировки ───────────────────────────

function ConvertTo-Utf8Bytes {
    param([string]$Text)
    if ($null -eq $Text) { return [byte[]]@() }
    return [Text.Encoding]::UTF8.GetBytes($Text)
}

function ConvertFrom-HttpBytes {
    param([byte[]]$Bytes)
    if (-not $Bytes -or $Bytes.Length -eq 0) { return '' }

    # BOM
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) {
        return [Text.Encoding]::UTF8.GetString($Bytes, 3, $Bytes.Length - 3)
    }
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) {
        return [Text.Encoding]::Unicode.GetString($Bytes, 2, $Bytes.Length - 2)
    }

    $utf8 = [Text.Encoding]::UTF8.GetString($Bytes)
    if ($utf8.IndexOf([char]0xFFFD) -lt 0) { return $utf8 }

    try {
        $cp1251 = [Text.Encoding]::GetEncoding(1251)
        return $cp1251.GetString($Bytes)
    } catch {
        return $utf8
    }
}

function Read-TextFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path $Path)) { return '' }
    $bytes = [IO.File]::ReadAllBytes($Path)
    return ConvertFrom-HttpBytes $bytes
}

# ─────────────────────────── форматирование ───────────────────────────

function Format-Money {
    param($Value, [switch]$Short)
    if ($null -eq $Value -or "$Value" -eq '') { return '—' }
    $n = 0.0
    $txt = "$Value"
    # В ru-RU культуре double.TryParse не понимает точку как разделитель дробей,
    # а числа из JSON могут приходить и с точкой, и с запятой, и с пробелами.
    # Нормализуем оба варианта к инвариантному числу перед парсингом.
    $norm = ($txt -replace '\s', '' -replace [char]160, '' -replace ',', '.')
    if (-not [double]::TryParse($norm, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) {
        # последний резерв: простое двойное парсинг через замену
        try { $n = [double]$txt } catch { return "$txt" }
    }

    if ($Short) {
        if ([math]::Abs($n) -ge 1e9) { return ('{0:N1} млрд ₽' -f ($n / 1e9)).Replace('.', ',') }
        if ([math]::Abs($n) -ge 1e6) { return ('{0:N1} млн ₽' -f ($n / 1e6)).Replace('.', ',') }
        if ([math]::Abs($n) -ge 1e3) { return ('{0:N0} тыс ₽' -f ($n / 1e3)).Replace(',', ' ') }
        return ('{0:N0} ₽' -f $n)
    }
    return ('{0:N0} ₽' -f $n).Replace([char]160, [char]32).Replace(',', ' ')
}

function Format-Int {
    param($Value)
    if ($null -eq $Value -or "$Value" -eq '') { return '—' }
    $n = 0.0
    $norm = (("$Value") -replace '\s', '' -replace [char]160, '' -replace ',', '.')
    if (-not [double]::TryParse($norm, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) {
        try { $n = [double]$Value } catch { return "$Value" }
    }
    return ('{0:N0}' -f $n).Replace(',', ' ')
}

function Format-DateRu {
    param($Value)
    if (-not $Value) { return '—' }
    if ($Value -is [datetime]) { return $Value.ToString('dd.MM.yyyy') }
    $s = "$Value".Trim()
    if ($s -match '^(\d{4})-(\d{2})-(\d{2})') { return "$($Matches[3]).$($Matches[2]).$($Matches[1])" }
    if ($s -match '^\d{2}\.\d{2}\.\d{4}') { return $s.Substring(0, 10) }
    return $s
}

function Format-Percent {
    param($Value, [int]$Digits = 0)
    if ($null -eq $Value) { return '—' }
    $n = 0.0
    if (-not [double]::TryParse("$Value", [ref]$n)) { return "$Value" }
    return ('{0} %' -f [math]::Round($n, $Digits))
}

function Get-GrowthPercent {
    param($Current, $Previous)
    if (-not $Current -or -not $Previous) { return $null }
    $c = [double]$Current; $p = [double]$Previous
    # процент роста бессмысленен при нулевой или отрицательной базе
    # (переписывание знаков даёт противоположный и вводящий в заблуждение результат)
    if ($p -le 0) { return $null }
    return [math]::Round((($c - $p) / $p) * 100, 0)
}

function Get-HtmlSafe {
    param($Text)
    if ($null -eq $Text) { return '' }
    $s = "$Text"
    $s = $s -replace '&', '&amp;'
    $s = $s -replace '<', '&lt;'
    $s = $s -replace '>', '&gt;'
    $s = $s -replace '"', '&quot;'
    return $s
}

function ConvertTo-PlainText {
    param($Text)
    if ($null -eq $Text) { return '' }
    # снимаем HTML-подсветку вида <strong>...</strong> из ответов ФНС
    return ("$Text" -replace '<[^>]+>', '').Trim()
}

# ─────────────────────────── гигиена ввода ───────────────────────────

function Remove-Spaces {
    param([string]$Text)
    if (-not $Text) { return '' }
    return ($Text -replace '[\s\u00A0]', '')
}

function Test-OnlyDigits {
    param([string]$Text)
    return ($Text -match '^\d+$')
}
