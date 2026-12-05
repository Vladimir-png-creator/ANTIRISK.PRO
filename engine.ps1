<#
  engine.ps1 - оркестратор: собирает данные из всех источников,
  считает риск и складывает всё в один объект для отчёта.

  Порядок источников: быстрые и обязательные первыми, тяжёлые
  (выписка PDF, ЕФРСБ) - после. Если источник упал, проверка продолжается:
  блок помечается как недоступный, а не исчезает из отчёта.
#>

$script:EngineRoot = $PSScriptRoot

<#
  Модули подключаются сразу при загрузке engine.ps1, в области видимости
  вызывающего скрипта. Через функцию этого делать нельзя: точка-подключение
  внутри функции кладёт функции в область функции, и снаружи они не видны.
#>
foreach ($f in @('core.ps1', 'subject.ps1', 'pdf_text.ps1', 'egrul.ps1', 'bo.ps1',
        'nalog.ps1', 'fns_registry.ps1', 'fedresurs.ps1', 'sanctions.ps1', 'checko.ps1')) {
    $path = Join-Path $script:EngineRoot $f
    if (Test-Path $path) { . $path }
}

function Initialize-Engine {
    param([string]$Root)
    if ($Root) { $script:EngineRoot = $Root }
    foreach ($f in @('core.ps1', 'subject.ps1', 'pdf_text.ps1', 'egrul.ps1', 'bo.ps1',
            'nalog.ps1', 'fns_registry.ps1', 'fedresurs.ps1', 'sanctions.ps1', 'checko.ps1')) {
        $path = Join-Path $script:EngineRoot $f
        if (Test-Path $path) { . $path }
    }
}

# ─────────────────────────── риск ───────────────────────────

<#
  Веса риска. Считаем ТОЛЬКО по автоматическим источникам:
  ручные блоки (арбитраж, суды, залоги, госзакупки) на оценку не влияют -
  их смотрит человек и сам решает, насколько это критично.

  Логика:
    * каждый найденный факт даёт баллы;
    * 0-1 балл -> НИЗКИЙ, 2-4 -> СРЕДНИЙ, 5+ -> ВЫСОКИЙ;
    * критичные находки (дисквалификация, 115-ФЗ, обеспечительные меры,
      банкротство) сразу дают ВЫСОКИЙ независимо от суммы баллов;
    * недоступность источника риск не повышает, но попадает в отчёт -
      чтобы было видно, что проверка неполная.
#>
$script:RiskWeights = @{
    bankrupt        = 10   # есть дело о банкротстве
    disqualified    = 10   # руководитель дисквалифицирован
    restraint       = 8    # обеспечительные меры ФНС
    sanctions       = 10   # совпадение в перечне 115-ФЗ
    account_block   = 10   # приостановление операций по счетам (ст.76 НК)
    fssp_severe     = 8    # ИП: арест / кредитные платежи / взыскание имущ. характера
    arrear_large    = 5    # недоимка свыше 100 тыс. руб.
    arrear_small    = 2    # недоимка до 100 тыс. руб.
    mass_address    = 3    # массовый адрес регистрации
    revenue_drop    = 3    # падение выручки более чем на 30 %
    loss            = 2    # убыток по итогам года
    no_finance      = 1    # финансовых данных нет вообще
}

$script:RiskThresholds = @{ Medium = 2; High = 5 }

