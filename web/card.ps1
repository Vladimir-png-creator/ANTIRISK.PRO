# web/card.ps1 - рендер карточки-отчёта из собранных данных.
# Берёт JSON-результат (hashtable) и шаблон web/card.html, подставляет __CONTENT__.

function ConvertTo-HtmlText {
    <# Экранирует текст для вставки в HTML. #>
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $s = $Text
    $s = $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
    return $s
}

function Get-StatusPill {
    <# Статус источника -> цветная плашка. #>
    param([string]$Status)
    switch ($Status) {
        'found'    { '<span class="pill bad">найдено</span>' }
        'not_found'{ '<span class="pill good">не найдено</span>' }
        'captcha'  { '<span class="pill warn">нужна капча</span>' }
        'manual'   { '<span class="pill warn">требуется ручная проверка</span>' }
        'error'    { '<span class="pill mut">ошибка</span>' }
        default    { '<span class="pill mut">—</span>' }
    }
}

function New-FinanceTable {
    <# Таблица динамики финансов по годам. #>
    param($Items)
    if ($Items -eq $null -or $Items.Count -eq 0) { return '<p style="color:var(--muted);font-size:14px;margin:0">Отчётность недоступна или не найдена.</p>' }

    $ci = New-Object System.Globalization.CultureInfo('ru-RU')
    $html = '<table><tr><th>Год</th><th>Выручка</th><th>Чистая прибыль</th><th>Активы</th></tr>'
    foreach ($it in $Items) {
        $html += '<tr>'
        $html += '<td>' + (ConvertTo-HtmlText ([string]$it['Year'])) + '</td>'
        $html += '<td>' + (ConvertTo-HtmlText $([double]$it['Revenue']).ToString('N0', $ci)) + '</td>'
        $html += '<td>' + (ConvertTo-HtmlText $([double]$it['NetProfit']).ToString('N0', $ci)) + '</td>'
        $html += '<td>' + (ConvertTo-HtmlText $([double]$it['Assets']).ToString('N0', $ci)) + '</td>'
        $html += '</tr>'
    }
    $html += '</table>'
    return $html
}

