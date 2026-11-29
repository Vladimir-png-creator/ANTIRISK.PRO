# core.ps1 - ядро: TLS, HTTP-запросы, кодировки, общие утилиты.
# Подключается первым; модули-источники используют его функции.

# ---- TLS: в PowerShell 5.1 (.NET Framework) по умолчанию старый протокол,
#      и большие госсайты с ним не соединяются. Включаем всё, что умеет система.
try {
    $protocols = [Net.SecurityProtocolType]::Tls12
    try { $protocols = $protocols -bor [Net.SecurityProtocolType]::Tls11 } catch { }
    try { $protocols = $protocols -bor [Net.SecurityProtocolType]::Tls } catch { }
    try {
        $tls13 = [Enum]::Parse([Net.SecurityProtocolType], 'Tls13')
        $protocols = $protocols -bor $tls13
    } catch { }
    [Net.ServicePointManager]::SecurityProtocol = $protocols
} catch { }

# Часть госресурсов отдаёт неполную цепочку сертификата. Это не наша ошибка,
# проверку сертификата отключаем - только для чтения открытых данных.
try { [Net.ServicePointManager]::ServerCertificateValidationCallback = { $true } } catch { }

$script:UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'
$script:DefaultTimeout = 20
$script:PoliteDelayMs = 400

function Wait-Polite {
    param([int]$Ms = 400)
    if ($Ms -gt 0) { Start-Sleep -Milliseconds $Ms }
}

function ConvertFrom-HtmlBytes {
    <# Байты ответа -> строка. Кодировку берём из BOM, заголовка или подбираем. #>
    param([byte[]]$Bytes, [string]$ContentType = '')
    if ($null -eq $Bytes -or $Bytes.Length -eq 0) { return '' }
    # BOM UTF-8
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) {
        return [System.Text.Encoding]::UTF8.GetString($Bytes, 3, $Bytes.Length - 3)
    }
    $charset = ''
    if ($ContentType -match 'charset\s*=\s*["'']?([A-Za-z0-9\-_]+)') { $charset = $Matches[1] }
    if ([string]::IsNullOrEmpty($charset)) {
        $head = [System.Text.Encoding]::ASCII.GetString($Bytes, 0, [Math]::Min(2048, $Bytes.Length))
        if ($head -match 'charset\s*=\s*["'']?([A-Za-z0-9\-_]+)') { $charset = $Matches[1] }
    }
    if (-not [string]::IsNullOrEmpty($charset) -and $charset -notmatch '^(utf-?8)$') {
        try {
            $enc = [System.Text.Encoding]::GetEncoding($charset)
            if ($enc -ne $null) { return $enc.GetString($Bytes) }
        } catch { }
    }
    $strict = New-Object System.Text.UTF8Encoding($false, $true)
    try { return $strict.GetString($Bytes) } catch { }
    try { return [System.Text.Encoding]::GetEncoding(1251).GetString($Bytes) } catch { }
    return [System.Text.Encoding]::UTF8.GetString($Bytes)
}

function Invoke-HttpRaw {
    <# Один HTTP-запрос с возвратом структуры. Исключений наружу не бросает. #>
    param(
        [string]$Url,
        [string]$Method = 'GET',
        [string]$Body = '',
        [string]$ContentType = 'application/x-www-form-urlencoded',
        [int]$TimeoutSec = 20,
        [hashtable]$Headers = @{},
        $Session = $null
    )
    $result = [pscustomobject]@{ Ok = $false; StatusCode = 0; Text = ''; Error = ''; ContentType = '' }
    if ($TimeoutSec -le 0) { $TimeoutSec = $script:DefaultTimeout }

    $params = @{
        Uri = $Url; Method = $Method; UserAgent = $script:UserAgent
        TimeoutSec = $TimeoutSec; UseBasicParsing = $true
    }
    if ($Session -ne $null) { try { $params['WebSession'] = $Session } catch { } }
    if ($Headers.Count -gt 0) {
        $h = @{}
        foreach ($k in $Headers.Keys) { $h[[string]$k] = [string]$Headers[$k] }
        $params['Headers'] = $h
    }
    if ($Method -eq 'POST') {
        $params['ContentType'] = $ContentType
        if (-not [string]::IsNullOrEmpty($Body)) { $params['Body'] = $Body }
    }

    try {
        $resp = Invoke-WebRequest @params -ErrorAction Stop
        $result.Ok = $true
        $result.StatusCode = [int]$resp.StatusCode
        try { $result.ContentType = [string]$resp.Headers['Content-Type'] } catch { }
        if ($resp.RawContentStream -ne $null) {
            $result.Text = ConvertFrom-HtmlBytes -Bytes $resp.RawContentStream.ToArray() -ContentType $result.ContentType
        } elseif ($resp.Content -ne $null) {
            $result.Text = [string]$resp.Content
        }
    } catch {
        $ex = $_.Exception
        $result.Error = $ex.Message
        try {
            if ($ex.Response -ne $null) {
                $result.StatusCode = [int]$ex.Response.StatusCode
                $rs = $ex.Response.GetResponseStream()
                if ($rs -ne $null) {
                    $ms = New-Object System.IO.MemoryStream
                    $rs.CopyTo($ms)
                    $result.Text = ConvertFrom-HtmlBytes -Bytes $ms.ToArray()
                    $ms.Dispose()
                }
            }
        } catch { }
        if ($result.StatusCode -eq 0) {
            if ($ex.Message -match 'SSL|TLS|certificate') { $result.Error = 'Ошибка защищённого соединения (SSL/TLS)' }
            elseif ($ex.Message -match 'timed out|время ожидания') { $result.Error = 'Истекло время ожидания' }
            elseif ($ex.Message -match 'name or service|удалённый сервер') { $result.Error = 'Не удалось подключиться - проверьте интернет' }
        } else { $result.Error = 'HTTP ' + $result.StatusCode }
    }
    return $result
}

