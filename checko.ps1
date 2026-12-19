<#
  checko.ps1 - интеграция с API сервиса «Чекко» (checko.ru).
  ЧЕККО собирает данные с тех же официальных источников, что и Контур.Фокус
  (ЕГРЮЛ, ГИР БО, ФССП, КАД, ЕИС госзакупок, ЕФРСБ/Федресурс, Генпрокуратура ФГИС ЕРП/ЕРКНМ),
  поэтому эти данные считаем корректными и используем как ОСНОВНОЙ источник.

  API: REST v2, база https://api.checko.ru/v2/.
  Аутентификация: параметр key (или POST-тело {"key": ...}).
  Ключ берём из переменной окружения CHECKO_API_KEY (безопасно, не в коде);
  при отсутствии ключа проверка ЧЕККО недоступна -> программы работают в
  прежнем режиме (ручные блоки, fallback на Контур.Фокус).

  Формат ответа (все методы): meta {status, message, today_request_count, balance}
  + data (русские ключи) + компания/предприниматель.
  Лимиты: 100 успешных запросов/сутки бесплатно, платно далее; 32 запроса/с.

  Методы, которые здесь используем:
    /company        - карточка ЕГРЮЛ: реквизиты, руководители, учредители, связи,
                      риски, санкции, лицензии, МСП, численность, РНП, ЕФРСБ
    /legal-cases    - арбитражные дела (КАД)
    /enforcements   - исполнительные производства ФССП
    /contracts      - госзакупки 44/223
    /inspections    - проверки и КНМ (Генпрокуратура)
    /timeline       - история событий (участники, руководители, изменения)
    /reliability    - оценка надёжности
    /finances       - бухгалтерская отчётность (резервный источник к ГИР БО)

  Оценка участия: каждый вызов = один запрос к API (считается по лимиту).
  Программа делает вызовы точечно и кеширует результат внутри прогона.
#>

$script:CheckoBase = 'https://api.checko.ru/v2'
$script:CheckoKey = $null
$script:CheckoKeyLoaded = $false

