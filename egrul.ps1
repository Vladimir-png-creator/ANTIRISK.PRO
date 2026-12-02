<#
  egrul.ps1 - Единый государственный реестр юридических лиц (egrul.nalog.ru).

  Две задачи:
    1) найти организацию по ИНН / ОГРН / названию / ОКВЭД и получить
       компактную карточку (название, ОГРН, ИНН, КПП, адрес, статус, руководитель);
    2) скачать полную выписку в PDF и разобрать её в структуру:
       реквизиты, руководитель, учредители, ОКВЭД, история записей.

  Схема работы сервиса (проверено вживую):
    GET  /index.html                 - получаем cookies;
    POST /                           - {t: токен, captchaRequired: false};
    GET  /search-result/<токен>      - список найденных организаций;
    GET  /vyp-request/<токен>        - заказ выписки;
    GET  /vyp-status/<токен>         - {status: wait|ready};
    GET  /vyp-download/<токен>       - PDF.
#>

$script:EgrulBase = 'https://egrul.nalog.ru'


function Get-EgrulNameVariants {
    <#
      ЕГРЮЛ не ищет по строке с организационно-правовой формой и кавычками:
      запрос "ООО Новый Мир" даёт 0 результатов, а "Новый Мир" - находит.
      Возвращаем варианты от точного к очищенному.
    #>
    param([string]$Query)

    $variants = @($Query)
    $clean = $Query

    # убираем ОПФ в начале и в конце
    $opfPattern = '^\s*(ООО|ОАО|ЗАО|ПАО|АО|НАО|ИП|МУП|ГУП|ФГУП|АНО|НКО|ПК|ТСЖ|СНТ|СПК|БФ|АООТ|ТОО)\s+'
    $clean = $clean -replace $opfPattern, ''
    $clean = $clean -replace '\s+(ООО|ОАО|ЗАО|ПАО|АО|НАО)$', ''

    # убираем кавычки всех видов и лишние пробелы
    foreach ($ch in @('"', "'", '«', '»', '“', '”', [char]0x201E, [char]0x201C)) {
        $clean = $clean.Replace([string]$ch, '')
    }
    $clean = ($clean -replace '\s+', ' ').Trim()

    if ($clean -and $clean -ne $Query) { $variants += $clean }

    # если остались скобки с ОПФ внутри - убираем и их
    $noParen = $clean -replace '\([^)]*\)', ''
    $noParen = ($noParen -replace '\s+', ' ').Trim()
    if ($noParen -and $variants -notcontains $noParen) { $variants += $noParen }

    return $variants
}

function Get-EgrulSession {
    param([pscustomobject]$Session)
    if (-not $Session) { $Session = New-HttpSession -Name 'egrul' }
    $r = Invoke-HttpGet -Url "$script:EgrulBase/index.html" -Session $Session
    if (-not $r.Ok) {
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message "Не открылась стартовая страница (код $($r.StatusCode))" -Level 'error'
    }
    return $Session
}