function Get-CurlPath {
    foreach ($name in @('curl.exe', 'curl')) {
        try {
            $c = Get-Command $name -ErrorAction SilentlyContinue
            if ($c -ne $null -and -not [string]::IsNullOrEmpty($c.Source)) { return $c.Source }
        } catch { }
    }
    return $null
}

function Invoke-CurlRequest {
    <# Резервный HTTP через curl.exe (свой TLS-стек). Возвращает ту же структуру,
       что Invoke-HttpRaw. Используется, когда .NET не проходит TLS-рукопожатие
       с госсайтом («Базовое соединение закрыто»). #>
    param(
        [string]$Url, [string]$Method = 'GET', [string]$Body = '',
        [string]$ContentType = 'application/x-www-form-urlencoded',
        [int]$TimeoutSec = 20, [hashtable]$Headers = @{}
    )
    $result = [pscustomobject]@{ Ok = $false; StatusCode = 0; Text = ''; Error = ''; ContentType = '' }
    $curl = Get-CurlPath
    if ([string]::IsNullOrEmpty($curl)) { $result.Error = 'curl не найден'; return $result }

    $outFile = Join-Path ([System.IO.Path]::GetTempPath()) ('ar_out_' + [guid]::NewGuid().ToString('N').Substring(0,8) + '.bin')
    $args = New-Object System.Collections.ArrayList
    [void]$args.Add('-s'); [void]$args.Add('-k'); [void]$args.Add('--max-time'); [void]$args.Add([string]$TimeoutSec)
    [void]$args.Add('-A'); [void]$args.Add($script:UserAgent)
    [void]$args.Add('-o'); [void]$args.Add($outFile)
    [void]$args.Add('-w'); [void]$args.Add('%{http_code}')
    foreach ($k in $Headers.Keys) { [void]$args.Add('-H'); [void]$args.Add(([string]$k + ': ' + [string]$Headers[$k])) }
    if ($Method -eq 'POST') {
        [void]$args.Add('-X'); [void]$args.Add('POST')
        [void]$args.Add('-H'); [void]$args.Add('Content-Type: ' + $ContentType)
        [void]$args.Add('--data-binary'); [void]$args.Add('@-')
    }
    [void]$args.Add($Url)

    $quoted = @()
    foreach ($a in $args) {
        $val = [string]$a
        if ($val -match '[\s{}"&|<>^]') { $val = '"' + $val.Replace('"', '\"') + '"' }
        $quoted += $val
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $curl
    $psi.Arguments = ($quoted -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = ($Method -eq 'POST')
    $psi.CreateNoWindow = $true

    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        if ($Method -eq 'POST' -and -not [string]::IsNullOrEmpty($Body)) {
            $stdin = $proc.StandardInput
            $stdin.BaseStream.Write([System.Text.Encoding]::UTF8.GetBytes($Body))
            $stdin.Close()
        }
        $codeText = $proc.StandardOutput.ReadToEnd()
        $errText = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit(($TimeoutSec + 5) * 1000) | Out-Null

        $code = 0
        if ([int]::TryParse(($codeText.Trim()), [ref]$code)) { $result.StatusCode = $code }
        if (Test-Path -LiteralPath $outFile) {
            $bytes = [System.IO.File]::ReadAllBytes($outFile)
            if ($bytes.Length -gt 0) { $result.Text = ConvertFrom-HtmlBytes -Bytes $bytes }
        }
        $result.Ok = ($result.StatusCode -ge 200 -and $result.StatusCode -lt 300)
        if (-not $result.Ok) { $result.Error = if ($errText) { $errText.Trim() } else { 'HTTP ' + $result.StatusCode } }
    } catch {
        $result.Error = 'curl: ' + $_.Exception.Message
    } finally {
        if ($proc -ne $null) { try { $proc.Dispose() } catch { } }
        try { if (Test-Path -LiteralPath $outFile) { Remove-Item -LiteralPath $outFile -Force } } catch { }
    }
    return $result
}

function Invoke-HttpGet {
    param([string]$Url, [int]$TimeoutSec = 0, [hashtable]$Headers = @{}, $Session = $null)
    if ($TimeoutSec -le 0) { $TimeoutSec = $script:DefaultTimeout }
    $r = Invoke-HttpRaw -Url $Url -Method 'GET' -TimeoutSec $TimeoutSec -Headers $Headers -Session $Session
    if (-not $r.Ok -and $r.StatusCode -eq 0) {
        $isTls = ($r.Error -match 'SSL|TLS|соединение|connection|базовое')
        if ($isTls -and (Get-CurlPath)) {
            $c = Invoke-CurlRequest -Url $Url -Method 'GET' -TimeoutSec $TimeoutSec -Headers $Headers
            if ($c.Ok) { return $c }
        }
    }
    return $r
}

function Invoke-HttpPost {
    param([string]$Url, [string]$Body = '', [string]$ContentType = 'application/x-www-form-urlencoded',
          [int]$TimeoutSec = 0, [hashtable]$Headers = @{}, $Session = $null)
    if ($TimeoutSec -le 0) { $TimeoutSec = $script:DefaultTimeout }
    $r = Invoke-HttpRaw -Url $Url -Method 'POST' -Body $Body -ContentType $ContentType `
        -TimeoutSec $TimeoutSec -Headers $Headers -Session $Session
    if (-not $r.Ok -and $r.StatusCode -eq 0) {
        $isTls = ($r.Error -match 'SSL|TLS|соединение|connection|базовое')
        if ($isTls -and (Get-CurlPath)) {
            $c = Invoke-CurlRequest -Url $Url -Method 'POST' -Body $Body -ContentType $ContentType `
                -TimeoutSec $TimeoutSec -Headers $Headers
            if ($c.Ok) { return $c }
        }
    }
    return $r
}

