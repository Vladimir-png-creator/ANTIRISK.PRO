<#
  check.ps1 - консольная проверка контрагента (ЮЛ или ИП).

  Примеры:
    .\check.ps1 -Inn 3665824691
    .\check.ps1 -Query "ООО Камышинка"
    .\check.ps1 -Inn 3665824691 -Pdf
    .\check.ps1 -Inn 3665824691 -Json
    .\check.ps1 -Inn 3665824691 -NoVypiska
  .\check.ps1 -Inn 3665824691 -FedresursMode prod -FedresursLogin <логин> -FedresursPassword <пароль>

  Проходит все источники, печатает находки по блокам, сохраняет HTML-отчёт
  (и PDF, если попросить).
#>

[CmdletBinding()]
param(
    [string]$Inn,
    [string]$Query,
    [ValidateSet('ЮЛ', 'ИП', 'Любой')][string]$Kind = 'Любой',
    [string]$OutDir = '',
    [switch]$Pdf,
    [switch]$Json,
    [switch]$NoVypiska,
    [switch]$Quiet,
    [ValidateSet('demo', 'prod', 'off')][string]$FedresursMode = 'demo',
    [string]$FedresursLogin,
    [string]$FedresursPassword
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. (Join-Path $root 'engine.ps1')
. (Join-Path $root 'report.ps1')
. (Join-Path $root 'pdf.ps1')

if (-not $OutDir) { $OutDir = Join-Path $root 'out' }

$target = if ($Query) { $Query } elseif ($Inn) { $Inn } else { '' }
if (-not $target) {
    Write-Host 'Укажите -Inn или -Query.' -ForegroundColor Yellow
    Write-Host 'Пример: .\check.ps1 -Inn 3665824691 -Pdf' -ForegroundColor Gray
    exit 1
}

if (-not $Quiet) {
    Write-Host ''
    Write-Host '  АНТИРИСК PRO - проверка контрагента' -ForegroundColor Cyan
    Write-Host "  Объект: $target" -ForegroundColor Gray
    Write-Host ''
}

$d = Invoke-ContractorCheck -Query $target -Kind $Kind -SkipVypiska:$NoVypiska `
    -FedresursMode $FedresursMode -FedresursLogin $FedresursLogin -FedresursPassword $FedresursPassword

if (-not $d) {
    Write-Host 'Не удалось разобрать запрос.' -ForegroundColor Red
    exit 1
}
if ($d.Error -or -not $d.Subject.Inn) {
    $msg = if ($d.Error) { $d.Error } else { $d.Subject.Error }
    Write-Host ("Ошибка: {0}" -f $msg) -ForegroundColor Red
    exit 1
}

$s = $d.Subject

if (-not $Quiet) {
    Write-Host ("  {0}" -f $s.ShortName) -ForegroundColor White
    Write-Host ("  ИНН {0}  ОГРН {1}" -f $s.Inn, $s.Ogrn) -ForegroundColor Gray
    Write-Host ('  ' + ('-' * 62)) -ForegroundColor DarkGray

    $riskColor = switch ($d.Risk.Level) {
        'high' { 'Red' }
        'medium' { 'Yellow' }
        default { 'Green' }
    }
    Write-Host ("  Риск: {0} (баллов {1})" -f $d.Risk.LevelText, $d.Risk.Score) -ForegroundColor $riskColor

    if (@($d.Risk.Findings).Count -gt 0) {
        foreach ($f in $d.Risk.Findings) {
            $mark = if ($f.Critical) { '!!' } else { ' !' }
            Write-Host ("  {0} {1}: {2}" -f $mark, $f.Title, $f.Detail) -ForegroundColor $riskColor
        }
    } else {
        Write-Host '  Факторов риска не выявлено' -ForegroundColor Green
    }

    if (@($d.Risk.Unavailable).Count -gt 0) {
        Write-Host ("  Не проверено: {0}" -f ($d.Risk.Unavailable -join ', ')) -ForegroundColor DarkYellow
    }

    Write-Host ''
    Write-Host '  Финансы и налоги' -ForegroundColor Cyan
    if ($d.Finance -and $d.Finance.Available) {
        Write-Host ("    Выручка {0} год: {1}" -f $d.Finance.Year, (Format-Money $d.Finance.Revenue -Short))
        Write-Host ("    Прибыль: {0}" -f (Format-Money $d.Finance.Profit -Short))
        $margin = if ($null -ne $d.Finance.Margin) { "$($d.Finance.Margin) %" } else { '-' }
        Write-Host ("    Рентабельность: {0}" -f $margin)
    } else {
        Write-Host '    Отчётность не опубликована' -ForegroundColor DarkGray
    }
    if ($d.Nalog -and $d.Nalog.Available -and $d.Nalog.LatestTax) {
        Write-Host ("    Налоги за {0}: {1}" -f $d.Nalog.LatestTax.Year, (Format-Money $d.Nalog.LatestTax.Total -Short))
        $arr = if ($d.Nalog.HasArrear) { Format-Money $d.Nalog.ArrearTotal } else { 'нет' }
        Write-Host ("    Недоимка: {0}" -f $arr)
        if ($d.Nalog.LatestEmployees) {
            Write-Host ("    Сотрудников: {0} (среднесписочная, {1})" -f $d.Nalog.LatestEmployees.Count, $d.Nalog.LatestEmployees.Year)
        }
    }

    Write-Host ''
    Write-Host '  Реестры' -ForegroundColor Cyan
    $dq = if ($d.Disqualified -and $d.Disqualified.Checked) { if ($d.Disqualified.Found) { 'НАЙДЕНО' } else { 'нет' } } else { 'не проверено' }
    $rm = if ($d.Restraint -and $d.Restraint.Checked) { if ($d.Restraint.Found) { 'НАЙДЕНО' } else { 'нет' } } else { 'не проверено' }
    $sn = if ($d.Sanctions -and $d.Sanctions.Checked) { if ($d.Sanctions.Found) { 'СОВПАДЕНИЕ' } else { 'нет' } } else { 'не проверено' }
    $bk = if ($d.Bankruptcy -and $d.Bankruptcy.Available) { if ($d.Bankruptcy.Found) { 'НАЙДЕНО' } else { 'нет' } } else { 'не проверено' }
    Write-Host ("    Дисквалификация: {0}" -f $dq)
    Write-Host ("    Обеспечительные меры: {0}" -f $rm)
    Write-Host ("    115-ФЗ: {0}" -f $sn)
    Write-Host ("    Банкротство: {0}" -f $bk)
    if ($s.MspCategory) { Write-Host ("    МСП: {0}" -f $s.MspCategory) }
    Write-Host ''
}

# ── сохранение
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
$safeName = ($s.Inn + '_' + ($s.ShortName -replace '[^\w\-]', '_'))
$htmlPath = Join-Path $OutDir ("report_$safeName.html")

Save-ReportHtml -Data $d -OutPath $htmlPath | Out-Null
if (-not $Quiet) { Write-Host ("  HTML: {0}" -f $htmlPath) -ForegroundColor Green }

if ($Pdf) {
    $pdfPath = Join-Path $OutDir (Get-ReportPdfName -Data $d)
    if (Save-HtmlToPdf -HtmlPath $htmlPath -PdfPath $pdfPath) {
        if (-not $Quiet) { Write-Host ("  PDF:  {0}" -f $pdfPath) -ForegroundColor Green }
    } else {
        Write-Host '  PDF не создан: нужен Microsoft Edge или Google Chrome.' -ForegroundColor DarkYellow
    }
}

if ($Json) {
    $jsonPath = [IO.Path]::ChangeExtension($htmlPath, '.json')
    $export = [pscustomobject]@{
        Subject      = $s
        Risk         = $d.Risk
        Summary      = $d.Summary
        Finance      = $d.Finance
        Nalog        = $d.Nalog
        Bankruptcy   = $d.Bankruptcy
        Disqualified = $d.Disqualified
        Restraint    = $d.Restraint
        Sanctions    = $d.Sanctions
        CheckedAt    = (Get-Date).ToString('s')
    }
    [IO.File]::WriteAllText($jsonPath, ($export | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
    if (-not $Quiet) { Write-Host ("  JSON: {0}" -f $jsonPath) -ForegroundColor Green }
}

if (-not $Quiet) {
    $elapsed = ($d.Finished - $d.Started).TotalSeconds
    Write-Host ''
    Write-Host ("  Готово за {0:N1} с" -f $elapsed) -ForegroundColor DarkGray
    Write-Host ''
}

exit 0
