# sources/egrul.ps1 - реквизиты юридического лица / ИП по ИНН из ЕГРЮЛ/ЕГРИП.
# Схема (проверено в contractor_v14, resolve.ps1):
#   1) открыть главную страницу egrul.nalog.ru (нужны cookie сессии);
#   2) POST на корень сайта: query/page/pageSize/vyp3CaptchaToken/region -> { t: токен };
#   3) GET https://egrul.nalog.ru/search-result/{токен} -> JSON с rows.
# Для юрлица (10 цифр) возвращаем реквизиты; для ИП (12) — ФИО/ОГРНИП.

$script:EgrulBase = 'https://egrul.nalog.ru'
$script:EgrulPage = 'https://egrul.nalog.ru/index.html'
$script:EgrulResult = 'https://egrul.nalog.ru/search-result/'
$script:EgrulVyp = 'https://egrul.nalog.ru/vyp-download/'

function Get-EgrulRows {
    <# Ищет записи по ИНН в ЕГРЮЛ/ЕГРИП.
       Возвращает объект: { Ok, Token, CaptchaRequired, Rows, Error }. #>
    param([string]$Inn)

    $result = [pscustomobject]@{ Ok = $false; Token = ''; CaptchaRequired = $false; Rows = @(); Error = '' }

    if ([string]::IsNullOrWhiteSpace($Inn)) {
        $result.Error = 'ИНН не указан'
        return $result
    }

    $session = New-HttpSession
    if ($session -eq $null) {
        $result.Error = 'Не удалось создать сессию для ЕГРЮЛ'
        return $result
    }

    # Шаг 1: главная - cookie сессии
    $opened = Invoke-HttpGet -Url $script:EgrulPage -Session $session -TimeoutSec 20
    if (-not $opened.Ok) {
        $result.Error = 'ЕГРЮЛ недоступен: ' + $opened.Error
        return $result
    }

    # Шаг 2: поиск. POST на корень сайта - так делает сама форма.
    Wait-Polite
    $body = ConvertTo-UrlEncoded @{
        query            = $Inn
        page             = '1'
        pageSize         = '10'
        nameEq           = ''
        vyp3CaptchaToken = ''
        region           = ''
    }
    $search = Invoke-HttpPost -Url ($script:EgrulBase + '/') -Body $body -Session $session `
        -Headers @{ 'X-Requested-With' = 'XMLHttpRequest'; 'Referer' = $script:EgrulPage } `
        -TimeoutSec 25
    if (-not $search.Ok) {
        $result.Error = 'ЕГРЮЛ не принял поиск: ' + $search.Error
        return $result
    }

    try {
        $parsed = ConvertFrom-Json -InputObject $search.Text -ErrorAction Stop
        if ($parsed.PSObject.Properties.Name -contains 't') { $result.Token = [string]$parsed.t }
        if ($parsed.PSObject.Properties.Name -contains 'captchaRequired') {
            $result.CaptchaRequired = [bool]$parsed.captchaRequired
        }
    } catch {
        $result.Error = 'Ответ ЕГРЮЛ на поиск не разобран'
        return $result
    }

    if ([string]::IsNullOrEmpty($result.Token)) {
        $result.Error = 'ЕГРЮЛ не вернул токен результата'
        return $result
    }
    if ($result.CaptchaRequired) {
        $result.Error = 'ЕГРЮЛ запросил капчу - автоматически не выйдет. Проверьте на egrul.nalog.ru'
        return $result
    }

    # Шаг 3: результат поиска
    Wait-Polite
    $rowsResp = Invoke-HttpGet -Url ($script:EgrulResult + $result.Token) -Session $session -TimeoutSec 25
    if (-not $rowsResp.Ok) {
        $result.Error = 'ЕГРЮЛ не отдал результат поиска: ' + $rowsResp.Error
        return $result
    }

    try {
        $data = ConvertFrom-Json -InputObject $rowsResp.Text -ErrorAction Stop
        if ($data.PSObject.Properties.Name -contains 'rows' -and $data.rows -ne $null) {
            $result.Rows = @($data.rows)
        }
    } catch {
        $result.Error = 'Ответ ЕГРЮЛ с результатами не разобран'
        return $result
    }

    $result.Ok = $true
    return $result
}