function New-ReportCard {
    <# Собирает полную html-карточку из данных и шаблона. 
       Вход: hashtable allData; Возвращает: строку HTML. #>
    param($Data)

    $rek = $Data['Rekvizity']
    $fin = $Data['Finance']
    $arb = $Data['Arbitr']
    $fssp = $Data['Fssp']
    $scr = $Data['Scoring']

    # ---- Шапка и риск ----
    $theName = '—'
    $theInn = ''
    if ($rek -ne $null) {
        if ($rek['Name']) { $theName = [string]$rek['Name'] }
        $theInn = [string]$rek['Inn']
    }

    $color = 'bad'; $score = 0; $verdict = ''
    if ($scr -ne $null) {
        $color = $scr['Color']
        $score = [int]$scr['Score']
        $verdict = [string]$scr['Verdict']
    }
    $ruColor = @{ good = 'НИЗКИЙ'; warn = 'СРЕДНИЙ'; bad = 'ВЫСОКИЙ' }[$color]

    $riskCard = '<div class="card"><div class="risk">'
    $riskCard += '<div class="risk-badge ' + $color + '">Риск: ' + $ruColor + '</div>'
    $riskCard += '<div class="risk-meta">Балл: ' + $score + ' из 100 &middot; ' + (ConvertTo-HtmlText $verdict) + '</div>'
    $riskCard += '</div></div>'

    # ---- Реквизиты ----
    $rekCard = '<div class="card"><h2>Реквизиты и статус</h2>'
    if ($rek -ne $null -and $rek['Found']) {
        $rekCard += '<div class="grid2">'
        $rekCard += '<div class="k">Наименование</div><div><b>' + (ConvertTo-HtmlText $theName) + '</b></div>'
        $rekCard += '<div class="k">ИНН</div><div class="mono">' + (ConvertTo-HtmlText $theInn) + '</div>'
        if ($rek['Ogrn'])  { $rekCard += '<div class="k">ОГРН</div><div class="mono">' + (ConvertTo-HtmlText $rek['Ogrn']) + '</div>' }
        if ($rek['Kpp'])   { $rekCard += '<div class="k">КПП</div><div class="mono">' + (ConvertTo-HtmlText $rek['Kpp']) + '</div>' }
        if ($rek['Status']){ $rekCard += '<div class="k">Статус</div><div>' + (ConvertTo-HtmlText $rek['Status']) + '</div>' }
        if ($rek['Address']){ $rekCard += '<div class="k">Адрес</div><div>' + (ConvertTo-HtmlText $rek['Address']) + '</div>' }
        if ($rek['Opf'])   { $rekCard += '<div class="k">Форма</div><div>' + (ConvertTo-HtmlText $rek['Opf']) + '</div>' }
        if ($rek['Okved']) { $rekCard += '<div class="k">ОКВЭД</div><div>' + (ConvertTo-HtmlText $rek['Okved']) + ' &nbsp; ' + (ConvertTo-HtmlText $rek['OkvedName']) + '</div>' }
        if ($rek['RegistrationDate']) { $rekCard += '<div class="k">Регистрация</div><div>' + (ConvertTo-HtmlText $rek['RegistrationDate']) + '</div>' }
        if ($rek['Head'])  { $rekCard += '<div class="k">Руководитель</div><div>' + (ConvertTo-HtmlText $rek['Head']) + '</div>' }
        $founders = $rek['Founders']
        if ($founders -ne $null -and $founders.Count -gt 0) {
            $rekCard += '<div class="k">Учредители</div><div>' + (ConvertTo-HtmlText ($founders -join ', ')) + '</div>'
        }
        $rekCard += '</div>'

        # Кнопка скачивания выписки ЕГРЮЛ (PDF), если она была скачана рядом с отчётом.
        $stmtFile = ''
        if ($rek.ContainsKey('StatementFile')) { $stmtFile = [string]$rek['StatementFile'] }
        if (-not [string]::IsNullOrWhiteSpace($stmtFile)) {
            $rekCard += '<div style="margin-top:12px"><a class="btn-download" href="' +
                        (ConvertTo-HtmlText $stmtFile) +
                        '">' + 'Скачать выписку ЕГРЮЛ (PDF)</a></div>'
        }
    } else {
        $what = ''
        if ($rek -ne $null) { $what = [string]$rek['Error'] }
        $rekCard += '<p style="color:var(--muted);margin:0">Реквизиты не получены: ' + (ConvertTo-HtmlText $what) + '</p>'
    }
    $rekCard += '</div>'

    # ---- Финансы ----
    $finCard = '<div class="card"><h2>Финансовое состояние</h2>'
    if ($fin -ne $null) {
        if ($fin['HasData']) {
            $finCard += New-FinanceTable -Items $fin['Items']
        } elseif ($fin['IsOrg']) {
            $finCard += '<p style="color:var(--muted);margin:0">Отчётность не найдена' 
            if ($fin['Error']) { $finCard += ' (' + (ConvertTo-HtmlText $fin['Error']) + ')' }
            $finCard += '.</p>'
        } else {
            $finCard += '<p style="color:var(--muted);margin:0">ИП не сдаёт бухгалтерскую отчётность.</p>'
        }
    }
    $finCard += '</div>'

    # ---- Источники: суды и приставы ----
    $srcCard = '<div class="card"><h2>Риски и источники</h2>'
    $srcCard += '<table><tr><th style="width:30%">Источник</th><th style="width:22%">Результат</th><th>Что найдено</th></tr>'

    $arbDetail = $arb['Error']
    if (-not $arbDetail) { $arbDetail = 'Список дел в базовой версии не разворачивается автоматически' }
    $srcCard += '<tr><td><b>Арбитражные дела (КАД)</b></td><td>' + (Get-StatusPill $arb['Status']) + '</td>' +
                '<td>' + (ConvertTo-HtmlText $arbDetail) + '</td></tr>'

    $fsspDetail = $fssp['Error']
    if ($fssp['Status'] -eq 'found') { $fsspDetail = 'Найдено производств: ' + $fssp['Count'] + '. Сумма: ' + $fssp['Sum'] }
    elseif ($fssp['Status'] -eq 'not_found') { $fsspDetail = 'Исполнительных производств по ИНН не найдено' }
    $srcCard += '<tr><td><b>Исполнительные производства (ФССП)</b></td><td>' + (Get-StatusPill $fssp['Status']) + '</td>' +
                '<td>' + (ConvertTo-HtmlText $fsspDetail) + '</td></tr>'
    $srcCard += '</table></div>'

    # ---- Сборка ----
    $content = $riskCard + $rekCard + $finCard + $srcCard +
               '<div style="font-size:13px;color:var(--muted);margin-top:6px">Данные по открытым источникам на ' +
               (ConvertTo-HtmlText $(if ($Data['Timestamp']) { $Data['Timestamp'] } else { (Get-Date).ToString('dd.MM.yyyy HH:mm') })) +
               '. Не является юридическим заключением. Сверяйтесь по первоисточникам.</div>'

    $template = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'card.html'))
    $html = $template.Replace('__CONTENT__', $content)
    return $html
}

function Save-ReportCard {
    <# Сохраняет карточку в файл. Возвращает путь. #>
    param($Data, [string]$OutDir, [string]$Stamp)
    $html = New-ReportCard -Data $Data
    $path = Join-Path $OutDir ('АНТИРИСК_' + $Data['Rekvizity']['Inn'] + '_' + $Stamp + '.html')
    # UTF-8 с BOM для корректного отображения кириллицы
    $enc = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($path, $html, $enc)
    return $path
}