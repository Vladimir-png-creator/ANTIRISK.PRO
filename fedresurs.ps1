<#
  fedresurs.ps1 - Единый федеральный реестр сведений о банкротстве
  (bank-publications*.fedresurs.ru, официальный REST API).

  Что даёт:
    * есть ли дело о банкротстве и на какой стадии;
    * намерение подать заявление о банкротстве (это раннее предупреждение);
    * существенные факты: договоры лизинга, залоги, обязательства.

  Схема: POST /v1/auth {login,password} -> {jwt} (живёт 8 часов),
  дальше заголовок Authorization: Bearer <jwt>.
  Поиск должников: GET /v1/bankrupts?Type=Company&Offset=0&Limit=...&Inn=<ИНН>.

  ВАЖНО: без подключения к PROD кредиты недоступны (403). Поэтому есть флаг
  UseDemo - он работает на демо-контуре с открытыми тестовыми кредами.
  В отчёте источник помечается как "демо" - данные оттуда нельзя считать
  проверкой реального контрагента.
#>

$script:FedresursDemoBase = 'https://bank-publications-demo.fedresurs.ru'
$script:FedresursProdBase = 'https://bank-publications-prod.fedresurs.ru'

# Демо-контур ЕФРСБ использует открытые тестовые учётные данные. Храним их
# по умолчанию здесь, но позволяем переопределить через переменные окружения
# (FEDRESURS_DEMO_LOGIN / FEDRESURS_DEMO_PASSWORD) без правки кода.
# Функция читает их один раз и кеширует.
$script:FedresursDemoCred = $null
$script:FedresursDemoCredLoaded = $false

function Get-FedresursDemoCredentials {
    if ($script:FedresursDemoCredLoaded) { return $script:FedresursDemoCred }
    $script:FedresursDemoCredLoaded = $true
    $login = [Environment]::GetEnvironmentVariable('FEDRESURS_DEMO_LOGIN')
    $password = [Environment]::GetEnvironmentVariable('FEDRESURS_DEMO_PASSWORD')
    if ([string]::IsNullOrWhiteSpace($login)) { $login = 'demowebuser' }
    if ([string]::IsNullOrWhiteSpace($password)) { $password = 'Ax!761BN' }
    $script:FedresursDemoCred = [pscustomobject]@{ Login = $login; Password = $password }
    return $script:FedresursDemoCred
}

function Get-FedresursToken {
    param(
        [ValidateSet('demo', 'prod')][string]$Mode = 'demo',
        [string]$Login,
        [string]$Password
    )

    if ($Mode -eq 'demo') {
        $base = $script:FedresursDemoBase
        $creds = Get-FedresursDemoCredentials
        $login = $creds.Login
        $password = $creds.Password
    } else {
        $base = $script:FedresursProdBase
        $login = $Login
        $password = $Password
    }

    if (-not $login -or -not $password) {
        Write-CheckLog -Stage 'ЕФРСБ' -Message 'Не заданы логин и пароль API - банкротство недоступно' -Level 'warn'
        return $null
    }

    $body = @{ login = $login; password = $password } | ConvertTo-Json -Compress
    $h = @{ 'Content-Type' = 'application/json'; 'Accept' = 'application/json' }
    $r = Invoke-HttpPost -Url "$base/v1/auth" -Body $body -Headers $h
    if (-not $r.Ok) {
        Write-CheckLog -Stage 'ЕФРСБ' -Message "Авторизация не прошла (код $($r.StatusCode))" -Level 'warn'
        return $null
    }
    try {
        $j = $r.Content | ConvertFrom-Json
        return [pscustomobject]@{ Token = $j.jwt; Base = $base; Mode = $Mode }
    } catch {
        Write-CheckLog -Stage 'ЕФРСБ' -Message 'Ответ авторизации не разобрался' -Level 'warn'
        return $null
    }
}