function Get-RequitesByInn {
    <# Реквизиты по ИНН. Возвращает объект с понятными полями.
       Тип: org (10) или ip (12). При неудаче Ok=false + Error. #>
    param([string]$Inn)

    $res = [pscustomobject]@{
        Ok = $false
        Error = ''
        Type = ''            # org | ip
        Inn = $Inn
        Name = ''            # наименование (юрлицо) или ФИО (ИП)
        Ogrn = ''            # ОГРН/ОГРНИП
        Kpp = ''
        Status = ''          # строка статуса из ЕГРЮЛ
        Address = ''
        Opf = ''             # организационно-правовая форма
        Okved = ''           # основной код ОКВЭД
        OkvedName = ''       # название основного ОКВЭД
        RegistrationDate = ''
        Region = ''          # регион
        Head = ''            # руководитель
        Founders = @()       # учредители
        Token = ''           # токен для скачивания выписки
    }

    # Определяем тип по длине
    $digits = ($Inn -replace '[^\d]', '')
    if ($digits.Length -eq 10) { $res.Type = 'org' }
    elseif ($digits.Length -eq 12) { $res.Type = 'ip' }
    else { $res.Error = 'ИНН должен быть из 10 или 12 цифр'; return $res }

    $r = Get-EgrulRows -Inn $digits
    if (-not $r.Ok) {
        $res.Error = $r.Error
        return $res
    }
    if ($r.CaptchaRequired) {
        $res.Error = 'ЕГРЮЛ запросил капчу'
        return $res
    }
    if ($r.Rows.Count -eq 0) {
        $res.Error = 'По ИНН в ЕГРЮЛ/ЕГРИП записей не найдено'
        return $res
    }

    # Берём первую подходящую запись.
    # Реальная структура поисковой записи ЕГРЮЛ (проверено на живом ответе):
    #   n (наименование), o (ОГРН), i (ИНН), c (ОПФ), r (дата регистрации),
    #   p (КПП, 9 цифр), g (сведения: адрес и/или руководитель одной строкой),
    #   rn (регион), k (тип: ul - юрлицо, fl - физлицо/ИП).
    # Полные адрес, учредители, ОКВЭД и статус ликвидации лежат в документе-выписке
    # (скачивается по токену t) - в базовой версии их не выдумываем.
    $row = $r.Rows[0]

    if ($row.PSObject.Properties.Name -contains 't') { $res.Token = [string]$row.t }

    if ($row.PSObject.Properties.Name -contains 'n') { $res.Name = [string]$row.n }
    if ($row.PSObject.Properties.Name -contains 'o') { $res.Ogrn = [string]$row.o }
    if ($row.PSObject.Properties.Name -contains 'p' -and ([string]$row.p) -match '^\d{9}$') {
        $res.Kpp = [string]$row.p
    }
    if ($row.PSObject.Properties.Name -contains 'c') { $res.Opf = [string]$row.c }
    if ($row.PSObject.Properties.Name -contains 'r') { $res.RegistrationDate = ConvertTo-DateRu ([string]$row.r) }
    if ($row.PSObject.Properties.Name -contains 'rn') { $res.Region = [string]$row.rn }

    # Поле g содержит сведения одной строкой. Для многих записей это адрес,
    # для крупных/банков может быть руководитель («ДОЛЖНОСТЬ: ФИО»).
    $g = ''
    if ($row.PSObject.Properties.Name -contains 'g') { $g = [string]$row.g }
    if ($g -match ':\s*[А-ЯЁ][а-яёA-Za-z]+\s+[А-ЯЁ][а-яё]') {
        # Похоже на «ДОЛЖНОСТЬ: ФАМИЛИЯ Имя Отчество» -> руководитель
        $res.Head = $g
        $res.Address = ''
    } elseif (-not [string]::IsNullOrWhiteSpace($g)) {
        $res.Address = $g
    }

    # Статус: поисковая запись самого факта «действует/ликвидировано» прямо не несёт.
    # По умолчанию запись в ЕГРЮЛ есть -> считаем действующим, пока выписка
    # не скажет обратное. Честно помечаем, что полный статус требует выписки.
    if (-not [string]::IsNullOrWhiteSpace($res.Name)) {
        $res.Status = 'Найдена действующая запись в ЕГРЮЛ (полный статус — по выписке)'
    }

    # Для ИП (fl) в n лежит ФИО, поля юрлица отсутствуют - это нормально.
    $res.Ok = $true
    return $res
}

