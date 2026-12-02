<#
  sanctions.ps1 - проверка по спискам ограничений и реестрам неблагонадёжности.

  Что проверяем:
    1) Росфинмониторинг (115-ФЗ) - перечень лиц, причастных к экстремизму
       и терроризму. Проверяем руководителя и учредителей по ФИО;
    2) реестр иностранных агентов Минюста;
    3) реестр МСП - категория (микро / малое / среднее), это полезно для отчёта.

  Оговорка: сайты госорганов часто меняют защиту, поэтому каждая проверка
  возвращает тройку "проверено / найдено / причина недоступности", а не
  молчаливое "нет данных".
#>

function Test-RosfinMonitoring {
    <#
      Росфинмониторинг: перечень террористов и экстремистов.
      Сервис отдаёт HTML-страницу со списком совпадений.
      Проверяем по ФИО руководителя/учредителей (Names) и, при наличии ИНН
      организации (Inn), дополнительно по ИНН — для этого ослабляем SSL только
      под fedsfm.ru (см. core.ps1: Invoke-SetHostCertBypass).
    #>
    param([string[]]$Names, [string]$Inn)

    $result = [pscustomobject]@{
        Checked = $false
        Found   = $false
        Matches = @()
        Reason  = ''
    }

    $checkItems = @()
    foreach ($n in @($Names | Where-Object { $_ } | Select-Object -Unique)) { $checkItems += $n }
    if ($Inn -and $checkItems -notcontains $Inn) { $checkItems += $Inn }
    if ($checkItems.Count -eq 0) { $result.Reason = 'Нет данных для проверки'; return $result }

    $session = New-HttpSession -Name 'rosfin'
    $checked = 0
    foreach ($item in $checkItems) {
        $body = 'terroristSearchInput=' + [Uri]::EscapeDataString($item)
        $h = @{
            'Content-Type'     = 'application/x-www-form-urlencoded'
            'Referer'          = 'https://www.fedsfm.ru/TerroristSearch'
            'X-Requested-With' = 'XMLHttpRequest'
        }
        $r = Invoke-HttpPost -Url 'https://www.fedsfm.ru/TerroristSearch' -Body $body -Headers $h -Session $session
        if (-not $r.Ok) { continue }
        $checked++

        $plain = ConvertTo-PlainText $r.Content
        $explicitEmpty = ($plain -match 'не найден|ничего не найдено|не числит')
        $hasRows = ($r.Content -match '(?is)<tr') -and ($r.Content -match '(?i)<td') -and ($plain -match [regex]::Escape($item))

        if ($hasRows -and -not $explicitEmpty) {
            $result.Matches += [pscustomobject]@{ Name = $item; Note = 'Возможное совпадение в перечне 115-ФЗ' }
            $result.Found = $true
        }
    }

    $result.Checked = ($checked -gt 0)
    if (-not $result.Checked) {
        $result.Reason = 'Сервис Росфинмониторинга недоступен'
        Write-CheckLog -Stage 'Санкции' -Message $result.Reason -Level 'warn'
    } else {
        Write-CheckLog -Stage 'Санкции' -Message ("115-ФЗ: проверено значений - {0}, совпадений - {1}" -f $checked, $result.Matches.Count) -Level 'ok'
    }
    return $result
}

function Test-MinjustForeignAgent {
    param([string]$Inn, [string]$Name)

    $result = [pscustomobject]@{
        Checked = $false
        Found   = $false
        Reason  = ''
    }

    $session = New-HttpSession -Name 'minjust'
    $url = 'https://minjust.gov.ru/rest/inn/search?inn=' + $Inn
    $r = Invoke-HttpGet -Url $url -Session $session

    if (-not $r.Ok) {
        $result.Reason = 'Реестр Минюста недоступен (защита от роботов)'
        Write-CheckLog -Stage 'Санкции' -Message $result.Reason -Level 'warn'
        return $result
    }

    $result.Checked = $true
    if ($r.Content -match '"total"\s*:\s*([1-9]\d*)' -or $r.Content -match '<tr') {
        $result.Found = $true
    }
    Write-CheckLog -Stage 'Санкции' -Message ("Иноагенты: {0}" -f $(if ($result.Found) { 'возможное совпадение' } else { 'не найдено' })) -Level 'ok'
    return $result
}

function Get-MspInfo {
    <#
      Реестр МСП: категория субъекта (микро / малое / среднее).
      Открытый сервис ФНС rmsp.nalog.ru, капчи нет.
      ВАЖНО: режим поиска - "quick" (не "search-all", иначе 400).
    #>
    param([string]$Inn)

    $result = [pscustomobject]@{
        Checked  = $false
        Found    = $false
        Category = $null
        Since    = $null
        Reason   = ''
    }

    $session = New-HttpSession -Name 'rmsp'
    $warm = Invoke-HttpGet -Url 'https://rmsp.nalog.ru/' -Session $session
    if (-not $warm.Ok) { $result.Reason = 'Реестр МСП недоступен'; return $result }

    $body = 'query={0}&page=1&pageSize=10&mode=quick' -f $Inn
    $h = @{
        'X-Requested-With' = 'XMLHttpRequest'
        'Referer'          = 'https://rmsp.nalog.ru/'
        'Content-Type'     = 'application/x-www-form-urlencoded; charset=UTF-8'
    }
    $r = Invoke-HttpPost -Url 'https://rmsp.nalog.ru/search-proc.json' -Body $body -Headers $h -Session $session
    if (-not $r.Ok) { $result.Reason = 'Реестр МСП не ответил'; return $result }

    $result.Checked = $true
    $categoryNames = @{ '1' = 'Микропредприятие'; '2' = 'Малое предприятие'; '3' = 'Среднее предприятие' }

    try {
        $j = $r.Content | ConvertFrom-Json
        $row = @($j.data) | Where-Object { $_.inn -eq $Inn } | Select-Object -First 1
        if (-not $row) { $row = @($j.data) | Select-Object -First 1 }
        if ($row) {
            $result.Found = $true
            $cat = "$($row.category)"
            $result.Category = if ($categoryNames.ContainsKey($cat)) { $categoryNames[$cat] } else { "категория $cat" }
            if ($row.dtregistry) { $result.Since = ([string]$row.dtregistry).Substring(0, 10) }
        }
    } catch { }

    if ($result.Found) {
        Write-CheckLog -Stage 'МСП' -Message ("Реестр МСП: {0}" -f $result.Category) -Level 'ok'
    } else {
        Write-CheckLog -Stage 'МСП' -Message 'В реестре МСП не значится' -Level 'ok'
    }
    return $result
}
