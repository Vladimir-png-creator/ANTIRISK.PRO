<#
  nalog.ps1 - налоговые сведения из «Прозрачного бизнеса» (pb.nalog.ru).

  Схема сервиса (проверено вживую):
    POST /search-proc.json   queryAll=<ИНН>&mode=search-all&page=1&pageSize=10
         -> {id, captchaRequired:false}
    POST /search-proc.json   id=<id>&method=get-response
         -> {ul:{data:[...]}} - карточка со ссылкой и token для company-proc
    POST /company-proc.json  token=<token>&method=get-request
         -> {id, token}
    POST /company-proc.json  token=<token>&id=<id>&method=get-response
         -> {arrear, taxpay, sschr, form1, taxmode, offense, masaddress, ...}

  Что берём:
    taxpay - уплаченные налоги и взносы по видам (по годам);
    arrear - недоимка и задолженность по пеням (записи без "empty");
    sschr  - среднесписочная численность;
    form1  - доходы и расходы по бухотчётности (дубль ГИР БО, но полезен);
    taxmode- применяемые спецрежимы;
    offense- годы с фактами непредставления отчётности более года.
#>

$script:PbBase = 'https://pb.nalog.ru'

function Invoke-PbPost {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Body,
        [pscustomobject]$Session
    )
    $h = @{
        'X-Requested-With' = 'XMLHttpRequest'
        'Referer'          = "$script:PbBase/search.html"
        'Content-Type'     = 'application/x-www-form-urlencoded; charset=UTF-8'
        'Accept'           = 'application/json, text/plain, */*'
    }
    return Invoke-HttpPost -Url "$script:PbBase/$Path" -Body $Body -Headers $h -Session $Session
}

function Get-PbCompanyData {
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session)

    if (-not $Session) { $Session = New-HttpSession -Name 'pb' }
    $warm = Invoke-HttpGet -Url "$script:PbBase/search.html" -Session $Session
    if (-not $warm.Ok) {
        Write-CheckLog -Stage 'ФНС' -Message 'Сервис «Прозрачный бизнес» не открылся' -Level 'warn'
        return $null
    }

    # шаг 1 - заявка на поиск
    $body = "queryAll=$Inn&mode=search-all&page=1&pageSize=10"
    $r1 = Invoke-PbPost -Path 'search-proc.json' -Body $body -Session $Session
    if (-not $r1.Ok) {
        Write-CheckLog -Stage 'ФНС' -Message "Поиск не принят (код $($r1.StatusCode))" -Level 'warn'
        return $null
    }
    $j1 = $null
    try { $j1 = $r1.Content | ConvertFrom-Json } catch { return $null }
    if (-not $j1.id) { return $null }
    if ($j1.captchaRequired) {
        Write-CheckLog -Stage 'ФНС' -Message 'Сервис потребовал капчу' -Level 'warn'
        return $null
    }

    # шаг 2 - забираем результат (сервис готовит его асинхронно)
    # ВАЖНО: юрлица приходят в ветке ul, предприниматели - в ветке ip.
    $j2 = $null
    $section = $null
    for ($i = 0; $i -lt 12; $i++) {
        Start-Sleep -Milliseconds 900
        $r2 = Invoke-PbPost -Path 'search-proc.json' -Body "id=$($j1.id)&method=get-response" -Session $Session
        if (-not $r2.Ok) { continue }
        try {
            $t = $r2.Content | ConvertFrom-Json
            if ($t.ul -and $t.ul.data -and @($t.ul.data).Count -gt 0) { $j2 = $t; $section = 'ul'; break }
            if ($t.ip -and $t.ip.data -and @($t.ip.data).Count -gt 0) { $j2 = $t; $section = 'ip'; break }
        } catch { }
    }
    if (-not $j2) {
        Write-CheckLog -Stage 'ФНС' -Message 'Карточка в поиске не появилась' -Level 'warn'
        return $null
    }

    $rows = @($j2.$section.data)
    $hit = $rows | Where-Object { $_.inn -eq $Inn } | Select-Object -First 1
    if (-not $hit) { $hit = $rows | Select-Object -First 1 }

    # шаг 3 - открываем карточку компании
    $r3 = Invoke-PbPost -Path 'company-proc.json' -Body "token=$($hit.token)&method=get-request" -Session $Session
    if (-not $r3.Ok) { return $null }
    $j3 = $null
    try { $j3 = $r3.Content | ConvertFrom-Json } catch { return $null }
    if (-not $j3.token -or -not $j3.id) { return $null }

    $j4 = $null
    for ($i = 0; $i -lt 12; $i++) {
        Start-Sleep -Milliseconds 900
        $body4 = "token=$($j3.token)&id=$($j3.id)&method=get-response"
        $r4 = Invoke-PbPost -Path 'company-proc.json' -Body $body4 -Session $Session
        if (-not $r4.Ok) { continue }
        try {
            $t = $r4.Content | ConvertFrom-Json
            # для ИП набора sschr и taxpay может не быть - принимаем любой
            # непустой объект, где есть хоть один известный признак карточки
            if ($null -eq $t) { continue }
            $props = @($t.PSObject.Properties.Name)
            if ($props.Count -eq 0) { continue }
            if (($props -contains 'sschr') -or ($props -contains 'taxpay') -or
                ($props -contains 'pr_liq') -or ($props -contains 'liquidated') -or
                ($props -contains 'taxmode')) {
                $j4 = $t; break
            }
        } catch { }
    }
    if (-not $j4) {
        Write-CheckLog -Stage 'ФНС' -Message 'Сведения компании не получены' -Level 'warn'
        return $null
    }

    $nameVal = if ($hit.namec) { ConvertTo-PlainText $hit.namec }
               elseif ($hit.fio) { $hit.fio }
               elseif ($hit.namep) { ConvertTo-PlainText $hit.namep } else { '' }
    $fullVal = if ($hit.namep) { ConvertTo-PlainText $hit.namep } else { $nameVal }
    $statusVal = if ($hit.sulst_name_ex) { $hit.sulst_name_ex }
                 elseif ($hit.PSObject.Properties.Name -contains 'pr_sipst') {
                     # pr_sipst: 0 - действующий, иначе прекратил деятельность
                     if ($hit.pr_sipst -eq 0 -or $hit.pr_sipst -eq '0') { 'Действующий ИП' } else { 'Деятельность прекращена' }
                 }
                 elseif ($hit.sulst_name) { $hit.sulst_name } else { '' }

    return [pscustomobject]@{
        Raw      = $j4
        Search   = $hit
        Section  = $section
        Inn      = $Inn
        Name     = $nameVal
        FullName = $fullVal
        Status   = $statusVal
        RegDate  = $hit.dtreg
        Okved    = $hit.okved2main
        OkvedName = $hit.okved2mainname
        Region   = $hit.regionname
    }
}

