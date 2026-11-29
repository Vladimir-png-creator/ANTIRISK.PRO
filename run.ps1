# run.ps1 - точка входа базовой версии АНТИРИСК PRO.
# Проверка юрлица/ИП по ИНН из открытых источников, сборка карточки и отчёта.
#
# Запуск:
#   .\run.ps1 -Inn 7707083893          # реквизиты + финансы + суды + приставы
#   .\run.ps1 -Inn 7707083893 -OutputJson
#   .\run.ps1 -Inn 366501463744        # ИП
#
# Результат: карточка results/АНТИРИСК_<ИНН>_<дата>.html + json рядом.

param(
    [string]$Inn = '',
    [switch]$OutputJson,
    [switch]$KeepCache
)

# ---- Пути ----
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$OutDir = Join-Path $Root 'out'
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
$CacheDir = Join-Path $Root 'cache'
if (-not (Test-Path $CacheDir)) { New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null }

# ---- Подключаем модули ----
. (Join-Path $Root 'validator.ps1')
. (Join-Path $Root 'core.ps1')
. (Join-Path $Root 'scoring.ps1')
. (Join-Path $Root 'sources\egrul.ps1')
. (Join-Path $Root 'sources\bfo.ps1')
. (Join-Path $Root 'sources\arbitr.ps1')
. (Join-Path $Root 'sources\fssp.ps1')
. (Join-Path $Root 'web\card.ps1')

function Write-Step {
    param([string]$Msg)
    Write-Host ('  ' + $Msg) -ForegroundColor DarkGray
}

# ---- Валидация ИНН ----
if ([string]::IsNullOrWhiteSpace($Inn)) {
    Write-Host 'Укажите ИНН:  .\run.ps1 -Inn <10 или 12 цифр>' -ForegroundColor Yellow
    Write-Host 'Пример ИНН:  7707083893 (юрлицо), 366501463744 (ИП)' -ForegroundColor DarkGray
    exit 1
}

$val = Validate-Inn -Inn $Inn
if (-not $val.Valid) {
    Write-Host ("Некорректный ИНН: " + $val.Message) -ForegroundColor Red
    exit 1
}

$Inn = $Inn.Trim()
Write-Host ('АНТИРИСК PRO · проверка по ИНН ' + $Inn + ' (' + $(if ($val.Type -eq 'org') { 'юрлицо' } else { 'ИП' }) + ')') -ForegroundColor Cyan

# ---- Кэш ----
$cacheFile = Join-Path $CacheDir ($Inn + '.json')
$allData = @{}

# ---- 1. Реквизиты (ЕГРЮЛ/ЕГРИП) ----
Write-Step '→ Реквизиты (ЕГРЮЛ/ЕГРИП)…'
$rek = Get-RequitesByInn -Inn $Inn
if ($rek.Ok) {
    Write-Host ('    ' + $rek.Name) -ForegroundColor Green
    Write-Host (('    ОГРН ' + $rek.Ogrn + ' · ' + $rek.Status) -replace ' {2,}', ' ') -ForegroundColor DarkGray
} else {
    Write-Step ('    Не удалось: ' + $rek.Error)
}

# Скачиваем PDF-выписку ЕГРЮЛ в каталог out/ (рядом с отчётом).
# Должно выполняться ДО сборки $allData['Rekvizity'], чтобы StatementFile попал в отчёт.
# Примечание: полная выписка формируется только для юрлиц (ЕГРЮЛ). У ИП записи в
# ЕГРИП, выписки ЕГРЮЛ по ним нет - поэтому скачиваем только для org.
$statementFile = ''
if ($rek.Ok -and $rek.Type -eq 'org' -and -not [string]::IsNullOrEmpty($rek.Token)) {
    Write-Step '→ Выписка ЕГРЮЛ (PDF)…'
    $stmt = Save-EgrulStatement -Token $rek.Token -OutDir $OutDir -Inn $Inn
    if ($stmt.Ok) {
        $statementFile = [System.IO.Path]::GetFileName($stmt.Path)
        Write-Step ('    Выписка сохранена: ' + $statementFile)
    } else {
        Write-Step ('    Выписку не удалось скачать: ' + $stmt.Error)
    }
}