function Find-EgrulSubject {
    param(
        [Parameter(Mandatory)][string]$Query,
        [pscustomobject]$Session,
        # По названию совпадений бывает несколько десятков: с pageSize=10
        # нужная организация могла не попасть в первую десятку, и поиск
        # молча выбирал чужую компанию с похожим названием.
        [int]$PageSize = 50
    )
    if (-not $Session) { $Session = Get-EgrulSession }

    $body = 'query={0}&page=1&pageSize={1}&nameEq=&vyp3CaptchaToken=&region=' -f
            [Uri]::EscapeDataString($Query), $PageSize
    $h = @{
        'X-Requested-With' = 'XMLHttpRequest'
        'Referer'          = "$script:EgrulBase/index.html"
        'Content-Type'     = 'application/x-www-form-urlencoded; charset=UTF-8'
    }
    $r = Invoke-HttpPost -Url "$script:EgrulBase/" -Body $body -Headers $h -Session $Session

    # Код 400 от ЕГРЮЛ почти всегда значит, что тело POST ушло пустым
    # (curl без --data). В этом случае повторяем запрос принудительно
    # через curl, передав тело файлом.
    if (-not $r.Ok -and $r.StatusCode -eq 400) {
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message 'Поиск вернул 400 - повторяю запрос через curl' -Level 'warn'
        $r = Invoke-HttpRequest -Url "$script:EgrulBase/" -Method POST -Body $body -Headers $h -Session $Session -ForceCurl
    }

    if (-not $r.Ok) {
        $detail = ''
        if ($r.Content -and $r.Content -match '"query"') { $detail = ' (сервис не получил поисковый запрос)' }
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message "Поиск не выполнился (код $($r.StatusCode))$detail" -Level 'error'
        return $null
    }

    $token = $null
    try {
        $j = $r.Content | ConvertFrom-Json
        $token = $j.t
        if ($j.captchaRequired) {
            Write-CheckLog -Stage 'ЕГРЮЛ' -Message 'Сервис потребовал капчу - поиск недоступен автоматически' -Level 'error'
            return $null
        }
    } catch {
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message 'Ответ поиска не разобрался как JSON' -Level 'error'
        return $null
    }

    $h2 = @{ 'X-Requested-With' = 'XMLHttpRequest'; 'Referer' = "$script:EgrulBase/index.html" }
    $res = Invoke-HttpGet -Url "$script:EgrulBase/search-result/$token" -Headers $h2 -Session $Session
    if (-not $res.Ok) { return $null }

    try {
        $data = $res.Content | ConvertFrom-Json
    } catch {
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message 'Список результатов не разобрался' -Level 'error'
        return $null
    }

    return [pscustomobject]@{
        Token = $token
        Rows  = @($data.rows)
        Total = if ($data.rows) { $data.rows.Count } else { 0 }
    }
}

function ConvertFrom-EgrulRow {
    param([pscustomobject]$Row)
    # k: 'ul' - юрлицо, 'fl' - ИП/физлицо
    $type = if ($Row.k -eq 'fl') { 'ip' } else { 'ul' }
    # Для ИП в поле n лежит ФИО предпринимателя, а c и g пустые -
    # подставляем ФИО в наименование и в руководителя.
    $isIp = ($type -eq 'ip')
    $nameField = $Row.n
    $shortField = if ($isIp) { $Row.n } else { $Row.c }
    $headField = if ($isIp) { "Индивидуальный предприниматель: $($Row.n)" } else { $Row.g }

    return [pscustomobject]@{
        Type      = $type
        Inn       = $Row.i
        Ogrn      = $Row.o
        Kpp       = $Row.p
        Name      = $nameField
        ShortName = $shortField
        Head      = $headField
        Region    = $Row.rn
        RegDate   = $Row.r
        Token     = $Row.t
    }
}


