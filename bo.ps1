<#
  bo.ps1 - Государственный информационный ресурс бухгалтерской отчётности
  (bo.nalog.gov.ru). Открытые данные, регистрации не требуют.

  Три запроса:
    1) /advanced-search/organizations/search?query=<ИНН>  - найти и получить id;
    2) /nbo/organizations/<id>/bfo/                       - перечень отчётных периодов;
    3) /nbo/bfo/<bfoId>/details/                          - сами показатели (форма 1 и 2).

  Показатели формы 2 берём по кодам строк:
    2110 - выручка, 2120 - себестоимость, 2400 - чистая прибыль, 2350 - прочие расходы.
  Баланс: 1150 - основные средства, 1600 - итог актива (считаем сами, если нет).
#>

$script:BoBase = 'https://bo.nalog.gov.ru'

function Find-BoOrganization {
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session)

    $url = "$script:BoBase/advanced-search/organizations/search?query=$Inn&page=0&size=20"
    $data = Invoke-Json -Url $url -Session $Session
    if (-not $data -or -not $data.content) {
        Write-CheckLog -Stage 'ГИР БО' -Message 'Организация не найдена' -Level 'warn'
        return $null
    }

    $hit = $data.content | Where-Object { (ConvertTo-PlainText $_.inn) -eq $Inn } | Select-Object -First 1
    if (-not $hit) { $hit = $data.content | Select-Object -First 1 }

    Write-CheckLog -Stage 'ГИР БО' -Message ("Найдено: {0} (id {1})" -f (ConvertTo-PlainText $hit.shortName), $hit.id) -Level 'ok'
    return [pscustomobject]@{
        Id        = $hit.id
        Inn       = ConvertTo-PlainText $hit.inn
        ShortName = ConvertTo-PlainText $hit.shortName
        Ogrn      = $hit.ogrn
        Status    = $hit.statusCode
        StatusDate = $hit.statusDate
        Okved     = $hit.okved2.id
        OkvedName = $hit.okved2.name
        Okopf     = $hit.okopf.name
        Region    = $hit.region
        City      = $hit.city
        Address   = (@($hit.index, $hit.region, $hit.city, $hit.street, $hit.house, $hit.building, $hit.office) |
                     Where-Object { $_ } ) -join ', '
    }
}

function Get-BoPeriods {
    param([Parameter(Mandatory)][int]$OrganizationId, [pscustomobject]$Session)

    $url = "$script:BoBase/nbo/organizations/$OrganizationId/bfo/"
    $data = Invoke-Json -Url $url -Session $Session
    if (-not $data) {
        Write-CheckLog -Stage 'ГИР БО' -Message 'Отчётные периоды не получены' -Level 'warn'
        return @()
    }

    $list = @()
    foreach ($p in @($data)) {
        $list += [pscustomobject]@{
            BfoId        = $p.id
            Period       = $p.period
            Published    = $p.published
            GainSum      = $p.gainSum          # выручка, тыс. руб.
            Actives      = $p.actives          # валюта баланса, тыс. руб.
            ActualDate   = $p.actualBfoDate
            Correction   = $p.actualCorrectionNumber
        }
    }
    return ($list | Sort-Object Period -Descending)
}

function Get-BoDetails {
    param([Parameter(Mandatory)][int]$BfoId, [pscustomobject]$Session)

    $url = "$script:BoBase/nbo/bfo/$BfoId/details/"
    $data = Invoke-Json -Url $url -Session $Session
    if (-not $data) { return $null }

    $d = @($data)[0]
    if (-not $d) { return $null }

    $fin = $d.financialResult
    $bal = $d.balance

    return [pscustomobject]@{
        Revenue        = if ($fin) { $fin.current2110 } else { $null }
        RevenuePrev    = if ($fin) { $fin.previous2110 } else { $null }
        Cost           = if ($fin) { $fin.current2120 } else { $null }
        CostPrev       = if ($fin) { $fin.previous2120 } else { $null }
        Profit         = if ($fin) { $fin.current2400 } else { $null }
        ProfitPrev     = if ($fin) { $fin.previous2400 } else { $null }
        OtherExpense   = if ($fin) { $fin.current2350 } else { $null }
        OtherIncome    = if ($fin) { $fin.current2340 } else { $null }
        FixedAssets    = if ($bal) { $bal.current1150 } else { $null }
        Cash           = if ($bal) { $bal.current1250 } else { $null }
        Receivables    = if ($bal) { $bal.current1230 } else { $null }
        Payables       = if ($bal) { $bal.current1520 } else { $null }
        Borrowings     = if ($bal) { $bal.current1410 } else { $null }
        Capital        = if ($bal) { $bal.current1300 } else { $null }
        Okud           = $d.financialResult.okud
        OrgName        = $d.bfoOrganizationInfo.fullName
        OrgInn         = $d.bfoOrganizationInfo.inn
        OrgKpp         = $d.bfoOrganizationInfo.kpp
        OrgAddress     = $d.bfoOrganizationInfo.address
    }
}