$allData['Rekvizity'] = @{
    Found = $rek.Ok
    Error = $rek.Error
    Type = $rek.Type
    Inn = $Inn
    Name = $rek.Name
    Ogrn = $rek.Ogrn
    Kpp = $rek.Kpp
    Status = $rek.Status
    Address = $rek.Address
    Opf = $rek.Opf
    Okved = $rek.Okved
    OkvedName = $rek.OkvedName
    RegistrationDate = $rek.RegistrationDate
    Head = $rek.Head
    Founders = $rek.Founders
    Token = $rek.Token
    StatementFile = $statementFile
}

# ---- 2. Финансы (ГИР БО) ----
Write-Step '→ Финансы (ГИР БО)…'
$fin = Get-FinanceByInn -Inn $Inn
$allData['Finance'] = @{
    HasData = $fin.HasData
    Error = $fin.Error
    Years = $fin.Years
    Items = $fin.Items
    IsOrg = $fin.IsOrg
}
if ($fin.HasData) { Write-Step ('    Отчётность найдена, лет: ' + $fin.Years) }
elseif ($fin.IsOrg) { Write-Step '    Отчётность не найдена (или ресурс недоступен)' }
else { Write-Step '    ИП - бухотчётность не сдаётся' }

# ---- 3. Суды (КАД Арбитр) ----
Write-Step '→ Арбитраж (КАД Арбитр)…'
$arb = Get-ArbitrByInn -Inn $Inn
$allData['Arbitr'] = @{
    Status = $arb.Status
    Error = $arb.Error
    Count = $arb.Count
    Cases = $arb.Cases
}
switch ($arb.Status) {
    'found' { Write-Step ('    Найдено дел: ' + $arb.Count) }
    'not_found' { Write-Step '    Дел не найдено' }
    'manual' { Write-Step '    Требуется ручная проверка (КАД защищён)' }
    default { Write-Step ('    ' + $arb.Error) }
}

# ---- 4. Приставы (ФССП) ----
Write-Step '→ Исполнительные производства (ФССП)…'
$fssp = Get-FsspByInn -Inn $Inn
$allData['Fssp'] = @{
    Status = $fssp.Status
    Error = $fssp.Error
    Count = $fssp.Count
    Sum = $fssp.Sum
}
switch ($fssp.Status) {
    'found' { Write-Step ('    Найдено производств: ' + $fssp.Count + ', сумма ' + $fssp.Sum) }
    'not_found' { Write-Step '    Производств не найдено' }
    'captcha' { Write-Step '    ФССП требует капчу - проверьте вручную' }
    default { Write-Step ('    ' + $fssp.Error) }
}

# ---- 5. Скоринг ----
Write-Step '→ Скрининг…'
$scoring = Invoke-Scoring -Data $allData
$allData['Scoring'] = @{
    Score = $scoring.Score
    Color = $scoring.Color
    Verdict = $scoring.Verdict
}
Write-Host ('    Балл: ' + $scoring.Score + ' · ' + $scoring.Verdict) -ForegroundColor $(if ($scoring.Color -eq 'good') { 'Green' } elseif ($scoring.Color -eq 'warn') { 'Yellow' } else { 'Red' })

# ---- 6. Сохранение JSON и HTML-отчёта ----
$stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
$allData['Timestamp'] = (Get-Date).ToString('yyyy-MM-dd HH:mm')

$jsonPath = Join-Path $OutDir ('АНТИРИСК_' + $Inn + '_' + $stamp + '.json')
$allData | ConvertTo-Json -Depth 8 | Set-Content -Path $jsonPath -Encoding utf8
Write-Step ('JSON сохранён: ' + $jsonPath)

$htmlPath = Save-ReportCard -Data $allData -OutDir $OutDir -Stamp $stamp
Write-Step ('HTML-отчёт: ' + $htmlPath)

Write-Host ('Готово. Отчёт: ' + $htmlPath) -ForegroundColor Green

if ($OutputJson) {
    ConvertTo-Json -InputObject $allData -Depth 8
}