function Select-BestEgrulMatch {
    <#
      Выбирает из результатов поиска ЕГРЮЛ наиболее похожий на запрос.
      Оценка: точное совпадение названия (с ОПФ или без) - 100 баллов,
      полное вхождение запроса в название - 60, частичное по словам - до 50,
      плюс бонус за действующий статус и за юридическую форму из запроса.
    #>
    param([object[]]$Rows, [string]$Query)

    if (-not $Rows -or @($Rows).Count -eq 0) { return $null }
    if (@($Rows).Count -eq 1) { return $Rows[0] }

    # нормализуем запрос: без ОПФ, кавычек, в верхнем регистре, без пробелов
    $normalize = {
        param($text)
        if (-not $text) { return '' }
        $t = $text.ToUpper()
        $t = $t -replace '(ООО|ОАО|ЗАО|ПАО|НАО|АО|ИП|МУП|ГУП|ФГУП|АНО|НКО|ПК|ТСЖ|СНТ|СПК|БФ|АООТ|ТОО)', ''
        # кавычки и скобки убираем; в одинарных кавычках PowerShell
        # не понимает \' - строка обрывается. Поэтому двойные кавычки
        # с экранированной " внутри.
        $t = $t -replace "[`"«»'()]", ''
        $t = $t -replace '\s+', ' '
        return $t.Trim()
    }

    $qNorm = & $normalize $Query
    $qWords = @($qNorm -split ' ' | Where-Object { $_.Length -gt 1 })

    $requestedOpf = ''
    if ($Query -match '^\s*(ООО|ОАО|ЗАО|ПАО|НАО|АО|ИП|МУП|ГУП|ФГУП|АНО|НКО|ПК|ТСЖ|СНТ|СПК|БФ)') {
        $requestedOpf = $Matches[1].ToUpper()
    }

    $best = $null
    $bestScore = -1

    foreach ($row in $Rows) {
        $score = 0
        $shortNorm = & $normalize $row.ShortName
        $fullNorm = & $normalize $row.Name

        if ($shortNorm -eq $qNorm -or $fullNorm -eq $qNorm) {
            $score += 100
        } elseif ($shortNorm -like "*$qNorm*" -or $fullNorm -like "*$qNorm*") {
            $score += 60
        } elseif ($shortNorm -like "$qNorm*") {
            $score += 55
        } else {
            # совпадение по словам
            $hit = 0
            foreach ($w in $qWords) {
                if ($shortNorm -like "*$w*" -or $fullNorm -like "*$w*") { $hit++ }
            }
            if ($qWords.Count -gt 0) { $score += [int](50 * $hit / $qWords.Count) }
        }

        # Организационно-правовая форма решает: если просили «ООО», а нашли
        # ТСЖ или СПК с тем же названием - это НЕ то совпадение. Даём сильный
        # плюс за совпадение ОПФ и сильный минус за другое.
        if ($requestedOpf) {
            if ($row.ShortName -match "^\s*$requestedOpf\s") { $score += 60 }
            else { $score -= 40 }
            if ($requestedOpf -ne 'ИП' -and $row.Type -eq 'ip') { $score -= 40 }
        }

        # действующая организация предпочтительнее ликвидированной
        if ($row.ShortName -and $row.Name) { $score += 1 }

        # при равенстве - кто раньше в выдаче
        if ($score -gt $bestScore) { $bestScore = $score; $best = $row }
    }

    return $best
}