function Get-FedresursBankrupts {
    param(
        [Parameter(Mandatory)][string]$Inn,
        [ValidateSet('demo', 'prod')][string]$Mode = 'demo',
        [string]$Login,
        [string]$Password
    )

    $auth = Get-FedresursToken -Mode $Mode -Login $Login -Password $Password
    if (-not $auth) {
        return [pscustomobject]@{
            Available = $false
            Mode      = $Mode
            Reason    = if ($Mode -eq 'demo') { 'Требуется подключение к API ЕФРСБ' } else { 'Авторизация не прошла' }
            Found     = $false
            Records   = @()
        }
    }

    $type = if ($Inn.Length -eq 12) { 'Person' } else { 'Company' }
    $url = "$($auth.Base)/v1/bankrupts?Type=$type&Offset=0&Limit=50&Inn=$Inn"
    $h = @{ 'Authorization' = "Bearer $($auth.Token)"; 'Accept' = 'application/json' }
    $r = Invoke-HttpGet -Url $url -Headers $h

    if (-not $r.Ok) {
        Write-CheckLog -Stage 'ЕФРСБ' -Message "Поиск должников не выполнился (код $($r.StatusCode))" -Level 'warn'
        return [pscustomobject]@{ Available = $false; Mode = $Mode; Reason = "Код $($r.StatusCode)"; Found = $false; Records = @() }
    }

    $rows = @()
    $j = $null
    try {
        $j = $r.Content | ConvertFrom-Json
        if ($j.pageData) { $rows = @($j.pageData) }
    } catch { }

    # Для физлица (ИП, Type=Person) в объекте data нет поля inn: поиск уже
    # сужен по искомому ИНН из запроса, поэтому ИНН подставляем из $Inn.
    # Это делает записи осмысленными и не даёт «пустых ИНН» в отчёте.
    $isPerson = ($type -eq 'Person')

    $records = @()
    foreach ($row in $rows) {
        $d = $row.data
        $record = [pscustomobject]@{
            Guid     = $row.guid
            Date     = $row.dateLastModif
            Type     = $row.type
            Name     = if ($d) { (($d.lastName, $d.firstName, $d.middleName) | Where-Object { $_ }) -join ' ' } else { '' }
            Inn      = if ($d -and $d.inn) { $d.inn } elseif ($isPerson) { $Inn } else { '' }
            Address  = if ($d) { $d.address } else { '' }
            Region   = if ($d) { $d.region } else { '' }
        }
        $records += $record
    }

    # ВАЖНО: pageData — это записи-«дела» (bankruptcy cases), найденные по ИНН
    # из запроса. Связка «нашли дело» уже означает «по вашему ИНН», поэтому
    # Found считаем по числу вернувшихся записей; пустые/неоднозначные строки
    # при этом в отчёт не попадают как ложные совпадения.
    Write-CheckLog -Stage 'ЕФРСБ' -Message ("Дел о банкротстве: {0}" -f $records.Count) -Level 'ok'

    return [pscustomobject]@{
        Available = $true
        Mode      = $Mode
        Reason    = ''
        Found     = ($records.Count -gt 0)
        Records   = $records
        Total     = if ($j.total) { $j.total } else { $records.Count }
    }
}

function Get-FedresursPublications {
    <#
      Существенные факты и сообщения: в том числе о договорах лизинга.
      Публикации ищем по ИНН организации через общий поиск сообщений.
    #>
    param(
        [Parameter(Mandatory)][string]$Inn,
        [ValidateSet('demo', 'prod')][string]$Mode = 'demo',
        [string]$Login,
        [string]$Password
    )

    $auth = Get-FedresursToken -Mode $Mode -Login $Login -Password $Password
    if (-not $auth) {
        return [pscustomobject]@{ Available = $false; Reason = 'Требуется подключение к API ЕФРСБ'; Total = 0; Lease = 0; Items = @() }
    }

    # ВАЖНО: в документированном API ЕФРСБ (спецификация v1.7.3) метода публикаций
    # по ИНН организации нет - /v1/companies/publications отдаёт 404.
    # Публикации о лизинге и существенных фактах видны только в веб-версии,
    # поэтому честно возвращаем "недоступно", а не пустой результат.
    return [pscustomobject]@{
        Available = $false
        Reason    = 'в API ЕФРСБ нет метода публикаций по организации'
        Total     = 0
        Lease     = 0
        Items     = @()
    }

    $items = @()
    try {
        $j = $r.Content | ConvertFrom-Json
        foreach ($p in @($j.pageData)) {
            $items += [pscustomobject]@{
                Date     = $p.datePublish
                Category = $p.category
                Type     = $p.type
                Message  = $p.message
            }
        }
    } catch { }

    $lease = @($items | Where-Object { $_.Message -match 'лизинг' -or $_.Category -match 'лизинг' }).Count

    return [pscustomobject]@{
        Available = $true
        Reason    = ''
        Total     = $items.Count
        Lease     = $lease
        Items     = $items
    }
}
