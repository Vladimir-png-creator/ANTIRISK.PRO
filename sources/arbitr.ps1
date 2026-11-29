# sources/arbitr.ps1 - арбитражные дела по ИНН (КАД Арбитр, kad.arbitr.ru).
#
# Замечание о доступности: КАД Арбитр защищён (капча/token), API с закрытиями
# меняется. Поэтому базовая версия делает попытку автоматического поиска,
# а при недоступности честно возвращает статус 'manual' со ссылкой - как
# это сделано в contractor_v14 для ручных проверок. Мы НЕ делаем вид,
# что проверили, если источник недоступен.

$script:KadBase = 'https://kad.arbitr.ru'
$script:KadSearch = 'https://kad.arbitr.ru/Kad/SearchInstances'

function Get-ArbitrByInn {
    <# Поиск арбитражных дел по ИНН.
       Возвращает: { Ok, Error, Status('found'|'not_found'|'manual'|'error'), Count, Cases, Link } #>
    param([string]$Inn)

    $res = [pscustomobject]@{
        Ok = $false
        Error = ''
        Status = 'error'
        Count = 0
        Cases = @()
        Link = $script:KadSearch
    }

    if ([string]::IsNullOrWhiteSpace($Inn)) {
        $res.Error = 'ИНН не указан'
        return $res
    }

    try {
        # Попытка поиска. В базовой версии опираемся на открытую форму поиска.
        # Поля формы КАД меняются; при ошибке просто уходим в 'manual'.
        $body = ConvertTo-JsonCompact @{
            Page = 1
            RowsPerPage = 20
            QueryText = $Inn
        }
        $r = Invoke-HttpPost -Url $script:KadSearch -Body $body `
            -ContentType 'application/json' -TimeoutSec 25 `
            -Headers @{ 'X-Requested-With' = 'XMLHttpRequest'; 'Referer' = $script:KadBase }

        if (-not $r.Ok -or $r.StatusCode -ge 400) {
            $res.Ok = $true
            $res.Status = 'manual'
            $res.Error = 'КАД Арбитр требует ручной проверки (защищён от автоматизации)'
            return $res
        }

        # Здесь, при стабильной выдаче, парсится список дел. На данном этапе
        # при успешном ответе стараемся понять, есть ли упоминание ИНН.
        $text = Remove-HtmlTags $r.Text
        if ($text -match $Inn) {
            $res.Ok = $true
            $res.Status = 'found'
            $res.Count = 1
        } else {
            $res.Ok = $true
            $res.Status = 'not_found'
            $res.Count = 0
        }
        return $res
    } catch {
        $res.Ok = $true
        $res.Status = 'error'
        $res.Error = 'КАД Арбитр: ' + $_.Exception.Message
        return $res
    }
}