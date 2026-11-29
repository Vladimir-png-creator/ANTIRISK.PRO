# sources/fssp.ps1 - исполнительные производства по ИНН (ФССП).
# ФССП для организаций ищет по ИНН. API закрыт токеном, поэтому базовая версия
# использует открытую форму; при капче честно возвращает статус 'manual' со ссылкой.

$script:FsspSite = 'https://fssp.gov.ru'
$script:FsspIssueUrl = 'https://fssp.gov.ru/iss/ip'
$script:FsspAjaxUrl = 'https://is-go.fssp.gov.ru/ajax_search'

function Get-FsspByInn {
    <# Поиск исполнительных производств по ИНН.
       Возвращает: { Ok, Error, Status('found'|'not_found'|'captcha'|'manual'|'error'), Count, Sum, Productions, Link } #>
    param([string]$Inn)

    $res = [pscustomobject]@{
        Ok = $false
        Error = ''
        Status = 'error'
        Count = 0
        Sum = 0.0
        Productions = @()
        Link = $script:FsspIssueUrl
    }

    if ([string]::IsNullOrWhiteSpace($Inn)) {
        $res.Error = 'ИНН не указан'
        return $res
    }

    try {
        # Параметры поиска долгов по организации: variant по умолчанию 1 (взыскание),
        # указываем ИНН организации.
        $params = @{
            'is[inn]'        = $Inn
            'is[variant]'    = '1'
            'is[extended]'   = '1'
            'nocache'        = '1'
        }

        $session = New-HttpSession
        $body = ConvertTo-UrlEncoded $params
        $r = Invoke-HttpPost -Url $script:FsspAjaxUrl -Body $body `
            -ContentType 'application/x-www-form-urlencoded; charset=UTF-8' `
            -Headers @{ 'X-Requested-With' = 'XMLHttpRequest' } `
            -Session $session -TimeoutSec 25

        if (-not $r.Ok) {
            $res.Ok = $true
            $res.Status = 'error'
            $res.Error = 'ФССП недоступен: ' + $r.Error
            return $res
        }

        $text = $r.Text.ToLower()

        # Капча
        if ($text -match 'введите код с картинки' -or $text -match 'captcha') {
            $res.Ok = $true
            $res.Status = 'captcha'
            $res.Error = 'ФССП требует ввод кода с картинки - проверьте вручную'
            return $res
        }

        # Ничего не найдено
        if ($text -match 'не найдено' -or $text -match 'ничего не найдено' -or $text -match 'empty') {
            $res.Ok = $true
            $res.Status = 'not_found'
            return $res
        }

        # Есть упоминания - считаем «найдено». Полный парсинг таблицы сумм
        # (реальные колонки ФССП) - отдельный модуль; здесь - признак и ссылка.
        if ($text -match '<tr' -or $text -match 'должник' -or $text -match 'взыскател' -or $text -match $Inn.ToLower()) {
            $res.Ok = $true
            $res.Status = 'found'
            $res.Count = 1
            return $res
        }

        # Неоднозначный ответ - ручная проверка
        $res.Ok = $true
        $res.Status = 'manual'
        $res.Error = 'ФССП вернул неоднозначный ответ - проверьте вручную'
        return $res
    } catch {
        $res.Ok = $true
        $res.Status = 'error'
        $res.Error = 'ФССП: ' + $_.Exception.Message
        return $res
    }
}