function Get-RiskAssessment {
    param([Parameter(Mandatory)]$Data)

    $findings = @()
    $score = 0
    $critical = $false

    # банкротство
    if ($Data.Bankruptcy -and $Data.Bankruptcy.Available -and $Data.Bankruptcy.Found) {
        $findings += [pscustomobject]@{
            Code = 'bankrupt'; Title = 'Дело о банкротстве'; Critical = $true
            Detail = ("Записей в ЕФРСБ: {0}" -f $Data.Bankruptcy.Total)
            Points = $script:RiskWeights.bankrupt
        }
        $critical = $true
    }

    # дисквалификация руководителя
    if ($Data.Disqualified -and $Data.Disqualified.Found) {
        $rec = @($Data.Disqualified.Records)[0]
        $findings += [pscustomobject]@{
            Code = 'disqualified'; Title = 'Руководитель дисквалифицирован'; Critical = $true
            Detail = ("Статья: {0}; срок {1}; действует до {2}" -f $rec.Article, $rec.Term, $rec.End)
            Points = $script:RiskWeights.disqualified
        }
        $critical = $true
    }

    # обеспечительные меры
    if ($Data.Restraint -and $Data.Restraint.Found) {
        $findings += [pscustomobject]@{
            Code = 'restraint'; Title = 'Обеспечительные меры ФНС'; Critical = $true
            Detail = ("Записей в реестре: {0}" -f $Data.Restraint.Count)
            Points = $script:RiskWeights.restraint
        }
        $critical = $true
    }

    # санкционный перечень
    if ($Data.Sanctions -and $Data.Sanctions.Found) {
        $names = (@($Data.Sanctions.Matches) | ForEach-Object { $_.Name }) -join ', '
        $findings += [pscustomobject]@{
            Code = 'sanctions'; Title = 'Совпадение в перечне 115-ФЗ'; Critical = $true
            Detail = $names
            Points = $script:RiskWeights.sanctions
        }
        $critical = $true
    }

    # приостановление операций по счетам (ст.76 НК) — признак из надёжности ЧЕККО
    $blkFactor = $null
    $rel = if ($Data.Checko) { $Data.Checko.Reliability } else { $null }
    if ($rel -and $rel.Checked) {
        $f1 = $null; $f2 = $null
        foreach ($f in @($rel.Factors)) {
            if ($f.Тип -eq 'Негатив') {
                if ($f.Текст -match 'приостановлени\w+ операций по счет\w*') { $f1 = $f; break }
                elseif ($f.Текст -match 'блокировк\w+ счет\w*') { $f2 = $f }
            }
        }
        $blkFactor = if ($f1) { $f1 } else { $f2 }
    }
    if ($blkFactor) {
        $findings += [pscustomobject]@{
            Code = 'account_block'; Title = 'Приостановление операций по счетам (ФНС)'; Critical = $true
            Detail = (Get-HtmlSafe $blkFactor.Текст).TrimEnd('.')
            Points = $script:RiskWeights.account_block
        }
        $critical = $true
    }

    # исполнительные производства с предметом «арест», «кредитные платежи»,
    # «взыскание имущественного характера» — сразу высокий
    $sevFssp = $null
    $enf = if ($Data.Checko) { $Data.Checko.Enforcements } else { $null }
    if ($enf) {
        foreach ($it in @($enf.Items)) {
            $subj = if ($it.ПредмИсп) { [string]$it.ПредмИсп } else { '' }
            if ($subj -match '(?i)арест|кредитн\w* платеж\w*|взыскани\w* имущественного характера') {
                $sevFssp = $it
                break
            }
        }
    }
    if ($sevFssp) {
        $subj = [string]$sevFssp.ПредмИсп
        $num = if ($sevFssp.ИспПрНомер) { $sevFssp.ИспПрНомер } else { '' }
        $findings += [pscustomobject]@{
            Code = 'fssp_severe'; Title = 'Исполнительные производства (арест/взыскание)'; Critical = $true
            Detail = ("Предмет: {0}{1}" -f $subj, $(if ($num) { ' — ИП ' + $num } else { '' }))
            Points = $script:RiskWeights.fssp_severe
        }
        $critical = $true
    }

    # расторжение договора лизинга.
    # ВНИМАНИЕ: в доступных данных (API ЧЕККО /fedresurs, демо-контур ЕФРСБ) событие
    # «Прекращение договора» не содержит основания (плановое завершение/выкуп/
    # расторжение). Автономно отличить расторжение от планового завершения нельзя,
    # поэтому НЕ поднимаем риск автоматически по событию прекращения. Высокий риск —
    # только по решению пользователя после ручной проверки. Счётчик и список
    # прекращений выводятся в отчёте как информация.

    # недоимка
    if ($Data.Nalog -and $Data.Nalog.Available -and $Data.Nalog.HasArrear) {
        $sum = [double]$Data.Nalog.ArrearTotal
        $pts = if ($sum -ge 100000) { $script:RiskWeights.arrear_large } else { $script:RiskWeights.arrear_small }
        $findings += [pscustomobject]@{
            Code = 'arrear'; Title = 'Недоимка по налогам'; Critical = $false
            Detail = (Format-Money $sum); Points = $pts
        }
    }

    # массовый адрес
    if ($Data.Nalog -and $Data.Nalog.Available -and $Data.Nalog.MassAddress) {
        $findings += [pscustomobject]@{
            Code = 'mass_address'; Title = 'Адрес массовой регистрации'; Critical = $false
            Detail = 'По этому адресу зарегистрировано много организаций'
            Points = $script:RiskWeights.mass_address
        }
    }

    # финансы
    if (-not $Data.Finance) {
        $findings += [pscustomobject]@{
            Code = 'no_finance'; Title = 'Отчётность не получена'; Critical = $false
            Detail = 'В ГИР БО нет организации - вероятно, не публикует отчётность (банки, страховые)'
            Points = $script:RiskWeights.no_finance
        }
    } elseif ($Data.Finance) {
        if ($Data.Finance.Available) {
            if ($null -ne $Data.Finance.Growth -and $Data.Finance.Growth -lt -30) {
                $findings += [pscustomobject]@{
                    Code = 'revenue_drop'; Title = 'Выручка упала'; Critical = $false
                    Detail = ("{0} % к прошлому году" -f $Data.Finance.Growth)
                    Points = $script:RiskWeights.revenue_drop
                }
            }
            if ($null -ne $Data.Finance.Profit -and $Data.Finance.Profit -lt 0) {
                $findings += [pscustomobject]@{
                    Code = 'loss'; Title = 'Убыток по итогам года'; Critical = $false
                    Detail = (Format-Money $Data.Finance.Profit)
                    Points = $script:RiskWeights.loss
                }
            }
        } else {
            $findings += [pscustomobject]@{
                Code = 'no_finance'; Title = 'Отчётность не публикуется'; Critical = $false
                Detail = 'В ГИР БО нет данных за последние периоды'
                Points = $script:RiskWeights.no_finance
            }
        }
    }

    foreach ($f in $findings) { $score += $f.Points }

    $level = 'low'
    if ($critical) { $level = 'high' }
    elseif ($score -ge $script:RiskThresholds.High) { $level = 'high' }
    elseif ($score -ge $script:RiskThresholds.Medium) { $level = 'medium' }

    $levelText = switch ($level) {
        'high' { 'Высокий' }
        'medium' { 'Средний' }
        default { 'Низкий' }
    }

    # что не удалось проверить
    $unavailable = @()
    $checks = @(
        @{ Key = 'Bankruptcy'; Name = 'ЕФРСБ (банкротство)' },
        @{ Key = 'Nalog'; Name = 'ФНС (налоги и недоимка)' },
        @{ Key = 'Sanctions'; Name = 'Росфинмониторинг (115-ФЗ)' },
        @{ Key = 'Finance'; Name = 'ГИР БО (отчётность)' },
        @{ Key = 'Restraint'; Name = 'Обеспечительные меры ФНС' },
        @{ Key = 'Disqualified'; Name = 'Реестр дисквалифицированных лиц' }
    )
    foreach ($c in $checks) {
        $obj = $Data.($c.Key)
        if (-not $obj) { continue }
        $names = $obj.PSObject.Properties.Name
        if (($names -contains 'Available') -and -not $obj.Available) { $unavailable += $c.Name }
        elseif (($names -contains 'Checked') -and -not $obj.Checked) { $unavailable += $c.Name }
    }

    # полнота: сколько ключевых источников реально ответило
    $total   = 6
    $missing = @($unavailable).Count
    $covered = [math]::Max(0, $total - $missing)
    $coveragePercent = [int][math]::Round(($covered / $total) * 100)
    $incomplete = ($coveragePercent -lt 70)

    return [pscustomobject]@{
        Level           = $level
        LevelText       = $levelText
        Score           = $score
        Findings        = $findings
        Critical        = $critical
        Unavailable     = $unavailable
        HasFindings     = ($findings.Count -gt 0)
        Coverage        = $coveragePercent
        Covered         = $covered
        TotalSources    = $total
        Incomplete      = $incomplete
    }
}

