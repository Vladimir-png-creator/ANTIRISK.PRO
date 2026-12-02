<#
  launcher.ps1 - веб-форма АНТИРИСК PRO: стартовая страница с поиском и отчёт.

  Почему TcpListener, а не HttpListener: на Windows без прав администратора
  HttpListener требует регистрации urlacl, а TcpListener на 127.0.0.1 работает
  из-под обычного пользователя.

  Маршруты:
    GET  /                - стартовая страница (поиск + расширенный поиск)
    GET/POST /check       - запуск проверки, редирект на /report?id=...
    GET  /report?id=<id>  - HTML-отчёт из памяти
    GET  /pdf?id=<id>     - PDF-отчёт (если есть браузер)
    GET  /logo.svg        - логотип
    GET  /favicon.ico     - заглушка
    GET  /exit            - остановка сервера
#>

[CmdletBinding()]
param(
    [int]$Port = 0,
    [int]$PortFrom = 8801,
    [int]$PortTo = 8820,
    [switch]$NoBrowser,
    [ValidateSet('demo', 'prod', 'off')][string]$FedresursMode = 'demo',
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. (Join-Path $root 'engine.ps1')
. (Join-Path $root 'report.ps1')
. (Join-Path $root 'pdf.ps1')

if (-not $OutDir) { $OutDir = Join-Path $root 'out' }
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

$script:Reports = @{}
$script:Counter = 0

# ─────────────────────────── запуск сервера ───────────────────────────

function Start-Listener {
    param([int]$From, [int]$To, [int]$Exact)

    if ($Exact -gt 0) {
        $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Exact)
        $l.Start()
        return $l
    }
    for ($p = $From; $p -le $To; $p++) {
        try {
            $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $p)
            $l.Start()
            return $l
        } catch { continue }
    }
    throw "Не удалось занять ни один порт в диапазоне $From-$To"
}

$listener = Start-Listener -From $PortFrom -To $PortTo -Exact $Port
$actualPort = $listener.LocalEndpoint.Port
$baseUrl = "http://127.0.0.1:$actualPort/"

Write-Host ''
Write-Host '  АНТИРИСК PRO - веб-форма запущена' -ForegroundColor Cyan
Write-Host "  Адрес: $baseUrl" -ForegroundColor White
Write-Host '  Для остановки закройте это окно или нажмите Ctrl+C' -ForegroundColor Gray
Write-Host ''

if (-not $NoBrowser) {
    try { Start-Process $baseUrl | Out-Null } catch { Write-Host "  Откройте адрес вручную: $baseUrl" -ForegroundColor Yellow }
}

# ─────────────────────────── стартовая страница ───────────────────────────