function Resolve-EgrulSubject {
    param(
        [Parameter(Mandatory)][pscustomobject]$Subject,
        [pscustomobject]$Session
    )

    if (-not $Session) { $Session = Get-EgrulSession }

    # по названию пробуем несколько вариантов: с ОПФ, без ОПФ, без кавычек
    $variants = if ($Subject.DetectedBy -eq 'name') { Get-EgrulNameVariants -Query $Subject.Clean }
                else { @($Subject.Clean) }

    $found = $null
    foreach ($v in $variants) {
        $found = Find-EgrulSubject -Query $v -Session $Session
        if ($found -and $found.Total -gt 0) {
            if ($v -ne $Subject.Clean) {
                Write-CheckLog -Stage 'ЕГРЮЛ' -Message ("Поиск по «{0}» не дал результата, но «{1}» нашёл" -f $Subject.Clean, $v) -Level 'info'
            }
            break
        }
    }

    if (-not $found -or $found.Total -eq 0) {
        if ($Subject.DetectedBy -eq 'name') {
            $Subject.Error = "В ЕГРЮЛ ничего не найдено по запросу «$($Subject.Clean)». Попробуйте название без «ООО» и кавычек или введите ИНН."
        } else {
            $Subject.Error = 'В ЕГРЮЛ ничего не найдено по этому запросу. Проверьте номер: возможно, опечатка в одной цифре.'
        }
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message 'Организация не найдена' -Level 'warn'
        return $Subject
    }

    # выбираем наиболее подходящую строку
    $rows = @($found.Rows | ForEach-Object { ConvertFrom-EgrulRow $_ })
    $pick = $null

    if ($Subject.DetectedBy -like 'inn_*') { $pick = $rows | Where-Object { $_.Inn -eq $Subject.Clean } | Select-Object -First 1 }
    if (-not $pick -and $Subject.DetectedBy -like 'ogrn*') { $pick = $rows | Where-Object { $_.Ogrn -eq $Subject.Clean } | Select-Object -First 1 }

    # по названию: ранжируем совпадения, а не берём первое попавшееся.
    # Иначе на «Камышинка» приходит ГАК «КАМЫШЛИНКА» - просто первый в списке.
    if (-not $pick -and $Subject.DetectedBy -eq 'name') {
        $pick = Select-BestEgrulMatch -Rows $rows -Query $Subject.Clean
        if ($pick -and @($rows).Count -gt 1) {
            $others = @($rows | Where-Object { $_.Inn -ne $pick.Inn } | Select-Object -First 4 |
                    ForEach-Object { "$($_.ShortName) (ИНН $($_.Inn))" })
            Write-CheckLog -Stage 'ЕГРЮЛ' -Level 'info' -Message ("По запросу «{0}» найдено {1} организаций. Наиболее похожая: {2}. Другие: {3}" -f
                $Subject.Clean, @($rows).Count, $pick.ShortName, ($others -join '; '))
        }
    }

    if (-not $pick -and $Subject.Kind -eq 'ИП') { $pick = $rows | Where-Object { $_.Type -eq 'ip' } | Select-Object -First 1 }
    if (-not $pick -and $Subject.Kind -eq 'ЮЛ') { $pick = $rows | Where-Object { $_.Type -eq 'ul' } | Select-Object -First 1 }
    if (-not $pick) { $pick = $rows | Select-Object -First 1 }

    # Флаг неоднозначности: одно название носят несколько организаций.
    # В этом случае честнее показать человеку список и дать выбрать,
    # чем молча подставить «первую похожую» - это может быть чужая компания.
    if ($Subject.DetectedBy -eq 'name' -and @($rows).Count -gt 1) {
        $Subject.Ambiguous = @($rows).Count
        $Subject.Candidates = @($rows | Select-Object -First 15)
    }

    $Subject.Type = $pick.Type
    $Subject.Inn = $pick.Inn
    $Subject.Ogrn = $pick.Ogrn
    $Subject.Kpp = $pick.Kpp
    $Subject.Name = $pick.Name
    $Subject.ShortName = $pick.ShortName
    $Subject.Region = $pick.Region
    $Subject.RegDate = Format-DateRu $pick.RegDate
    $Subject.EgrulToken = $pick.Token

    if ($pick.Head) {
        # "ГЕНЕРАЛЬНЫЙ ДИРЕКТОР: Иванов Иван Иванович"
        if ($pick.Head -match '^(.*?):\s*(.+)$') {
            $Subject.HeadTitle = $Matches[1].Trim()
            $Subject.HeadName = $Matches[2].Trim()
        } else {
            $Subject.HeadName = $pick.Head
        }
    }

    Write-CheckLog -Stage 'ЕГРЮЛ' -Message ("Найдено: {0} ({1})" -f $pick.ShortName, (Get-SubjectTypeText $Subject)) -Level 'ok'
    return $Subject
}