# ─────────────────────────── автотекст ───────────────────────────

function Get-TitleCaseName {
    param([string]$Name)
    if (-not $Name) { return '' }
    # "ИВАНОВ ИВАН ИВАНОВИЧ" -> "Иванов Иван Иванович"
    $words = $Name.ToLower() -split '\s+'
    return (($words | ForEach-Object {
                if ($_) { $_.Substring(0, 1).ToUpper() + $_.Substring(1) }
            }) -join ' ')
}

function ConvertTo-RuDecimal {
    param([string]$Text)
    if (-not $Text) { return $Text }
    return ($Text -replace '(\d)\.(\d)', '$1,$2')
}

function Get-CompanySummary {
    param([Parameter(Mandatory)]$Data)
    $s = $Data.Subject
    $parts = @()

    $nameText = if ($s.ShortName) { $s.ShortName } else { $s.Name }
    $formText = if ($s.Type -eq 'ip') { 'индивидуальный предприниматель' } else { 'организация' }
    $line = "$nameText — $formText"
    if ($s.MspCategory) { $line += " ($($s.MspCategory.ToLower()))" }
    if ($s.Region) { $line += ", $($s.Region)" }
    $parts += $line

    if ($s.Okved -and $s.OkvedName) {
        $ok = "Основной вид деятельности — $($s.OkvedName.Substring(0,1).ToLower() + $s.OkvedName.Substring(1)) (ОКВЭД $($s.Okved))"
        if ($Data.Egrul -and $Data.Egrul.ExtraOkved -and $Data.Egrul.ExtraOkved.Count -gt 0) {
            $ok += ", ещё $($Data.Egrul.ExtraOkved.Count) смежных видов"
        }
        $parts += $ok
    }

    if ($s.RegDate) {
        $years = $null
        try {
            $d = [datetime]::ParseExact($s.RegDate, 'dd.MM.yyyy', $null)
            $years = [math]::Floor(((Get-Date) - $d).TotalDays / 365)
        } catch { }
        if ($null -ne $years) {
            $parts += "Дата регистрации — $($s.RegDate), стаж $years лет"
        } else {
            $parts += "Дата регистрации — $($s.RegDate)"
        }
    }

    if ($s.Type -eq 'ip') {
        # у ИП руководитель - он сам, отдельной строкой это лишнее
    } elseif ($s.HeadName) {
        $founders = $Data.Egrul.Founders
        if ($founders -and $founders.Count -eq 1 -and $founders[0].Name -eq $s.HeadName -and $founders[0].Share -eq '100') {
            $parts += "$(if ($s.HeadTitle) { $s.HeadTitle.Substring(0,1) + $s.HeadTitle.Substring(1).ToLower() } else { 'Руководитель' }) и единственный учредитель (100 %) — $(Get-TitleCaseName $s.HeadName)"
        } else {
            $title = if ($s.HeadTitle) { $s.HeadTitle.Substring(0,1) + $s.HeadTitle.Substring(1).ToLower() } else { 'Руководитель' }
            $parts += "$title — $(Get-TitleCaseName $s.HeadName)"
        }
    }

    if ($Data.Finance -and $Data.Finance.Available) {
        $f = $Data.Finance
        $fl = "Выручка за $($f.Year) год — $(Format-Money $f.Revenue -Short)"
        if ($null -ne $f.Growth) {
            $dir = if ($f.Growth -ge 0) { 'больше' } else { 'меньше' }
            $fl += ", на $([math]::Abs($f.Growth)) % $dir, чем годом ранее"
        }
        $parts += $fl
    }

    if ($Data.Nalog -and $Data.Nalog.Available -and $Data.Nalog.LatestEmployees) {
        $e = $Data.Nalog.LatestEmployees
        $parts += "В штате $($e.Count) сотр. по данным за $($e.Year) год"
    }

    return (($parts -join '. ').TrimEnd('.') + '.')
}