function Get-StartPageHtml {
    return @'
<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>АНТИРИСК PRO — проверка юридических лиц и ИП</title>
<style>
:root{
  --navy-700:#1B3A5C; --navy-600:#2E5C8A; --blue-600:#256E9F; --blue-500:#2E7FB8;
  --ink:#16202B; --muted:#5B6B7C; --line:#E1E7EE;
  --font:"Segoe UI Variable Text","Segoe UI",Tahoma,"Helvetica Neue",sans-serif;
}
*{box-sizing:border-box}
html,body{height:100%}
body{margin:0;font-family:var(--font);color:var(--ink);background:#0d2c46;display:flex;flex-direction:column;min-height:100vh;-webkit-font-smoothing:antialiased}
.topbar{position:relative;z-index:5;display:flex;align-items:center;justify-content:space-between;gap:24px;padding:16px 32px;
  background:linear-gradient(180deg,#FAFBFC 0%,#F1F4F7 100%);border-bottom:1px solid rgba(20,55,90,.10);box-shadow:0 1px 0 rgba(255,255,255,.9) inset}
.brand{display:flex;align-items:center;gap:14px}
.shield-tile{width:52px;height:52px;border-radius:12px;background:#EEF2F6;display:grid;place-items:center;box-shadow:0 1px 2px rgba(20,55,90,.14),0 0 0 1px rgba(20,55,90,.06)}
.shield-tile svg{width:32px;height:32px;display:block}
.brand-line{display:flex;align-items:baseline;gap:10px;line-height:1}
.brand-name{font-size:27px;font-weight:800;letter-spacing:.2px;color:var(--navy-700)}
.brand-pro{font-size:27px;font-weight:800;letter-spacing:.2px;color:var(--blue-500)}
.brand-sub{font-size:10.5px;font-weight:700;letter-spacing:2.2px;color:var(--navy-600);margin-top:6px;text-transform:uppercase}
.topbar-right{display:flex;align-items:center;gap:10px}
.chip{font-size:12px;font-weight:600;padding:7px 12px;border-radius:999px;background:#fff;color:var(--navy-600);border:1px solid rgba(46,92,138,.22);white-space:nowrap}
.chip.dot::before{content:"";display:inline-block;width:6px;height:6px;border-radius:50%;background:#3FA0D4;margin-right:7px;vertical-align:1px}

.hero{position:relative;flex:1;display:grid;place-items:center;padding:56px 24px 96px;overflow:hidden;
  background:radial-gradient(1100px 640px at 18% -10%, rgba(105,196,232,.55) 0%, rgba(105,196,232,0) 62%),
             radial-gradient(900px 560px at 88% 8%, rgba(88,176,220,.42) 0%, rgba(88,176,220,0) 60%),
             radial-gradient(1200px 700px at 60% 118%, rgba(9,41,68,.72) 0%, rgba(9,41,68,0) 66%),
             linear-gradient(172deg,#4CABDA 0%, #3E9CD2 20%, #2E82BC 46%, #1F6396 72%, #14527E 100%)}
.hero::before{content:"";position:absolute;inset:0;pointer-events:none;
  background-image:linear-gradient(rgba(255,255,255,.055) 1px,transparent 1px),linear-gradient(90deg,rgba(255,255,255,.055) 1px,transparent 1px);
  background-size:64px 64px;
  -webkit-mask-image:radial-gradient(900px 620px at 50% 42%, #000 0%, transparent 78%);
  mask-image:radial-gradient(900px 620px at 50% 42%, #000 0%, transparent 78%);}
.hero::after{content:"";position:absolute;width:820px;height:820px;right:-180px;bottom:-360px;opacity:.07;pointer-events:none;
  background:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='white' stroke-width='0.7'><path d='M12 2.6 20.4 5.8v6.1c0 5-3.5 8.5-8.4 9.9-4.9-1.4-8.4-4.9-8.4-9.9V5.8L12 2.6Z'/><path d='m8.3 12.1 2.6 2.6 4.9-5.1'/></svg>") center/contain no-repeat}
.inner{position:relative;z-index:2;width:100%;max-width:1080px;text-align:center}
.eyebrow{margin:0 0 14px;font-size:12px;font-weight:700;letter-spacing:3.2px;text-transform:uppercase;color:rgba(255,255,255,.82)}
h1{margin:0 0 34px;font-size:38px;line-height:1.18;font-weight:700;letter-spacing:-.4px;color:#fff;text-shadow:0 2px 18px rgba(6,28,48,.28)}
.searchrow{display:flex;align-items:stretch;gap:12px;margin:0 auto;max-width:900px}
.searchbox{flex:1;display:flex;align-items:center;background:#fff;border-radius:14px;
  box-shadow:0 24px 60px -20px rgba(8,32,58,.55),0 2px 6px rgba(8,32,58,.18);padding:6px 6px 6px 18px;min-width:0;transition:box-shadow .22s ease,transform .22s ease}
.searchbox:focus-within{box-shadow:0 0 0 3px rgba(255,255,255,.55),0 24px 60px -20px rgba(8,32,58,.55);transform:translateY(-1px)}
.searchbox .lens{width:21px;height:21px;flex:none;color:#8C9BAB;margin-right:12px}
#q{flex:1;min-width:0;border:0;outline:0;background:transparent;font-family:var(--font);font-size:16px;color:var(--ink);padding:14px 8px 14px 0}
#q::placeholder{color:#8C9BAB;font-size:15.5px}
.btn{font-family:var(--font);font-size:15px;font-weight:700;letter-spacing:.3px;border-radius:10px;cursor:pointer;white-space:nowrap;
  transition:transform .18s ease,background .18s ease,box-shadow .18s ease,border-color .18s ease;border:1px solid transparent}
.btn:active{transform:translateY(1px)}
.btn-primary{padding:0 34px;background:#1E2733;color:#fff;box-shadow:0 8px 20px -8px rgba(16,24,34,.55)}
.btn-primary:hover{background:#111925}
.btn-ghost{padding:0 26px;background:rgba(255,255,255,.06);color:#fff;border:1.5px solid rgba(255,255,255,.62)}
.btn-ghost:hover{background:rgba(255,255,255,.16);border-color:#fff}
.btn-ghost[aria-expanded="true"]{background:#fff;color:var(--navy-700);border-color:#fff}
.under{margin:22px auto 0;max-width:900px;display:flex;align-items:center;justify-content:center;flex-wrap:wrap;gap:8px 10px;color:rgba(255,255,255,.9);font-size:13.5px}
.under .label{opacity:.72;margin-right:2px}
.example{background:rgba(255,255,255,.14);border:1px solid rgba(255,255,255,.22);border-radius:999px;padding:5px 12px;font-size:13px;font-weight:600;color:#fff;cursor:pointer;transition:background .16s ease,border-color .16s ease}
.example:hover{background:rgba(255,255,255,.26);border-color:rgba(255,255,255,.5)}
.modes{margin-top:30px;display:flex;justify-content:center;gap:26px;flex-wrap:wrap;font-size:13px;color:rgba(255,255,255,.78)}
.mode-item{display:flex;align-items:center;gap:7px}
.mode-item svg{width:15px;height:15px;opacity:.85}
.hint{margin:14px auto 0;max-width:900px;font-size:13.5px;font-weight:600;color:#FFE3B0;height:0;opacity:0;transition:opacity .2s ease}
.hint.show{height:auto;opacity:1}

.panel{position:relative;z-index:3;max-width:900px;margin:26px auto 0;text-align:left;background:#fff;border-radius:16px;
  box-shadow:0 30px 70px -24px rgba(8,32,58,.55);overflow:hidden;display:none}
.panel.open{display:block;animation:pop .26s cubic-bezier(.2,.8,.3,1) both}
@keyframes pop{from{opacity:0;transform:translateY(-10px) scale(.99)}to{opacity:1;transform:none}}
.panel-head{display:flex;align-items:center;justify-content:space-between;padding:18px 24px;border-bottom:1px solid var(--line);background:linear-gradient(180deg,#FBFCFD,#F5F7FA)}
.panel-head h2{margin:0;font-size:15px;font-weight:700;color:var(--navy-700)}
.panel-head .sub{font-size:12.5px;color:var(--muted);font-weight:500;margin-top:3px}
.close{border:0;background:#EEF2F6;color:#5B6B7C;width:32px;height:32px;border-radius:9px;cursor:pointer;font-size:17px;display:grid;place-items:center}
.close:hover{background:#E1E7EE;color:var(--navy-700)}
.panel-body{padding:22px 24px 8px;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:16px 18px}
.field{display:flex;flex-direction:column;gap:7px}
.field label{font-size:11.5px;font-weight:700;letter-spacing:.6px;text-transform:uppercase;color:#7A8A99}
.field input,.field select{font-family:var(--font);font-size:14px;color:var(--ink);padding:11px 13px;border:1px solid var(--line);border-radius:9px;background:#FBFCFD;outline:0;width:100%;transition:border-color .16s,box-shadow .16s,background .16s}
.field input:focus,.field select:focus{border-color:var(--blue-500);background:#fff;box-shadow:0 0 0 3px rgba(46,127,184,.14)}
.field input::placeholder{color:#AAB7C3}
.segmented{display:flex;border:1px solid var(--line);border-radius:9px;overflow:hidden;background:#FBFCFD}
.segmented button{flex:1;border:0;background:transparent;cursor:pointer;font-family:var(--font);font-size:13.5px;font-weight:600;color:#5B6B7C;padding:11px 8px;transition:background .16s,color .16s}
.segmented button+button{border-left:1px solid var(--line)}
.segmented button[aria-pressed="true"]{background:var(--navy-700);color:#fff}
.panel-foot{display:flex;align-items:center;justify-content:space-between;gap:14px;flex-wrap:wrap;padding:16px 24px;margin-top:14px;border-top:1px solid var(--line);background:#FBFCFD}
.panel-foot .note{font-size:12.5px;color:var(--muted)}
.btn-sm{padding:10px 20px;font-size:14px;border-radius:9px}
.btn-navy{background:var(--navy-700);color:#fff}
.btn-navy:hover{background:#14375A}
.btn-line{background:#fff;color:var(--navy-600);border:1px solid rgba(46,92,138,.32)}
.btn-line:hover{border-color:var(--navy-600);background:#F3F7FB}

.foot{position:relative;z-index:2;padding:16px 32px;display:flex;align-items:center;justify-content:space-between;gap:16px;flex-wrap:wrap;
  font-size:12px;color:rgba(255,255,255,.6);background:rgba(9,32,53,.42);border-top:1px solid rgba(255,255,255,.10)}
.foot .sources{display:flex;gap:14px;flex-wrap:wrap}
.foot b{color:rgba(255,255,255,.82);font-weight:600}

/* прогресс */
.overlay{position:fixed;inset:0;background:rgba(9,32,53,.72);backdrop-filter:blur(3px);display:none;place-items:center;z-index:50}
.overlay.show{display:grid}
.spinner{width:46px;height:46px;border-radius:50%;border:3px solid rgba(255,255,255,.22);border-top-color:#fff;animation:spin 1s linear infinite;margin:0 auto 18px}
@keyframes spin{to{transform:rotate(360deg)}}
.progress{background:#fff;border-radius:16px;padding:30px 40px;text-align:center;max-width:420px;box-shadow:0 30px 70px -20px rgba(0,0,0,.5)}
.progress h3{margin:0 0 8px;font-size:17px;color:var(--navy-700)}
.progress p{margin:0;font-size:13px;color:var(--muted);line-height:1.5}

.rise{opacity:0;transform:translateY(14px);animation:rise .6s cubic-bezier(.2,.75,.3,1) forwards}
@keyframes rise{to{opacity:1;transform:none}}
.d1{animation-delay:.05s}.d2{animation-delay:.14s}.d3{animation-delay:.23s}.d4{animation-delay:.32s}
@media (max-width:860px){.searchrow{flex-direction:column}.btn-primary{padding:16px 28px}.btn-ghost{padding:14px 20px}.panel-body{grid-template-columns:1fr 1fr}h1{font-size:29px}.topbar{padding:14px 18px}.topbar-right{display:none}}
@media (max-width:560px){.panel-body{grid-template-columns:1fr}.brand-name,.brand-pro{font-size:22px}}
</style>
</head>
<body>

<header class="topbar">
  <div class="brand">
    <div class="shield-tile">
      <svg viewBox="0 0 24 24" aria-hidden="true">
        <defs><linearGradient id="sh" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2E5C8A"/><stop offset="1" stop-color="#1B3A5C"/></linearGradient></defs>
        <path d="M12 1.9 21 5.3v6.5c0 5.4-3.8 9.1-9 10.5-5.2-1.4-9-5.1-9-10.5V5.3L12 1.9Z" fill="url(#sh)"/>
        <path d="m7.8 12 2.9 2.9 5.5-5.7" fill="none" stroke="#fff" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"/>
      </svg>
    </div>
    <div>
      <div class="brand-line"><span class="brand-name">АНТИРИСК</span><span class="brand-pro">PRO</span></div>
      <div class="brand-sub">Сервис проверки контрагента</div>
    </div>
  </div>
  <div class="topbar-right">
    <span class="chip dot">Юридические лица · ИП</span>
    <span class="chip">v 4.3</span>
  </div>
</header>

<main class="hero">
  <div class="inner">
    <p class="eyebrow rise d1">Проверка контрагента</p>
    <h1 class="rise d2">Анализ юрлица или ИП<br>по ключевым параметрам</h1>

    <form method="get" action="/check" id="searchForm" class="rise d3">
      <div class="searchrow">
        <div class="searchbox">
          <svg class="lens" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true">
            <circle cx="11" cy="11" r="7"/><path d="m16.5 16.5 4.2 4.2"/>
          </svg>
          <input id="q" name="q" type="text" autocomplete="off" spellcheck="false" placeholder="Введите ОГРН, ИНН, ОКПО, название, ФИО или ОКВЭД">
          <button class="btn btn-primary" type="submit" id="go">Поиск</button>
        </div>
        <button class="btn btn-ghost" type="button" id="adv" aria-expanded="false">Расширенный поиск</button>
      </div>
    </form>

    <div class="hint" id="hint">Введите ИНН, ОГРН или название компании — не менее 3 символов.</div>

    <div class="under rise d4">
      <span class="label">Например:</span>
      <button class="example" type="button">3665824691</button>
      <button class="example" type="button">ООО Камышинка</button>
      <button class="example" type="button">10.39.1</button>
    </div>

    <div class="modes rise d4">
      <span class="mode-item">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 20V9l8-5 8 5v11"/><path d="M9 20v-6h6v6"/></svg>
        Реквизиты из ЕГРЮЛ / ЕГРИП
      </span>
      <span class="mode-item">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 3v18M3 12h18"/></svg>
        Бухотчётность, налоги, суды
      </span>
      <span class="mode-item">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="6" cy="6" r="2.4"/><circle cx="18" cy="18" r="2.4"/><path d="M8 8l8 8"/></svg>
        Связи и лизинг
      </span>
    </div>

    <div class="panel" id="panel">
      <div class="panel-head">
        <div>
          <h2>Расширенный поиск</h2>
          <div class="sub">Ищем не по одному идентификатору, а по совокупности признаков</div>
        </div>
        <button class="close" type="button" id="closePanel" aria-label="Закрыть">✕</button>
      </div>

      <div class="panel-body">
        <div class="field">
          <label>Тип контрагента</label>
          <div class="segmented" id="kindSeg" role="group">
            <button type="button" data-kind="Любой" aria-pressed="true">Все</button>
            <button type="button" data-kind="ЮЛ" aria-pressed="false">ЮЛ</button>
            <button type="button" data-kind="ИП" aria-pressed="false">ИП</button>
          </div>
        </div>
        <div class="field">
          <label>Регион</label>
          <select id="region">
            <option>Любой регион</option>
            <option>г. Москва</option>
            <option>г. Санкт-Петербург</option>
            <option>Воронежская область</option>
            <option>Московская область</option>
            <option>Свердловская область</option>
            <option>Татарстан</option>
          </select>
        </div>
        <div class="field">
          <label>ОКВЭД</label>
          <input type="text" id="okved" placeholder="Например, 10.39.1">
        </div>
        <div class="field">
          <label>ОКПО</label>
          <input type="text" id="okpo" placeholder="ОКПО организации">
        </div>
        <div class="field">
          <label>Название</label>
          <input type="text" id="name" placeholder="Часть названия">
        </div>
        <div class="field">
          <label>ИНН</label>
          <input type="text" id="inn" placeholder="10 или 12 цифр">
        </div>
      </div>

      <div class="panel-foot">
        <div class="note">Заполните любое поле — остальные можно не трогать</div>
        <div class="actions">
          <button class="btn btn-sm btn-line" type="button" id="reset">Сбросить</button>
          <button class="btn btn-sm btn-navy" type="button" id="apply">Применить и найти</button>
        </div>
      </div>
    </div>

  </div>
</main>

<footer class="foot">
  <div class="sources">
    <span>Источники: <b>ЕГРЮЛ / ЕГРИП</b></span>
    <span><b>ФНС</b></span>
    <span><b>ГИР БО</b></span>
    <span><b>ФССП</b></span>
    <span><b>ЕФРСБ</b></span>
    <span><b>Росфинмониторинг</b></span>
  </div>
  <div>Локальная проверка · данные не покидают ваш компьютер</div>
</footer>

<div class="overlay" id="overlay">
  <div class="progress">
    <div class="spinner"></div>
    <h3>Проверяем контрагента</h3>
    <p>Опрашиваем ЕГРЮЛ, ФНС, ГИР БО и реестры.<br>Обычно это занимает 15–40 секунд.</p>
  </div>
</div>

<script>
(function(){
  var q = document.getElementById('q');
  var hint = document.getElementById('hint');
  var panel = document.getElementById('panel');
  var adv = document.getElementById('adv');
  var form = document.getElementById('searchForm');
  var overlay = document.getElementById('overlay');
  var kind = 'Любой';

  adv.addEventListener('click', function(){
    var open = panel.classList.toggle('open');
    adv.setAttribute('aria-expanded', open ? 'true' : 'false');
  });
  document.getElementById('closePanel').addEventListener('click', function(){
    panel.classList.remove('open'); adv.setAttribute('aria-expanded','false');
  });

  document.querySelectorAll('#kindSeg button').forEach(function(b){
    b.addEventListener('click', function(){
      document.querySelectorAll('#kindSeg button').forEach(function(x){ x.setAttribute('aria-pressed','false'); });
      b.setAttribute('aria-pressed','true');
      kind = b.getAttribute('data-kind');
    });
  });

  document.getElementById('reset').addEventListener('click', function(){
    ['okved','okpo','name','inn'].forEach(function(id){ document.getElementById(id).value = ''; });
    document.getElementById('region').selectedIndex = 0;
    document.querySelectorAll('#kindSeg button').forEach(function(b,i){ b.setAttribute('aria-pressed', i===0?'true':'false'); });
    kind = 'Любой';
  });

  function buildQuery(){
    var inn = document.getElementById('inn').value.trim();
    var okpo = document.getElementById('okpo').value.trim();
    var okved = document.getElementById('okved').value.trim();
    var name = document.getElementById('name').value.trim();
    // приоритет: ИНН -> ОКПО -> ОКВЭД -> название
    return inn || okpo || okved || name;
  }

  document.getElementById('apply').addEventListener('click', function(){
    var v = buildQuery();
    if (v.length < 3) { hint.textContent = 'Заполните хотя бы одно поле расширенного поиска.'; hint.classList.add('show'); return; }
    q.value = v;
    form.submit();
  });

  form.addEventListener('submit', function(e){
    var v = q.value.trim();
    if (v.length < 3) {
      e.preventDefault();
      hint.textContent = 'Введите ИНН, ОГРН или название компании — не менее 3 символов.';
      hint.classList.add('show');
      q.focus();
      return;
    }
    overlay.classList.add('show');
  });

  q.addEventListener('input', function(){ if (q.value.trim().length >= 3) hint.classList.remove('show'); });

  document.querySelectorAll('.example').forEach(function(ex){
    ex.addEventListener('click', function(){
      q.value = ex.textContent.trim();
      q.focus();
      hint.classList.remove('show');
    });
  });
})();
</script>
</body>
</html>
'@
}

# ─────────────────────────── разбор запроса ───────────────────────────

function Read-HttpRequest {
    param([Net.Sockets.TcpClient]$Client)

    $stream = $Client.GetStream()
    $stream.ReadTimeout = 15000
    $buffer = New-Object byte[] 8192
    $sb = New-Object Text.StringBuilder

    while ($true) {
        $read = $stream.Read($buffer, 0, $buffer.Length)
        if ($read -le 0) { break }
        [void]$sb.Append([Text.Encoding]::UTF8.GetString($buffer, 0, $read))
        if ($sb.ToString() -match '\r\n\r\n') { break }
        if ($sb.Length -gt 65536) { break }
    }

    $raw = $sb.ToString()
    if (-not $raw) { return $null }

    $headerEnd = $raw.IndexOf("`r`n`r`n")
    $head = if ($headerEnd -ge 0) { $raw.Substring(0, $headerEnd) } else { $raw }
    $lines = $head -split "`r`n"
    if ($lines.Count -eq 0) { return $null }

    $requestLine = $lines[0]
    if ($requestLine -notmatch '^(GET|POST|HEAD)\s+(\S+)\s+HTTP') { return $null }
    $method = $Matches[1]
    $target = $Matches[2]

    $headers = @{}
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^([^:]+):\s*(.*)$') { $headers[$Matches[1].Trim().ToLower()] = $Matches[2].Trim() }
    }

    # тело
    $body = ''
    if ($headers.ContainsKey('content-length')) {
        $need = [int]$headers['content-length']
        $body = if ($headerEnd -ge 0) { $raw.Substring($headerEnd + 4) } else { '' }
        while ($body.Length -lt $need) {
            $read = $stream.Read($buffer, 0, $buffer.Length)
            if ($read -le 0) { break }
            $body += [Text.Encoding]::UTF8.GetString($buffer, 0, $read)
        }
    }

    # query string
    $path = $target
    $query = ''
    $qi = $target.IndexOf('?')
    if ($qi -ge 0) {
        $path = $target.Substring(0, $qi)
        $query = $target.Substring($qi + 1)
    }

    $params = @{}
    if ($query) {
        foreach ($pair in $query -split '&') {
            if (-not $pair) { continue }
            # ВАЖНО: -split '=', 2 в PowerShell понимает второй аргумент как
            # RegexOptions, а не как "максимум частей". Режем вручную.
            $eq = $pair.IndexOf('=')
            if ($eq -ge 0) {
                $k = [Uri]::UnescapeDataString($pair.Substring(0, $eq))
                # плюс в query string значит пробел; -replace выносим в
                # переменную, иначе PowerShell съедает запятую как лишний аргумент
                $rawVal = $pair.Substring($eq + 1)
                $rawVal = $rawVal -replace '\+', ' '
                $v = [Uri]::UnescapeDataString($rawVal)
            } else {
                $k = [Uri]::UnescapeDataString($pair)
                $v = ''
            }
            $params[$k] = $v
        }
    }

    return [pscustomobject]@{
        Method  = $method
        Path    = $path
        Query   = $params
        Headers = $headers
        Body    = $body
    }
}

function Send-Response {
    param(
        [Net.Sockets.TcpClient]$Client,
        [int]$Status = 200,
        [string]$ContentType = 'text/html; charset=utf-8',
        [byte[]]$Body = @(),
        [hashtable]$ExtraHeaders
    )

    $statusText = switch ($Status) {
        200 { 'OK' }
        302 { 'Found' }
        303 { 'See Other' }
        400 { 'Bad Request' }
        404 { 'Not Found' }
        500 { 'Internal Server Error' }
        default { 'OK' }
    }

    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("HTTP/1.1 $Status $statusText`r`n")
    [void]$sb.Append("Content-Type: $ContentType`r`n")
    [void]$sb.Append("Content-Length: $($Body.Length)`r`n")
    [void]$sb.Append("Cache-Control: no-store`r`n")
    [void]$sb.Append("Connection: close`r`n")
    if ($ExtraHeaders) {
        foreach ($k in $ExtraHeaders.Keys) { [void]$sb.Append("$k`: $($ExtraHeaders[$k])`r`n") }
    }
    [void]$sb.Append("`r`n")

    $headBytes = [Text.Encoding]::ASCII.GetBytes($sb.ToString())
    $stream = $Client.GetStream()
    $stream.Write($headBytes, 0, $headBytes.Length)
    if ($Body.Length -gt 0) { $stream.Write($Body, 0, $Body.Length) }
    $stream.Flush()
}

function Send-Html {
    param([Net.Sockets.TcpClient]$Client, [string]$Html, [int]$Status = 200)
    Send-Response -Client $Client -Status $Status -ContentType 'text/html; charset=utf-8' `
        -Body (ConvertTo-Utf8Bytes $Html)
}

function Send-Redirect {
    param([Net.Sockets.TcpClient]$Client, [string]$Location)
    Send-Response -Client $Client -Status 303 -ContentType 'text/html; charset=utf-8' `
        -Body (ConvertTo-Utf8Bytes "<html><body>Переход... <a href=`"$Location`">продолжить</a></body></html>") `
        -ExtraHeaders @{ Location = $Location }
}

# ─────────────────────────── страница ошибки и прогресса ───────────────────────────


function Get-ChoicePageHtml {
    param([object[]]$Candidates, [string]$Query)

    $safeQuery = Get-HtmlSafe $Query
    $rows = ''
    foreach ($c in $Candidates) {
        $name = Get-HtmlSafe $c.ShortName
        $full = Get-HtmlSafe $c.Name
        $inn = Get-HtmlSafe $c.Inn
        $ogrn = Get-HtmlSafe $c.Ogrn
        $region = Get-HtmlSafe $c.Region
        $regDate = if ($c.RegDate) { $c.RegDate } else { '' }
        $typeText = if ($c.Type -eq 'ip') { 'ИП' } else { 'ЮЛ' }
        $rows += @"
      <a class="row" href="/check?q=$inn">
        <div class="row-main">
          <div class="row-name">$name</div>
          <div class="row-full">$full</div>
        </div>
        <div class="row-meta">
          <span class="mtag">$typeText</span>
          <span>ИНН <b>$inn</b></span>
          <span>ОГРН $ogrn</span>
          <span>$region</span>
          <span>с $regDate</span>
        </div>
        <div class="arrow">→</div>
      </a>
"@
    }

    return @"
<!doctype html><html lang="ru"><head><meta charset="utf-8"><title>АНТИРИСК PRO — выбор организации</title>
<style>
*{box-sizing:border-box}
body{margin:0;min-height:100vh;font-family:"Segoe UI",Tahoma,sans-serif;color:#16202B;
  background:linear-gradient(172deg,#4CABDA 0%,#2E82BC 46%,#14527E 100%);padding:36px 24px}
.wrap{max-width:820px;margin:0 auto}
h1{margin:0 0 6px;font-size:22px;color:#fff;font-weight:700}
.sub{margin:0 0 22px;font-size:13.5px;color:rgba(255,255,255,.82);line-height:1.6}
.sub b{color:#fff}
.card{background:#fff;border-radius:14px;overflow:hidden;box-shadow:0 30px 70px -20px rgba(0,0,0,.45)}
.row{display:flex;align-items:center;gap:16px;padding:15px 20px;text-decoration:none;color:inherit;
  border-bottom:1px solid #EFF3F7;transition:background .15s ease}
.row:last-child{border-bottom:0}
.row:hover{background:#F5FAFD}
.row-main{flex:1;min-width:0}
.row-name{font-size:15px;font-weight:700;color:#1B3A5C;margin-bottom:3px}
.row-full{font-size:11.5px;color:#8A98A6;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.row-meta{display:flex;align-items:center;gap:10px;flex-wrap:wrap;font-size:11.5px;color:#5E6E7E;flex:none;max-width:340px;justify-content:flex-end}
.row-meta b{color:#16202B}
.mtag{background:#E8F2F9;color:#256E9F;font-weight:700;padding:2px 7px;border-radius:999px;font-size:10.5px}
.arrow{color:#B3C0CC;font-size:18px;flex:none}
.note{background:rgba(255,255,255,.14);border:1px solid rgba(255,255,255,.24);border-radius:12px;
  padding:14px 18px;margin-bottom:18px;font-size:13px;color:#fff;line-height:1.6}
.note b{display:block;margin-bottom:4px}
.note.warn{background:rgba(255,236,179,.16);border-color:rgba(255,222,140,.45)}
.back{display:inline-block;margin-top:18px;padding:11px 24px;border-radius:9px;background:#fff;color:#1B3A5C;
  text-decoration:none;font-weight:700;font-size:13.5px}
@media(max-width:700px){.row{flex-wrap:wrap}.row-meta{justify-content:flex-start;max-width:none}.arrow{display:none}}
</style></head><body><div class="wrap">
<h1>Найдено несколько организаций</h1>
<p class="sub">По запросу <b>«$safeQuery»</b> в ЕГРЮЛ несколько компаний. Выберите нужную — проверю именно её.</p>
<div class="note"><b>Почему не выбрал сам</b>Поиск по названию возвращает до 20 похожих организаций, и точное совпадение может быть не первым. Ошибка здесь стоила бы проверки чужой компании.</div>
<div class="note warn"><b>Нужной компании нет в списке?</b>ЕГРЮЛ отдаёт по названию не больше 20 записей, даже если совпадений больше. Введите ИНН или ОГРН — так проверка всегда попадёт в нужную организацию и пройдёт быстрее.</div>
<div class="card">$rows</div>
<a class="back" href="/">← Вернуться к поиску</a>
</div></body></html>
"@
}

function Get-ErrorPageHtml {
    param([string]$Message, [string[]]$Details, [string]$Query, [string]$Back = '/')
    $safe = Get-HtmlSafe $Message

    $detailsHtml = ''
    if ($Details -and @($Details).Count -gt 0) {
        $items = (@($Details) | ForEach-Object { "<li>$(Get-HtmlSafe $_)</li>" }) -join ''
        $detailsHtml = "<div class=`"details`"><div class=`"dt`">Что ответили источники</div><ul>$items</ul></div>"
    }

    # подсказки под конкретную ситуацию
    $tips = @()
    if ($Message -match 'ничего не найдено|не найдена|не найден') {
        $tips += 'Проверьте ИНН: 10 цифр — юрлицо, 12 цифр — ИП. Опечатка в одной цифре даёт «не найдено».'
        $tips += 'Попробуйте поиск по названию — например, «Новый Мир» без кавычек и ОПФ.'
        $tips += 'Если компания зарегистрирована недавно, в ЕГРЮЛ она может появиться с задержкой до суток.'
    }
    if ($Message -match 'код 400|поисковый запрос') {
        $tips += 'Сервис ЕГРЮЛ не получил текст запроса. Проверьте, что установлен curl.exe (в Windows 10 он есть по пути C:\Windows\System32\curl.exe).'
        $tips += 'Запустите проверку ещё раз — программа повторит запрос через резервный канал.'
    }
    if ($Message -match 'код 5\d\d|недоступен|502|Timeout|таймаут') {
        $tips += 'Источник временно недоступен. Подождите минуту и повторите.'
        $tips += 'Проверьте, что компьютер имеет доступ в интернет и не блокирует сайты nalog.gov.ru.'
    }
    if (-not $tips) {
        $tips += 'Запустите проверку ещё раз. Если ошибка повторяется — посмотрите окно консоли, там подробный журнал.'
    }
    $tipsHtml = (@($tips) | ForEach-Object { "<li>$(Get-HtmlSafe $_)</li>" }) -join ''

    $queryLine = if ($Query) { "<div class=`"q`">Запрос: <b>$(Get-HtmlSafe $Query)</b></div>" } else { '' }

    return @"
<!doctype html><html lang="ru"><head><meta charset="utf-8"><title>АНТИРИСК PRO — ошибка</title>
<style>
body{margin:0;min-height:100vh;display:grid;place-items:center;font-family:"Segoe UI",Tahoma,sans-serif;
  background:linear-gradient(172deg,#4CABDA 0%,#2E82BC 46%,#14527E 100%);color:#16202B;padding:32px}
.card{background:#fff;border-radius:16px;padding:34px 38px;max-width:640px;width:100%;box-shadow:0 30px 70px -20px rgba(0,0,0,.45)}
h1{margin:0 0 10px;font-size:21px;color:#1B3A5C}
.msg{margin:0 0 6px;font-size:14.5px;color:#5B6B7C;line-height:1.6}
.q{font-size:13px;color:#8A98A6;margin-bottom:18px}
.details{margin:18px 0;padding:13px 16px;background:#FCF6F5;border-left:3px solid #C8453B;border-radius:0 8px 8px 0}
.dt{font-size:13px;font-weight:700;color:#A9352C;margin-bottom:6px}
.details ul{margin:0;padding-left:18px;font-size:12.5px;color:#7A5B58;line-height:1.6}
h2{font-size:13px;font-weight:800;letter-spacing:.6px;text-transform:uppercase;color:#2E5C8A;margin:20px 0 8px}
ul.tips{margin:0 0 22px;padding-left:20px;font-size:13px;color:#5B6B7C;line-height:1.7}
ul.tips li{margin-bottom:6px}
a{display:inline-block;padding:12px 26px;border-radius:9px;background:#1B3A5C;color:#fff;text-decoration:none;font-weight:700;font-size:14px}
a:hover{background:#14375A}
</style></head><body><div class="card">
<h1>Не удалось выполнить проверку</h1>
<p class="msg">$safe</p>
$queryLine
$detailsHtml
<h2>Что можно сделать</h2>
<ul class="tips">$tipsHtml</ul>
<a href="$Back">Вернуться к поиску</a>
</div></body></html>
"@
}

# ─────────────────────────── обработка запросов ───────────────────────────

function Invoke-CheckRequest {
    param([string]$Query, [string]$Kind)

    $script:Counter++
    $id = 'r' + $script:Counter + '_' + [guid]::NewGuid().ToString('N').Substring(0, 6)

    $d = Invoke-ContractorCheck -Query $Query -Kind $Kind -FedresursMode $FedresursMode

    # Поиск по названию может дать несколько организаций. Показываем выбор,
    # а не проверяем «первую похожую».
    if ($d -and $d.Subject -and $d.Subject.Ambiguous -gt 1 -and @($d.Subject.Candidates).Count -gt 1) {
        $script:Reports[$id] = [pscustomobject]@{
            Choice     = @($d.Subject.Candidates)
            Query      = $Query
            Created    = Get-Date
            Error      = ''
        }
        return $id
    }

    if (-not $d -or $d.Error -or -not $d.Subject.Inn) {
        $msg = if ($d -and $d.Error) { $d.Error }
               elseif ($d -and $d.Subject -and $d.Subject.Error) { $d.Subject.Error }
               else { 'Организация не найдена. Проверьте ИНН, ОГРН или название.' }

        # показываем человеку не только "не найдено", но и что именно сломалось:
        # иначе ошибка сети выглядит как "такой компании нет"
        $log = @()
        if ($d) { $log = @(Get-CheckLog) }
        $problems = @($log | Where-Object { $_.Level -eq 'error' -or $_.Level -eq 'warn' } |
                ForEach-Object { "$($_.Stage): $($_.Message)" } | Select-Object -Unique)

        $script:Reports[$id] = [pscustomobject]@{
            Error    = $msg
            Details  = $problems
            Query    = $Query
            Created  = Get-Date
        }
        return $id
    }

    $reportNumber = 'AP-' + (Get-Date -Format 'yyyyMMdd') + '-' + $script:Counter.ToString('0000')
    # ReportId включает в отчёт кнопки "Скачать PDF" и "Новая проверка":
    # они ведут на маршруты /pdf?id=... и /, которые есть только в веб-форме
    $html = Build-ReportHtml -Data $d -ReportNumber $reportNumber -ReportId $id

    # сохраняем копию в out
    try {
        $safeName = ($d.Subject.Inn + '_' + ($d.Subject.ShortName -replace '[^\w\-]', '_'))
        $file = Join-Path $OutDir ("report_$safeName.html")
        [IO.File]::WriteAllText($file, $html, (New-Object Text.UTF8Encoding($false)))
    } catch { }

    $script:Reports[$id] = [pscustomobject]@{
        Html    = $html
        Data    = $d
        Number  = $reportNumber
        Created = Get-Date
        Error   = ''
        PdfPath = $null
    }
    return $id
}

# ─────────────────────────── основной цикл ───────────────────────────

try {
    while ($true) {
        $client = $listener.AcceptTcpClient()
        try {
            $req = Read-HttpRequest -Client $client
            if (-not $req) { continue }

            switch -Regex ($req.Path) {

                '^/$' {
                    Send-Html -Client $client -Html (Get-StartPageHtml)
                }

                '^/check$' {
                    # Принимаем и GET (?q=...), и POST (тело application/x-www-form-urlencoded).
                    # Форма шлёт GET; поддержка POST оставлена, чтобы обещание в шапке
                    # файла не вводило в заблуждение и смена формы на POST не ломала путь.
                    $q = if ($req.Query.ContainsKey('q')) { $req.Query['q'] } else { '' }
                    $kind = if ($req.Query.ContainsKey('kind')) { $req.Query['kind'] } else { 'Любой' }
                    if (-not $q -and $req.Method -eq 'POST' -and $req.Body) {
                        # парсим q=...&kind=... из тела
                        foreach ($pair in ($req.Body -split '&')) {
                            $eq = $pair.IndexOf('=')
                            if ($eq -lt 0) { continue }
                            $k = [Uri]::UnescapeDataString($pair.Substring(0, $eq))
                            $v = [Uri]::UnescapeDataString(($pair.Substring($eq + 1) -replace '\+', ' '))
                            if ($k -eq 'q' -and -not $q) { $q = $v }
                            elseif ($k -eq 'kind' -and $kind -eq 'Любой') { $kind = $v }
                        }
                    }
                    if (-not $kind) { $kind = 'Любой' }
                    if (-not $q -or $q.Trim().Length -lt 3) {
                        Send-Html -Client $client -Html (Get-ErrorPageHtml -Message 'Запрос слишком короткий: нужно минимум 3 символа.')
                        break
                    }
                    $id = Invoke-CheckRequest -Query $q.Trim() -Kind $kind
                    Send-Redirect -Client $client -Location "/report?id=$id"
                }

                '^/report$' {
                    $id = if ($req.Query.ContainsKey('id')) { $req.Query['id'] } else { '' }
                    $rep = $script:Reports[$id]
                    if (-not $rep) {
                        Send-Html -Client $client -Html (Get-ErrorPageHtml -Message 'Отчёт не найден или устарел — сервер был перезапущен. Запустите проверку заново.') -Status 404
                    } elseif ($rep.Choice) {
                        Send-Html -Client $client -Html (Get-ChoicePageHtml -Candidates $rep.Choice -Query $rep.Query)
                    } elseif ($rep.Error) {
                        Send-Html -Client $client -Html (Get-ErrorPageHtml -Message $rep.Error -Details $rep.Details -Query $rep.Query)
                    } else {
                        Send-Html -Client $client -Html $rep.Html
                    }
                }

                '^/pdf$' {
                    $id = if ($req.Query.ContainsKey('id')) { $req.Query['id'] } else { '' }
                    $rep = $script:Reports[$id]
                    if (-not $rep -or $rep.Error) {
                        Send-Html -Client $client -Html (Get-ErrorPageHtml -Message 'Отчёт не найден.') -Status 404
                        break
                    }
                    if (-not $rep.PdfPath -or -not (Test-Path $rep.PdfPath)) {
                        $htmlFile = Join-Path $OutDir ("tmp_$id.html")
                        [IO.File]::WriteAllText($htmlFile, $rep.Html, (New-Object Text.UTF8Encoding($false)))
                        $pdfFile = Join-Path $OutDir ("tmp_$id.pdf")
                        $ok = Save-HtmlToPdf -HtmlPath $htmlFile -PdfPath $pdfFile
                        Remove-Item -LiteralPath $htmlFile -Force -ErrorAction SilentlyContinue
                        if (-not $ok) {
                            Send-Html -Client $client -Html (Get-ErrorPageHtml -Message 'PDF не создан: нужен Microsoft Edge или Google Chrome.')
                            break
                        }
                        $rep.PdfPath = $pdfFile
                    }
                    $bytes = [IO.File]::ReadAllBytes($rep.PdfPath)
                    Send-Response -Client $client -ContentType 'application/pdf' -Body $bytes `
                        -ExtraHeaders @{ 'Content-Disposition' = "attachment; filename=`"antirisk_$id.pdf`"" }
                }

                '^/favicon\.ico$' {
                    Send-Response -Client $client -Status 200 -ContentType 'image/x-icon' -Body ([byte[]]@())
                }

                '^/exit$' {
                    Send-Html -Client $client -Html '<html><body style="font-family:sans-serif;padding:40px">Сервер остановлен. Окно можно закрыть.</body></html>'
                    $listener.Stop()
                    return
                }

                default {
                    Send-Html -Client $client -Html (Get-ErrorPageHtml -Message "Страница не найдена: $($req.Path)") -Status 404
                }
            }
        } catch {
            try {
                Send-Html -Client $client -Html (Get-ErrorPageHtml -Message ("Ошибка сервера: " + $_.Exception.Message)) -Status 500
            } catch { }
        } finally {
            try { $client.Close() } catch { }
        }
    }
} finally {
    try { $listener.Stop() } catch { }
    Write-Host ''
    Write-Host '  Сервер остановлен.' -ForegroundColor Gray
}
