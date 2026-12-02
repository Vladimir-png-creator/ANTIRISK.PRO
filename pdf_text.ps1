<#
  pdf_text.ps1 - извлечение текста из PDF без сторонних библиотек.
  Нужен потому, что egrul.nalog.ru отдаёт выписку только в PDF, а там шрифты
  с подмножествами и кодами глифов вместо символов.

  Порядок работы:
    1) читаем файл как Latin1 (1 символ = 1 байт);
    2) находим все объекты "N 0 obj ... endobj";
    3) для каждой страницы берём /Contents и /Font << /F1 21 0 R ... >>;
    4) у каждого шрифта читаем /ToUnicode и собираем карту код->символ;
    5) идём по потоку содержимого: Tf меняет шрифт, Tm задаёт позицию,
       Tj/TJ выводят текст; строки "(...)" — это байты в двухбайтовой кодировке;
    6) сортируем по Y (сверху вниз), внутри строки по X (слева направо).

  Результат: массив строк, каждая подана как [pscustomobject] @{ Y; X; Text }.
#>

$script:PdfLatin1 = [Text.Encoding]::GetEncoding(28591)

function Expand-PdfStream {
    param([byte[]]$Data)
    if (-not $Data -or $Data.Length -lt 2) { return $null }
    $skip = if ($Data[0] -eq 0x78) { 2 } else { 0 }
    $raw = [byte[]]::new($Data.Length - $skip)
    [Array]::Copy($Data, $skip, $raw, 0, $raw.Length)
    $in = $null; $ds = $null; $out = $null
    try {
        $in = [IO.MemoryStream]::new($raw)
        $ds = [IO.Compression.DeflateStream]::new($in, [IO.Compression.CompressionMode]::Decompress)
        $out = [IO.MemoryStream]::new()
        $ds.CopyTo($out)
        return $out.ToArray()
    } catch {
        if ($out) { return $out.ToArray() } else { return $null }
    } finally {
        if ($ds) { $ds.Dispose() }
        if ($in) { $in.Dispose() }
        if ($out) { $out.Dispose() }
    }
}

function Get-PdfObjects {
    param([string]$Latin)
    $map = @{}
    foreach ($m in [regex]::Matches($Latin, '(?s)(\d+)\s+0\s+obj(.*?)endobj')) {
        $map[[int]$m.Groups[1].Value] = $m.Groups[2].Value
    }
    return $map
}

function Get-PdfStreamBytes {
    param([string]$Body)
    $m = [regex]::Match($Body, '(?s)stream\r?\n')
    if (-not $m.Success) { return $null }
    $start = $m.Index + $m.Length
    $end = $Body.IndexOf('endstream', $start)
    if ($end -lt 0) { return $null }
    $len = $end - $start
    if ($len -le 0) { return $null }
    $bytes = $script:PdfLatin1.GetBytes($Body.Substring($start, $len))
    return (Expand-PdfStream -Data $bytes)
}

function ConvertFrom-PdfCMap {
    param([string]$CMap)
    $map = @{}
    if (-not $CMap) { return $map }

    foreach ($blk in [regex]::Matches($CMap, '(?s)beginbfchar(.*?)endbfchar')) {
        foreach ($p in [regex]::Matches($blk.Groups[1].Value, '<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>')) {
            $src = [Convert]::ToInt32($p.Groups[1].Value, 16)
            $hex = $p.Groups[2].Value
            $sb = New-Object Text.StringBuilder
            for ($i = 0; $i + 4 -le $hex.Length; $i += 4) {
                [void]$sb.Append([char][Convert]::ToInt32($hex.Substring($i, 4), 16))
            }
            $map[$src] = $sb.ToString()
        }
    }

    foreach ($blk in [regex]::Matches($CMap, '(?s)beginbfrange(.*?)endbfrange')) {
        foreach ($p in [regex]::Matches($blk.Groups[1].Value,
                '<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>')) {
            $lo = [Convert]::ToInt32($p.Groups[1].Value, 16)
            $hi = [Convert]::ToInt32($p.Groups[2].Value, 16)
            $dst = [Convert]::ToInt32($p.Groups[3].Value, 16)
            if ($hi -lt $lo) { continue }
            if ($hi - $lo -gt 4096) { continue }
            for ($c = $lo; $c -le $hi; $c++) {
                $map[$c] = [string][char]([int]$dst + ($c - $lo))
            }
        }
    }
    return $map
}