function New-HttpSession {
    try { return (New-Object Microsoft.PowerShell.Commands.WebRequestSession) } catch { return $null }
}

function ConvertTo-UrlEncoded {
    param([hashtable]$Data)
    $pairs = @()
    foreach ($k in $Data.Keys) {
        $pairs += ([System.Uri]::EscapeDataString([string]$k) + '=' + [System.Uri]::EscapeDataString([string]$Data[$k]))
    }
    return ($pairs -join '&')
}

function ConvertTo-JsonCompact {
    param($Data)
    return (ConvertTo-Json -InputObject $Data -Compress -Depth 8)
}

function Remove-HtmlTags {
    param([string]$Html)
    if ([string]::IsNullOrEmpty($Html)) { return '' }
    $s = [regex]::Replace($Html, '(?s)<script.*?</script>', ' ')
    $s = [regex]::Replace($s, '(?s)<style.*?</style>', ' ')
    $s = [regex]::Replace($s, '<[^>]+>', ' ')
    $s = $s.Replace('&nbsp;', ' ').Replace('&amp;', '&').Replace('&lt;', '<').Replace('&gt;', '>').Replace('&quot;', '"')
    $s = [regex]::Replace($s, '\s+', ' ')
    return $s.Trim()
}

function Get-TextBetween {
    param([string]$Text, [string]$Start, [string]$End, [int]$From = 0)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $i = $Text.IndexOf($Start, $From)
    if ($i -lt 0) { return '' }
    $i += $Start.Length
    if ([string]::IsNullOrEmpty($End)) { return $Text.Substring($i) }
    $j = $Text.IndexOf($End, $i)
    if ($j -lt 0) { return '' }
    return $Text.Substring($i, $j - $i)
}

function ConvertTo-DateRu {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $t = $Text.Trim()
    if ($t -match '^(\d{2})\.(\d{2})\.(\d{4})$') { return $t }
    if ($t -match '^(\d{2})\.(\d{2})\.(\d{4})\s+\d{2}:\d{2}:\d{2}') { return ($Matches[1] + '.' + $Matches[2] + '.' + $Matches[3]) }
    if ($t -match '^(\d{4})-(\d{2})-(\d{2})') { return ($Matches[3] + '.' + $Matches[2] + '.' + $Matches[1]) }
    if ($t -match '^(\d{2})/(\d{2})/(\d{4})$') { return ($Matches[1] + '.' + $Matches[2] + '.' + $Matches[3]) }
    try { return ([datetime]$t).ToString('dd.MM.yyyy') } catch { }
    return ''
}

# Единый ввод числа из разных форматов («1 234 567,89» , «1234567.89»)
function ConvertTo-Decimal {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return 0.0 }
    $s = $Text.Trim()
    $s = $s -replace '\s', ''
    $s = $s -replace '\u00A0', ''
    $neg = $false
    if ($s.StartsWith('(') -and $s.EndsWith(')')) { $neg = $true; $s = $s.Trim('(', ')') }
    elseif ($s.StartsWith('-')) { $neg = $true; $s = $s.Substring(1) }
    $s = $s -replace 'руб\.?', '' -replace '₽', '' -replace 'р\.', ''
    $s = $s.Trim()
    # «1 234,56» -> точка
    if ($s -match ',') {
        $s = $s -replace '\.', ''
        $s = $s -replace ',', '.'
    }
    $val = 0.0
    if ([double]::TryParse($s, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$val)) {
        if ($neg) { $val = -$val }
        return $val
    }
    return 0.0
}