# validator.ps1 - проверка ИНН по контрольной сумме.
# ИНН юридического лица: 10 цифр, одна контрольная цифра (10-я).
# ИНН индивидуального предпринимателя / физлица: 12 цифр, две контрольные.

function Test-InnControlSum {
    <#
    Проверяет контрольную сумму ИНН.
    Возвращает $true, если структура и контрольные цифры корректны.
    #>
    param([string]$Inn)

    if ([string]::IsNullOrWhiteSpace($Inn)) { return $false }
    $Inn = $Inn.Trim()

    if ($Inn.Length -eq 10) {
        # ИНН юрлица: 10 цифр.
        if ($Inn -notmatch '^\d{10}$') { return $false }
        $d = $Inn.ToCharArray()
        $weights = @(2, 4, 10, 3, 5, 9, 4, 6, 8)
        $sum = 0
        for ($i = 0; $i -lt 9; $i++) {
            $sum += [int]($d[$i].ToString()) * $weights[$i]
        }
        $control = $sum % 11 % 10
        return ($control -eq [int]($d[9].ToString()))
    }

    if ($Inn.Length -eq 12) {
        # ИНН ИП/физлица: 12 цифр.
        if ($Inn -notmatch '^\d{12}$') { return $false }
        $d = $Inn.ToCharArray()
        # 11-я цифра (первая контрольная)
        $w1 = @(7, 2, 4, 10, 3, 5, 9, 4, 6, 8)
        $sum1 = 0
        for ($i = 0; $i -lt 10; $i++) {
            $sum1 += [int]($d[$i].ToString()) * $w1[$i]
        }
        $c1 = $sum1 % 11 % 10
        if ($c1 -ne [int]($d[10].ToString())) { return $false }
        # 12-я цифра (вторая контрольная)
        $w2 = @(3, 7, 2, 4, 10, 3, 5, 9, 4, 6, 8)
        $sum2 = 0
        for ($i = 0; $i -lt 11; $i++) {
            $sum2 += [int]($d[$i].ToString()) * $w2[$i]
        }
        $c2 = $sum2 % 11 % 10
        return ($c2 -eq [int]($d[11].ToString()))
    }

    return $false
}

function Validate-Inn {
    <#
    Полная проверка ИНН для ввода формы.
    Возвращает объект: { Valid, Length, Type, Message }
    Type: 'org' (юрлицо, 10) | 'ip' (ИП, 12) | '' (некорректный)
    #>
    param([string]$Inn)

    if ([string]::IsNullOrWhiteSpace($Inn)) {
        return [pscustomobject]@{ Valid = $false; Length = 0; Type = ''; Message = 'Введите ИНН.' }
    }
    $Inn = $Inn.Trim()

    if ($Inn -notmatch '^\d{10}$' -and $Inn -notmatch '^\d{12}$') {
        return [pscustomobject]@{ Valid = $false; Length = $Inn.Length; Type = ''; Message = 'ИНН должен содержать 10 (юрлицо) или 12 (ИП) цифр.' }
    }

    if (-not (Test-InnControlSum -Inn $Inn)) {
        return [pscustomobject]@{ Valid = $false; Length = $Inn.Length; Type = ''; Message = 'Неверная контрольная сумма ИНН — проверьте введённый номер.' }
    }

    $type = if ($Inn.Length -eq 10) { 'org' } else { 'ip' }
    return [pscustomobject]@{ Valid = $true; Length = $Inn.Length; Type = $type; Message = '' }
}

# Если запущен напрямую - тест
if ($MyInvocation.InvocationName -eq '.') {} elseif ($MyInvocation.InvocationName -notmatch 'dot' -and $MyInvocation.Line.Trim() -ne '') {
    # запущен как скрипт: проверим сам себя
    $tests = @(
        @{ In = '7707083893'; Expect = $true  },   # ООО (Сбербанк) — контрольная сходится
        @{ In = '7721480414'; Expect = $false },   # неверный из примера в ТЗ
        @{ In = '366501463744'; Expect = $true },  # 12-значный (пример из отчётов)
        @{ In = '7700000000'; Expect = $false },   # заведомо неверный
        @{ In = '123'; Expect = $false },          # короткий
        @{ In = ''; Expect = $false }              # пустой
    )
    $fail = 0
    foreach ($t in $tests) {
        $got = Test-InnControlSum -Inn $t.In
        $tag = if ($got -eq $t.Expect) { 'OK ' } else { 'FAIL' }
        if ($got -ne $t.Expect) { $fail++ }
        Write-Output ("{0}  ИНН {1,-12} контрольная сумма: {2} (ожидалось {3})" -f $tag, $t.In, $got, $t.Expect)
    }
    Write-Output ("Итого: {0} тестов, ошибок: {1}" -f $tests.Count, $fail)
}