# Ключ ЧЕККО. Источники, в порядке приоритета:
#   1) переменная окружения CHECKO_API_KEY;
#   2) файл checko.conf рядом со скриптами (формат: CHECKO_API_KEY=<ключ>);
#   3) значение, заданное через Set-CheckoApiKey.
# Ключ в код НЕ пишем — он хранится в конфиг-файле, который легко отредактировать.
function Get-CheckoApiKey {
    if ($script:CheckoKeyLoaded) { return $script:CheckoKey }
    $script:CheckoKeyLoaded = $true
    $k = [Environment]::GetEnvironmentVariable('CHECKO_API_KEY')

    # Резерв: файл checko.conf в папке модуля
    if ([string]::IsNullOrWhiteSpace($k)) {
        $conf = Join-Path $PSScriptRoot 'checko.conf'
        if (Test-Path $conf) {
            $line = (Get-Content $conf -TotalCount 20 | Where-Object { $_ -match '^\s*CHECKO_API_KEY\s*=' } | Select-Object -First 1)
            if ($line -match '^\s*CHECKO_API_KEY\s*=\s*(.+?)\s*$') {
                $k = $Matches[1].Trim('"', "'")
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($k)) { $k = $script:CheckoKey }
    $script:CheckoKey = $k
    return $script:CheckoKey
}

function Set-CheckoApiKey {
    param([string]$Key)
    $script:CheckoKey = $Key
    $script:CheckoKeyLoaded = $true
}

function Test-CheckoAvailable {
    return (-not [string]::IsNullOrWhiteSpace((Get-CheckoApiKey)))
}

<#
  Единый вызов API ЧЕККО.
  -Method: имя метода без слэша, например 'company', 'legal-cases'.
  -Params: дополнительные параметры (inn, ogrn, role, law, limit, page, ...).
  Возвращает объект $Data (содержимое data) или $null с записью в лог.
  При любой сетевой/API ошибке возвращаем $null и пишем причину - блок помечается
  как недоступный, а не выдаёт ложный «чистый» результат.
#>
function Invoke-Checko {
    param(
        [Parameter(Mandatory)][string]$Method,
        [hashtable]$Params = @{},
        [pscustomobject]$Session
    )

    $key = Get-CheckoApiKey
    if (-not $key) {
        Write-CheckLog -Stage 'ЧЕККО' -Message 'Не задан API-ключ (CHECKO_API_KEY) - проверка ЧЕККО недоступна' -Level 'warn'
        return $null
    }

    # ВАЖНО: используем -f, а не "$script:CheckoBase/$Method?key=" — в такой строке
    # PowerShell неоднозначно разбирает $Method и ?key, и URL собирается неверно
    # (/v2/=key вместо /v2/company?key=key), из-за чего API отвечает 401 «не указан ключ».
    $url = '{0}/{1}?key={2}' -f $script:CheckoBase, $Method, [Uri]::EscapeDataString($key)
    foreach ($k in $Params.Keys) {
        $v = "$($Params[$k])"
        if (-not [string]::IsNullOrEmpty($v)) {
            $url += '&' + [Uri]::EscapeDataString($k) + '=' + [Uri]::EscapeDataString($v)
        }
    }

    Write-CheckLog -Stage 'ЧЕККО' -Message ("Запрос /{0}" -f $Method) -Level 'info'

    $r = Invoke-HttpGet -Url $url -Session $Session -TimeoutSec 40
    if (-not $r.Ok) {
        Write-CheckLog -Stage 'ЧЕККО' -Message "Запрос /$Method не выполнился (код $($r.StatusCode)): $($r.Error)" -Level 'warn'
        return $null
    }

    $j = $null
    try { $j = $r.Content | ConvertFrom-Json } catch {
        Write-CheckLog -Stage 'ЧЕККО' -Message "Ответ /$Method не разобрался как JSON" -Level 'warn'
        return $null
    }

    # Статус/ошибки API
    if ($j.meta -and $j.meta.status -eq 'error') {
        $msg = if ($j.meta.message) { $j.meta.message } else { 'ошибка API' }
        Write-CheckLog -Stage 'ЧЕККО' -Message ("/{0}: ошибка API: {1}" -f $Method, $msg) -Level 'warn'
        return $null
    }
    if (-not $j -or -not $j.data) {
        Write-CheckLog -Stage 'ЧЕККО' -Message ("/{0}: пустой ответ" -f $Method) -Level 'warn'
        return $null
    }

    return $j.data
}

# ─────────────────────────── компания / карточка ───────────────────────────

<#
  Полная карточка организации (ЕГРЮЛ) по ИНН/ОГРН.
  Возвращает объект с ключами, нужными отчёту (связи, риски, санкции, МСП,
  лицензии, руководители, учредители, численность, РНП).
  При отсутствии данных - объект с флагом Checked=$false.
#>
function Get-CheckoCompany {
    param([string]$Inn, [string]$Ogrn, [pscustomobject]$Session)

    $p = @{}
    if ($Ogrn) { $p['ogrn'] = $Ogrn } elseif ($Inn) { $p['inn'] = $Inn } else {
        Write-CheckLog -Stage 'ЧЕККО' -Message 'Для карточки нужен ИНН или ОГРН' -Level 'warn'
        return $null
    }
    $d = Invoke-Checko -Method 'company' -Params $p -Session $Session
    if (-not $d) { return $null }

    # Связанные организации: прямые связи из карточки (СвязУпрОрг/СвязУчред) +
    # связи через руководителей и учредителей (их собственные Руковод/Учред/ИП),
    # чтобы показывать аффилированность по руководителю/учредителю (включая ИП).
    $rel = @()
    $myselfOgrn = "$($d.ОГРН)"
    $seen = @{}
    foreach ($r in @($d.СвязУпрОрг) + @($d.СвязУчред)) {
        $key = "$($r.ОГРН)|$($r.ИНН)"
        if (-not $seen[$key]) {
            $seen[$key] = $true
            $rel += $r
        }
    }
    foreach ($h in @($d.Руковод) + @($d.Учред.ФЛ)) {
        $pinn = "$($h.ИНН)"
        if (-not $pinn) { continue }
        $pp = Get-CheckoPerson -Inn $pinn -Session $Session
        if (-not $pp) { continue }
        foreach ($grp in @($pp.Gov) + @($pp.Founder)) {
            if ("$($grp.ОГРН)" -eq $myselfOgrn) { continue }   # сама компания
            $key = "$($grp.ОГРН)|$($grp.ИНН)"
            if (-not $seen[$key]) {
                $seen[$key] = $true
                $rel += $grp
            }
        }
        foreach ($ip in $pp.Ip) {                              # индивидуальные предприниматели
            $key = "ИП|$($ip.ОГРНИП)|$($ip.ИНН)"
            if (-not $seen[$key]) {
                $seen[$key] = $true
                $rel += $ip
            }
        }
    }

    return [pscustomobject]@{
        Checked      = $true
        Ogrn         = $d.ОГРН
        Inn          = $d.ИНН
        Kpp          = $d.КПП
        NameShort    = $d.НаимСокр
        NameFull     = $d.НаимПолн
        RegDate      = $d.ДатаРег
        Status       = if ($d.Статус) { $d.Статус.Наим } else { '' }
        Address      = if ($d.ЮрАдрес) { $d.ЮрАдрес.АдресРФ } else { '' }
        AddressNedo  = if ($d.ЮрАдрес) { $d.ЮрАдрес.Недост } else { $false }
        Okved        = if ($d.ОКВЭД) { $d.ОКВЭД.Код } else { '' }
        OkvedName    = if ($d.ОКВЭД) { $d.ОКВЭД.Наим } else { '' }
        HeadFio      = if (@($d.Руковод).Count -gt 0) { $d.Руковод[0].ФИО } else { '' }
        HeadTitle    = if (@($d.Руковод).Count -gt 0) { $d.Руковод[0].НаимДолжн } else { '' }
        HeadInn      = if (@($d.Руковод).Count -gt 0) { $d.Руковод[0].ИНН } else { '' }
        Founders     = @($d.Учред.ФЛ) + @($d.Учред.РосОрг) + @($d.Учред.ИнОрг)
        FoundersInn  = @(@($d.Учред.ФЛ) | ForEach-Object { $_.ИНН })
        CapSize      = if ($d.УстКап) { $d.УстКап.Сумма } else { $null }
        CapType      = if ($d.УстКап) { $d.УстКап.Тип } else { '' }
        Licenses     = @($d.Лиценз)
        Msp          = if ($d.РМСП) { $d.РМСП.Кат } else { '' }
        Employees    = $d.СЧР
        Taxes        = if ($d.Налоги) { $d.Налоги } else { $null }
        Sanctions    = if ($null -ne $d.Санкции) { $d.Санкции } else { $false }
        SanctionCtrys= @($d.СанкцииСтраны)
        SanctionUch  = if ($null -ne $d.СанкцУчр) { $d.СанкцУчр } else { $false }
        NedoPost     = if ($null -ne $d.НедобПост) { $d.НедобПост } else { $false }
        NedoPostRecs = @($d.НедобПостЗап)
        DisqHead     = if ($null -ne $d.ДисквЛица) { $d.ДисквЛица } else { $false }
        MassHead     = if ($null -ne $d.МассРуковод) { $d.МассРуковод } else { $false }
        MassUch      = if ($null -ne $d.МассУчред) { $d.МассУчред } else { $false }
        NelegalFin   = if ($null -ne $d.НелегалФин) { $d.НелегалФин } else { $false }
        Relations    = $rel   # прямые связи + связи через руководителей/учредителей (вкл. ИП)
        Efrсb        = @($d.ЕФРСБ)
        Contacts     = @($d.Контакты.Тел) + @($d.Контакты.Емэйл) + @($d.Контакты.ВебСайт)
    }
}

<#
  Данные по физическому лицу (метод /person). Возвращает деловые связи физлица:
  организации, где оно руководитель (Руковод), учредитель (Учред), и его ИП (ИП).
  Поля элементов (ОГРН, ИНН, КПП, НаимСокр, НаимПолн, Статус, ДатаЛикв, ЮрАдрес, ОКВЭД)
  совместимы с блоком связанных компаний.
  Для ИП элементы содержат ОГРНИП, ФИО, Тип, ДатаРег, Статус, ДатаПрекращ.
  Возвращает объект с полями Руковод / Учред / ИП (массивы) или $null при недоступности.
#>
function Get-CheckoPerson {
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session)

    $d = Invoke-Checko -Method 'person' -Params @{ inn = $Inn } -Session $Session
    if (-not $d) { return $null }

    return [pscustomobject]@{
        Inn    = $d.ИНН
        Fio    = $d.ФИО
        Gov    = @($d.Руковод)   # организации-руководитель
        Founder= @($d.Учред)     # организации-учредитель
        Ip     = @($d.ИП)        # индивидуальные предприниматели
    }
}

# ─────────────────────────── арбитраж ───────────────────────────

<#
  Арбитражные дела по ИНН (КАД). Сторона определяется по массивам Ист/Ответ.
  Суммы, даты, исход берём из полей документации.
#>
function Get-CheckoLegalCases {
    param([string]$Inn, [string]$Ogrn, [int]$Limit = 50, [pscustomobject]$Session)

    $p = @{}
    if ($Ogrn) { $p['ogrn'] = $Ogrn } elseif ($Inn) { $p['inn'] = $Inn } else { return $null }
    $p['limit'] = $Limit
    $d = Invoke-Checko -Method 'legal-cases' -Params $p -Session $Session
    if (-not $d) { return $null }

    return [pscustomobject]@{
        Checked   = $true
        Total     = if ($d.ЗапВсего) { $d.ЗапВсего } else { @($d.Записи).Count }
        SumClaims = if ($null -ne $d.ОбщСуммИск) { [double]$d.ОбщСуммИск } else { $null }
        Cases     = @($d.Записи)
        Active    = @(@($d.Записи) | Where-Object { $_.ПрАктив })
    }
}

# ─────────────────────────── ФССП ───────────────────────────

<#
  Исполнительные производства (ФССП). Поле СумДолг - сумма долга, ОстЗадолж -
  остаток. Программа считает только по выбранному ИНН (запрос уже фильтрует).
#>
function Get-CheckoEnforcements {
    param([string]$Inn, [string]$Ogrn, [int]$Limit = 50, [pscustomobject]$Session)

    $p = @{}
    if ($Ogrn) { $p['ogrn'] = $Ogrn } elseif ($Inn) { $p['inn'] = $Inn } else { return $null }
    $p['limit'] = $Limit
    $d = Invoke-Checko -Method 'enforcements' -Params $p -Session $Session
    if (-not $d) { return $null }

    $items = @($d.Записи)
    $sum = 0.0
    $remaining = 0.0
    foreach ($x in $items) {
        if ($null -ne $x.СумДолг) { $sum += [double]$x.СумДолг }
        if ($null -ne $x.ОстЗадолж) { $remaining += [double]$x.ОстЗадолж }
    }

    return [pscustomobject]@{
        Checked   = $true
        Count     = $items.Count
        Sum       = $sum
        Remaining = $remaining
        Items     = $items
    }
}

# ─────────────────────────── госзакупки / РНП ───────────────────────────

<#
  Госзакупки по 44-ФЗ и 223-ФЗ. РНП (реестр недобросовестных поставщиков) API
  ЧЕККО отдельным методом не отдаёт и в /contracts поле РНП документация не
  описывает - поэтому признак РНП берём из карточки /company (НедобПост),
  а здесь возвращаем только сами контракты.
#>
function Get-CheckoContracts {
    param([string]$Inn, [string]$Ogrn, [string]$Law = '44', [string]$Role = 'supplier', [int]$Limit = 50, [pscustomobject]$Session)

    $p = @{}
    if ($Ogrn) { $p['ogrn'] = $Ogrn } elseif ($Inn) { $p['inn'] = $Inn } else { return $null }
    $p['law'] = $Law
    if ($Role) { $p['role'] = $Role }
    $p['limit'] = $Limit
    $d = Invoke-Checko -Method 'contracts' -Params $p -Session $Session
    if (-not $d) { return $null }

    return [pscustomobject]@{
        Checked  = $true
        Total    = if ($d.ЗапВсего) { $d.ЗапВсего } else { @($d.Записи).Count }
        SumPrice = (@($d.Записи) | Measure-Object -Property Цена -Sum).Sum
        Contracts = @($d.Записи)
    }
}

# ─────────────────────────── проверки ───────────────────────────

<#
  Проверки контролирующих органов (ФГИС ЕРП / ЕРКНМ Генпрокуратуры).
  Нарушения и предписания - внутри Объекты[].Результ.
#>
function Get-CheckoInspections {
    param([string]$Inn, [string]$Ogrn, [int]$Limit = 50, [pscustomobject]$Session)

    $p = @{}
    if ($Ogrn) { $p['ogrn'] = $Ogrn } elseif ($Inn) { $p['inn'] = $Inn } else { return $null }
    $p['limit'] = $Limit
    $d = Invoke-Checko -Method 'inspections' -Params $p -Session $Session
    if (-not $d) { return $null }

    $items = @($d.Записи)
    $withViol = @($items | Where-Object { $_.Наруш })
    return [pscustomobject]@{
        Checked      = $true
        Count        = $items.Count
        WithViol     = $withViol.Count
        Items        = $items
    }
}

# ─────────────────────────── история / надёжность ───────────────────────────

<#
  История событий (участники, руководители, изменения из ЕГРЮЛ/ГИР БО и др.).
  data - массив {Дата, Событие}.
#>
function Get-CheckoTimeline {
    param([string]$Inn, [string]$Ogrn, [pscustomobject]$Session)

    $p = @{}
    if ($Ogrn) { $p['ogrn'] = $Ogrn } elseif ($Inn) { $p['inn'] = $Inn } else { return $null }
    $d = Invoke-Checko -Method 'timeline' -Params $p -Session $Session
    if (-not $d) { return $null }

    # data может быть массивом напрямую или объектом. Нормализуем.
    $items = @()
    if ($d -is [System.Array]) { $items = @($d) }
    elseif ($d.Записи) { $items = @($d.Записи) }
    elseif ($d.GetType().Name -eq 'PSCustomObject') { $items = @($d | ForEach-Object { $_ }) }

    return [pscustomobject]@{
        Checked = $true
        Count   = $items.Count
        Items   = @($items | ForEach-Object { [pscustomobject]@{ Date = $_.Дата; Event = $_.Событие } })
    }
}

<#
  Оценка надёжности (баллы, факторы). Факторы с типами Полож/ТрВним/Негатив.
#>
function Get-CheckoReliability {
    param([string]$Inn, [string]$Ogrn, [pscustomobject]$Session)

    $p = @{}
    if ($Ogrn) { $p['ogrn'] = $Ogrn } elseif ($Inn) { $p['inn'] = $Inn } else { return $null }
    $d = Invoke-Checko -Method 'reliability' -Params $p -Session $Session
    if (-not $d) { return $null }

    return [pscustomobject]@{
        Checked    = $true
        Scale      = if ($null -ne $d.Масштаб) { $d.Масштаб } else { $null }
        Fins       = if ($d.ФинРиски) { $d.ФинРиски } else { $null }
        Nominal    = if ($d.Номинальность) { $d.Номинальность } else { $null }
        Balance    = if ($d.Баланс) { $d.Баланс } else { $null }
        Factors    = @($d.Факторы)
    }
}

<#
  Федресурс / ЕФРСФДЮЛ: сообщения о существенных фактах, в т.ч. о договорах
  лизинга. Ответ: data.Записи[] с полями Дата/Тип/ТипНаим/URL/Публикатор/Участники.
  Считаем общее число публикаций, число записей о лизинге и сами записи.
#>
function Get-CheckoFedresurs {
    param([string]$Inn, [string]$Ogrn, [int]$Limit = 100, [pscustomobject]$Session)

    $p = @{}
    if ($Ogrn) { $p['ogrn'] = $Ogrn } elseif ($Inn) { $p['inn'] = $Inn } else { return $null }
    $p['limit'] = $Limit
    $d = Invoke-Checko -Method 'fedresurs' -Params $p -Session $Session
    if (-not $d) { return $null }

    $records = @($d.Записи)
    $leaseItems = @($records | Where-Object {
        $_.Тип -match 'лизинг' -or $_.ТипНаим -match 'лизинг'
    })

    return [pscustomobject]@{
        Checked = $true
        Total   = if ($null -ne $d.ЗапВсего) { [int]$d.ЗапВсего } else { $records.Count }
        Lease   = $leaseItems.Count
        Items   = @($records | ForEach-Object {
            [pscustomobject]@{
                Date        = $_.Дата
                Type        = $_.Тип
                TypeName    = $_.ТипНаим
                Url         = $_.URL
                Publisher   = $_.Публикатор
                Participants = @($_.Участники)
                IsLease     = (($_.Тип -match 'лизинг') -or ($_.ТипНаим -match 'лизинг'))
                IsStopped   = (($_.Тип -match 'Stop|прекращ') -or ($_.ТипНаим -match 'прекращ'))
            }
        })
    }
}

# ═══════════════════════════════════════════════════════════════════════════
#  BANK-CHECKUP (резервный источник арбитража / ФССП / госзакупок)
#
#  Зачем: когда API ЧЕККО недоступен (исчерпан суточный лимит 100 запросов ->
#  сервер отвечает 403 по всем методам, либо сетевой сбой), программа не
#  должна оставлять блоки «Требует вашей проверки» пустыми. Она автоматически
#  обращается к bank-checkup.com, который собирает те же официальные данные
#  (КАД арбитраж, ФССП, ЕИС госзакупок/РНП, ЕФРСБ).
#
#  Доступ: банк-чекап не имеет публичного API-ключа. Авторизация — JWT-логин
#  POST https://bank-checkup.com/api/auth/jwt/login (form: username, password).
#  Сервер отвечает JSON {access_token,...} и ставит HttpOnly-cookie bv_auth.
#  Дальше всё со cookie bv_auth. Сессия из core.ps1 сама сохраняет cookie в
#  файл и подставляет в запросы, поэтому после логина достаточно тех же
#  Invoke-HttpGet/Post с -Session.
#
#  Логин/пароль читаем из bank_checkup.conf (рядом со скриптами):
#    BANK_CHECKUP_EMAIL=почта
#    BANK_CHECKUP_PASSWORD=пароль
#  Пароль пользователь вписывает сам; в коде ничего не храним.
# ═══════════════════════════════════════════════════════════════════════════

$script:BankCheckupBase = 'https://bank-checkup.com'
$script:BankCheckupCred = $null

function Get-BankCheckupCred {
    if ($script:BankCheckupCred) { return $script:BankCheckupCred }
    $e = $null; $p = $null
    $conf = Join-Path $PSScriptRoot 'bank_checkup.conf'
    if (Test-Path $conf) {
        foreach ($line in (Get-Content $conf)) {
            if ($line -match '^\s*BANK_CHECKUP_EMAIL\s*=\s*(.+?)\s*$') { $e = $Matches[1].Trim('"', "'") }
            elseif ($line -match '^\s*BANK_CHECKUP_PASSWORD\s*=\s*(.+?)\s*$') { $p = $Matches[1].Trim('"', "'") }
        }
    }
    $script:BankCheckupCred = [pscustomobject]@{ Email = $e; Password = $p }
    return $script:BankCheckupCred
}

function Test-BankCheckupAvailable {
    $c = Get-BankCheckupCred
    return (-not [string]::IsNullOrWhiteSpace($c.Email) -and -not [string]::IsNullOrWhiteSpace($c.Password))
}

<#
  JWT-логин в bank-checkup. Один раз за сессию (только если ещё не вошли).
  ИДЁМ ЧЕРЕЗ curl с ОБЩИМ cookie-файлом (jar): сервер ставит HttpOnly-cookie
  bv_auth, для авторизации в последующих запросах нужен один и тот же jar.
  .NET-канал (Invoke-HttpPost) не переживает cookie между вызовами, поэтому
  для bank-checkup используем именно Invoke-Curl с фиксированным CookieFile.
  Возвращает $true/false.
#>
function Connect-BankCheckup {
    param([pscustomobject]$Session)
    $loggedIn = if ($Session.PSObject.Properties['BankUp']) { $Session.BankUp } else { $false }
    if (-not $loggedIn) {
        $jar = Get-BankCheckupJar $Session
        $c = Get-BankCheckupCred
        $body = 'username={0}&password={1}' -f [Uri]::EscapeDataString("$($c.Email)"), [Uri]::EscapeDataString("$($c.Password)")
        $r = Invoke-Curl -Url "https://bank-checkup.com/api/auth/jwt/login" -Method POST -Body $body `
            -Headers @{ 'Content-Type' = 'application/x-www-form-urlencoded' } -CookieFile $jar -TimeoutSec 40
        if (-not $r -or -not ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300)) {
            Write-CheckLog -Stage 'bank-checkup' -Message "Логин не удался (код $($r.StatusCode)): $($r.Error)" -Level 'warn'
            return $false
        }
        # Проверяем, что cookie bv_auth реально легла в jar (иначе последующие запросы дадут 401)
        $hasCookie = $false
        if (Test-Path $jar) {
            $hasCookie = ((Get-Content $jar) -match 'bv_auth' -ne $null) -and -not [string]::IsNullOrEmpty(((Get-Content $jar) | Where-Object { $_ -match 'bv_auth' }))
        }
        if (-not $hasCookie) {
            Write-CheckLog -Stage 'bank-checkup' -Message 'Логин ответил, но cookie bv_auth не сохранён' -Level 'warn'
            return $false
        }
        Write-CheckLog -Stage 'bank-checkup' -Message 'Вошли в банк-чекап (JWT, cookie сохранена)' -Level 'info'
        if ($Session.PSObject.Properties['BankUp']) { $Session.BankUp = $true }
        else { Add-Member -InputObject $Session -NotePropertyName BankUp -NotePropertyValue $true }
    }
    return $true
}

<#
  Возвращает путь к cookie-jar файлу для сессии (один на сессию, чтобы cookie
  bv_auth переживал между запросами). Кладём в temp/antirisk_pro.
#>
function Get-BankCheckupJar {
    param([pscustomobject]$Session)
    if ($Session -and $Session.PSObject.Properties['BankJar'] -and $Session.BankJar) { return $Session.BankJar }
    $dir = Join-Path ([IO.Path]::GetTempPath()) 'antirisk_pro'
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $jar = Join-Path $dir ("bank_{0}_{1}.txt" -f ($(if ($Session) { $Session.Name } else { 'bank' }), [guid]::NewGuid().ToString('N').Substring(0, 8)))
    if ($Session) { Add-Member -InputObject $Session -NotePropertyName BankJar -NotePropertyValue $jar }
    return $jar
}

<#
  Создаёт проверку компании по ИНН в bank-checkup и дожидается её завершения.
  Возвращает $checkId (строка) или $null.
#>
function New-BankCheckupInnCheck {
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session, [int]$TimeoutSec = 60)

    $jar = Get-BankCheckupJar $Session
    $createBody = @{ identifier = $Inn; country = 'RU' } | ConvertTo-Json -Compress
    $r = Invoke-Curl -Url "https://bank-checkup.com/api/inn-checks" -Method POST -Body $createBody `
        -Headers @{ 'Content-Type' = 'application/json'; Accept = 'application/json' } -CookieFile $jar -TimeoutSec 40
    if (-not $r -or -not ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300)) {
        Write-CheckLog -Stage 'bank-checkup' -Message "Создание проверки не удалось (код $($r.StatusCode)): $($r.Content)" -Level 'warn'
        return $null
    }
    $checkId = $null
    try {
        $j = $r.Content | ConvertFrom-Json
        $checkId = "$($j.id)"
        if (-not $checkId) { $checkId = "$($j.check_id)" }
    } catch {
        Write-CheckLog -Stage 'bank-checkup' -Message 'Ответ создания проверки не разобрался как JSON' -Level 'warn'
        return $null
    }
    if (-not $checkId) {
        Write-CheckLog -Stage 'bank-checkup' -Message 'Сервер не вернул ID проверки' -Level 'warn'
        return $null
    }

    # Дожидаемся завершения (статус 'completed')
    $deadline = [datetime]::Now.AddSeconds($TimeoutSec)
    do {
        Start-Sleep -Milliseconds 1500
        $g = Invoke-Curl -Url "https://bank-checkup.com/api/inn-checks/$checkId" -Method GET `
            -Headers @{ Accept = 'application/json' } -CookieFile $jar -TimeoutSec 30
        if ($g -and ($g.StatusCode -ge 200 -and $g.StatusCode -lt 300)) {
            try {
                $chk = $g.Content | ConvertFrom-Json
                if ("$($chk.status)" -eq 'completed') { break }
                if ("$($chk.status)" -eq 'error') { break }
            } catch { }
        }
    } while ([datetime]::Now -lt $deadline)

    return $checkId
}

<#
  Арбитражные дела по ИНН из bank-checkup. Возвращает объект, совместимый
  с $checko.LegalCases (Checked/Total/SumClaims/Cases/Active). Поля items:
  number, url, date, court, category, role, claim, outcome, active.
#>
function Get-BankCheckupLegalCases {
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session)

    if (-not (Connect-BankCheckup -Session $Session)) { return $null }
    $jar = Get-BankCheckupJar $Session
    $checkId = New-BankCheckupInnCheck -Inn $Inn -Session $Session
    if (-not $checkId) { return $null }

    $r = Invoke-Curl -Url "https://bank-checkup.com/api/inn-checks/$checkId" -Method GET `
        -Headers @{ Accept = 'application/json' } -CookieFile $jar -TimeoutSec 40
    if (-not $r -or -not ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300)) {
        Write-CheckLog -Stage 'bank-checkup' -Message "Чтение проверки не удалось (код $($r.StatusCode))" -Level 'warn'
        return $null
    }

    $cases = @()
    $total = 0; $sumShort = $null; $sum = 0.0
    try {
        $j = $r.Content | ConvertFrom-Json
        $version = $null
        if ($j.versions -and $j.versions.Count -gt 0) { $version = $j.versions[0] }
        if ($version -and $version.registry) {
            $lc = $version.registry.legalCases
            if ($lc) {
                $total = [int]$lc.total
                $sum = if ($null -ne $lc.totalClaim) { [double]$lc.totalClaim } else { 0.0 }
                foreach ($it in @($lc.items)) {
                    $cases += [pscustomobject]@{
                        Number = $it.number
                        Url    = $it.url
                        Date   = $it.date
                        Court  = $it.court
                        Category = $it.category
                        Role   = $it.role
                        Claim  = $it.claim
                        Outcome= $it.outcome
                        Active = $it.active
                    }
                }
            }
        }
    } catch {
        Write-CheckLog -Stage 'bank-checkup' -Message ("Ошибка разбора арбитража: {0}" -f $_.Exception.Message) -Level 'warn'
        return $null
    }

    $active = @($cases | Where-Object { $_.Active })
    return [pscustomobject]@{
        Checked   = $true
        Source    = 'bank-checkup'
        Total     = $total
        SumClaims = if ($sum -gt 0) { $sum } else { $null }
        Cases     = $cases
        Active    = $active
    }
}

<#
  Исполнительные производства (ФССП) по ИНН из bank-checkup. Возвращает объект,
  совместимый с $checko.Enforcements (Checked/Count/Sum/Remaining/Items).
  Поля items: number, date, subject, document, department, debt, remaining.
#>
function Get-BankCheckupEnforcements {
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session)

    if (-not (Connect-BankCheckup -Session $Session)) { return $null }
    $jar = Get-BankCheckupJar $Session
    $checkId = New-BankCheckupInnCheck -Inn $Inn -Session $Session
    if (-not $checkId) { return $null }

    $r = Invoke-Curl -Url "https://bank-checkup.com/api/inn-checks/$checkId" -Method GET `
        -Headers @{ Accept = 'application/json' } -CookieFile $jar -TimeoutSec 40
    if (-not $r -or -not ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300)) {
        Write-CheckLog -Stage 'bank-checkup' -Message "Чтение проверки (ФССП) не удалось (код $($r.StatusCode))" -Level 'warn'
        return $null
    }

    $items = @()
    $sum = 0.0; $remaining = 0.0; $total = 0
    try {
        $j = $r.Content | ConvertFrom-Json
        $version = $null
        if ($j.versions -and $j.versions.Count -gt 0) { $version = $j.versions[0] }
        if ($version -and $version.registry) {
            $enf = $version.registry.enforcements
            if ($enf) {
                $total = @($enf.items).Count
                $sum = if ($null -ne $enf.totalDebt) { [double]$enf.totalDebt } else { 0.0 }
                $remaining = if ($null -ne $enf.remainingDebt) { [double]$enf.remainingDebt } else { $sum }
                foreach ($it in @($enf.items)) {
                    $items += [pscustomobject]@{
                        Number    = $it.number
                        Date      = $it.date
                        Subject   = $it.subject
                        Document  = $it.document
                        Department= $it.department
                        Debt      = $it.debt
                        Remaining = $it.remaining
                    }
                }
            }
        }
    } catch {
        Write-CheckLog -Stage 'bank-checkup' -Message ("Ошибка разбора ФССП: {0}" -f $_.Exception.Message) -Level 'warn'
        return $null
    }

    return [pscustomobject]@{
        Checked   = $true
        Source    = 'bank-checkup'
        Count     = $total
        Sum       = $sum
        Remaining = $remaining
        Items     = $items
    }
}

<#
  Банкротство по ИНН из bank-checkup (registry.bankruptcy — сведения ЕФРСБ).
  Возвращает объект, совместимый с $Data.Bankruptcy:
    Available/Found/Total/Reason/Mode='bank-checkup'/Records.
  каждый item: date/title/url/caseNumber/court/decision/kindCode.
#>
function Get-BankCheckupBankruptcy {
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session)

    if (-not (Connect-BankCheckup -Session $Session)) { return $null }
    $jar = Get-BankCheckupJar $Session
    $checkId = New-BankCheckupInnCheck -Inn $Inn -Session $Session
    if (-not $checkId) { return $null }

    $r = Invoke-Curl -Url "https://bank-checkup.com/api/inn-checks/$checkId" -Method GET `
        -Headers @{ Accept = 'application/json' } -CookieFile $jar -TimeoutSec 40
    if (-not $r -or -not ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300)) {
        Write-CheckLog -Stage 'bank-checkup' -Message "Чтение банкротства не удалось (код $($r.StatusCode))" -Level 'warn'
        return $null
    }

    $records = @()
    $total = 0
    try {
        $j = $r.Content | ConvertFrom-Json
        $version = $null
        if ($j.versions -and $j.versions.Count -gt 0) { $version = $j.versions[0] }
        if ($version -and $version.registry -and $version.registry.bankruptcy) {
            $bk = $version.registry.bankruptcy
            $total = if ($null -ne $bk.total) { [int]$bk.total } else { @($bk.items).Count }
            if ($bk.items) { $records = @($bk.items) }
        }
    } catch {
        Write-CheckLog -Stage 'bank-checkup' -Message ("Ошибка разбора банкротства: {0}" -f $_.Exception.Message) -Level 'warn'
        return $null
    }

    return [pscustomobject]@{
        Available = $true
        Found     = ($total -gt 0)
        Total     = $total
        Reason    = ''
        Mode      = 'bank-checkup'
        Records   = $records
    }
}

