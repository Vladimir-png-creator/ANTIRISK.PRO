<#
  subject.ps1 - кто перед нами: юридическое лицо, индивидуальный предприниматель
  или вообще не то, что мы умеем проверять.

  Здесь же контрольные суммы ИНН / ОГРН / ОГРНИП - чтобы не гонять запросы
  по номеру с опечаткой.
#>

$script:SubjectError = ''

function Test-InnChecksum {
    param([string]$Inn)
    $Inn = Remove-Spaces $Inn
    if ($Inn -notmatch '^\d{10}$' -and $Inn -notmatch '^\d{12}$') { return $false }

    $d = $Inn.ToCharArray() | ForEach-Object { [int]::Parse([string]$_) }

    if ($Inn.Length -eq 10) {
        $w = @(2, 4, 10, 3, 5, 9, 4, 6, 8)
        $sum = 0
        for ($i = 0; $i -lt 9; $i++) { $sum += $d[$i] * $w[$i] }
        $ctrl = ($sum % 11) % 10
        return ($ctrl -eq $d[9])
    }

    $w1 = @(7, 2, 4, 10, 3, 5, 9, 4, 6, 8)
    $w2 = @(3, 7, 2, 4, 10, 3, 5, 9, 4, 6, 8)
    $s1 = 0; for ($i = 0; $i -lt 10; $i++) { $s1 += $d[$i] * $w1[$i] }
    $c1 = ($s1 % 11) % 10
    $s2 = 0; for ($i = 0; $i -lt 11; $i++) { $s2 += $d[$i] * $w2[$i] }
    $c2 = ($s2 % 11) % 10
    return ($c1 -eq $d[10] -and $c2 -eq $d[11])
}

function Test-OgrnChecksum {
    param([string]$Ogrn)
    $Ogrn = Remove-Spaces $Ogrn
    if ($Ogrn -notmatch '^\d{13}$') { return $false }
    # ОГРН — 13 цифр. Дробная точность (decimal) для контрольной суммы не нужна
    # и может внести ошибки округления; используем целочисленный long.
    $digits = [long]::Parse($Ogrn.Substring(0, 12), [Globalization.CultureInfo]::InvariantCulture)
    $ctrl = [int](($digits % 11) % 10)
    return ($ctrl -eq [int]$Ogrn.Substring(12, 1))
}

function Test-OgrnipChecksum {
    param([string]$Ogrnip)
    $Ogrnip = Remove-Spaces $Ogrnip
    if ($Ogrnip -notmatch '^\d{15}$') { return $false }
    # ОГРНИП — 15 цифр, первые 14 участвуют в контрольной сумме (mod 13).
    $digits = [long]::Parse($Ogrnip.Substring(0, 14), [Globalization.CultureInfo]::InvariantCulture)
    $ctrl = [int](($digits % 13) % 10)
    return ($ctrl -eq [int]$Ogrnip.Substring(14, 1))
}

function Get-SubjectKind {
    param([string]$Value)
    $v = Remove-Spaces $Value
    if ($v -match '^\d{10}$') { return 'inn_ul' }
    if ($v -match '^\d{12}$') { return 'inn_ip' }
    if ($v -match '^\d{13}$') { return 'ogrn_ul' }
    if ($v -match '^\d{15}$') { return 'ogrnip_ip' }
    if ($v -match '^\d{8}$') { return 'okpo' }
    if ($v -match '^\d{2}\.\d{1,2}(\.\d{1,2})?$') { return 'okved' }
    if ($v.Length -ge 3) { return 'name' }
    return 'unknown'
}

function New-CheckSubject {
    param(
        [Parameter(Mandatory)][string]$Query,
        [ValidateSet('ЮЛ', 'ИП', 'Любой')][string]$Kind = 'Любой'
    )
    # ВАЖНО: пробелы убираем ТОЛЬКО из цифровых номеров. В названии
    # «ООО Новый Мир» пробелы значимы - иначе получается «ОООНОвыйМир»
    # и поиск ничего не находит.
    $trimmed = $Query.Trim()
    $digitsOnly = Remove-Spaces $trimmed
    $clean = if (Test-OnlyDigits $digitsOnly) { $digitsOnly } else { $trimmed }
    $k = Get-SubjectKind $clean

    $subject = [pscustomobject]@{
        Query      = $Query.Trim()
        Clean      = $clean
        Kind       = $Kind
        DetectedBy = $k
        Type       = $null      # 'ul' | 'ip'
        Inn        = $null
        Ogrn       = $null
        Kpp        = $null
        Okpo       = $null
        Name       = $null
        ShortName  = $null
        Region     = $null
        Address    = $null
        Status     = $null
        RegDate    = $null
        Okved      = $null
        OkvedName  = $null
        HeadName   = $null
        HeadTitle  = $null
        MspCategory = $null
        AuthorizedCapital = $null
        Employees  = $null
        Founders   = @()
        OkvedExtra = @()
        EgulId     = $null     # внутренний id ГИР БО
        EgrulToken = $null     # токен выписки ЕГРЮЛ
        Ambiguous  = 0         # сколько организаций нашлось по названию
        Candidates = @()       # короткий список кандидатов для пометки в отчёте
        MspDate    = $null
        Valid      = $false
        Error      = ''
    }
    return $subject
}

function Test-CheckSubject {
    param([pscustomobject]$Subject)

    $v = $Subject.Clean
    switch ($Subject.DetectedBy) {
        'inn_ul' { if (-not (Test-InnChecksum $v)) { $Subject.Error = 'ИНН из 10 цифр не проходит контрольную сумму - проверьте номер.'; return $false } }
        'inn_ip' { if (-not (Test-InnChecksum $v)) { $Subject.Error = 'ИНН из 12 цифр не проходит контрольную сумму - проверьте номер.'; return $false } }
        'ogrn_ul' { if (-not (Test-OgrnChecksum $v)) { $Subject.Error = 'ОГРН не проходит контрольную сумму - проверьте номер.'; return $false } }
        'ogrnip_ip' { if (-not (Test-OgrnipChecksum $v)) { $Subject.Error = 'ОГРНИП не проходит контрольную сумму - проверьте номер.'; return $false } }
        'name' { if ($v.Length -lt 3) { $Subject.Error = 'Для поиска по названию нужно минимум 3 символа.'; return $false } }
        'okved' { }
        'okpo' { }
        default { $Subject.Error = 'Не понял, что искать. Введите ИНН, ОГРН, ОКПО, название или ОКВЭД.'; return $false }
    }
    $Subject.Valid = $true
    return $true
}

function Get-SubjectTypeText {
    param([pscustomobject]$Subject)
    switch ($Subject.Type) {
        'ul' { return 'Юридическое лицо' }
        'ip' { return 'Индивидуальный предприниматель' }
        default { return 'Не определён' }
    }
}

function Get-SubjectKindHint {
    param([string]$DetectedBy)
    switch ($DetectedBy) {
        'inn_ul' { return 'ИНН юридического лица (10 цифр)' }
        'inn_ip' { return 'ИНН индивидуального предпринимателя или физлица (12 цифр)' }
        'ogrn_ul' { return 'ОГРН юридического лица (13 цифр)' }
        'ogrnip_ip' { return 'ОГРНИП (15 цифр)' }
        'okpo' { return 'ОКПО' }
        'okved' { return 'код ОКВЭД' }
        'name' { return 'название или ФИО' }
        default { return 'не распознано' }
    }
}
