<#
  pdf.ps1 - сохранение HTML-отчёта в PDF.

  Печатаем через headless-браузер (Edge или Chrome): это даёт ту же вёрстку,
  что видит человек на экране, без внешних библиотек.
  -k/--no-sandbox для Windows не нужен, добавляем только на Linux.

  Если браузер не найден, возвращаем $false - вызывающий код оставит только HTML
  и предупредит пользователя, а не упадёт.
#>

function Get-PdfBrowser {
    $candidates = @(
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
        "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
        "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    foreach ($name in @('msedge', 'chrome', 'chromium', 'google-chrome', 'chromium-browser')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    return $null
}

function Test-PdfSupport {
    $b = Get-PdfBrowser
    return [pscustomobject]@{
        Available = [bool]$b
        Path      = $b
        Reason    = if ($b) { '' } else { 'Не найден Microsoft Edge или Google Chrome - PDF не сформировать' }
    }
}

function Save-HtmlToPdf {
    param(
        [Parameter(Mandatory)][string]$HtmlPath,
        [Parameter(Mandatory)][string]$PdfPath,
        [int]$TimeoutSec = 60
    )

    $browser = Get-PdfBrowser
    if (-not $browser) {
        Write-CheckLog -Stage 'PDF' -Message 'Не найден браузер для печати в PDF (нужен Edge или Chrome)' -Level 'warn'
        return $false
    }

    $htmlFull = (Resolve-Path $HtmlPath).Path
    $pdfFull = if (Test-Path $PdfPath) { (Resolve-Path $PdfPath).Path } else { [IO.Path]::GetFullPath($PdfPath) }

    # Отчёт содержит свёрнутые таблицы «Подробно» (<details>). Закрытый <details>
    # headless-браузер в PDF НЕ печатает (это проверено), поэтому перед печатью
    # готовим временную копию HTML с раскрытыми <details>. Исходный файл не трогаем —
    # в браузере таблицы остаются свёрнутыми и открываются кликом по «Подробно».
    $printHtml = $htmlFull
    $tempHtml = $null
    try {
        $raw = [IO.File]::ReadAllText($htmlFull)
        if ($raw -match '<details class="details">') {
            $tempHtml = Join-Path ([IO.Path]::GetTempPath()) ('antirisk_print_' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.html')
            $expanded = $raw -replace '<details class="details">', '<details class="details" open>'
            [IO.File]::WriteAllText($tempHtml, $expanded, (New-Object Text.UTF8Encoding($false)))
            $printHtml = $tempHtml
        }
    } catch {
        $printHtml = $htmlFull
    }
    $pdfDir = Split-Path -Parent $pdfFull
    if ($pdfDir -and -not (Test-Path $pdfDir)) { New-Item -ItemType Directory -Path $pdfDir -Force | Out-Null }
    if (Test-Path $pdfFull) { Remove-Item -LiteralPath $pdfFull -Force -ErrorAction SilentlyContinue }

    # ВАЖНО: ([Uri]$path).AbsoluteUri в PowerShell 7 для локального пути
    # отдаёт пустую строку, и браузер открывает стартовую страницу вместо отчёта.
    # Собираем file:/// вручную.
    $uri = 'file:///' + ($printHtml -replace '\\', '/')
    # временный профиль, чтобы не конфликтовать с запущенным браузером пользователя
    $profile = Join-Path ([IO.Path]::GetTempPath()) ('antirisk_pdf_' + [guid]::NewGuid().ToString('N').Substring(0, 8))

    $args = @(
        '--headless=new',
        '--disable-gpu',
        '--no-first-run',
        '--no-default-browser-check',
        '--no-pdf-header-footer',
        '--virtual-time-budget=8000',
        "--user-data-dir=$profile",
        "--print-to-pdf=$pdfFull",
        $uri
    )
    # --no-sandbox нужен только вне Windows (в Linux под root Chrome иначе
    # падает с "Running as root without --no-sandbox is not supported")
    $isWindowsOs = $false
    if ($PSVersionTable.PSVersion.Major -ge 6) { $isWindowsOs = $IsWindows }
    else { $isWindowsOs = ($env:OS -eq 'Windows_NT') }
    if (-not $isWindowsOs) { $args = @('--no-sandbox') + $args }

    try {
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $browser
        $psi.Arguments = ($args | ForEach-Object {
                if ($_ -match '[\s]') { '"' + $_ + '"' } else { $_ }
            }) -join ' '
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $false
        $psi.RedirectStandardError = $false
        $proc = [Diagnostics.Process]::Start($psi)
        if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
            try { $proc.Kill() } catch { }
            Write-CheckLog -Stage 'PDF' -Message "Браузер не закончил печать за $TimeoutSec с" -Level 'warn'
        }
    } catch {
        Write-CheckLog -Stage 'PDF' -Message "Не удалось запустить браузер: $($_.Exception.Message)" -Level 'warn'
    } finally {
        if (Test-Path $profile) {
            Start-Sleep -Milliseconds 400
            Remove-Item -LiteralPath $profile -Recurse -Force -ErrorAction SilentlyContinue
        }
        if ($tempHtml -and (Test-Path -LiteralPath $tempHtml)) {
            Remove-Item -LiteralPath $tempHtml -Force -ErrorAction SilentlyContinue
        }
    }

    if (-not (Test-Path $pdfFull)) {
        Write-CheckLog -Stage 'PDF' -Message 'PDF не создан' -Level 'warn'
        return $false
    }

    $size = (Get-Item $pdfFull).Length
    if ($size -lt 500) {
        Write-CheckLog -Stage 'PDF' -Message "PDF подозрительно мал ($size байт) - вероятно, пустой" -Level 'warn'
        return $false
    }

    Write-CheckLog -Stage 'PDF' -Message ("PDF готов: {0:N0} КБ" -f ($size / 1KB)) -Level 'ok'
    return $true
}