function ConvertFrom-PdfLiteral {
    param([string]$Raw)
    # разэкранируем (...) - строку PDF
    $sb = New-Object Text.StringBuilder
    for ($i = 0; $i -lt $Raw.Length; $i++) {
        $ch = $Raw[$i]
        if ($ch -ne '\') { [void]$sb.Append($ch); continue }
        if ($i + 1 -ge $Raw.Length) { break }
        $i++
        $n = $Raw[$i]
        switch -CaseSensitive ($n) {
            'n' { [void]$sb.Append([char]10) }
            'r' { [void]$sb.Append([char]13) }
            't' { [void]$sb.Append([char]9) }
            'b' { [void]$sb.Append([char]8) }
            'f' { [void]$sb.Append([char]12) }
            '(' { [void]$sb.Append('(') }
            ')' { [void]$sb.Append(')') }
            '\' { [void]$sb.Append('\') }
            default {
                if ($n -match '[0-7]') {
                    $oct = [string]$n
                    $k = 0
                    while ($k -lt 2 -and $i + 1 -lt $Raw.Length -and $Raw[$i + 1] -match '[0-7]') {
                        $i++; $oct += $Raw[$i]; $k++
                    }
                    [void]$sb.Append([char][Convert]::ToInt32($oct, 8))
                } else {
                    [void]$sb.Append($n)
                }
            }
        }
    }
    return $sb.ToString()
}

function ConvertFrom-PdfGlyphString {
    param(
        [string]$Raw,       # строка байт (каждый символ = байт)
        [hashtable]$CMap    # код -> символ
    )
    $sb = New-Object Text.StringBuilder
    for ($i = 0; $i + 1 -lt $Raw.Length; $i += 2) {
        $code = ([int]$Raw[$i] -shl 8) -bor [int]$Raw[$i + 1]
        if ($CMap.ContainsKey($code)) {
            [void]$sb.Append($CMap[$code])
        } elseif ($CMap.ContainsKey([int]$Raw[$i])) {
            [void]$sb.Append($CMap[[int]$Raw[$i]])
            $i--
        }
    }
    return $sb.ToString()
}

function Get-PdfTextLines {
    param([Parameter(Mandatory)][string]$Path)

    $bytes = [IO.File]::ReadAllBytes($Path)
    $latin = $script:PdfLatin1.GetString($bytes)
    $objs = Get-PdfObjects -Latin $latin

    # карты шрифтов
    $cmapCache = @{}
    $fontToCmap = @{}
    foreach ($num in $objs.Keys) {
        $body = $objs[$num]
        if ($body -notmatch '/Type\s*/Font') { continue }
        $tu = [regex]::Match($body, '/ToUnicode\s+(\d+)\s+0\s+R')
        if (-not $tu.Success) { continue }
        $tuNum = [int]$tu.Groups[1].Value
        if (-not $cmapCache.ContainsKey($tuNum)) {
            $raw = $null
            if ($objs.ContainsKey($tuNum)) { $raw = Get-PdfStreamBytes -Body $objs[$tuNum] }
            $cmapCache[$tuNum] = ConvertFrom-PdfCMap -CMap ($script:PdfLatin1.GetString($raw))
        }
        $fontToCmap[$num] = $cmapCache[$tuNum]
    }

    # страницы в порядке следования в файле
    $lines = New-Object System.Collections.Generic.List[object]
    $pageNums = @()
    foreach ($num in $objs.Keys) {
        if ($objs[$num] -match '/Type\s*/Page[^s]') { $pageNums += $num }
    }
    $pageNums = $pageNums | Sort-Object

    $tokPattern = '(?<font>/(?<fname>[A-Za-z0-9]+)\s+[-\d.]+\s+Tf)' +
                  '|(?<tm>[-\d.]+\s+[-\d.]+\s+[-\d.]+\s+[-\d.]+\s+(?<tx>[-\d.]+)\s+(?<ty>[-\d.]+)\s+Tm)' +
                  '|(?<lit>\((?:\\.|[^()\\])*\)\s*Tj)' +
                  '|(?<hex><[0-9A-Fa-f\s]+>\s*Tj)' +
                  '|(?<arr>\[[^\]]*\]\s*TJ)'

    foreach ($pageNum in $pageNums) {
        $pbody = $objs[$pageNum]

        # карта имён шрифтов страницы: F1 -> номер объекта
        $names = @{}
        $fnt = [regex]::Match($pbody, '(?s)/Font\s*<<(.*?)>>')
        if ($fnt.Success) {
            foreach ($p in [regex]::Matches($fnt.Groups[1].Value, '/([A-Za-z0-9]+)\s+(\d+)\s+0\s+R')) {
                $names[$p.Groups[1].Value] = [int]$p.Groups[2].Value
            }
        }

        # содержимое: может быть один объект или массив
        $content = [byte[]]@()
        $cont = [regex]::Match($pbody, '/Contents\s+(\d+)\s+0\s+R')
        if ($cont.Success) {
            $cbody = $objs[[int]$cont.Groups[1].Value]
            $arr = [regex]::Match($cbody, '^\s*\[(.*?)\]')
            if ($arr.Success) {
                foreach ($a in [regex]::Matches($arr.Groups[1].Value, '(\d+)\s+0\s+R')) {
                    $part = Get-PdfStreamBytes -Body $objs[[int]$a.Groups[1].Value]
                    if ($part) { $content += $part }
                }
            } else {
                $content = Get-PdfStreamBytes -Body $cbody
            }
        }
        if (-not $content) { continue }

        $text = $script:PdfLatin1.GetString($content)
        $curMap = @{}
        $x = 0.0; $y = 0.0

        foreach ($m in [regex]::Matches($text, $tokPattern)) {
            if ($m.Groups['font'].Success) {
                # ВАЖНО: в .NET именованные группы нумеруются ПОСЛЕ безымянных,
                # поэтому Groups[2] здесь - вся группа целиком. Берём по имени.
                $fname = $m.Groups['fname'].Value
                if ($names.ContainsKey($fname) -and $fontToCmap.ContainsKey($names[$fname])) {
                    $curMap = $fontToCmap[$names[$fname]]
                } else {
                    $curMap = @{}
                }
            } elseif ($m.Groups['tm'].Success) {
                $x = [double]::Parse($m.Groups['tx'].Value, [Globalization.CultureInfo]::InvariantCulture)
                $y = [double]::Parse($m.Groups['ty'].Value, [Globalization.CultureInfo]::InvariantCulture)
            } elseif ($m.Groups['lit'].Success) {
                $raw = $m.Groups['lit'].Value -replace '\)\s*Tj\s*$', ''
                $raw = $raw.Substring(1)
                $raw = ConvertFrom-PdfLiteral -Raw $raw
                $txt = ConvertFrom-PdfGlyphString -Raw $raw -CMap $curMap
                if ($txt.Trim()) {
                    $lines.Add([pscustomobject]@{ Page = $pageNum; Y = $y; X = $x; Text = $txt })
                }
            } elseif ($m.Groups['hex'].Success) {
                $h = $m.Groups['hex'].Value -replace '[<>\s]', '' -replace 'Tj', ''
                $sb = New-Object Text.StringBuilder
                for ($i = 0; $i + 1 -lt $h.Length; $i += 2) {
                    $code = [Convert]::ToInt32($h.Substring($i, 2), 16)
                    if ($curMap.ContainsKey($code)) { [void]$sb.Append($curMap[$code]) }
                }
                if ($sb.Length) {
                    $lines.Add([pscustomobject]@{ Page = $pageNum; Y = $y; X = $x; Text = $sb.ToString() })
                }
            } elseif ($m.Groups['arr'].Success) {
                $sb = New-Object Text.StringBuilder
                foreach ($p in [regex]::Matches($m.Groups['arr'].Value, '\((?:\\.|[^()\\])*\)')) {
                    $raw = ConvertFrom-PdfLiteral -Raw $p.Value.Substring(1, $p.Value.Length - 2)
                    [void]$sb.Append((ConvertFrom-PdfGlyphString -Raw $raw -CMap $curMap))
                }
                if ($sb.Length) {
                    $lines.Add([pscustomobject]@{ Page = $pageNum; Y = $y; X = $x; Text = $sb.ToString() })
                }
            }
        }
    }

    return $lines
}

function Get-PdfText {
    param([Parameter(Mandatory)][string]$Path)
    $lines = Get-PdfTextLines -Path $Path
    if (-not $lines -or $lines.Count -eq 0) { return '' }

    $sb = New-Object Text.StringBuilder
    $prevY = $null
    foreach ($l in ($lines | Sort-Object Page,
            @{ Expression = { [math]::Round($_.Y, 0) }; Descending = $true },
            @{ Expression = 'X'; Descending = $false })) {
        $y = [math]::Round($l.Y, 0)
        if ($null -ne $prevY) {
            if ($y -ne $prevY) { [void]$sb.AppendLine() } else { [void]$sb.Append(' ') }
        }
        [void]$sb.Append($l.Text)
        $prevY = $y
    }
    return $sb.ToString()
}

<#
  Get-PdfTableRows - собирает из координат таблицу выписки ЕГРЮЛ.
  В выписке три колонки: номер (X ~ 60-85), наименование показателя (X ~ 90-300),
  значение (X ~ 320-560). Собираем строки по Y, раскладывая фрагменты по колонкам.
  Это надёжнее плоского текста: подписи и значения не перемешиваются.
#>
function Get-PdfTableRows {
    param(
        [Parameter(Mandatory)][string]$Path,
        [double[]]$Bounds = @(88, 315)   # левые границы 2-й и 3-й колонок
    )
    $lines = Get-PdfTextLines -Path $Path
    if (-not $lines -or $lines.Count -eq 0) { return @() }

    # выбрасываем колонтитулы вида "Выписка из ЕГРЮЛ ... Страница 2 из 10" -
    # иначе они попадают в значение показателя
    $lines = $lines | Where-Object {
        $_.Text -notmatch '^Выписка из ЕГРЮЛ' -and
        $_.Text -notmatch '^\d{2}\.\d{2}\.\d{4} \d{2}:\d{2} ОГРН' -and
        $_.Text -notmatch '^Страница \d+ из'
    }

    $rows = @()
    foreach ($grp in ($lines | Group-Object -Property { "$($_.Page)|$([math]::Round($_.Y,0))" })) {
        $items = $grp.Group | Sort-Object X
        $num = ''; $label = ''; $value = ''
        foreach ($it in $items) {
            $t = $it.Text.Trim()
            if (-not $t) { continue }
            # в колонке номера иногда стоит длинный заголовок раздела -
            # тогда это не номер, а часть наименования
            $inNumCol = $it.X -lt $Bounds[0]
            if ($inNumCol -and $t -match '^\d+$') {
                $num = if ($num) { "$num $t" } else { $t }
            } elseif ($inNumCol) {
                $label = if ($label) { "$label $t" } else { $t }
            } elseif ($it.X -lt $Bounds[1]) {
                $label = if ($label) { "$label $t" } else { $t }
            } else {
                $value = if ($value) { "$value $t" } else { $t }
            }
        }
        $page = [int]($grp.Name -split '\|')[0]
        $y = [double]($grp.Name -split '\|')[1]
        $rows += [pscustomobject]@{ Page = $page; Y = $y; Num = $num; Label = $label; Value = $value }
    }

    return ($rows | Sort-Object Page, @{ Expression = 'Y'; Descending = $true })
}