function Get-BoFinancials {
    <#
      Собирает финансы организации: два последних опубликованных периода
      плюс расчётные показатели (рентабельность, динамика выручки).
      Все суммы ГИР БО отдаёт в ТЫСЯЧАХ рублей - умножаем на 1000.
    #>
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session)

    $org = Find-BoOrganization -Inn $Inn -Session $Session
    if (-not $org) { return $null }

    $periods = Get-BoPeriods -OrganizationId $org.Id -Session $Session
    if (-not $periods -or $periods.Count -eq 0) {
        return [pscustomobject]@{
            Organization = $org
            Periods      = @()
            Current      = $null
            Previous     = $null
            Revenue      = $null
            RevenuePrev  = $null
            Profit       = $null
            ProfitPrev   = $null
            Growth       = $null
            ProfitGrowth = $null
            Margin       = $null
            Assets       = $null
            Available    = $false
        }
    }

    $published = $periods | Where-Object { $_.Published -ne $false }
    $cur = $published | Select-Object -First 1
    $prev = $published | Select-Object -Skip 1 -First 1

    $curDetails = $null; $prevDetails = $null
    if ($cur) { $curDetails = Get-BoDetails -BfoId $cur.BfoId -Session $Session }
    if ($prev) { $prevDetails = Get-BoDetails -BfoId $prev.BfoId -Session $Session }

    $revenue = if ($curDetails -and $curDetails.Revenue) { [double]$curDetails.Revenue * 1000 } else { $null }
    $revenuePrev = if ($curDetails -and $curDetails.RevenuePrev) { [double]$curDetails.RevenuePrev * 1000 }
                   elseif ($prevDetails -and $prevDetails.Revenue) { [double]$prevDetails.Revenue * 1000 } else { $null }
    $profit = if ($curDetails -and $null -ne $curDetails.Profit) { [double]$curDetails.Profit * 1000 } else { $null }
    $profitPrev = if ($curDetails -and $null -ne $curDetails.ProfitPrev) { [double]$curDetails.ProfitPrev * 1000 }
                  elseif ($prevDetails -and $null -ne $prevDetails.Profit) { [double]$prevDetails.Profit * 1000 } else { $null }

    $growth = Get-GrowthPercent -Current $revenue -Previous $revenuePrev
    $profitGrowth = Get-GrowthPercent -Current $profit -Previous $profitPrev
    $margin = $null
    if ($revenue -and $revenue -ne 0 -and $null -ne $profit) {
        $margin = [math]::Round(($profit / $revenue) * 100, 1)
    }

    $assets = if ($cur -and $cur.Actives) { [double]$cur.Actives * 1000 } else { $null }

    Write-CheckLog -Stage 'ГИР БО' -Message ("Финансы: период {0}, выручка {1}" -f $cur.Period, (Format-Money $revenue -Short)) -Level 'ok'

    return [pscustomobject]@{
        Organization = $org
        Periods      = $periods
        Year         = if ($cur) { $cur.Period } else { $null }
        YearPrev     = if ($prev) { $prev.Period } else { $null }
        Current      = $curDetails
        Previous     = $prevDetails
        Revenue      = $revenue
        RevenuePrev  = $revenuePrev
        Profit       = $profit
        ProfitPrev   = $profitPrev
        Growth       = $growth
        ProfitGrowth = $profitGrowth
        Margin       = $margin
        Assets       = $assets
        Payables     = if ($curDetails) { [double]$curDetails.Payables * 1000 } else { $null }
        Available    = ($null -ne $revenue)
    }
}
