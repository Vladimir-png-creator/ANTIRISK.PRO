# scoring.ps1 - скоринг-правила (базовая версия).
# Модель «вычитание рисков»: стартуем с базового балла 70 (зелёный), 
# каждая проблема уменьшает его. Итог округляется к [0..100] и переводится
# в цвет-«светофор»: зелёный (>=70), жёлтый (50-69), красный (<50).

function Invoke-Scoring {
    <#
    Принимает собранный результат проверки и возвращает скоринг.
    Вход (hashtable):
      Rekvizity  - { Found, Status (строка) }
      Finance    - { HasData, Items }
      Arbitr     - { Status, Count }
      Fssp       - { Status, Count, Sum }
    Выход: { Score, Color('good'|'warn'|'bad'), Verdict, Details }
    #>
    param($Data)

    $score = 70   # базовый балл: компания выглядит нормально, пока не доказано обратное

    # ---- Риск 1: реквизиты не найдены / компания ликвидируется ----
    $rek = $Data['Rekvizity']
    if ($rek -ne $null) {
        if (-not $rek['Found']) {
            $score -= 45   # по ИНН в ЕГРЮЛ ничего нет - большой красный флаг
        } else {
            $status = [string]$rek['Status']
            if ($status -match 'ликвидац|прекращ|недейств|исключ') { $score -= 25 }
        }
    }

    # ---- Риск 2: убыток в последнем отчётном году (если финансы есть) ----
    $fin = $Data['Finance']
    if ($fin -ne $null -and $fin['HasData']) {
        $items = $fin['Items']
        if ($items -ne $null -and $items.Count -gt 0) {
            $last = $items[$items.Count - 1]
            if ($last.ContainsKey('NetProfit') -and $last['NetProfit'] -ne $null -and [double]$last['NetProfit'] -lt 0) {
                $score -= 15
            }
        }
    }

    # ---- Риск 3: арбитражные дела ответчиком ----
    $arb = $Data['Arbitr']
    if ($arb -ne $null -and $arb['Status'] -eq 'found') { $score -= 15 }

    # ---- Риск 4: исполнительные производства ----
    $fssp = $Data['Fssp']
    if ($fssp -ne $null -and $fssp['Status'] -eq 'found') {
        $score -= 20
        $sum = 0.0
        if ($fssp.ContainsKey('Sum') -and $fssp['Sum'] -ne $null) { $sum = [double]$fssp['Sum'] }
        if ($sum -gt 10000000) { $score -= 10 }   # очень крупная задолженность
        elseif ($sum -gt 1000000) { $score -= 5 }
    }

    # ---- Нормировка ----
    if ($score -lt 0) { $score = 0 }
    if ($score -gt 100) { $score = 100 }

    # Цвет-«светофор»
    if ($score -ge 70) { $color = 'good'; $verdict = 'Низкий риск. Компания выглядит надёжной.' }
    elseif ($score -ge 50) { $color = 'warn'; $verdict = 'Средний риск. Рекомендуем проверить детали.' }
    else { $color = 'bad'; $verdict = 'Высокий риск. Будьте осторожны при сделке.' }

    return [pscustomobject]@{
        Score = $score
        Color = $color
        Verdict = $verdict
        Details = @{}
    }
}

function ConvertFrom-ScoringColor {
    <# Цвет-имя -> CSS-цвет и русское название. #>
    param([string]$Color)
    switch ($Color) {
        'good' { return [pscustomobject]@{ Css = 'var(--ok)'; Ru = 'Низкий риск' } }
        'warn' { return [pscustomobject]@{ Css = 'var(--warn)'; Ru = 'Средний риск' } }
        default { return [pscustomobject]@{ Css = 'var(--bad)'; Ru = 'Высокий риск' } }
    }
}