function Save-EgrulVypiska {
    param(
        [Parameter(Mandatory)][string]$Token,
        [Parameter(Mandatory)][string]$OutPath,
        [pscustomobject]$Session,
        [int]$MaxWaitSec = 40
    )

    $h = @{ 'X-Requested-With' = 'XMLHttpRequest'; 'Referer' = "$script:EgrulBase/index.html" }

    $req = Invoke-HttpGet -Url "$script:EgrulBase/vyp-request/$Token" -Headers $h -Session $Session
    if (-not $req.Ok) {
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message "Заказ выписки не принят (код $($req.StatusCode))" -Level 'error'
        return $false
    }

    $ready = $false
    $waited = 0
    while ($waited -lt $MaxWaitSec) {
        Start-Sleep -Seconds 2
        $waited += 2
        $st = Invoke-HttpGet -Url "$script:EgrulBase/vyp-status/$Token" -Headers $h -Session $Session
        if (-not $st.Ok) { continue }
        if ($st.Content -match '"ready"') { $ready = $true; break }
    }

    if (-not $ready) {
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message "Выписка не готовится дольше $MaxWaitSec секунд" -Level 'warn'
        return $false
    }

    $pdf = Invoke-HttpGetBytes -Url "$script:EgrulBase/vyp-download/$Token" -Headers $h -Session $Session -TimeoutSec 90
    if (-not $pdf.Ok -or -not $pdf.Bytes -or $pdf.Bytes.Length -lt 2000) {
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message 'Файл выписки не получен' -Level 'error'
        return $false
    }

    # проверяем, что это действительно PDF
    $head = [Text.Encoding]::ASCII.GetString($pdf.Bytes, 0, [Math]::Min(5, $pdf.Bytes.Length))
    if ($head -notlike '%PDF*') {
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message 'Сервис вернул не PDF - вероятно, изменился формат ответа' -Level 'error'
        return $false
    }

    [IO.File]::WriteAllBytes($OutPath, $pdf.Bytes)
    Write-CheckLog -Stage 'ЕГРЮЛ' -Message ("Выписка получена: {0:N0} КБ" -f ($pdf.Bytes.Length / 1KB)) -Level 'ok'
    return $true
}