<#
  Федресурс / существенные факты, включая лизинг, по ИНН из bank-checkup
  (registry.fedresurs). Возвращает объект, совместимый с $checko.Fedresurs
  (Checked/Total/Lease/Items), каждый item как в Get-CheckoFedresurs:
  Date/Type/TypeName/Url/IsLease/IsStopped.
#>
function Get-BankCheckupFedresurs {
    param([Parameter(Mandatory)][string]$Inn, [pscustomobject]$Session)

    if (-not (Connect-BankCheckup -Session $Session)) { return $null }
    $jar = Get-BankCheckupJar $Session
    $checkId = New-BankCheckupInnCheck -Inn $Inn -Session $Session
    if (-not $checkId) { return $null }

    $r = Invoke-Curl -Url "https://bank-checkup.com/api/inn-checks/$checkId" -Method GET `
        -Headers @{ Accept = 'application/json' } -CookieFile $jar -TimeoutSec 40
    if (-not $r -or -not ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300)) {
        Write-CheckLog -Stage 'bank-checkup' -Message "Чтение Федресурса не удалось (код $($r.StatusCode))" -Level 'warn'
        return $null
    }

    $records = @()
    $total = 0
    try {
        $j = $r.Content | ConvertFrom-Json
        $version = $null
        if ($j.versions -and $j.versions.Count -gt 0) { $version = $j.versions[0] }
        if ($version -and $version.registry -and $version.registry.fedresurs) {
            $fr = $version.registry.fedresurs
            $total = if ($null -ne $fr.total) { [int]$fr.total } else { @($fr.items).Count }
            foreach ($it in @($fr.items)) {
                $title = "$($it.title)"
                $kind = "$($it.kindCode)"
                $lease = ($title -match '(?i)лизинг|финансовой аренд') -or ($kind -match '(?i)lease')
                $stopped = ($title -match '(?i)прекращен') -or ($kind -match '(?i)^Stop|terminat|cancel')
                $records += [pscustomobject]@{
                    Date        = $it.date
                    Type        = $kind
                    TypeName    = $title
                    Url         = $it.url
                    Message     = "$($it.decision)"
                    IsLease     = $lease
                    IsStopped   = $stopped
                }
            }
        }
    } catch {
        Write-CheckLog -Stage 'bank-checkup' -Message ("Ошибка разбора Федресурса: {0}" -f $_.Exception.Message) -Level 'warn'
        return $null
    }

    $leaseItems = @($records | Where-Object { $_.IsLease })

    return [pscustomobject]@{
        Checked = $true
        Source  = 'bank-checkup'
        Total   = $total
        Lease   = $leaseItems.Count
        Items   = $records
    }
}
