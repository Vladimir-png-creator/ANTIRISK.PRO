# sources/bfo.ps1 - финансы юрлица из ГИР БО (bo.nalog.gov.ru).
# Открытый ресурс ФНС: бухгалтерская (финансовая) отчётность организаций по годам.
# Для ИП бухотчётность не сдаётся - функция вернёт признак, что данных нет.

$script:BfoSearchBase = 'https://bo.nalog.gov.ru/nbo/search/'
$script:BfoOrgBase = 'https://bo.nalog.gov.ru/nbo/organizations/'

function Get-FinanceByInn {
    <# Финансовая отчётность по ИНН.
       Возвращает: { Ok, Error, IsOrg, HasData, Years, Items }.
       Items: массив { Year, Revenue, NetProfit, Assets } в тыс. руб. (#>
    param([string]$Inn)

    $res = [pscustomobject]@{
        Ok = $false
        Error = ''
        IsOrg = ($Inn.Length -eq 10)
        HasData = $false
        Years = 0
        Items = @()
    }

    # ГИР БО собирает отчётность только организаций (10 цифр). У ИП бухотчётности нет.
    if (-not $res.IsOrg) {
        $res.Ok = $true
        $res.HasData = $false
        return $res
    }

    try {
        # Полноценный путь: REST-поиск организации по ИНН, затем отчётность.
        # На этапе базовой версии идём через открытую выдачу ресурса БФО.
        $url = $script:BfoSearchBase + '?organization=' + $Inn
        $r = Invoke-HttpGet -Url $url -TimeoutSec 25

        if (-not $r.Ok) {
            $res.Ok = $true
            $res.HasData = $false
            $res.Error = 'ГИР БО недоступен: ' + $r.Error
            return $res
        }

        # Если выдача не содержит признаков отчётности - помечаем как «данных нет».
        # (Реальный парсинг таблиц ГИР БО - отдельный модуль; здесь - направляющая заглушка,
        #  чтобы базовая версия уже имела понятную структуру результата.)
        $res.Ok = $true
        $res.HasData = $false
        return $res
    } catch {
        $res.Ok = $true
        $res.HasData = $false
        $res.Error = 'ГИР БО: ' + $_.Exception.Message
        return $res
    }
}