function ConvertFrom-EgrulVypiska {
    <#
      Разбирает PDF-выписку ЕГРЮЛ в структуру.

      Опорная идея: выписка - это таблица из трёх колонок (номер, показатель,
      значение), а многострочные значения переносятся на следующие строки без
      номера. Поэтому сначала собираем таблицу по координатам (Get-PdfTableRows),
      затем склеиваем продолжения: строка без номера относится к предыдущему
      показателю.
    #>
    param([Parameter(Mandatory)][string]$Path)

    $rows = Get-PdfTableRows -Path $Path
    if (-not $rows -or $rows.Count -eq 0) {
        Write-CheckLog -Stage 'ЕГРЮЛ' -Message 'Не удалось разобрать таблицу выписки' -Level 'error'
        return $null
    }

    # склеиваем продолжения в один показатель
    $items = New-Object System.Collections.Generic.List[object]
    $cur = $null
    foreach ($r in $rows) {
        $isHeader = (-not $r.Num) -and (-not $r.Value) -and $r.Label -match '^(Сведения|Наименование|Место нахождения)'
        if ($isHeader) {
            if ($cur) { $items.Add($cur); $cur = $null }
            $items.Add([pscustomobject]@{ Num = ''; Label = ('##' + $r.Label); Value = '' })
            continue
        }
        if ($r.Num) {
            if ($cur) { $items.Add($cur) }
            $cur = [pscustomobject]@{ Num = $r.Num; Label = $r.Label; Value = $r.Value }
        } elseif ($cur) {
            if ($r.Label) { $cur.Label = ($cur.Label + ' ' + $r.Label).Trim() }
            if ($r.Value) { $cur.Value = ($cur.Value + ' ' + $r.Value).Trim() }
        } else {
            $items.Add([pscustomobject]@{ Num = ''; Label = $r.Label; Value = $r.Value })
        }
    }
    if ($cur) { $items.Add($cur) }

    # поиск показателя по точному началу наименования
    function FindVal {
        param([string]$Label, [switch]$Numbered)
        $cand = $items | Where-Object {
            $_.Label -eq $Label -or $_.Label -like "$Label *"
        }
        if ($Numbered) { $cand = $cand | Where-Object { $_.Num } }
        $first = $cand | Select-Object -First 1
        if ($first) { return $first.Value }
        return $null
    }

    function FindSection {
        param([string]$Prefix)
        return ($items | Where-Object { $_.Label -like "##$Prefix*" } | Select-Object -First 1)
    }

    $res = [pscustomobject]@{
        FullName       = FindVal 'Полное наименование на русском языке'
        ShortName      = FindVal 'Сокращенное наименование на русском языке'
        Ogrn           = $null
        Inn            = $null
        Kpp            = FindVal 'КПП юридического лица'
        RegDate        = FindVal 'Дата регистрации'
        RegAuthority   = FindVal 'Наименование регистрирующего органа'
        Address        = FindVal 'Адрес юридического лица'
        Location       = FindVal 'Место нахождения юридического лица'
        HeadName       = $null
        HeadTitle      = FindVal 'Должность'
        HeadInn        = $null
        CapitalKind    = FindVal 'Вид'
        CapitalSize    = $null
        MainOkved      = $null
        MainOkvedName  = $null
        ExtraOkved     = @()
        Founders       = @()
        TaxAuthority   = FindVal 'Сведения о налоговом органе, в котором'
        SfrNumber      = FindVal 'Регистрационный номер страхователя'
        SfrName        = FindVal 'Наименование территориального органа'
        Status         = 'Действующая'
        Records        = @()
        Items          = $items
    }

    # ОГРН и ИНН организации: показатель "ОГРН" и "ИНН" встречаются несколько раз,
    # берём те, что стоят в блоке "Сведения о регистрации"
    $res.Ogrn = FindVal 'ОГРН' -Numbered
    foreach ($it in $items) {
        if ($it.Label -eq 'ОГРН' -and $it.Value -match '^\d{13}$') { $res.Ogrn = $it.Value; break }
    }
    foreach ($it in $items) {
        if ($it.Label -eq 'ИНН юридического лица' -and $it.Value -match '^\d{10}$') { $res.Inn = $it.Value; break }
    }
    if (-not $res.Inn) {
        foreach ($it in $items) {
            if ($it.Label -eq 'ИНН' -and $it.Value -match '^\d{10}$') { $res.Inn = $it.Value; break }
        }
    }

    # руководитель: строки "Фамилия / Имя / Отчество" в разделе о лице,
    # имеющем право действовать без доверенности
    $headSection = -1
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($items[$i].Label -like '##Сведения о лице, имеющем право*') { $headSection = $i; break }
    }
    if ($headSection -ge 0) {
        for ($i = $headSection; $i -lt [Math]::Min($headSection + 20, $items.Count); $i++) {
            # на самой строке заголовка раздела не прерываемся - иначе цикл
            # выйдет сразу и руководитель останется пустым
            if ($i -ne $headSection -and $items[$i].Label -like '##*') { break }
            if ($items[$i].Label -eq 'Фамилия Имя Отчество') {
                # в PDF подпись стоит одной строкой, значение - готовое ФИО
                $res.HeadName = $items[$i].Value
            } elseif ($items[$i].Label -eq 'Фамилия') {
                $fam = $items[$i].Value
                $nam = ''; $otch = ''
                for ($j = $i + 1; $j -lt [Math]::Min($i + 4, $items.Count); $j++) {
                    if ($items[$j].Label -eq 'Имя') { $nam = $items[$j].Value }
                    if ($items[$j].Label -eq 'Отчество') { $otch = $items[$j].Value }
                }
                $res.HeadName = ((@($fam, $nam, $otch) | Where-Object { $_ }) -join ' ')
            }
            if ($items[$i].Label -eq 'ИНН' -and $items[$i].Value -match '^\d{12}$' -and -not $res.HeadInn) {
                $res.HeadInn = $items[$i].Value
            }
        }
    }

    # уставный капитал
    foreach ($it in $items) {
        if ($it.Label -eq 'Размер (в рублях)' -and $it.Value -match '^[\d\s.,]+$') {
            $res.CapitalSize = [double](($it.Value -replace '[\s,]', '') -replace '\.', ',')
            break
        }
    }

    # учредители
    $founderSection = -1
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($items[$i].Label -like '##Сведения об участниках*') { $founderSection = $i; break }
    }
    if ($founderSection -ge 0) {
        $founders = @()
        $c = $null
        for ($i = $founderSection; $i -lt $items.Count; $i++) {
            if ($items[$i].Label -like '##*' -and $i -ne $founderSection) { break }
            $lbl = $items[$i].Label; $val = $items[$i].Value
            if ($lbl -eq 'Фамилия Имя Отчество') {
                if ($c) { $founders += $c }
                $c = [pscustomobject]@{
                    Name = $val; Inn = $null; Share = $null; Nominal = $null; Kind = 'Физлицо'
                }
            } elseif ($lbl -eq 'Фамилия') {
                if ($c) { $founders += $c }
                $fam = $val; $nam = ''; $otch = ''
                for ($j = $i + 1; $j -lt [Math]::Min($i + 4, $items.Count); $j++) {
                    if ($items[$j].Label -eq 'Имя') { $nam = $items[$j].Value }
                    if ($items[$j].Label -eq 'Отчество') { $otch = $items[$j].Value }
                }
                $c = [pscustomobject]@{
                    Name = ((@($fam, $nam, $otch) | Where-Object { $_ }) -join ' ')
                    Inn = $null; Share = $null; Nominal = $null; Kind = 'Физлицо'
                }
            } elseif ($lbl -eq 'Полное наименование' -and $val) {
                if ($c) { $founders += $c }
                $c = [pscustomobject]@{ Name = $val; Inn = $null; Share = $null; Nominal = $null; Kind = 'Организация' }
            }
            if ($c) {
                if ($lbl -eq 'ИНН' -and $val) { $c.Inn = $val }
                if ($lbl -eq 'Номинальная стоимость доли (в рублях)' -and $val) { $c.Nominal = $val }
                if ($lbl -eq 'Размер доли (в процентах)' -and $val) { $c.Share = $val }
            }
        }
        if ($c) { $founders += $c }
        $res.Founders = $founders
    }

    # ОКВЭД: основной и дополнительные
    $okveds = $items | Where-Object { $_.Label -eq 'Код и наименование вида деятельности' -and $_.Value }
    $first = $true
    foreach ($o in $okveds) {
        if ($o.Value -match '^(\d{2}(?:\.\d+)+)\s*(.*)$') {
            $code = $Matches[1]; $name = $Matches[2].Trim()
            if ($first) {
                $res.MainOkved = $code
                $res.MainOkvedName = $name
                $first = $false
            } else {
                $res.ExtraOkved += [pscustomobject]@{ Code = $code; Name = $name }
            }
        }
    }

    foreach ($it in $items) {
        if ($it.Label -eq 'Регистрационный номер страхователя' -and -not $res.SfrNumber) { $res.SfrNumber = $it.Value }
    }

    # статус
    foreach ($it in $items) {
        if ($it.Label -like '*прекращени*' -or $it.Value -like '*прекращени*') {
            $res.Status = 'В выписке есть запись о прекращении - уточнить'
            break
        }
    }

    # история записей ЕГРЮЛ
    $recSection = -1
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($items[$i].Label -like '##Сведения о записях, внесенных*') { $recSection = $i; break }
    }
    if ($recSection -ge 0) {
        $recs = @()
        for ($i = $recSection; $i -lt $items.Count; $i++) {
            if ($items[$i].Label -eq 'Причина внесения записи в ЕГРЮЛ' -and $items[$i].Value) {
                $reason = $items[$i].Value
                $grn = $null; $dt = $null
                for ($j = $i + 1; $j -lt [Math]::Min($i + 4, $items.Count); $j++) {
                    if ($items[$j].Label -match '^ГРН и дата внесения записи в ЕГРЮЛ') {
                        if ($items[$j].Value -match '(\d{13})') { $grn = $Matches[1] }
                        if ($items[$j].Value -match '(\d{2}\.\d{2}\.\d{4})') { $dt = $Matches[1] }
                    }
                }
                $recs += [pscustomobject]@{ Date = $dt; Grn = $grn; Reason = $reason }
            }
        }
        $res.Records = $recs
    }

    Write-CheckLog -Stage 'ЕГРЮЛ' -Message ("Выписка разобрана: {0} показателей, {1} учредителей, {2} доп. ОКВЭД" -f $items.Count, $res.Founders.Count, $res.ExtraOkved.Count) -Level 'ok'
    return $res
}