function Save-EgrulStatement {
    <# Скачивает PDF-выписку (отчёт) из ЕГРЮЛ по токену поисковой записи и
       сохраняет её в файл. Возвращает { Ok, Path, Error }.
       Поисковый токен t полям записи (vyp-download/{t}) отдаёт PDF-выписку
       целиком. Если сервер отдаёт {STATUS:500} (частая проверка/ограничение),
       функция сама повторяет запрос со свежим токеном и паузой.
       Формат подтверждён на живом ответе (заголовок %PDF-1.4, ~428 КБ). #>
    param(
        [string]$Token,
        [string]$OutDir,
        [string]$Inn = '',
        [int]$MaxAttempts = 4
    )

    $res = [pscustomobject]@{ Ok = $false; Path = ''; Error = '' }

    if ([string]::IsNullOrWhiteSpace($OutDir)) {
        $res.Error = 'Не указан каталог для сохранения выписки'
        return $res
    }
    if (-not (Test-Path -LiteralPath $OutDir)) {
        try { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
        catch { $res.Error = 'Не удалось создать каталог выписок'; return $res }
    }

    $curl = Get-CurlPath
    if ([string]::IsNullOrEmpty($curl)) {
        $res.Error = 'curl.exe не найден - скачивание выписки недоступно'
        return $res
    }

    $attempt = 0
    while ($attempt -lt $MaxAttempts) {
        $attempt++
        $curToken = $Token
        # На повторных попытках берём свежий токен, чтобы обойти «протухший/лимит».
        if ($attempt -gt 1 -and -not [string]::IsNullOrWhiteSpace($Inn)) {
            $fresh = Get-EgrulRows -Inn $Inn
            if ($fresh.Ok -and $fresh.Rows.Count -gt 0 -and $fresh.Rows[0].t) {
                $curToken = [string]$fresh.Rows[0].t
            }
        }
        if ([string]::IsNullOrEmpty($curToken)) {
            $res.Error = 'Токен выписки не указан'
            return $res
        }

        $fname = 'vyg_' + $curToken + '.pdf'
        $path = Join-Path $OutDir $fname
        $dl = $script:EgrulVyp + $curToken

        $args = New-Object System.Collections.ArrayList
        [void]$args.Add('-s'); [void]$args.Add('-k'); [void]$args.Add('-L')
        [void]$args.Add('--max-time'); [void]$args.Add('120')
        [void]$args.Add('-A'); [void]$args.Add($script:UserAgent)
        [void]$args.Add('-e'); [void]$args.Add($script:EgrulPage)
        [void]$args.Add('-o'); [void]$args.Add($path)
        [void]$args.Add($dl)

        $quoted = @()
        foreach ($a in $args) {
            $val = [string]$a
            if ($val -match '[\s{}"&|<>^]') { $val = '"' + $val.Replace('"', '\"') + '"' }
            $quoted += $val
        }

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $curl
        $psi.Arguments = ($quoted -join ' ')
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true

        try {
            $proc = [System.Diagnostics.Process]::Start($psi)
            $null = $proc.StandardOutput.ReadToEnd()
            $errText = $proc.StandardError.ReadToEnd()
            $proc.WaitForExit(125000) | Out-Null
            try { $proc.Dispose() } catch { }
        } catch {
            if (-not $res.Error) { $res.Error = 'curl: ' + $_.Exception.Message }
            return $res
        }

        if (-not (Test-Path -LiteralPath $path)) {
            # Файл не создан: чаще всего серверный лимит (500). Пробуем повтор со свежим токеном.
            if ($attempt -lt $MaxAttempts -and -not [string]::IsNullOrWhiteSpace($Inn)) {
                Start-Sleep -Seconds (8 * $attempt)
                continue
            }
            $res.Error = if ($errText) { 'curl: ' + $errText.Trim() } else { 'curl не сохранил файл' }
            return $res
        }
        $len = (Get-Item -LiteralPath $path).Length
        if ($len -eq 0) {
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            $res.Error = 'Выписка скачана пустым файлом'
            return $res
        }

        # Проверяем заголовок файла.
        $head = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($path), 0, [Math]::Min(300, $len))
        if ($head -match '^%PDF') {
            $res.Ok = $true
            $res.Path = $path
            return $res
        }

        # Не PDF. Если это JSON-ошибка {STATUS:500} (лимит запросов) - удаляем и повторяем.
        $isLimit = ($head -match '"STATUS"\s*:\s*500') -or ($len -lt 512)
        Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($isLimit -and $attempt -lt $MaxAttempts) {
            Start-Sleep -Seconds (8 * $attempt)
            continue
        }
        $res.Error = 'ЕГРЮЛ не отдал PDF (временное ограничение сервиса). Попробуйте позже.'
        return $res
    }

    $res.Error = 'ЕГРЮЛ не отдал PDF (временное ограничение сервиса). Попробуйте позже.'
    return $res
}