function Get-NalogInfo {
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session)

    $data = Get-PbCompanyData -Inn $Inn -Session $Session
    if (-not $data) {
        return [pscustomobject]@{ Available = $false; Reason = 'Источник недоступен' }
    }

    $r = $data.Raw

    # ── уплаченные налоги по годам
    $taxYears = @()
    if ($r.taxpay) {
        $byYear = $r.taxpay | Group-Object -Property { [int]$_.yearcode }
        foreach ($g in ($byYear | Sort-Object { [int]$_.Name } -Descending)) {
            $items = @()
            $sum = 0.0
            foreach ($t in $g.Group) {
                if ($null -eq $t.taxsum) { continue }
                $items += [pscustomobject]@{ Name = $t.kbkname; Amount = [double]$t.taxsum }
                $sum += [double]$t.taxsum
            }
            if ($items.Count -eq 0) { continue }
            $taxYears += [pscustomobject]@{
                Year  = [int]$g.Name
                Total = $sum
                Items = ($items | Sort-Object Amount -Descending)
            }
        }
    }

    # ── недоимка и задолженность по пеням/штрафам.
    #    Прозрачный бизнес отдаёт историю помесячно (yearcode/periodcode) нарастающим
    #    итогом по каждому виду (kbk). Полей в записи: arrearsum, penaltysum,
    #    finesum, totalsum. ВАЖНО: поле «arrearsu» в реальном ответе отсутствует —
    #    раньше из-за этого запись пропускалась и задолженность всегда была «нет».
    #    Актуальная задолженность = последний (максимальный) период, empty != 1.
    #    Сумма = totalsum записи (недоимка + пени + штрафы).
    $arrears = @()
    if ($r.arrear) {
        $active = @($r.arrear | Where-Object {
            (-not ($_.PSObject.Properties.Name -contains 'empty')) -or $_.empty -ne 1 })
        $lastPeriod = $null
        foreach ($a in $active) {
            $y = if ($null -ne $a.yearcode) { [int]$a.yearcode } else { 0 }
            $p = if ($null -ne $a.periodcode) { [int]$a.periodcode } else { 0 }
            if ($null -eq $lastPeriod -or $y -gt $lastPeriod.Year -or
                ($y -eq $lastPeriod.Year -and $p -gt $lastPeriod.Period)) {
                $lastPeriod = [pscustomobject]@{ Year = $y; Period = $p }
            }
        }
        foreach ($a in $active) {
            $y = if ($null -ne $a.yearcode) { [int]$a.yearcode } else { 0 }
            $p = if ($null -ne $a.periodcode) { [int]$a.periodcode } else { 0 }
            if ($null -eq $lastPeriod) { continue }
            if ($y -ne $lastPeriod.Year -or $p -ne $lastPeriod.Period) { continue }
            $amt = if ($null -ne $a.totalsum) { [double]$a.totalsum }
                   else { ([double]$a.arrearsum) + ([double]$a.penaltysum) + ([double]$a.finesum) }
            if ($amt -le 0) { continue }
            $arrears += [pscustomobject]@{
                Year   = $y
                Period = $p
                Name   = $a.kbkname
                Kbk    = $a.kbk
                Amount = $amt
            }
        }
    }
    $arrYearText = ''
    if ($arrears.Count -gt 0) { $arrYearText = ' (на {0}-{1})' -f $arrears[0].Period, $arrears[0].Year }
    $arrearTotal = 0.0
    foreach ($a in $arrears) { $arrearTotal += $a.Amount }

    # ── среднесписочная численность
    $employees = @()
    if ($r.sschr) {
        foreach ($s in ($r.sschr | Sort-Object yearcode -Descending)) {
            if ($null -ne $s.sschr) {
                $employees += [pscustomobject]@{ Year = [int]$s.yearcode; Count = [int]$s.sschr }
            }
        }
    }

    # ── спецрежимы
    $modes = @()
    if ($r.vyp) {
        $v = $r.vyp
        if ($v.usn -eq 1) { $modes += 'УСН' }
        if ($v.envd -eq 1) { $modes += 'ЕНВД' }
        if ($v.eshn -eq 1) { $modes += 'ЕСХН' }
        if ($v.spr -eq 1) { $modes += 'СРП' }
        if ($v.ausn -eq 1) { $modes += 'АУСН' }
    }

    # ── непредставление отчётности более года
    $offenseYears = @()
    if ($r.is_p_offense -and $r.offense) {
        foreach ($o in $r.offense) {
            if ($o.yearcode) { $offenseYears += [int]$o.yearcode }
        }
    }

    # ── доходы/расходы по форме 1
    $income = @()
    if ($r.form1) {
        foreach ($f in $r.form1) {
            if ($f.empty -eq 1) { continue }
            $income += [pscustomobject]@{
                Year    = [int]$f.yearcode
                Revenue = if ($f.revenue) { [double]$f.revenue } else { $null }
                Expense = if ($f.expense) { [double]$f.expense } else { $null }
            }
        }
    }

    # ── массовый адрес, дисквалификация руководителя, "техническая" компания
    $massAddress = ($r.masaddress -and @($r.masaddress).Count -gt 0)

    $latestTax = if ($taxYears.Count -gt 0) { $taxYears[0] } else { $null }
    $latestEmp = if ($employees.Count -gt 0) { $employees[0] } else { $null }

    # У ИП налоговые сведения устроены иначе: в карточке есть только режим
    # и признак прекращения, без разбивки по видам налогов и без численности.
    $isIp = ($data.Section -eq 'ip')

    Write-CheckLog -Stage 'ФНС' -Message ("Налоги за {0}: {1}; недоимка: {2}" -f
            ($(if ($latestTax) { $latestTax.Year } else { '—' })),
            (Format-Money $(if ($latestTax) { $latestTax.Total } else { $null }) -Short),
            (Format-Money $arrearTotal -Short)) -Level 'ok'

    return [pscustomobject]@{
        Available     = $true
        IsIp          = $isIp
        Company       = $data
        TaxYears      = $taxYears
        LatestTax     = $latestTax
        Arrears       = $arrears
        ArrearTotal   = $arrearTotal
        HasArrear     = ($arrearTotal -gt 0)
        ArrearPeriod  = if ($arrears.Count -gt 0) { $arrears[0].Period } else { $null }
        ArrearYear    = if ($arrears.Count -gt 0) { $arrears[0].Year } else { $null }
        Employees     = $employees
        LatestEmployees = $latestEmp
        TaxModes      = $modes
        OffenseYears  = $offenseYears
        Income        = $income
        MassAddress   = $massAddress
        Liquidation   = if ($r.liquidated) { 'Да' } else { 'Нет' }
    }
}
