<#
  fns_registry.ps1 - два открытых реестра ФНС без капчи.

  1) РДЛ - реестр дисквалифицированных лиц (service.nalog.ru/disqualified-proc.json).
     Ищем по ФИО руководителя: query=<ФИО одним полем>. Если человек в реестре -
     это серьёзный сигнал: он не вправе руководить организацией.

  2) РОМ - реестр обеспечительных мер (service.nalog.ru/rom/search-proc.json).
     Ищем по ИНН (только 10 или 12 цифр). Меры означают, что налоговая уже
     арестовала имущество или деньги.

  Оба сервиса работают по одной схеме: сначала GET страницы (cookies),
  потом POST на *-proc.json.
#>

function Invoke-FnsRegistrySearch {
    param(
        [Parameter(Mandatory)][string]$PageUrl,
        [Parameter(Mandatory)][string]$ProcUrl,
        [Parameter(Mandatory)][string]$Query,
        [int]$PageSize = 50
    )

    $session = New-HttpSession -Name ('fns_' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    $warm = Invoke-HttpGet -Url $PageUrl -Session $session
    if (-not $warm.Ok) { return $null }

    $body = 'query={0}&page=1&pageSize={1}' -f [Uri]::EscapeDataString($Query), $PageSize
    $h = @{
        'X-Requested-With' = 'XMLHttpRequest'
        'Referer'          = $PageUrl
        'Content-Type'     = 'application/x-www-form-urlencoded; charset=UTF-8'
        'Accept'           = 'application/json, text/plain, */*'
    }
    $r = Invoke-HttpPost -Url $ProcUrl -Body $body -Headers $h -Session $session
    if (-not $r.Ok) {
        Write-CheckLog -Stage 'ФНС реестры' -Message "Запрос к $ProcUrl не выполнился (код $($r.StatusCode))" -Level 'warn'
        return $null
    }
    try { return ($r.Content | ConvertFrom-Json) } catch {
        Write-CheckLog -Stage 'ФНС реестры' -Message 'Ответ реестра не разобрался' -Level 'warn'
        return $null
    }
}

function Test-Disqualified {
    param([string]$Fio)

    $result = [pscustomobject]@{
        Checked = $false
        Found   = $false
        Count   = 0
        Records = @()
        Reason  = ''
    }
    if (-not $Fio) { $result.Reason = 'Нет ФИО руководителя'; return $result }

    $data = Invoke-FnsRegistrySearch `
        -PageUrl 'https://service.nalog.ru/disqualified.html' `
        -ProcUrl 'https://service.nalog.ru/disqualified-proc.json' `
        -Query $Fio.ToUpper()

    if (-not $data) { $result.Reason = 'Реестр недоступен'; return $result }

    $result.Checked = $true
    $rows = @($data.data)
    $result.Count = if ($null -ne $data.rowCount) { [int]$data.rowCount } else { $rows.Count }
    $result.Found = ($result.Count -gt 0)

    $records = @()
    foreach ($r in $rows) {
        $records += [pscustomobject]@{
            Fio      = $r.'ФИО'
            Birth    = $r.'ДатаРожд'
            Org      = $r.'НаимОрг'
            Position = $r.'Должность'
            Article  = $r.'КвалификацияТекст'
            Term     = $r.'ДисквСрок'
            Start    = $r.'ДатаНачДискв'
            End      = $r.'ДатаКонДискв'
        }
    }
    $result.Records = $records

    if ($result.Found) {
        Write-CheckLog -Stage 'ФНС реестры' -Message ("РДЛ: найдено {0} записей по {1}" -f $result.Count, $Fio) -Level 'warn'
    } else {
        Write-CheckLog -Stage 'ФНС реестры' -Message 'РДЛ: дисквалификации нет' -Level 'ok'
    }
    return $result
}

function Test-RestraintMeasures {
    param([string]$Inn)

    $result = [pscustomobject]@{
        Checked = $false
        Found   = $false
        Count   = 0
        Records = @()
        Reason  = ''
    }
    if (-not $Inn -or ($Inn.Length -ne 10 -and $Inn.Length -ne 12)) {
        $result.Reason = 'ИНН должен быть из 10 или 12 цифр'
        return $result
    }

    $data = Invoke-FnsRegistrySearch `
        -PageUrl 'https://service.nalog.ru/rom.html' `
        -ProcUrl 'https://service.nalog.ru/rom/search-proc.json' `
        -Query $Inn

    if (-not $data) { $result.Reason = 'Реестр недоступен'; return $result }

    $result.Checked = $true
    $rows = @($data.data)
    $result.Count = if ($null -ne $data.rowCount) { [int]$data.rowCount } else { $rows.Count }
    $result.Found = ($result.Count -gt 0)
    $result.Records = $rows

    if ($result.Found) {
        Write-CheckLog -Stage 'ФНС реестры' -Message ("Обеспечительные меры: {0} записей" -f $result.Count) -Level 'warn'
    } else {
        Write-CheckLog -Stage 'ФНС реестры' -Message 'Обеспечительных мер нет' -Level 'ok'
    }
    return $result
}
