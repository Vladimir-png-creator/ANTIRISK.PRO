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
    * 0-1 балл -> НИЗКИЙ, 2-9 -> СРЕДНИЙ, 10+ -> ВЫСОКИЙ;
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

$script:RiskThresholds = @{ Medium = 2; High = 10 }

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

    # дисквалификация руководителя или учредителя
    if ($Data.Disqualified -and $Data.Disqualified.Found) {
        $rec = @($Data.Disqualified.Records)[0]
        $who = if ($rec.Fio) { $rec.Fio } else { '' }
        $role = if ($rec.Role) { $rec.Role } else { 'лицо' }
        $findings += [pscustomobject]@{
            Code = 'disqualified'; Title = 'Дисквалифицировано руководство или учредитель'; Critical = $true
            Detail = ("{0}: статья {1}; срок {2}; действует до {3}" -f $who, $rec.Article, $rec.Term, $rec.End)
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

    # Арбитраж: компания — ответчик по делу о банкротстве (несостоятельности)
    # либо по искам, не связанным с хозяйственной деятельностью организации
    # (банкротство, кредитные/денежные обязательства при отсутствии контр-иска)
    # — высокий риск. Разбираем по категории/типу дела и роли стороны.
    $arbCases = @()
    if ($Data.Checko -and $Data.Checko.LegalCases -and $Data.Checko.LegalCases.Cases) {
        $arbCases = @($Data.Checko.LegalCases.Cases)
    }
    if ($arbCases.Count -gt 0) {
        $inn = $Data.Subject.Inn
        $highCases = @()
        foreach ($c in $arbCases) {
            # определяем роль компании
            $isDefendant = $false
            if ($null -ne $c.Role) {
                # резерв bank-checkup: Role='defendant'
                $isDefendant = ("$($c.Role)" -match '(?i)defendant|ответчик')
            } else {
                # ЧЕККО: ИНН компании в массиве Ответ
                $defJson = if ($null -ne $c.Ответ) { ($c.Ответ | ConvertTo-Json -Compress -Depth 3) } else { '' }
                $isDefendant = ("$defJson" -match [regex]::Escape("$inn"))
            }
            if (-not $isDefendant) { continue }

            # признак «банкротство» или «кредитный/денежный» иск, не связанный с деятельностью
            $cat = "$($c.Category)$($c.ИсходТекст)$($c.Outcome)"
            $isBk = ($c.Тип -eq 'Б') -or ($cat -match '(?i)банкротств|несостоятельн|bankrupt|конкурсн')
            $isCredit = $cat -match '(?i)кредит|заем|займ|денежн|долг|взыскание задолженности|возврат'
            if ($isBk -or $isCredit) { $highCases += $c }
        }
        if ($highCases.Count -gt 0) {
            $bkNums = (@($highCases | ForEach-Object { if ($_.Номер) { $_.Номер } elseif ($_.Number) { $_.Number } }) -join ', ')
            $findings += [pscustomobject]@{
                Code = 'arb_severe'; Title = 'Компания — ответчик по банкротству/кредитным искам'; Critical = $true
                Detail = "Дела: $bkNums"
                Points = $script:RiskWeights.bankrupt
            }
            $critical = $true
        }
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
    #    Дисквалификация: проверяем руководителя И всех учредителей (если ФИО есть).
    #    Учредители на этом шаге доступны из выписки ЕГРЮЛ ($egrul.Founders). Если
    #    выписки не было (SkipVypiska) — учредители появятся из ЧЕККО в секции 9,
    #    тогда допроверяем их отдельно после секции 9 (см. ниже).
    $disq = $null; $restraint = $null

    # кандидаты на проверку: руководитель + учредители (из выписки)
    $disqNames = @()
    if ($subject.HeadName) { $disqNames += [pscustomobject]@{ Fio = $subject.HeadName; Role = 'руководитель' } }
    if ($egrul -and $egrul.Founders) {
        foreach ($f in $egrul.Founders) {
            if ($f.Name -and $f.Name -ne $subject.HeadName) {
                $disqNames += [pscustomobject]@{ Fio = $f.Name; Role = 'учредитель' }
            }
        }
    }
    $disqNames = @($disqNames | Sort-Object Fio -Unique)
    if ($disqNames.Count -gt 0) {
        $disq = [pscustomobject]@{ Checked = $false; Found = $false; Count = 0; Records = @(); Reason = 'Нет ФИО' }
        $allRecords = @()
        $anyChecked = $false
        foreach ($n in $disqNames) {
            $res = $null
            try { $res = Test-Disqualified -Fio $n.Fio } catch { }
            if (-not $res) { continue }
            if ($res.Checked) { $anyChecked = $true }
            foreach ($rec in @($res.Records)) {
                $allRecords += [pscustomobject]@{
                    Fio = $rec.Fio; Birth = $rec.Birth; Org = $rec.Org; Position = $rec.Position
                    Article = $rec.Article; Term = $rec.Term; Start = $rec.Start; End = $rec.End
                    CheckedPerson = $n.Fio; Role = $n.Role
                }
            }
        }
        $disq = [pscustomobject]@{
            Checked = $anyChecked
            Found   = ($allRecords.Count -gt 0)
            Count   = $allRecords.Count
            Records = $allRecords
            Reason  = if ($anyChecked) { '' } else { 'Реестр недоступен' }
            Names   = @($disqNames)
        }
    } else {
        $disq = [pscustomobject]@{ Checked = $false; Found = $false; Count = 0; Records = @(); Reason = 'Нет ФИО руководителя и учредителей' }
    }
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
    #
    #    ЦЕПОЧКА ИСТОЧНИКОВ (резерв): если ЧЕККО недоступен (ключ не задан,
    #    суточный лимит 403, сетевой сбой) или по конкретному блоку (арбитраж,
    #    ФССП) ЧЕККО не дал данных — автоматически подключается резервный
    #    источник bank-checkup, если в bank_checkup.conf заданы логин/пароль.
    #    Так блоки «Требует вашей проверки» не остаются пустыми при лимите.
    $checko = $null
    $checkoAvailable = Test-CheckoAvailable
    if ($checkoAvailable) {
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

    # ── 9б. РЕЗЕРВ: bank-checkup, если арбитраж/ФССП/лизинг/банкротство
    #    от ЧЕККО не получены. Срабатывает, только когда (а) ЧЕККО недоступен
    #    целиком или по блоку вернул $null (для лизинга — $checko.Fedresurs
    #    пуст; для банкротства — $bankruptcy недоступен), и (б) в
    #    bank_checkup.conf заданы логин/пароль. Данные банк-чекапа заменяют
    #    пустые блоки, источник в отчёте — 'bank-checkup'.
    $bankNeeded = ((-not $checko.LegalCases) -or (-not $checko.Enforcements) -or
                  (-not $checko.Fedresurs) -or (-not $bankruptcy) -or (-not $bankruptcy.Available))
    if ($bankNeeded -and (Test-BankCheckupAvailable)) {
        $bankSession = New-HttpSession -Name 'bank'
        if (-not $checko.LegalCases) {
            $lcAlt = $null
            try { $lcAlt = Get-BankCheckupLegalCases -Inn $subject.Inn -Session $bankSession } catch {
                Write-CheckLog -Stage 'bank-checkup' -Message "Резерв арбитража: $($_.Exception.Message)" -Level 'warn' }
            if ($lcAlt) { $checko.LegalCases = $lcAlt; Write-CheckLog -Stage 'bank-checkup' -Message "Арбитраж взят из резерва (bank-checkup)" -Level 'info' }
        }
        if (-not $checko.Enforcements) {
            $enfAlt = $null
            try { $enfAlt = Get-BankCheckupEnforcements -Inn $subject.Inn -Session $bankSession } catch {
                Write-CheckLog -Stage 'bank-checkup' -Message "Резерв ФССП: $($_.Exception.Message)" -Level 'warn' }
            if ($enfAlt) { $checko.Enforcements = $enfAlt; Write-CheckLog -Stage 'bank-checkup' -Message "ФССП взят из резерва (bank-checkup)" -Level 'info' }
        }
        # Лизинг и существенные факты (Федресурс) — если ЧЕККО их не дал
        if (-not $checko.Fedresurs) {
            $fedAlt = $null
            try { $fedAlt = Get-BankCheckupFedresurs -Inn $subject.Inn -Session $bankSession } catch {
                Write-CheckLog -Stage 'bank-checkup' -Message "Резерв Федресурса/лизинга: $($_.Exception.Message)" -Level 'warn' }
            if ($fedAlt) { $checko.Fedresurs = $fedAlt; Write-CheckLog -Stage 'bank-checkup' -Message "Федресурс/лизинг взят из резерва (bank-checkup)" -Level 'info' }
        }
        # Банкротство — только если федеральный источник не ответил
        if (-not $bankruptcy -or -not $bankruptcy.Available) {
            $bkAlt = $null
            try { $bkAlt = Get-BankCheckupBankruptcy -Inn $subject.Inn -Session $bankSession } catch {
                Write-CheckLog -Stage 'bank-checkup' -Message "Резерв банкротства: $($_.Exception.Message)" -Level 'warn' }
            if ($bkAlt) { $bankruptcy = $bkAlt; Write-CheckLog -Stage 'bank-checkup' -Message "Банкротство взято из резерва (bank-checkup)" -Level 'info' }
        }
    } elseif ($bankNeeded) {
        if (-not (Test-BankCheckupAvailable)) {
            Write-CheckLog -Stage 'bank-checkup' -Message 'Резерв недоступен: не задан логин/пароль в bank_checkup.conf' -Level 'info'
        }
    }

    # Допроверка дисквалификации по руководителю и учредителям, которые стали
    # известны только из ЧЕККО (когда выписка не запрашивалась _SkipVypiska_):
    # секция 5 выполняется до ЧЕККО, поэтому здесь дособираем ФИО руководителя
    # (HeadFio) и всех учредителей из карточки ЧЕККО, которых ещё не проверяли,
    # прогоняем по реестру и корректно обновляем $disq (в т.ч. «чисто» — без
    # найденных записей), чтобы блок не писал «Нет ФИО руководителя и учредителей».
    if ($checko -and $checko.Company -and $disq) {
        $already = @($disq.Names | ForEach-Object { $_.Fio })
        $fromChecko = @()
        if ($checko.Company.HeadFio) {
            $fromChecko += [pscustomobject]@{ Fio = $checko.Company.HeadFio; Role = 'руководитель' }
        }
        foreach ($f in @($checko.Company.Founders)) {
            if ($f.ФИО) { $fromChecko += [pscustomobject]@{ Fio = $f.ФИО; Role = 'учредитель' } }
        }
        $newPersons = @($fromChecko | Where-Object { $_.Fio -and ($already -notcontains $_.Fio) } | Sort-Object Fio -Unique)
        if ($newPersons.Count -gt 0) {
            $extra = @()
            $anyCheckedExtra = $disq.Checked
            foreach ($p in $newPersons) {
                $res = $null
                try { $res = Test-Disqualified -Fio $p.Fio } catch { }
                if (-not $res) { continue }
                if ($res.Checked) { $anyCheckedExtra = $true }
                foreach ($rec in @($res.Records)) {
                    $extra += [pscustomobject]@{
                        Fio = $rec.Fio; Birth = $rec.Birth; Org = $rec.Org; Position = $rec.Position
                        Article = $rec.Article; Term = $rec.Term; Start = $rec.Start; End = $rec.End
                        CheckedPerson = $p.Fio; Role = $p.Role
                    }
                }
            }
            $all = @($disq.Records) + $extra
            $allNames = @($disq.Names) + ( @($newPersons) | ForEach-Object { [pscustomobject]@{ Fio = $_.Fio; Role = $_.Role } } )
            $allNames = @($allNames | ForEach-Object { "$($_.Fio)|$($_.Role)" } | Sort-Object -Unique | ForEach-Object {
                $sp = $_ -split '\|'; [pscustomobject]@{ Fio = $sp[0]; Role = $sp[1] } })
            $disq = [pscustomobject]@{
                Checked = $anyCheckedExtra
                Found   = ($all.Count -gt 0)
                Count   = $all.Count
                Records = $all
                Reason  = if ($anyCheckedExtra) { '' } else { 'Реестр недоступен' }
                Names   = $allNames
            }
            $logExtra = if ($extra.Count -gt 0) { "записей: $($extra.Count)" } else { 'записей нет (чисто)' }
            Write-CheckLog -Stage 'ФНС реестры' -Message ("РДЛ (допроверка ЧЕККО): проверено лиц: {0}, {1}" -f $newPersons.Count, $logExtra) -Level 'info'
        }
    }

    # Итоговая недоимка: основной источник — ЧЕККО (СумНедоим/НедоимДата из /company,
    # та же цифра, что у ФНС «Прозрачный бизнес»), резерв — ФНС. Если ФНС не дала
    # задолженность (недоступна / пусто), а ЧЕККО даёт >0 — подставляем ЧЕККО,
    # чтобы блок «Налоги и сборы» и оценка риска не показывали ложное «нет».
    $checkoArrear = $null
    if ($checko -and $checko.Company -and $checko.Company.Taxes) {
        $tx = $checko.Company.Taxes
        if ($null -ne $tx.СумНедоим) {
            $amt = [double]$tx.СумНедоим
            if ($amt -gt 0 -or -not $nalog -or -not $nalog.HasArrear) {
                $checkoArrear = [pscustomobject]@{
                    Amount = $amt
                    Date   = $tx.НедоимДата
                    Year   = if ($tx.НедоимДата) { ([string]$tx.НедоимДата).Substring(0,4) } else { $null }
                    Period = if ($tx.НедоимДата) { ([string]$tx.НедоимДата).Substring(5,2) } else { $null }
                }
            }
        }
    }
    if ($checkoArrear -and $checkoArrear.Amount -gt 0 -and
        (-not $nalog -or -not $nalog.HasArrear)) {
        $src = if ($nalog) { $nalog } else { [pscustomobject]@{ Available = $true; IsIp = $false } }
        $nalog = [pscustomobject]@{
            Available       = $true
            IsIp            = $false
            Company         = if ($src.Company) { $src.Company } else { $null }
            TaxYears        = if ($src.TaxYears) { $src.TaxYears } else { @() }
            LatestTax       = if ($src.LatestTax) { $src.LatestTax } else { $null }
            Arrears         = @([pscustomobject]@{ Year = $checkoArrear.Year; Period = $checkoArrear.Period; Name = 'Налоговая задолженность (ЧЕККО/ФНС)'; Kbk = ''; Amount = $checkoArrear.Amount })
            ArrearTotal     = $checkoArrear.Amount
            HasArrear       = $true
            ArrearPeriod    = $checkoArrear.Period
            ArrearYear      = $checkoArrear.Year
            ArrearDate      = $checkoArrear.Date
            Employees       = if ($src.Employees) { $src.Employees } else { @() }
            LatestEmployees = if ($src.LatestEmployees) { $src.LatestEmployees } else { $null }
            TaxModes        = if ($src.TaxModes) { $src.TaxModes } else { @() }
            OffenseYears    = if ($src.OffenseYears) { $src.OffenseYears } else { @() }
            Income          = if ($src.Income) { $src.Income } else { @() }
            MassAddress     = $src.MassAddress
            Liquidation     = if ($src.Liquidation) { $src.Liquidation } else { 'Нет' }
            Source          = 'ЧЕККО'
        }
        Write-CheckLog -Stage 'ФНС' -Message ("Недоимка из ЧЕККО: {0} на {1}" -f (Format-Money $checkoArrear.Amount -Short), $checkoArrear.Date) -Level 'info'
    } elseif ($nalog -and $nalog.HasArrear -and $null -eq $nalog.Source) {
        $nalog | Add-Member -NotePropertyName Source -NotePropertyValue 'ФНС'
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