# ─────────────────────────── основная проверка ───────────────────────────

function Invoke-ContractorCheck {
    param(
        [Parameter(Mandatory)][string]$Query,
        [ValidateSet('ЮЛ', 'ИП', 'Любой')][string]$Kind = 'Любой',
        [switch]$SkipVypiska,
        [ValidateSet('demo', 'prod', 'off')][string]$FedresursMode = 'demo',
        [string]$FedresursLogin,
        [string]$FedresursPassword
    )

    Clear-CheckLog
    $started = Get-Date

    $subject = New-CheckSubject -Query $Query -Kind $Kind
    if (-not (Test-CheckSubject -Subject $subject)) { return $null }

    Write-CheckLog -Stage 'Старт' -Message ("Запрос: {0} ({1})" -f $subject.Clean, (Get-SubjectKindHint $subject.DetectedBy)) -Level 'info'

    # ── 1. ЕГРЮЛ: находим организацию
    $egrulSession = Get-EgrulSession
    $subject = Resolve-EgrulSubject -Subject $subject -Session $egrulSession
    if (-not $subject.Inn) {
        if (-not $subject.Error) { $subject.Error = 'Организация не найдена в ЕГРЮЛ' }
        return [pscustomobject]@{ Subject = $subject; Error = $subject.Error; Started = $started; Finished = (Get-Date) }
    }

    # ── 2. Полная выписка ЕГРЮЛ (PDF)
    $egrul = $null
    $vypPath = $null
    if (-not $SkipVypiska -and $subject.EgrulToken) {
        $outDir = Join-Path ([IO.Path]::GetTempPath()) 'antirisk_pro'
        if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
        $vypPath = Join-Path $outDir ("vyp_{0}_{1}.pdf" -f $subject.Inn, (Get-Date -Format 'yyyyMMdd_HHmmss'))
        if (Save-EgrulVypiska -Token $subject.EgrulToken -OutPath $vypPath -Session $egrulSession) {
            $egrul = ConvertFrom-EgrulVypiska -Path $vypPath
            if ($egrul) {
                if ($egrul.ShortName) { $subject.ShortName = $egrul.ShortName }
                if ($egrul.FullName) { $subject.Name = $egrul.FullName }
                if ($egrul.Address) { $subject.Address = $egrul.Address }
                if ($egrul.MainOkved) { $subject.Okved = $egrul.MainOkved; $subject.OkvedName = $egrul.MainOkvedName }
                if ($egrul.HeadName) { $subject.HeadName = $egrul.HeadName }
                if ($egrul.HeadTitle) { $subject.HeadTitle = $egrul.HeadTitle }
                if ($egrul.CapitalSize) { $subject.AuthorizedCapital = $egrul.CapitalSize }
                if ($egrul.Status) { $subject.Status = $egrul.Status }
            }
        }
    }

    # ── 3. Финансы (ГИР БО)
    $finance = $null
    try { $finance = Get-BoFinancials -Inn $subject.Inn }
    catch { Write-CheckLog -Stage 'ГИР БО' -Message "Ошибка: $($_.Exception.Message)" -Level 'warn' }

    if ($finance -and $finance.Organization -and -not $subject.Okved) {
        $subject.Okved = $finance.Organization.Okved
        $subject.OkvedName = $finance.Organization.OkvedName
    }

    # ── 4. Налоги (Прозрачный бизнес)
    $nalog = $null
    try { $nalog = Get-NalogInfo -Inn $subject.Inn }
    catch { Write-CheckLog -Stage 'ФНС' -Message "Ошибка: $($_.Exception.Message)" -Level 'warn' }

    # ── 5. Реестры ФНС
    $disq = $null; $restraint = $null
    try { $disq = Test-Disqualified -Fio $subject.HeadName } catch { }
    try { $restraint = Test-RestraintMeasures -Inn $subject.Inn } catch { }

    # ── 6. Санкции (руководитель + учредители)
    $names = @()
    if ($subject.HeadName) { $names += $subject.HeadName }
    if ($egrul -and $egrul.Founders) {
        foreach ($f in $egrul.Founders) { if ($f.Name) { $names += $f.Name } }
    }
    $sanctions = $null
    try { $sanctions = Test-RosfinMonitoring -Names $names -Inn $subject.Inn } catch { }

    # ── 7. Реестр МСП
    $msp = $null
    try { $msp = Get-MspInfo -Inn $subject.Inn } catch { }
    if ($msp -and $msp.Found) { $subject.MspCategory = $msp.Category }

    # ── 8. ЕФРСБ
    $bankruptcy = $null; $leaseFacts = $null
    if ($FedresursMode -ne 'off') {
        try {
            $bankruptcy = Get-FedresursBankrupts -Inn $subject.Inn -Mode $FedresursMode `
                -Login $FedresursLogin -Password $FedresursPassword
        } catch { }
        try {
            $leaseFacts = Get-FedresursPublications -Inn $subject.Inn -Mode $FedresursMode `
                -Login $FedresursLogin -Password $FedresursPassword
        } catch { }
    }
    if (-not $bankruptcy) {
        $bankruptcy = [pscustomobject]@{
            Available = $false; Found = $false; Reason = 'Источник отключён'; Records = @(); Total = 0; Mode = $FedresursMode
        }
    }

    # ── 9. ЧЕККО (основной платный источник, если задан ключ CHECKO_API_KEY).
    #    Собирает блоки «Требует вашей проверки» (арбитраж, ФССП, закупки/РНП,
    #    проверки органов) и «Доступно по подписке» (связи/бенефициары, история,
    #    оценка надёжности). Если ключа нет — все блоки остаются прежними
    #    (ручные/по подписке), т.е. программа работает без ЧЕККО.
    $checko = $null
    if (Test-CheckoAvailable) {
        $checko = [pscustomobject]@{
            Available   = $true
            Company     = $null
            LegalCases  = $null
            Enforcements= $null
            Contracts   = $null
            Inspections = $null
            Reliability = $null
            Timeline    = $null
            Fedresurs   = $null
            Error       = ''
        }
        $checkoSession = New-HttpSession -Name 'checko'
        try { $checko.Company = Get-CheckoCompany -Inn $subject.Inn -Session $checkoSession } catch {
            Write-CheckLog -Stage 'ЧЕККО' -Message "Ошибка карточки: $($_.Exception.Message)" -Level 'warn' }
        try { $checko.LegalCases = Get-CheckoLegalCases -Inn $subject.Inn -Session $checkoSession } catch {
            Write-CheckLog -Stage 'ЧЕККО' -Message "Ошибка арбитража: $($_.Exception.Message)" -Level 'warn' }
        try { $checko.Enforcements = Get-CheckoEnforcements -Inn $subject.Inn -Session $checkoSession } catch {
            Write-CheckLog -Stage 'ЧЕККО' -Message "Ошибка ФССП: $($_.Exception.Message)" -Level 'warn' }
        try { $checko.Contracts = Get-CheckoContracts -Inn $subject.Inn -Law '44' -Role 'supplier' -Session $checkoSession } catch {
            Write-CheckLog -Stage 'ЧЕККО' -Message "Ошибка закупок: $($_.Exception.Message)" -Level 'warn' }
        try { $checko.Inspections = Get-CheckoInspections -Inn $subject.Inn -Session $checkoSession } catch {
            Write-CheckLog -Stage 'ЧЕККО' -Message "Ошибка проверок: $($_.Exception.Message)" -Level 'warn' }
        try { $checko.Reliability = Get-CheckoReliability -Inn $subject.Inn -Session $checkoSession } catch {
            Write-CheckLog -Stage 'ЧЕККО' -Message "Ошибка оценки: $($_.Exception.Message)" -Level 'warn' }
        try { $checko.Timeline = Get-CheckoTimeline -Inn $subject.Inn -Session $checkoSession } catch {
            Write-CheckLog -Stage 'ЧЕККО' -Message "Ошибка истории: $($_.Exception.Message)" -Level 'warn' }
        try { $checko.Fedresurs = Get-CheckoFedresurs -Inn $subject.Inn -Session $checkoSession } catch {
            Write-CheckLog -Stage 'ЧЕККО' -Message "Ошибка Федресурса: $($_.Exception.Message)" -Level 'warn' }

        # Если карточка ЧЕККО дала данные, обогащаем субъект (адрес, ОКВЭД, МСП, численность)
        if ($checko.Company) {
            $ck = $checko.Company
            if (-not $subject.Okved -and $ck.Okved) { $subject.Okved = $ck.Okved; $subject.OkvedName = $ck.OkvedName }
            if (-not $subject.MspCategory -and $ck.Msp) { $subject.MspCategory = $ck.Msp }
            if (-not $subject.Region -and $ck.Region) { $subject.Region = $ck.Region }
        }
    } else {
        # Нет ключа ЧЕККО - источник недоступен (честно, а не фиктивным «чисто»)
        $checko = [pscustomobject]@{
            Available = $false; Company = $null; LegalCases = $null; Enforcements = $null
            Contracts = $null; Inspections = $null; Reliability = $null; Timeline = $null; Fedresurs = $null
        }
    }

    $data = [pscustomobject]@{
        Subject      = $subject
        Egrul        = $egrul
        VypiskaPath  = $vypPath
        Finance      = $finance
        Nalog        = $nalog
        Disqualified = $disq
        Restraint    = $restraint
        Sanctions    = $sanctions
        Msp          = $msp
        Bankruptcy   = $bankruptcy
        LeaseFacts   = $leaseFacts
        Checko       = $checko
        Log          = Get-CheckLog
        Started      = $started
        Finished     = (Get-Date)
        Error        = ''
    }

    $data | Add-Member -NotePropertyName Risk -NotePropertyValue (Get-RiskAssessment -Data $data)
    $data | Add-Member -NotePropertyName Summary -NotePropertyValue (Get-CompanySummary -Data $data)

    $elapsed = ((Get-Date) - $started).TotalSeconds
    Write-CheckLog -Stage 'Готово' -Message ("Проверка заняла {0:N1} с, риск: {1}" -f $elapsed, $data.Risk.LevelText) -Level 'ok'

    return $data
}
