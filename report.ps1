<#
  report.ps1 - сборка HTML-отчёта АНТИРИСК PRO.

  Структура (утверждена на макете):
    1) бланк: логотип, номер отчёта, дата, пилюля риска;
    2) шапка компании: название, статус, ИНН/ОГРН/ОКВЭД, кнопки;
    3) шесть плиток метрик;
    4) «Главное о компании»;
    5) «Риски и находки» - сразу после метрик;
    6) «Реквизиты» в три колонки;
    7) сетка автоматических блоков;
    8) «Требует вашей проверки» - ручные блоки отдельным разделом;
    9) блоки по подписке (Контур.Фокус);
   10) легенда и подвал.

  Все значения экранируются через Get-HtmlSafe.
#>

$script:ReportCss = @'
:root{
  --navy-900:#0C2138; --navy-700:#1B3A5C; --navy-600:#2E5C8A;
  --blue-600:#256E9F; --blue-500:#2E7FB8; --blue-400:#4FA9D6; --blue-100:#E8F2F9;
  --ink:#16202B; --muted:#5E6E7E; --soft:#8A98A6;
  --line:#E3E9EF; --line-2:#EFF3F7; --bg:#F2F5F8;
  --ok:#1E9E6A; --warn:#D98324; --bad:#C8453B;
  --shadow:0 1px 2px rgba(16,40,64,.05), 0 8px 24px -16px rgba(16,40,64,.18);
  --font:"Segoe UI Variable Text","Segoe UI",Tahoma,"Helvetica Neue",sans-serif;
}
*{box-sizing:border-box}
body{margin:0;font-family:var(--font);color:var(--ink);background:var(--bg);font-size:14px;line-height:1.5;-webkit-font-smoothing:antialiased}
.sheet{max-width:1180px;margin:0 auto;background:#fff;box-shadow:0 1px 0 var(--line)}

.letterhead{position:relative;display:flex;align-items:center;justify-content:space-between;gap:20px;padding:18px 26px;color:#fff;overflow:hidden;
  background:radial-gradient(700px 260px at 12% -40%, rgba(120,200,235,.55) 0%, rgba(120,200,235,0) 70%),
             radial-gradient(600px 300px at 92% 140%, rgba(9,41,68,.55) 0%, rgba(9,41,68,0) 70%),
             linear-gradient(150deg,#4CABDA 0%, #2E82BC 52%, #1B5B8A 100%);}
.letterhead::after{content:"";position:absolute;inset:0;pointer-events:none;
  background-image:linear-gradient(rgba(255,255,255,.06) 1px,transparent 1px),linear-gradient(90deg,rgba(255,255,255,.06) 1px,transparent 1px);
  background-size:52px 52px;
  -webkit-mask-image:linear-gradient(90deg,transparent,#000 30%,#000 70%,transparent);
  mask-image:linear-gradient(90deg,transparent,#000 30%,#000 70%,transparent);}
.lh-brand{position:relative;z-index:2;display:flex;align-items:center;gap:13px}
.lh-shield{width:46px;height:46px;border-radius:11px;background:rgba(255,255,255,.16);border:1px solid rgba(255,255,255,.28);display:grid;place-items:center;flex:none}
.lh-shield svg{width:30px;height:34px;display:block}
.lh-title{display:flex;align-items:baseline;gap:10px;line-height:1}
.lh-title .n{font-size:22px;font-weight:800;letter-spacing:.2px}
.lh-title .lp{font-size:22px;font-weight:800;letter-spacing:.2px;color:#A8DBF4}
.lh-sub{font-size:10px;font-weight:700;letter-spacing:1.8px;text-transform:uppercase;color:rgba(255,255,255,.78);margin-top:6px}
.lh-right{position:relative;z-index:2;display:flex;align-items:center;gap:14px}
.lh-meta{text-align:right;font-size:11.5px;color:rgba(255,255,255,.8);line-height:1.45}
.lh-meta b{display:block;font-size:12.5px;color:#fff;font-weight:700;letter-spacing:.2px}
.risk-pill{display:flex;align-items:center;gap:8px;padding:9px 16px;border-radius:999px;color:#fff;
  font-size:12px;font-weight:800;letter-spacing:1.1px;text-transform:uppercase;box-shadow:0 6px 18px -8px rgba(6,28,48,.55);white-space:nowrap}
.risk-pill i{width:8px;height:8px;border-radius:50%;background:rgba(255,255,255,.75)}
.risk-pill.risk-low{background:linear-gradient(135deg,#25A05C,var(--ok))}
.risk-pill.risk-medium{background:linear-gradient(135deg,#D68A1B,var(--warn))}
.risk-pill.risk-high{background:linear-gradient(135deg,#DA3A3A,var(--bad))}

.company{padding:26px 26px 22px}
.company-top{display:flex;align-items:flex-start;justify-content:space-between;gap:22px;flex-wrap:wrap}
.actions{display:flex;gap:9px;flex-wrap:wrap;align-items:flex-start}
.btn{font-family:var(--font);font-size:13.5px;font-weight:700;border-radius:9px;padding:11px 20px;cursor:pointer;
  border:1px solid transparent;white-space:nowrap;text-decoration:none;display:inline-block;
  transition:background .16s ease,border-color .16s ease,color .16s ease,transform .16s ease}
.btn:active{transform:translateY(1px)}
.btn-navy{background:var(--navy-700);color:#fff}
.btn-navy:hover{background:var(--navy-900)}
.btn-line{background:#fff;color:var(--navy-600);border-color:rgba(46,92,138,.32)}
.btn-line:hover{background:#F5F8FB;border-color:var(--navy-600)}
h1{margin:0;font-size:31px;line-height:1.15;font-weight:800;letter-spacing:-.5px;color:var(--navy-700)}
h1 .form{text-transform:uppercase;font-size:27px;color:var(--blue-600);font-weight:800}
.meta-line{margin-top:9px;display:flex;align-items:center;gap:9px;flex-wrap:wrap;font-size:12.5px;color:var(--muted)}
.meta-line .sep{color:#C9D3DC}
.meta-line b{color:var(--ink);font-weight:600}
.badge{display:inline-flex;align-items:center;gap:6px;padding:3px 10px;border-radius:999px;font-size:11.5px;font-weight:700;
  background:rgba(30,158,106,.1);color:#177954;border:1px solid rgba(30,158,106,.22)}
.badge i{width:6px;height:6px;border-radius:50%;background:var(--ok)}
.badge.neutral{background:#F1F5F8;color:var(--muted);border-color:var(--line)}
.badge.neutral i{background:var(--soft)}
.badge.bad{background:rgba(200,69,59,.1);color:#A9352C;border-color:rgba(200,69,59,.22)}
.badge.bad i{background:var(--bad)}

.metrics{display:grid;grid-template-columns:repeat(6,minmax(0,1fr));gap:10px;margin-top:20px}
.metric{background:#F7FAFC;border:1px solid var(--line-2);border-radius:11px;padding:13px 14px 12px}
.metric .cap{font-size:11px;font-weight:700;letter-spacing:.3px;color:var(--soft);text-transform:uppercase}
.metric .val{margin-top:7px;font-size:19px;font-weight:800;color:var(--navy-700);letter-spacing:-.3px;display:flex;align-items:center;gap:7px}
.metric .val small{font-size:12.5px;font-weight:700;color:var(--muted);letter-spacing:0}
.delta{font-size:12px;font-weight:700;margin-top:4px}
.up{color:var(--ok)}
.down{color:var(--bad)}
.metric .sub{font-size:11.5px;color:var(--soft);margin-top:5px;line-height:1.35}
.report-note{margin-top:14px;font-size:11.5px;color:var(--soft);display:flex;align-items:center;gap:8px}
.report-note svg{width:13px;height:13px;flex:none;color:#AEBBC7}

/* сводная карточка «Итоговая надёжность» */
.overall-rel{margin-top:18px;display:flex;gap:22px;align-items:stretch;background:linear-gradient(180deg,#FBFDFF,#F3F8FC);
  border:1px solid var(--line);border-radius:14px;padding:16px 20px;flex-wrap:wrap}
.or-left{flex:0 0 auto;min-width:150px;display:flex;flex-direction:column;justify-content:center}
.or-cap{font-size:10.5px;font-weight:800;letter-spacing:1.4px;text-transform:uppercase;color:var(--soft)}
.or-big{font-size:52px;font-weight:800;line-height:1;letter-spacing:-1px;margin-top:6px}
.or-big .or-ten{font-size:16px;font-weight:700;color:var(--soft);letter-spacing:0}
.or-big.rel-low{color:#0B6B37}.or-big.rel-mid{color:#A86B10}.or-big.rel-high{color:#B2231A}
.or-verdict{font-size:13px;font-weight:800;letter-spacing:.4px;text-transform:uppercase;margin-top:6px}
.or-verdict.rel-low{color:#0B6B37}.or-verdict.rel-mid{color:#A86B10}.or-verdict.rel-high{color:#B2231A}
.or-right{flex:1 1 260px;display:flex;flex-direction:column;gap:10px;justify-content:center}
.oc-row{display:flex;align-items:center;gap:10px;font-size:12px;color:var(--muted)}
.oc-label{flex:0 0 130px;font-weight:600}
.oc-bar{flex:1}
.oc-track{display:block;height:7px;border-radius:4px;background:#E6EDF3;overflow:hidden}
.oc-rb{display:block;height:100%;background:linear-gradient(90deg,#4FA9D6,#2E7FB8);border-radius:4px}
.oc-bb{display:block;height:100%;background:linear-gradient(90deg,#7FC79A,#3EA368);border-radius:4px}
.oc-item{flex:0 0 auto;text-align:right;font-size:11px;color:var(--muted)}
.oc-item b{display:block;font-size:13px;color:var(--navy-700);font-weight:800}
.or-note{margin-top:2px;font-size:10.5px;color:var(--soft);line-height:1.4}
  .oc-breakdown{margin-top:6px;display:flex;flex-wrap:wrap;gap:5px;align-items:center;font-size:10.5px;color:var(--soft)}
  .oc-bk{flex:0 0 100%;font-weight:600}
  .oc-chip{display:inline-flex;align-items:center;gap:3px;padding:2px 7px;border-radius:999px;background:#EEF3F8;color:var(--navy-700);font-size:10px}
  .oc-chip b{font-weight:800}

.section{padding:0 26px}
.sec-title{margin:30px 0 13px;font-size:12px;font-weight:800;letter-spacing:1.9px;text-transform:uppercase;color:var(--blue-600);display:flex;align-items:center;gap:12px}
.sec-title::after{content:"";flex:1;height:1px;background:var(--line)}
.sec-title .hint{font-size:10.5px;letter-spacing:.4px;font-weight:600;color:#AFBCC8;text-transform:none}
.summary{font-size:13.5px;line-height:1.72;color:#33414F;background:linear-gradient(180deg,#FAFDFF,#F5FAFD);
  border:1px solid #E4EFF6;border-left:3px solid var(--blue-400);border-radius:0 10px 10px 0;padding:16px 20px}

/* риски */
.risk-box{border:1px solid var(--line);border-radius:12px;overflow:hidden}
.risk-head{display:flex;align-items:center;gap:12px;padding:14px 18px;background:#F7FAFC;border-bottom:1px solid var(--line-2)}
.risk-head .lvl{font-size:52px;font-weight:800;letter-spacing:.6px;text-transform:uppercase;padding:14px 28px;border-radius:10px;display:inline-block;line-height:1.1}
.risk-head .lvl.low{color:#0B5C2E;background:#DDF2E5;border:2px solid #7FC79A}
.risk-head .lvl.medium{color:#7A4A00;background:#FBE8C6;border:2px solid #E3AC5A}
.risk-head .lvl.high{color:#7A1212;background:#FBD9D7;border:2px solid #E58B84}
.risk-head .score{margin-left:auto;font-size:12px;color:var(--soft)}
.risk-item{display:flex;gap:12px;padding:13px 18px;border-bottom:1px solid var(--line-2)}
.risk-item:last-child{border-bottom:0}
.risk-item .mark{width:3px;border-radius:2px;background:var(--soft);flex:none}
.risk-item.crit .mark{background:var(--bad)}
.risk-item.warn .mark{background:var(--warn)}
.risk-item .t{font-size:13.5px;font-weight:700;color:var(--navy-700)}
.risk-item .d{font-size:12.5px;color:var(--muted);margin-top:3px}
.risk-clean{padding:16px 18px;font-size:13.5px;color:#177954;background:rgba(30,158,106,.05)}
.risk-unav{padding:13px 18px;border-top:1px solid var(--line-2);background:#FCFAF6;font-size:12.5px;color:#8A6B3F}
.risk-unav b{color:#6E5225}

/* реквизиты */
.req{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:0 26px}
.req-col{display:flex;flex-direction:column}
.req-col + .req-col{border-left:1px solid var(--line-2);padding-left:26px}
.req-row{padding:11px 0;border-bottom:1px solid var(--line-2)}
.req-row:last-child{border-bottom:0}
.req-row .k{font-size:11px;font-weight:700;letter-spacing:.4px;text-transform:uppercase;color:var(--soft)}
.req-row .v{margin-top:5px;font-size:13.5px;color:var(--ink);font-weight:600;line-height:1.45}
.req-row .v .thin{font-weight:400;color:var(--muted)}
.req-row .v .pill{display:inline-block;margin-left:6px;font-size:10.5px;font-weight:700;color:var(--muted);background:#EFF4F8;border-radius:999px;padding:2px 8px;vertical-align:1px}

/* блоки */
.blocks{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px}
.block{background:#fff;border:1px solid var(--line);border-radius:14px;padding:15px 17px 16px;display:flex;flex-direction:column;min-height:132px}
.block .bh{display:flex;align-items:flex-start;justify-content:space-between;gap:10px}
.block .bt{flex:1;font-size:11.5px;font-weight:800;letter-spacing:.9px;text-transform:uppercase;color:var(--blue-600);line-height:1.4}
.tag{font-size:10px;font-weight:700;letter-spacing:.4px;padding:2px 7px;border-radius:999px;white-space:nowrap;background:#EFF7F2;color:#177954}
.tag.manual{background:#FDF4E8;color:#A9661A}
.tag.sub{background:#F1F3F6;color:#7A8896}
.tag.err{background:#FBEDEC;color:#A9352C}
.rowline{display:flex;align-items:flex-start;justify-content:space-between;gap:10px;padding:8px 0;border-bottom:1px solid var(--line-2);font-size:12.5px;color:var(--ink)}
.rowline:last-of-type{border-bottom:0}
.rowline .cap{font-size:11.5px;color:var(--soft);font-weight:500;flex:none;padding-top:1px}
.rowline .num{font-weight:700;color:var(--navy-700);font-variant-numeric:tabular-nums;text-align:right;overflow-wrap:anywhere;word-break:break-word}
.rowline .bar{flex:1;height:5px;border-radius:3px;background:#EDF2F6;margin:0 12px;overflow:hidden}
.rowline .bar i{display:block;height:100%;border-radius:3px;background:linear-gradient(90deg,#4FA9D6,#2E7FB8)}
.details{margin-top:10px;font-size:12.5px}
.details summary{cursor:pointer;list-style:none;color:var(--blue-500);font-weight:700;font-size:12.5px;letter-spacing:.2px;user-select:none}
.details summary::-webkit-details-marker{display:none}
.details summary::before{content:'▸ ';color:var(--blue-500)}
.details[open] summary::before{content:'▾ '}
.details .dlist{margin-top:8px;border:1px solid var(--line-2);border-radius:8px;padding:6px 12px;background:#FAFCFE}
.details .drow{display:flex;justify-content:space-between;gap:12px;padding:6px 0;border-bottom:1px solid var(--line-2);font-size:12px}
.details .drow:last-child{border-bottom:0}
.details .dk{color:var(--soft);flex:none;padding-top:1px}
.details .dv{font-weight:600;color:var(--ink);text-align:right;overflow-wrap:anywhere;word-break:break-word}
.details .dtable{overflow-x:auto}
.details table.dt{width:100%;border-collapse:collapse;font-size:11.5px;min-width:520px}
.details .dt th{text-align:left;font-size:10px;text-transform:uppercase;letter-spacing:.4px;color:var(--soft);font-weight:700;padding:5px 8px;border-bottom:1px solid var(--line-2)}
.details .dt td{padding:6px 8px;border-bottom:1px solid var(--line-2);color:var(--ink);vertical-align:top}
.details .dt tr:last-child td{border-bottom:0}
.details .dt td:last-child,.details .dt th:last-child{text-align:right;white-space:nowrap}
.details .dt td:first-child,.details .dt td:nth-child(2){white-space:nowrap}
.pillrow{display:flex;gap:7px;flex-wrap:wrap;margin-top:9px}
.p{font-size:11px;font-weight:600;padding:3px 9px;border-radius:999px;background:#F1F5F9;color:var(--muted);border:1px solid transparent;text-decoration:none}
.p.on{background:var(--blue-100);color:var(--blue-600);border-color:#CFE4F1}
.empty{margin-top:11px;font-size:12.5px;color:var(--muted);background:#F6F8FA;border-radius:8px;padding:11px 13px}
.txt{margin-top:8px;font-size:12.5px;color:var(--muted);line-height:1.55}
.txt b{color:var(--ink);font-weight:600}
.relrow{margin-top:9px;padding:9px 11px;background:#F8FAFC;border:1px solid var(--line-2);border-radius:8px}
.relrow .relname{font-size:12.5px;font-weight:700;color:var(--ink);line-height:1.4}
.relrow .relmeta{font-size:11.5px;color:var(--soft);margin-top:2px}
.relrow .relsub{margin-top:3px;font-size:11.5px;color:var(--soft);line-height:1.4}
.sub-required{display:flex;flex-direction:column;align-items:flex-start;gap:8px;margin-top:11px}
.lock{display:inline-flex;align-items:center;gap:6px;font-size:11.5px;font-weight:700;color:#7A8896;background:#F3F5F8;
  border:1px dashed #D5DDE5;border-radius:8px;padding:7px 11px}
.lock svg{width:12px;height:12px}
.sub-note{font-size:11.5px;color:var(--soft);line-height:1.45}

/* график */
.spark{margin-top:10px;height:70px}
.spark svg{width:100%;height:100%;display:block}
.axis{display:flex;justify-content:space-between;font-size:10.5px;color:#AFBCC8;margin-top:2px}

/* ручные проверки */
.manual-block{background:#fff;border:1px solid var(--line);border-radius:14px;padding:15px 17px 16px;display:flex;flex-direction:column;min-height:132px}
.manual-block .bt{flex:1;font-size:11.5px;font-weight:800;letter-spacing:.9px;text-transform:uppercase;color:var(--blue-600);line-height:1.4}
.manual-block .empty{margin-top:11px;font-size:12.5px;color:var(--muted);background:#F6F8FA;border-radius:8px;padding:11px 13px}
.manual-block .p.on{background:var(--blue-100);color:var(--blue-600);border-color:#CFE4F1}

.legend{display:flex;gap:18px;flex-wrap:wrap;align-items:center;padding:11px 26px;background:#F7FAFC;border-top:1px solid var(--line-2);border-bottom:1px solid var(--line-2);font-size:11.5px;color:var(--muted)}
.legend span{display:inline-flex;align-items:center;gap:6px}
.dotl{width:7px;height:7px;border-radius:50%}
.dotl.a{background:var(--ok)} .dotl.m{background:var(--warn)} .dotl.s{background:#9AA7B4} .dotl.e{background:var(--bad)}

.rfoot{margin-top:28px;padding:20px 26px 26px;border-top:1px solid var(--line);background:#FAFCFD;
  display:flex;justify-content:space-between;gap:18px;flex-wrap:wrap;font-size:11px;color:var(--soft);line-height:1.6}
.rfoot b{color:var(--muted);font-weight:600}
.rfoot .src{max-width:720px}

@media (max-width:1080px){.metrics{grid-template-columns:repeat(3,minmax(0,1fr))}.blocks{grid-template-columns:repeat(2,minmax(0,1fr))}}
@media (max-width:760px){
  .req{grid-template-columns:1fr}
  .req-col + .req-col{border-left:0;padding-left:0;border-top:1px solid var(--line-2)}
  .blocks{grid-template-columns:1fr}
  .metrics{grid-template-columns:repeat(2,minmax(0,1fr))}
  .company,.section,.letterhead,.legend,.rfoot{padding-left:18px;padding-right:18px}
  h1{font-size:24px}
}
@page{size:A4;margin:11mm 10mm}
@media print{
  html,body{background:#fff}
  body{-webkit-print-color-adjust:exact;print-color-adjust:exact}
  .sheet{box-shadow:none;max-width:none;background:#fff}
  .actions{display:none!important}
  /* компактная печать: шапка + карточки компании на первой странице */
  .letterhead{break-inside:avoid;padding:15px 24px}
  .lh-title .n,.lh-title .lp{font-size:18px}
  .lh-sub{font-size:8.5px;letter-spacing:1.7px;margin-top:5px}
  .company{padding:18px 26px 14px}
  .company h1{font-size:26px}
  .meta-line{font-size:11.5px;margin-top:6px;gap:7px}
  .metrics{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px;margin-top:12px}
  .metric{padding:9px 11px 8px}
  .metric .cap{font-size:9px}
  .metric .val{font-size:16px;margin-top:5px}
  .metric .val small{font-size:11px}
  .metric .sub{font-size:10px;margin-top:3px}
  .metric .delta{font-size:10.5px;margin-top:2px}
  .overall-rel{break-inside:avoid;margin-top:12px;padding:12px 16px;gap:14px}
  .overall-rel .or-big{font-size:40px}
  .overall-rel .or-left{min-width:130px}
  .overall-rel .oc-row{font-size:11px}
  .report-note{margin-top:10px;font-size:10.5px}
  .sec-title{break-inside:avoid;margin:17px 0 9px;font-size:11px}
  .summary{break-inside:avoid;padding:11px 15px;font-size:12px;line-height:1.55}
  .risk-box{break-inside:avoid}
  .block{break-inside:avoid}
  .metric{break-inside:avoid}
  .req-row{break-inside:avoid}
  .rowline{break-inside:avoid}
  .rel-verdict,.rel-gauge{break-inside:avoid}
  .manual-block{break-inside:avoid}
  .relrow{break-inside:avoid}
  /* на печати карточки сетки идут одна под другой и свободно перетекают на новую
     страницу по одной (а не всем большим grid-контейнером), поэтому страница
     заполняется равномерно без больших пустых хвостов */
  .blocks,.req,.reliability{display:block}
  .reliability .rel-verdict{margin-bottom:8px}
  .reliability .rel-gauge{break-inside:avoid}
}

/* ── оценка надёжности: вердикт + индикаторы + табы ── */
.reliability{display:flex;flex-direction:column;gap:12px}
.rel-verdict{display:flex;align-items:center;gap:12px;padding:12px 14px;border-radius:11px;font-weight:700}
.rel-verdict .rv-ico{flex:none;width:30px;height:30px;border-radius:9px;display:flex;align-items:center;justify-content:center;font-size:16px}
.rel-verdict .rv-txt{flex:1;font-size:13.5px;line-height:1.35}
.rel-verdict .rv-sub{display:block;font-size:11px;font-weight:600;opacity:.75;margin-top:2px}
.rel-verdict.good{background:#EAF7EF;color:#177A3C}
.rel-verdict.good .rv-ico{background:#D3F0DD}
.rel-verdict.mid{background:#FDF6E6;color:#8A6D1E}
.rel-verdict.mid .rv-ico{background:#F8EBC7}
.rel-verdict.bad{background:#FBEDEC;color:#A9352C}
.rel-verdict.bad .rv-ico{background:#F6DCD9}

.rel-gauges{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:9px}
.rel-gauge{background:#F8FAFC;border:1px solid var(--line-2);border-radius:10px;padding:10px 12px}
.rel-gauge .rg-cap{font-size:10.5px;text-transform:uppercase;letter-spacing:.5px;color:var(--soft);font-weight:700}
.rel-gauge .rg-val{margin-top:5px;font-size:15px;font-weight:800;color:var(--navy-700)}
.rel-gauge .rg-st{margin-top:3px;font-size:11px;font-weight:600;color:var(--muted);line-height:1.3}
.rel-gauge .rg-st.pos{color:var(--ok)}
.rel-gauge .rg-st.warn{color:#B57D10}
.rel-gauge .rg-st.neg{color:var(--bad)}

.rel-scale{display:flex;align-items:center;gap:10px}
.rel-scale .rs-bar{flex:1;height:9px;border-radius:5px;overflow:hidden;display:flex;background:#F1F5F9}
.rel-scale .rs-bar i{display:block;height:100%}
.rel-scale .rs-bar .ok{background:linear-gradient(90deg,#5FBF7F,#3EA368)}
.rel-scale .rs-bar .warn{background:#E8B63C}
.rel-scale .rs-bar .bad{background:linear-gradient(90deg,#E06A5F,#C23B2E)}
.rel-scale .rs-tag{font-size:10.5px;font-weight:700;white-space:nowrap}
.rel-scale .rs-tag.g{color:var(--ok)}
.rel-scale .rs-tag.b{color:var(--bad)}

.rel-tabs{display:flex;gap:7px;flex-wrap:wrap}
.rel-tab{border:1px solid var(--line-2);background:#F8FAFC;color:var(--muted);font-size:11.5px;font-weight:700;padding:7px 12px;border-radius:9px;cursor:pointer;transition:.15s;user-select:none;font-family:inherit}
.rel-tab:hover{border-color:#C8D4DF;background:#F1F5F9}
.rel-tab.active{background:#fff;color:var(--navy-700);border-color:#Bfd0de;box-shadow:0 1px 3px rgba(15,40,60,.08)}
.rel-tab i{display:inline-block;width:8px;height:8px;border-radius:50%;margin-right:6px}
.rel-tab .n{font-weight:800}
.rel-tab.t-pos i{background:var(--ok)} .rel-tab.t-pos.active{border-color:#A9D8B8}
.rel-tab.t-warn i{background:#E8B63C} .rel-tab.t-warn.active{border-color:#EAD9A5}
.rel-tab.t-neg i{background:var(--bad)} .rel-tab.t-neg.active{border-color:#E8B4AC}
.rel-pane{display:none}
.rel-pane.active{display:block;animation:relFade .18s ease}
@keyframes relFade{from{opacity:0;transform:translateY(2px)}to{opacity:1;transform:none}}
.rel-item{display:flex;gap:10px;align-items:flex-start;padding:8px 2px;border-bottom:1px solid var(--line-2);font-size:12.5px;color:var(--ink);line-height:1.45}
.rel-item:last-child{border-bottom:0}
.rel-item .ri-mark{flex:none;width:18px;height:18px;border-radius:50%;display:flex;align-items:center;justify-content:center;font-size:10px;font-weight:800;margin-top:1px}
.rel-item.pos .ri-mark{background:#E6F4EC;color:#2E9A5B}
.rel-item.warn .ri-mark{background:#FBF1DC;color:#B57D10}
.rel-item.neg .ri-mark{background:#F9E5E2;color:#C23B2E}
.rel-item .ri-body{flex:1}
.rel-item .ri-weight{margin-top:2px;display:block;font-size:10.5px;color:var(--soft)}
.rel-item .ri-bar{height:3px;border-radius:2px;background:var(--line-2);margin-top:6px;overflow:hidden}
.rel-item .ri-bar i{display:block;height:100%}
.rel-item.pos .ri-bar i{background:var(--ok)}
.rel-item.warn .ri-bar i{background:#E8B63C}
.rel-item.neg .ri-bar i{background:var(--bad)}
'@

function Get-BrandShieldSvg {
    param([string]$Color = '#fff', [int]$Size = 26)
    return @"
<svg viewBox="0 0 24 24" width="$Size" height="$Size" aria-hidden="true">
  <path d="M12 2.2 20.6 5.7v6.3c0 5.2-3.7 8.8-8.6 10.2C7.1 20.8 3.4 17.2 3.4 12V5.7L12 2.2Z" fill="none" stroke="$Color" stroke-width="1.5" stroke-linejoin="round"/>
  <path d="m8.2 12.1 2.7 2.7 5.1-5.3" fill="none" stroke="$Color" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
"@
}

function Get-LockSvg {
    return '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><rect x="4" y="10" width="16" height="10" rx="2"/><path d="M8 10V7a4 4 0 0 1 8 0v3"/></svg>'
}

# ─────────────────────────── вспомогательные ───────────────────────────

function New-Html {
    # собирает HTML из кусков: каждый кусок - отдельная строка, склейка через перевод строки
    param([string[]]$Parts)
    return ($Parts -join "`n")
}

function Get-DeltaHtml {
    param($Value, $PrevYear, [string]$Suffix = '')
    if ($null -eq $Value) { return '<div class="sub">нет данных</div>' }
    $cls = if ($Value -ge 0) { 'up' } else { 'down' }
    $arrow = if ($Value -ge 0) { '▲' } else { '▼' }
    $sign = if ($Value -ge 0) { '+' } else { '' }
    $year = if ($PrevYear) { " к $PrevYear году" } else { '' }
    return "<div class=`"delta $cls`">$arrow $sign$Value %$year$Suffix</div>"
}

function Get-FullEntityName {
    # Полное название юрлица / ИП для файла: «ООО Название» или «ИП ФИО».
    param($Subject)
    if (-not $Subject) { return '' }
    $raw = if ($Subject.ShortName) { $Subject.ShortName } else { $Subject.Name }
    if (-not $raw) { return '' }
    $form = ''
    $display = $raw
    if ($raw -match '^(ООО|АО|ПАО|ЗАО|ОАО|ИП)\s+(.+)$') {
        $form = $Matches[1]
        $display = $Matches[2]
    }
    $displayName = if ($Subject.Type -eq 'ip') { Get-TitleCaseName $display } else { $display }
    if ($form) { return "$form $displayName" }
    return $displayName
}

function Get-SafePdfName {
    # «ANTIRISK_<наименование> <ГГГГ.ММ.ДД>.pdf», безопасное для файлов Windows
    param([string]$Full, $Date = $null)
    # кавычки в названии юрлица не нужны (и не разрешены в именах файлов) — убираем заранее
    $Full = $Full -replace '["\u201c\u201d\u00ab\u00bb]', ''
    $Full = $Full -replace "'", ''
    $safe = ($Full -replace '[<>:\"/\\|?*\x00-\x1f]', '_').Trim().Trim('.').Trim()
    $safe = ($safe -replace '\s+', ' ').Trim()
    if ($safe.Length -gt 70) { $safe = $safe.Substring(0, 70).Trim().TrimEnd('.').Trim() }
    if (-not $safe) { $safe = 'report' }
    if (-not $Date) { $Date = Get-Date }
    return ('ANTIRISK_{0} {1:yyyy.MM.dd}.pdf' -f $safe, $Date)
}

function Get-ReportPdfName {
    # Имя PDF-файла по данным отчёта
    param($Data, $Date = $null)
    $s = if ($Data -and $Data.Subject) { $Data.Subject } else { $null }
    $full = Get-FullEntityName -Subject $s
    if (-not $full) { $full = 'report' }
    return Get-SafePdfName -Full $full -Date $Date
}

function Get-HtmlDecode {
    # декодирование HTML-сущностей без загрузки System.Web (Windows PowerShell 5.1)
    param([string]$Text)
    $t = $Text
    $t = $t -replace '&quot;', '"'
    $t = $t -replace '&#39;', "'"
    $t = $t -replace '&apos;', "'"
    $t = $t -replace '&lt;', '<'
    $t = $t -replace '&gt;', '>'
    $t = $t -replace '&amp;', '&'
    return $t
}

function Get-ReportPdfNameFromHtml {
    # Имя PDF-файла по HTML отчёта (для открытия из истории, без Data)
    param([string]$Html, $Date = $null)
    $full = ''
    if ($Html -match '(?is)<h1>(.*?)</h1>') {
        $h1 = $Matches[1]
        $h1 = [regex]::Replace($h1, '<span class="form">(.*?)</span>', '$1 ')
        $h1 = [regex]::Replace($h1, '<[^>]+>', '')
        $h1 = Get-HtmlDecode -Text $h1
        $full = ([regex]::Replace($h1, '\s+', ' ')).Trim()
    }
    if (-not $full) { $full = 'report' }
    return Get-SafePdfName -Full $full -Date $Date
}

# ─────────────────────────── плитки метрик ───────────────────────────

function Get-MetricTiles {
    param([Parameter(Mandatory)]$Data)

    $s = $Data.Subject
    $f = $Data.Finance
    $n = $Data.Nalog
    $parts = @()

    # 1. выручка
    $revVal = if ($f -and $f.Available) { Format-Money $f.Revenue -Short } else { '—' }
    $revYear = if ($f -and $f.Year) { $f.Year } else { '' }
    $revDelta = if ($f -and $f.Available -and $null -ne $f.Growth) {
        Get-DeltaHtml -Value $f.Growth -PrevYear $f.YearPrev
    } elseif ($f -and $f.Year) {
        "<div class=`"sub`">за $($f.Year) год</div>"
    } else {
        '<div class="sub">нет данных</div>'
    }
    $parts += @"
      <div class="metric">
        <div class="cap">Выручка $revYear</div>
        <div class="val">$revVal</div>
        $revDelta
      </div>
"@

    # 2. прибыль
    $profVal = if ($f -and $f.Available -and $null -ne $f.Profit) { Format-Money $f.Profit -Short } else { '—' }
    $profDelta = if ($f -and $f.Available -and $null -ne $f.Profit) {
        # процент бессмыслен при прошлогоднем убытке: показываем рост словами
        if ($null -ne $f.ProfitPrev -and [double]$f.ProfitPrev -lt 0 -and [double]$f.Profit -gt 0) {
            '<div class="delta up">▲ из убытка в прибыль</div>'
        } elseif ($null -ne $f.ProfitGrowth) {
            Get-DeltaHtml -Value $f.ProfitGrowth -PrevYear $f.YearPrev
        } elseif ($f.Profit -lt 0) {
            '<div class="delta down">убыток по итогам года</div>'
        } else {
            '<div class="sub">нет данных</div>'
        }
    } else {
        '<div class="sub">нет данных</div>'
    }
    $profYear = if ($f -and $f.Year) { $f.Year } else { '' }
    $parts += @"
      <div class="metric">
        <div class="cap">Прибыль $profYear</div>
        <div class="val">$profVal</div>
        $profDelta
      </div>
"@

    # 3. налоги
    $taxVal = if ($n -and $n.Available -and $n.LatestTax) { Format-Money $n.LatestTax.Total -Short } else { '—' }
    $taxSub = if ($n -and $n.Available -and $n.LatestTax) {
        if ($n.HasArrear) { "недоимка $(Format-Money $n.ArrearTotal -Short)" } else { "за $($n.LatestTax.Year) год, недоимки нет" }
    } elseif ($n -and $n.Available -and $n.IsIp) {
        if ($n.HasArrear) { "недоимка $(Format-Money $n.ArrearTotal -Short)" } else { 'ФНС не публикует суммы для ИП' }
    } else { 'нет данных' }
    $parts += @"
      <div class="metric">
        <div class="cap">Налоги и взносы</div>
        <div class="val">$taxVal</div>
        <div class="sub">$taxSub</div>
      </div>
"@

    # 4. сотрудники. Для ИП сведения о среднесписочной численности ФНС не
    # публикует так же, как для юрлиц, — помечаем «не применимо», а не «нет
    # данных», чтобы не выглядело как пробел проверки.
    $isIpSubject = ($s -and $s.Type -eq 'ip')
    $empVal = if ($n -and $n.Available -and $n.LatestEmployees) { "$($n.LatestEmployees.Count)" } else { '—' }
    $empYear = if ($n -and $n.Available -and $n.LatestEmployees) { $n.LatestEmployees.Year } else { '' }
    $empSub = if ($empYear) { "среднесписочная, $empYear" }
              elseif ($isIpSubject) { 'не применимо (ИП)' }
              else { 'нет данных' }
    $parts += @"
      <div class="metric">
        <div class="cap">Сотрудники</div>
        <div class="val">$empVal</div>
        <div class="sub">$empSub</div>
      </div>
"@

    # 5. категория МСП
    $mspVal = if ($s.MspCategory) { Get-HtmlSafe $s.MspCategory } else { '—' }
    $mspSub = if ($s.Region) { Get-HtmlSafe $s.Region } else { 'реестр МСП' }
    $parts += @"
      <div class="metric">
        <div class="cap">Категория МСП</div>
        <div class="val" style="font-size:15px">$mspVal</div>
        <div class="sub">$mspSub</div>
      </div>
"@

    # 6. надёжность
    $riskCount = @($Data.Risk.Findings).Count
    $riskSub = if ($Data.Risk.Incomplete) { "проверено $($Data.Risk.Covered) из $($Data.Risk.TotalSources) источников" }
               elseif ($riskCount -eq 0) { 'рисков не выявлено' }
               else { "находок: $riskCount" }
    $parts += @"
      <div class="metric">
        <div class="cap">Надёжность</div>
        <div class="val" style="font-size:16px">$($Data.Risk.LevelText)</div>
        <div class="sub">$riskSub</div>
      </div>
"@

    return (New-Html $parts)
}

<#
  Сводная «Итоговая надёжность»: единый балл 0–10 из общего риска (Data.Risk)
  и надёжности ЧЕККО (Balance.Негатив). Вердикт строится по порогам.

  Компоненты:
    riskPart = min(Score, 10)        риск 0 баллов -> 0, 10+ баллов -> 10
    relPart  = Негатив/10            негатив 0% -> 0, 50% -> 5, 100% -> 10
    composite = round(riskPart*0.6 + relPart*0.4)   риск весит чуть больше
  # Порог High поднят до 10 баллов (не-критические факторы не дают «высокий»
  # уровень, только критические находки) — см. RiskThresholds в engine.ps1.
  Если данных о риске нет — показываем «—», без ложного числа.
#>
function Get-OverallReliabilityBadge {
    param([Parameter(Mandatory)]$Data)

    $ck = $Data.Checko
    $rel = if ($ck) { $ck.Reliability } else { $null }
    $hasRisk = ($null -ne $Data.Risk -and $null -ne $Data.Risk.Score)
    $hasRel  = ($rel -and $rel.Checked -and $rel.Balance -and $null -ne $rel.Balance.Негатив)

    if (-not $hasRisk -and -not $hasRel) {
        return [pscustomobject]@{ Has = $false; Value = $null; Verdict = ''; Cls = ''; RiskScore = $null; NegPct = $null; RiskPart = $null; RelPart = $null }
    }

    $riskScore = if ($hasRisk) { [double]$Data.Risk.Score } else { $null }
    $negPct = if ($hasRel) { [double]$rel.Balance.Негатив } else { $null }

    $riskPart = if ($null -ne $riskScore) { [math]::Min([double]$riskScore, 10.0) } else { 0.0 }
    $relPart  = if ($null -ne $negPct) { [math]::Min([double]$negPct / 10.0, 10.0) } else { 0.0 }

    $composite = [math]::Round($riskPart * 0.6 + $relPart * 0.4, 1)

    if ($composite -lt 3)  { $v = 'Надёжно'; $cls = 'rel-low' }
    elseif ($composite -lt 6){ $v = 'Средне'; $cls = 'rel-mid' }
    else                   { $v = 'Рискованно'; $cls = 'rel-high' }

    return [pscustomobject]@{
        Has = $true; Value = $composite; Verdict = $v; Cls = $cls
        RiskScore = $riskScore; NegPct = $negPct; RiskPart = $riskPart; RelPart = $relPart
    }
}

<#
  Сводная карточка «Итоговая надёжность»: одно крупное число 0–10 + вердикт.
  Единый балл складывается из суммы факторов риска (вклад 0.6, показан строкой
  «Риск (баллы)») и доли негативных факторов надёжности ЧЕККО (вклад 0.4).
  Под строкой риска выводится расшифровка — из чего конкретно складывается.
  Если данных нет — возвращает пустую строку (карточка не выводится).
#>
function Get-OverallReliability {
    param([Parameter(Mandatory)]$Data)
    $b = Get-OverallReliabilityBadge -Data $Data
    if (-not $b.Has) { return '' }

    # строка риска
    $riskLine = ''
    if ($null -ne $b.RiskScore) { $riskLine = "<span class=`"oc-item`"><span class=`"oc-k`">Риск</span><b>$( [int]$b.RiskScore ) баллов</b></span>" }

    $riskBar = "<i class=`"oc-rb`" style=`"width:$( [int][math]::Round($b.RiskPart * 10) )%`"></i>"

    # Расшифровка состава: факторы риска (находки) отдельными пунктами.
    $breakdown = ''
    if ($Data.Risk -and @($Data.Risk.Findings).Count -gt 0) {
        $pts = @()
        foreach ($f in @($Data.Risk.Findings)) {
            $pts += "  <span class=`"oc-chip`">$(Get-HtmlSafe $f.Title) <b>+$([int]$f.Points)</b></span>"
        }
        if ($pts.Count -gt 0) {
            $breakdown = "<div class=`"oc-breakdown`"><span class=`"oc-bk`">Из чего складывается:</span>$($pts -join '')</div>"
        }
    }

    $relHint = ''
    if ($null -ne $b.NegPct) { $relHint = "Доля негативных факторов надёжности (ЧЕККО): −$([int]$b.NegPct) %." }

    return @"
  <div class="overall-rel">
    <div class="or-left">
      <div class="or-cap">Итоговая надёжность</div>
      <div class="or-big $($b.Cls)">$($b.Value)<span class="or-ten">/10</span></div>
      <div class="or-verdict $($b.Cls)">$($b.Verdict)</div>
    </div>
    <div class="or-right">
      <div class="oc-row"><span class="oc-label">Риск (баллы)</span><span class="oc-bar"><span class="oc-track">$riskBar</span></span>$riskLine</div>
      <div class="or-note">Единый балл 0–10: риск (вес 0.6) и надёжность (вес 0.4). $relHint</div>
      $breakdown
    </div>
  </div>
"@
}

# ─────────────────────────── риски ───────────────────────────

function Get-RiskSection {
    param([Parameter(Mandatory)]$Data)
    $r = $Data.Risk
    $parts = @()

    $parts += '<div class="risk-box">'
    $parts += @"
  <div class="risk-head">
    <span class="lvl $($r.Level)">Риск: $($r.LevelText)</span>
    <span class="score">баллов: $($r.Score) · проверено источников: $($r.Covered) из $($r.TotalSources)</span>
  </div>
"@

    if ($r.Incomplete) {
        $parts += @"
  <div class="risk-item warn" style="background:#FCFAF6">
    <div class="mark"></div>
    <div>
      <div class="t" style="color:#8A6B3F">Проверка неполная — источники ответили не все</div>
      <div class="d">Риск посчитан по тому, что удалось получить ($($r.Covered) из $($r.TotalSources) ключевых источников). Пустые блоки в отчёте означают «не проверено», а не «чисто».</div>
    </div>
  </div>
"@
    }

    if (@($r.Findings).Count -gt 0) {
        foreach ($f in $r.Findings) {
            $cls = if ($f.Critical) { 'crit' } else { 'warn' }
            $title = Get-HtmlSafe $f.Title
            $detail = Get-HtmlSafe $f.Detail
            $parts += @"
  <div class="risk-item $cls">
    <div class="mark"></div>
    <div>
      <div class="t">$title</div>
      <div class="d">$detail</div>
    </div>
  </div>
"@
        }
    } else {
        $parts += '  <div class="risk-clean">Автоматические проверки не выявили факторов риска: банкротства, дисквалификации руководителя, обеспечительных мер ФНС, недоимки и совпадений в перечне 115-ФЗ нет.</div>'
    }

    # Росфинмониторинг/115-ФЗ исключаем из «Не удалось проверить»: по нему
    # в отчёте есть отдельный блок «115 ФЗ и санкционные списки».
    $unav = @($r.Unavailable | Where-Object { $_ -notmatch 'Росфинмониторинг|115-ФЗ|115 ФЗ' })
    if ($unav.Count -gt 0) {
        $list = ($unav | ForEach-Object { Get-HtmlSafe $_ }) -join ', '
        $parts += "  <div class=`"risk-unav`"><b>Не удалось проверить:</b> $list. Это не риск, а пробел в проверке — источники были недоступны.</div>"
    }

    $parts += '</div>'
    return (New-Html $parts)
}

# ─────────────────────────── реквизиты ───────────────────────────

function Get-RequisitesSection {
    param([Parameter(Mandatory)]$Data)
    $s = $Data.Subject
    $e = $Data.Egrul
    $parts = @()

    # учредители
    $foundersHtml = '<span class="thin">Сведений нет</span>'
    if ($e -and @($e.Founders).Count -gt 0) {
        $fparts = @()
        foreach ($f in $e.Founders) {
            $line = Get-HtmlSafe $f.Name
            if ($f.Share) { $line += "<br><span class=`"thin`">$($f.Share) %</span>" }
            if ($f.Inn) { $line += "<br><span class=`"thin`">ИНН $(Get-HtmlSafe $f.Inn)</span>" }
            $fparts += $line
        }
        $foundersHtml = ($fparts -join '<br><br>')
    }

    $okvedExtra = ''
    if ($e -and @($e.ExtraOkved).Count -gt 0) {
        $okvedExtra = "<br><span class=`"thin`">Ещё $($e.ExtraOkved.Count) видов деятельности</span>"
    }

    $addr = if ($s.Address) { Get-HtmlSafe $s.Address } else { '<span class="thin">Сведений нет</span>' }
    $regAuth = if ($e -and $e.RegAuthority) { Get-HtmlSafe $e.RegAuthority } else { '<span class="thin">—</span>' }
    $taxAuth = if ($e -and $e.TaxAuthority) { Get-HtmlSafe $e.TaxAuthority } else { '<span class="thin">—</span>' }
    $sfr = if ($e -and $e.SfrNumber) {
        "$(Get-HtmlSafe $e.SfrNumber)<br><span class=`"thin`">$(Get-HtmlSafe $e.SfrName)</span>"
    } else { '<span class="thin">—</span>' }
    $capital = if ($s.AuthorizedCapital) { Format-Money $s.AuthorizedCapital } else { '<span class="thin">—</span>' }

    $headHtml = '<span class="thin">—</span>'
    if ($s.Type -eq 'ip') {
        $headHtml = '<span class="thin">Не применяется для ИП</span>'
    } elseif ($s.HeadName) {
        $headHtml = (Get-HtmlSafe (Get-TitleCaseName $s.HeadName))
        if ($s.HeadTitle) { $headHtml += "<br><span class=`"thin`">$(Get-HtmlSafe $s.HeadTitle)</span>" }
        if ($e -and $e.HeadInn) { $headHtml += "<br><span class=`"thin`">ИНН $(Get-HtmlSafe $e.HeadInn)</span>" }
    }

    $status = if ($s.Status) { Get-HtmlSafe $s.Status } else { 'Действующая' }
    $modes = 'Не применяется'
    if ($Data.Nalog -and $Data.Nalog.Available -and @($Data.Nalog.TaxModes).Count -gt 0) {
        $modes = (@($Data.Nalog.TaxModes) | ForEach-Object { Get-HtmlSafe $_ }) -join ', '
    }

    $ogrnLabel = if ($s.Type -eq 'ip') { 'ОГРНИП' } else { 'ОГРН' }
    $ogrnVal = Get-HtmlSafe $s.Ogrn
    if ($s.RegDate) { $ogrnVal += "<br><span class=`"thin`">от $($s.RegDate)</span>" }

    $mspVal = if ($s.MspCategory) { Get-HtmlSafe $s.MspCategory } else { '<span class="thin">Не значится</span>' }
    $empHtml = '<span class="thin">нет данных</span>'
    if ($Data.Nalog -and $Data.Nalog.Available -and $Data.Nalog.LatestEmployees) {
        $emp = $Data.Nalog.LatestEmployees
        $empHtml = "$($emp.Count)<br><span class=`"thin`">среднесписочная, $($emp.Year)</span>"
    } elseif ($s.Type -eq 'ip') {
        $empHtml = '<span class="thin">не применимо (ИП)</span>'
    }

    $kppPart = if ($s.Kpp) { " / $(Get-HtmlSafe $s.Kpp)" } else { '' }
    $regDateHtml = if ($s.RegDate) { $s.RegDate } else { '<span class="thin">—</span>' }

    $lastChange = ''
    if ($e -and @($e.Records).Count -gt 0) {
        $lastRec = @($e.Records) | Sort-Object { $_.Date } -Descending | Select-Object -First 1
        $lastChange = @"
    <div class="req-row">
      <div class="k">Последнее изменение</div>
      <div class="v">$(Get-HtmlSafe $lastRec.Date)<br><span class="thin">$(Get-HtmlSafe $lastRec.Reason)</span></div>
    </div>
"@
    }

    $recordsCount = if ($e -and @($e.Records).Count -gt 0) { $e.Records.Count } else { '<span class="thin">—</span>' }

    $balanceRow = ''
    if ($Data.Finance -and $Data.Finance.Available -and $Data.Finance.Assets) {
        $balanceRow = @"
    <div class="req-row">
      <div class="k">Валюта баланса</div>
      <div class="v">$(Format-Money $Data.Finance.Assets -Short)<br><span class="thin">на конец $($Data.Finance.Year) года</span></div>
    </div>
"@
    }

    $today = (Get-Date).ToString('dd.MM.yyyy')

    $parts += @"
<div class="req">
  <div class="req-col">
    <div class="req-row"><div class="k">$ogrnLabel</div><div class="v">$ogrnVal</div></div>
    <div class="req-row"><div class="k">Руководитель</div><div class="v">$headHtml</div></div>
    <div class="req-row"><div class="k">Реестр МСП</div><div class="v">$mspVal</div></div>
    <div class="req-row"><div class="k">Юридический адрес</div><div class="v">$addr</div></div>
    <div class="req-row"><div class="k">Основной вид деятельности</div><div class="v">$(Get-HtmlSafe $s.Okved) $(Get-HtmlSafe $s.OkvedName)$okvedExtra</div></div>
    <div class="req-row"><div class="k">Регистрирующий орган</div><div class="v">$regAuth</div></div>
    <div class="req-row"><div class="k">Спецрежим</div><div class="v">$modes</div></div>
  </div>

  <div class="req-col">
    <div class="req-row"><div class="k">ИНН / КПП</div><div class="v">$(Get-HtmlSafe $s.Inn)$kppPart</div></div>
    <div class="req-row"><div class="k">Учредители</div><div class="v">$foundersHtml</div></div>
    <div class="req-row"><div class="k">Налоговый орган</div><div class="v">$taxAuth</div></div>
    <div class="req-row"><div class="k">Социальный фонд</div><div class="v">$sfr</div></div>
    <div class="req-row"><div class="k">Численность</div><div class="v">$empHtml</div></div>
    <div class="req-row"><div class="k">Уставный капитал</div><div class="v">$capital</div></div>
  </div>

  <div class="req-col">
    <div class="req-row"><div class="k">Статус</div><div class="v">$status</div></div>
    <div class="req-row"><div class="k">Дата регистрации</div><div class="v">$regDateHtml</div></div>
$lastChange
    <div class="req-row"><div class="k">Записей в ЕГРЮЛ</div><div class="v">$recordsCount</div></div>
$balanceRow
    <div class="req-row"><div class="k">Источник</div><div class="v"><span class="thin">ЕГРЮЛ и сервисы ФНС, актуально на $today</span></div></div>
  </div>
</div>
"@
    return (New-Html $parts)
}

# ─────────────────────────── автоматические блоки ───────────────────────────

function Get-FinanceBlock {
    param($Data)
    $f = $Data.Finance
    $parts = @()
    $parts += '<div class="block">'
    $parts += '  <div class="bh"><div class="bt">Финансы</div><span class="tag">авто</span></div>'

    if ($f -and $f.Available) {
        $growthHtml = ''
        if ($null -ne $f.Growth) {
            $cls = if ($f.Growth -ge 0) { 'up' } else { 'down' }
            $arrow = if ($f.Growth -ge 0) { '▲' } else { '▼' }
            $growthHtml = "<span class=`"$cls`">$arrow $($f.Growth) %</span>"
        }
        $rev = Format-Money $f.Revenue -Short
        $parts += "  <div class=`"rowline`"><span class=`"cap`">Выручка $($f.Year)</span><span class=`"num`">$rev</span>$growthHtml</div>"

        # мини-график по двум точкам
        $v1 = [double]$f.RevenuePrev
        $v2 = [double]$f.Revenue
        $maxV = [math]::Max($v1, $v2)
        if ($maxV -le 0) { $maxV = 1 }
        $y1 = [math]::Round(62 - (($v1 / $maxV) * 52))
        $y2 = [math]::Round(62 - (($v2 / $maxV) * 52))
        $lab1 = Format-Money $v1 -Short
        $lab2 = Format-Money $v2 -Short
        $parts += @"
  <div class="spark">
    <svg viewBox="0 0 260 70" preserveAspectRatio="none">
      <defs><linearGradient id="ar" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="#4FA9D6" stop-opacity=".28"/><stop offset="1" stop-color="#4FA9D6" stop-opacity="0"/>
      </linearGradient></defs>
      <path d="M8 $y1 L252 $y2 L252 70 L8 70 Z" fill="url(#ar)"/>
      <path d="M8 $y1 L252 $y2" fill="none" stroke="#2E7FB8" stroke-width="2.2" stroke-linecap="round"/>
      <circle cx="8" cy="$y1" r="3.2" fill="#2E7FB8"/><circle cx="252" cy="$y2" r="3.2" fill="#2E7FB8"/>
    </svg>
  </div>
  <div class="axis"><span>$($f.YearPrev)</span><span>$($f.Year)</span></div>
"@

        $pCls = if ($f.Profit -lt 0) { 'down' } else { 'up' }
        $pGrowth = ''
        if ($null -ne $f.ProfitGrowth) {
            $arrow = if ($f.ProfitGrowth -ge 0) { '▲' } else { '▼' }
            $pGrowth = "<span class=`"$pCls`">$arrow $($f.ProfitGrowth) %</span>"
        }
        $prof = Format-Money $f.Profit -Short
        $margin = if ($null -ne $f.Margin) { "$($f.Margin) %" } else { '—' }
        $parts += "  <div class=`"rowline`" style=`"margin-top:6px`"><span class=`"cap`">Прибыль</span><span class=`"num`">$prof</span>$pGrowth</div>"
        $parts += "  <div class=`"rowline`"><span class=`"cap`">Рентабельность</span><span class=`"num`">$margin</span></div>"
    } else {
        $parts += '  <div class="empty">Отчётность в ГИР БО не опубликована.</div>'
        $parts += '  <div class="txt">Бухгалтерская отчётность за последние периоды отсутствует либо публикация задержана.</div>'
    }
    $parts += '</div>'
    return (New-Html $parts)
}

function Get-NalogBlock {
    param($Data)
    $n = $Data.Nalog
    $f = $Data.Finance
    $parts = @()
    $parts += '<div class="block">'
    $parts += '  <div class="bh"><div class="bt">Налоги и сборы</div><span class="tag">авто</span></div>'

    if ($n -and $n.Available) {
        $taxTotal = if ($n.LatestTax) { Format-Money $n.LatestTax.Total -Short } else { '—' }
        $parts += "  <div class=`"rowline`"><span class=`"cap`">Уплачено налогов и взносов</span><span class=`"num`">$taxTotal</span></div>"

        if ($n.HasArrear) {
            $arr = Format-Money $n.ArrearTotal
            $arrDate = ''
            if ($n.ArrearDate) {
                $arrDate = " на $($n.ArrearDate)"
            } elseif ($n.ArrearYear) {
                $arrDate = " на $($n.ArrearPeriod)/$($n.ArrearYear)"
            }
            $parts += "  <div class=`"rowline`"><span class=`"cap`">Недоимка</span><span class=`"num`" style=`"color:#A9352C`">$arr$arrDate</span></div>"
        } else {
            $parts += '  <div class="rowline"><span class="cap">Недоимка</span><span class="num" style="color:#177954">нет</span></div>'
        }

        $load = '—'
        if ($n.LatestTax -and $f -and $f.Available -and $f.Revenue -gt 0) {
            $load = ('{0:N1} %' -f (($n.LatestTax.Total / $f.Revenue) * 100)).Replace('.', ',')
        }
        $parts += "  <div class=`"rowline`"><span class=`"cap`">Налоговая нагрузка</span><span class=`"num`">$load</span></div>"

        if ($n.LatestTax -and @($n.LatestTax.Items).Count -gt 0) {
            $items = @()
            foreach ($it in @($n.LatestTax.Items | Select-Object -First 3)) {
                $items += (Get-HtmlSafe $it.Name) + ' — ' + (Format-Money $it.Amount -Short)
            }
            $parts += "  <div class=`"txt`"><b>Состав за $($n.LatestTax.Year) год:</b> " + ($items -join '; ') + '</div>'
        }
        if (@($n.TaxModes).Count -gt 0) {
            $m = (@($n.TaxModes) | ForEach-Object { Get-HtmlSafe $_ }) -join ', '
            $parts += "  <div class=`"txt`">Спецрежим: $m</div>"
        }
    } elseif ($n -and $n.Available -and $n.IsIp) {
        $parts += '  <div class="empty">ФНС не публикует разбивку налогов по видам для ИП.</div>'
        if (@($n.TaxModes).Count -gt 0) {
            $m = (@($n.TaxModes) | ForEach-Object { Get-HtmlSafe $_ }) -join ', '
            $parts += "  <div class=`"txt`">Спецрежим: $m</div>"
        } else {
            $parts += '  <div class="txt">Сведения о спецрежиме не опубликованы.</div>'
        }
        $parts += '  <div class="txt">Проверьте задолженность в личном кабинете ФНС или по справке о расчётах.</div>'
    } else {
        $reason = if ($n) { $n.Reason } else { 'источник недоступен' }
        $parts += "  <div class=`"empty`">Сведения ФНС недоступны: $(Get-HtmlSafe $reason).</div>"
    }
    $parts += '</div>'
    return (New-Html $parts)
}

function Get-LinksBlock {
    param($Data)
    $s = $Data.Subject
    $ck = $Data.Checko
    $comp = if ($ck) { $ck.Company } else { $null }
    $parts = @()
    $parts += '<div class="block">'
    $parts += '  <div class="bh"><div class="bt">Руководители и учредители</div><span class="tag">авто</span></div>'

    # Руководитель: ФИО + ИНН (из ЧЕККО, если доступно; иначе из карточки ЕГРЮЛ)
    if ($comp -and $comp.HeadFio) {
        $headName = Get-TitleCaseName $comp.HeadFio
        $headInn = $comp.HeadInn
        $parts += "  <div class=`"rowline`"><span class=`"cap`">Руководитель</span><span class=`"num`">$(Get-HtmlSafe $headName)$(if ($headInn) { " · ИНН $(Get-HtmlSafe $headInn)" })</span></div>"
    } elseif ($s.HeadName) {
        $headName = Get-TitleCaseName $s.HeadName
        $parts += "  <div class=`"rowline`"><span class=`"cap`">Руководитель</span><span class=`"num`">$(Get-HtmlSafe $headName)$(if ($s.HeadTitle) { ", $(Get-HtmlSafe $s.HeadTitle.ToLower())" })</span></div>"
    }

    # Учредители: ФИО + ИНН (из ЧЕККО Company.Founders или из выписки ЕГРЮЛ)
    $founders = @()
    if ($comp -and @($comp.Founders).Count -gt 0) {
        $founders = @($comp.Founders)
    } elseif ($Data.Egrul -and @($Data.Egrul.Founders).Count -gt 0) {
        $founders = @($Data.Egrul.Founders)
    }

    if ($founders.Count -gt 0) {
        foreach ($fo in $founders) {
            $nm = Get-HtmlSafe (Get-TitleCaseName $fo.ФИО)
            if (-not $nm) { $nm = Get-HtmlSafe ($fo.НаимПолн -or $fo.Name) }
            $inn = $fo.ИНН
            if (-not $inn) { $inn = '' }
            $parts += "  <div class=`"rowline`"><span class=`"cap`">Учредитель</span><span class=`"num`">$nm$(if ($inn) { " · ИНН $(Get-HtmlSafe $inn)" })</span></div>"
        }
    } else {
        $parts += '  <div class="empty">Учредители не отражены в открытых данных.</div>'
    }
    $parts += '</div>'
    return (New-Html $parts)
}

function Get-BankruptcyBlock {
    param($Data)
    $b = $Data.Bankruptcy
    $parts = @()
    $parts += '<div class="block">'
    $parts += '  <div class="bh"><div class="bt">Банкротство</div><span class="tag">авто</span></div>'

    # Реальное банкротство из арбитражных дел (категория/тип «банкротство»,
    # исход «признан банкротом», где компания — ответчик). источник: ЧЕККО/резерв.
    $arb = if ($Data.Checko -and $Data.Checko.LegalCases) { $Data.Checko.LegalCases } else { $null }
    $arbCases = if ($arb) { @($arb.Cases) } else { @() }
    $bkCases = @()
    foreach ($c in $arbCases) {
        $isBk = $false
        # резерв: Category / Outcome
        if ($c.Category -match '(?i)банкротств|несостоятельн|bankrupt') { $isBk = $true }
        # ЧЕККО: Тип 'Б' или исход
        elseif ($c.Тип -eq 'Б') { $isBk = $true }
        elseif ($c.ИсходТекст -match '(?i)банкрот|несостоятельн|конкурсн') { $isBk = $true }
        elseif ($c.Outcome -match '(?i)банкрот|несостоятельн|конкурсн') { $isBk = $true }
        if ($isBk) { $bkCases += $c }
    }

    $arbBkFound = ($bkCases.Count -gt 0)

    # официальный источник (ЕФРСБ/резерв) отвечал?
    $srcBkFound = ($b -and $b.Available -and $b.Found)

    if ($srcBkFound -or $arbBkFound) {
        $totalMsg = ''
        if ($srcBkFound) {
            $totalMsg = " публикаций: $($b.Total)"
        } elseif ($arbBkFound) {
            $totalMsg = " дела: $($bkCases.Count)"
        }
        $parts += "  <div class=`"empty`" style=`"background:#FBEDEC;color:#A9352C`">Найдено признаков банкротства$totalMsg.</div>"
        if ($arbBkFound) {
            foreach ($c in @($bkCases | Select-Object -First 3)) {
                $num = Get-HtmlSafe $c.Номер
                if (-not $num) { $num = Get-HtmlSafe $c.Number }
                $srcTxt = if ($c.ИсходТекст) { Get-HtmlSafe $c.ИсходТекст } elseif ($c.Outcome) { Get-HtmlSafe $c.Outcome } else { '' }
                $parts += "  <div class=`"rowline`"><span class=`"cap`">$num</span><span class=`"num`">$srcTxt</span></div>"
            }
            $parts += '  <div class="txt">Арбитражное дело о банкротстве (несостоятельности) с участием компании.</div>'
        }
    } elseif ($b -and $b.Available) {
        $parts += '  <div class="empty">Дела о банкротстве по открытым данным не выявлены.</div>'
        if ($b.Mode -eq 'demo') {
            $parts += '  <div class="txt">Необходима перепроверка на сайте ЕФРСБ.</div>'
        }
    } else {
        $reason = if ($b) { $b.Reason } else { 'источник недоступен' }
        $parts += "  <div class=`"empty`">Источник недоступен: $(Get-HtmlSafe $reason).</div>"
        if ($arb -and $arb.Checked) {
            $parts += '  <div class="txt">Арбитражные дела о банкротстве не отмечены по данным картотеки арбитражных дел.</div>'
        }
    }
    if ($srcBkFound -or $b -and $b.Available) { $parts += '  <div class="pillrow"><a class="p on" href="https://fedresurs.ru/" target="_blank" rel="noopener">fedresurs.ru</a></div>' }
    $parts += '</div>'
    return (New-Html $parts)
}

function Get-SanctionsBlock {
    param($Data)
    $sn = $Data.Sanctions
    $parts = @()
    $parts += '<div class="block">'
    $parts += '  <div class="bh"><div class="bt">115 ФЗ и санкционные списки</div><span class="tag">авто</span></div>'
    if ($sn -and $sn.Checked) {
        if ($sn.Found) {
            $parts += '  <div class="empty" style="background:#FBEDEC;color:#A9352C">Возможное совпадение в перечне 115-ФЗ.</div>'
            $names = (@($sn.Matches) | ForEach-Object { Get-HtmlSafe $_.Name }) -join ', '
            $parts += "  <div class=`"txt`">$names</div>"
        } else {
            $parts += '  <div class="empty">Совпадений не найдено — перечень 115-ФЗ.</div>'
            $parts += '  <div class="txt">Проверены руководитель и учредители по ФИО, а также ИНН организации.</div>'
        }
    } else {
        $parts += '  <div class="empty">Совпадений в перечне 115-ФЗ не выявлено.</div>'
        $parts += '  <div class="txt">Необходима перепроверка на сайте Росфинмониторинга.</div>'
        $parts += '  <div class="pillrow"><a class="p on" href="https://www.fedsfm.ru/TerroristSearch" target="_blank" rel="noopener">Перечень 115-ФЗ</a></div>'
    }
    $parts += '</div>'
    return (New-Html $parts)
}

function Get-DisqualifiedBlock {
    param($Data)
    $dq = $Data.Disqualified
    $parts = @()
    $parts += '<div class="block">'
    $parts += '  <div class="bh"><div class="bt">Дисквалификация руководителя и учредителей</div><span class="tag">авто</span></div>'
    if ($dq -and $dq.Checked) {
        if ($dq.Found) {
            $parts += '  <div class="empty" style="background:#FBEDEC;color:#A9352C">Есть лица в реестре дисквалифицированных.</div>'
            foreach ($rec in @($dq.Records)) {
                $who = Get-HtmlSafe $rec.Fio
                $role = if ($rec.Role) { Get-HtmlSafe $rec.Role } else { '' }
                $org = if ($rec.Org) { Get-HtmlSafe $rec.Org } else { '' }
                $endTxt = if ($rec.End) { Get-HtmlSafe $rec.End } else { '' }
                $parts += "  <div class=`"rowline`"><span class=`"cap`">$who$(if ($role) { " ($role)" })</span><span class=`"num`">до $endTxt</span></div>"
                if ($org) { $parts += "  <div class=`"txt`">$org$(if ($rec.Position) { " — $(Get-HtmlSafe $rec.Position)" })</div>" }
            }
            $parts += '  <div class="txt">Проверены руководитель и учредители по реестру дисквалифицированных лиц ФНС.</div>'
        } else {
            $parts += '  <div class="empty">В реестре дисквалифицированных лиц записи нет.</div>'
            $namesOk = @($dq.Names | Where-Object { $_.Fio } | ForEach-Object { Get-TitleCaseName $_.Fio } | Where-Object { $_ })
            if ($namesOk.Count -gt 0) {
                $namesList = ($namesOk -join ', ')
                $parts += "  <div class=`"txt`">Проверены: $namesList.</div>"
            }
        }
    } else {
        $reason = if ($dq -and $dq.Reason) { $dq.Reason } else { 'нет сведений' }
        $parts += "  <div class=`"empty`">Не проверено: $(Get-HtmlSafe $reason).</div>"
    }
    $parts += '</div>'
    return (New-Html $parts)
}

function Get-RestraintBlock {
    param($Data)
    $rm = $Data.Restraint
    $parts = @()
    $parts += '<div class="block">'
    $parts += '  <div class="bh"><div class="bt">Обеспечительные меры ФНС</div><span class="tag">авто</span></div>'
    if ($rm -and $rm.Checked) {
        if ($rm.Found) {
            $parts += "  <div class=`"empty`" style=`"background:#FBEDEC;color:#A9352C`">Записей в реестре: $($rm.Count). Имущество или счета могут быть под арестом.</div>"
            $recs = @($rm.Records)
            if ($recs.Count -gt 0) {
                $trs = @()
                foreach ($rec in $recs) {
                    $name = Get-HtmlSafe $rec.ASSET_NAME
                    $reason = Get-HtmlSafe $rec.STOP_REASON
                    $sdate = if ($rec.STOP_DATE) { ([string]$rec.STOP_DATE).Trim(' 00:00:00') } else { '—' }
                    $cdate = if ($rec.CNCL_DATE) { ([string]$rec.CNCL_DATE).Trim(' 00:00:00') } else { '—' }
                    $trs += "    <tr><td>$name</td><td>$sdate</td><td>$reason</td><td>$cdate</td></tr>"
                }
                $parts += "  <details class=`"details`"><summary>Подробно ($($recs.Count))</summary><div class=`"dlist dtable`"><table class=`"dt`"><thead><tr><th>Имущество/счёт</th><th>Начало ареста</th><th>Основание</th><th>Снятие</th></tr></thead><tbody>" + ($trs -join "`n") + "</tbody></table></div></details>"
            }
        } else {
            $parts += '  <div class="empty">Записей нет — реестр обеспечительных мер.</div>'
        }
    } else {
        $parts += '  <div class="empty">Реестр недоступен.</div>'
    }
    $parts += '</div>'
    return (New-Html $parts)
}

function Get-LeaseBlock {
    param($Data)
    $lf = $Data.LeaseFacts
    $ckFed = if ($Data.Checko -and $Data.Checko.Fedresurs) { $Data.Checko.Fedresurs } else { $null }
    $parts = @()
    $parts += '<div class="block">'
    $parts += '  <div class="bh"><div class="bt">Существенные факты и лизинг</div><span class="tag">авто</span></div>'

    # Вспомогательная функция: классификация по типу события. «Прекращение договора» ->
    # завершённый договор, «Заключение»/«Изменение» -> действующий. Считаем по событиям
    # (публикациям), а не по уникальным договорам.
    $items = @()
    $total = 0
    $lease = 0

    # Лизинг и существенные факты берём из Федресурса (ЕФРСФДЮЛ) через ЧЕККО —
    # в нём есть публикации организаций, включая договоры лизинга. Прежний путь
    # (API ЕФРСБ напрямую) оставляем как запасной.
    if ($ckFed -and $ckFed.Checked) {
        $total = if ($null -ne $ckFed.Total) { [int]$ckFed.Total } else { 0 }
        $lease = if ($null -ne $ckFed.Lease) { [int]$ckFed.Lease } else { 0 }
        $items = @($ckFed.Items)
    } elseif ($lf -and $lf.Available) {
        $total = if ($null -ne $lf.Total) { [int]$lf.Total } else { 0 }
        $lease = if ($null -ne $lf.Lease) { [int]$lf.Lease } else { 0 }
        $items = @($lf.Items)
    }

    if ($ckFed -and $ckFed.Checked -or ($lf -and $lf.Available)) {
        # Лизинговые публикации: сообщения о договорах финансовой аренды.
        $leaseItems = @($items | Where-Object {
            $_.IsLease -or ($_.TypeName -match 'лизинг') -or ($_.Type -match 'лизинг') -or ($_.Message -match 'лизинг') -or ($_.Category -match 'лизинг')
        })

        # Договор лизинга = событие «Заключение договора финансовой аренды» (ЧЕККО
        # считает по ним число договоров). Изменения и прекращения — те же договоры.
        $concluded = @($leaseItems | Where-Object {
            ($_.TypeName -match 'Заключение') -or ($_.Type -match '^FinancialLease') -or ($_.Message -match 'Заключение')
        })
        $stopped = @($leaseItems | Where-Object {
            $_.IsStopped -or ($_.TypeName -match 'Прекращен') -or ($_.Message -match 'Прекращен')
        })

        $leaseTotal = $concluded.Count           # договоров лизинга (заключений)
        $leaseActive = [Math]::Max(0, $leaseTotal - $stopped.Count)  # действующих

        $parts += "  <div class=`"rowline`"><span class=`"cap`">Всего публикаций на Федресурсе</span><span class=`"num`">$total</span></div>"
        $parts += "  <div class=`"rowline`"><span class=`"cap`">Договоров лизинга</span><span class=`"num`">$leaseTotal</span></div>"
        $parts += "  <div class=`"rowline`"><span class=`"cap`">Действующие договоры</span><span class=`"num`">$leaseActive</span></div>"
        if ($stopped.Count -gt 0) {
            $parts += "  <div class=`"rowline`"><span class=`"cap`">Сообщений о прекращении</span><span class=`"num`" style=`"color:#A9352C;font-weight:700`">$($stopped.Count)</span></div>"
            $parts += '  <div class="txt" style="color:#A9352C">Есть прекращение договора лизинга. Требует проверки: плановое завершение или расторжение (критично) определяет пользователь на сайте источника.</div>'
        } else {
            $parts += "  <div class=`"rowline`"><span class=`"cap`">Сообщений о прекращении</span><span class=`"num`">$($stopped.Count)</span></div>"
        }

        # Полная проверка договоров — на сайте Федресурса (по нему ЧЕККО считает
        # публикации; в деталях виден лизингодатель, срок, предмет, основание).
        $parts += '  <div class="pillrow"><a class="p on" href="https://fedresurs.ru/" target="_blank" rel="noopener">fedresurs.ru</a></div>'
    } else {
        $parts += '  <div class="empty">Публикации о существенных фактах и лизинге отсутствуют либо источник временно недоступен.</div>'
    }

    $parts += '</div>'
    return (New-Html $parts)
}

function Get-LicensesBlock {
    param($Data)
    $parts = @()
    $parts += '<div class="block">'
    $ck = $Data.Checko
    # Лицензии берём из ЧЕККО (Company.Licenses) — там есть сведения по
    # лицензируемым видам из отраслевых реестров. Тег «авто», если ЧЕККО дал данные;
    # «вручную» — только когда ЧЕККО недоступен (нет ключа).
    $lic = if ($ck -and $ck.Company) { @($ck.Company.Licenses) } else { @() }
    if ($lic.Count -gt 0) {
        $parts += '  <div class="bh"><div class="bt">Лицензии</div><span class="tag">авто</span></div>'
        $rows = @()
        foreach ($l in $lic | Select-Object -First 6) {
            $org = if ($l.ЛицОрг) { Get-HtmlSafe $l.ЛицОрг } else { '' }
            $dt = if ($l.Дата) { Get-HtmlSafe $l.Дата } else { '' }
            $acts = if (@($l.ВидДеят).Count -gt 0) { (@($l.ВидДеят) | Select-Object -First 2 | ForEach-Object { Get-HtmlSafe $_ }) -join '; ' } else { '' }
            $parts += "  <div class=`"rowline`"><span class=`"cap`">Лицензия</span><span class=`"num`">$(Get-HtmlSafe $l.Номер) $dt</span></div>"
            if ($org) { $parts += "  <div class=`"txt`">$org</div>" }
            if ($acts) { $parts += "  <div class=`"txt`">$acts</div>" }
        }
        if (@($lic).Count -gt 6) {
            $parts += "  <div class=`"txt`">… и ещё $(@($lic).Count - 6) лицензий.</div>"
        }
    } elseif ($ck -and $ck.Available) {
        # ЧЕККО работает, но по этой организации лицензий не нашёл — это проверено
        # автоматически, а не «нужна ручная проверка».
        $parts += '  <div class="bh"><div class="bt">Лицензии</div><span class="tag">авто</span></div>'
        $parts += '  <div class="empty">Лицензии не найдены.</div>'
    } else {
        $parts += '  <div class="bh"><div class="bt">Лицензии</div><span class="tag manual">вручную</span></div>'
        $parts += '  <div class="empty">Данные по лицензиям не получены — проверьте в отраслевых реестрах лицензирующих органов (с учётом ОКВЭД организации).</div>'
    }
    $parts += '</div>'
    return (New-Html $parts)
}

function Get-AutoBlocks {
    param([Parameter(Mandatory)]$Data)
    $parts = @()
    $parts += '<div class="blocks">'
    $parts += (Get-FinanceBlock -Data $Data)
    $parts += (Get-NalogBlock -Data $Data)
    $parts += (Get-LinksBlock -Data $Data)
    $parts += (Get-BankruptcyBlock -Data $Data)
    $parts += (Get-DisqualifiedBlock -Data $Data)
    $parts += (Get-RestraintBlock -Data $Data)
    $parts += (Get-SanctionsBlock -Data $Data)
    $parts += (Get-LeaseBlock -Data $Data)
    $parts += (Get-LicensesBlock -Data $Data)
    $parts += '</div>'
    return (New-Html $parts)
}

# ─────────────────────────── ручные проверки ───────────────────────────

function Get-ManualSection {
    <#
      Блок «Требует вашей проверки». Если данные ЧЕККО собраны — часть проверок
      (арбитраж, ФССП, госзакупки/РНП, проверки органов) автоматизирована и
      показывается с реальными числами (тег «авто»). Остаются ручными только
      те, у которых в ЧЕККО нет данных: суды общей юрисдикции, залоги.
      Без ЧЕККО — всё как раньше «вручную» с ссылками.
    #>
    param([Parameter(Mandatory)]$Data)
    $s = $Data.Subject
    $inn = Get-HtmlSafe $s.Inn
    $q = [Uri]::EscapeDataString($s.Inn)
    $ck = $Data.Checko
    $parts = @()

    $parts += '<div class="blocks">'

    $auto = ($ck -and $ck.Available)
    # Резерв: даже если ЧЕККО недоступен (лимит/сбой), арбитраж/ФССП могли
    # быть получены из bank-checkup — тогда блок показываем как «авто».
    $hasBankCases = ($ck -and $ck.LegalCases -and $ck.LegalCases.Checked)
    $hasBankEnf   = ($ck -and $ck.Enforcements -and $ck.Enforcements.Checked)

    if (($auto -or $hasBankCases) -and $ck.LegalCases) {
        $lc = $ck.LegalCases
        $total = $lc.Total
        $active = @($lc.Active).Count
        $sum = if ($lc.SumClaims) { Format-Money $lc.SumClaims -Short } else { '—' }
        $srcTag = if ($lc.Source -eq 'bank-checkup') { 'bank-checkup (КАД)' } else { 'Картотека арбитражных дел (ЧЕККО)' }

        # Разбивка по ролям: ответчик / истец / другое (компания как третье лицо,
        # либо нельзя определить). Суммы и число дел в каждой категории.
        $innRaw = $s.Inn
        $casesAll = @($lc.Cases)
        $sumDef = 0.0; $sumPl = 0.0; $sumOther = 0.0
        $cntDef = 0; $cntPl = 0; $cntOther = 0
        foreach ($c in $casesAll) {
            $isDef = $false; $isPl = $false
            if ($null -ne $c.Role) {
                if ("$($c.Role)" -match '(?i)defendant|ответчик') { $isDef = $true }
                elseif ("$($c.Role)" -match '(?i)plaintiff|истец') { $isPl = $true }
            } else {
                if ($c.Ответ) { $isDef = (("$($c.Ответ | ConvertTo-Json -Compress -Depth 3)") -match [regex]::Escape("$innRaw")) }
                if ($c.Ист)    { $isPl  = (("$($c.Ист | ConvertTo-Json -Compress -Depth 3)") -match [regex]::Escape("$innRaw")) }
            }
            $claim = 0.0
            if ($null -ne $c.Claim) { $claim = [double]$c.Claim }
            elseif ($null -ne $c.СуммИск) { $claim = [double]$c.СуммИск }
            if ($isDef) { $sumDef += $claim; $cntDef++ }
            elseif ($isPl) { $sumPl += $claim; $cntPl++ }
            else { $sumOther += $claim; $cntOther++ }
        }

        # Таблица «Подробно» со всеми делами
        $details = ''
        if ($casesAll.Count -gt 0) {
            $trs = @()
            foreach ($c in $casesAll) {
                $cNum = Get-HtmlSafe $(if ($c.Number) { $c.Number } elseif ($c.Номер) { $c.Номер } else { '—' })
                $cDate = Get-HtmlSafe $(if ($c.Date) { $c.Date } elseif ($c.Дата) { $c.Дата } else { '—' })
                $cCourt = Get-HtmlSafe $(if ($c.Court) { $c.Court } elseif ($c.Суд) { $c.Суд } else { '' })
                $cClaim = 0.0
                if ($null -ne $c.Claim) { $cClaim = [double]$c.Claim } elseif ($null -ne $c.СуммИск) { $cClaim = [double]$c.СуммИск }
                $cClaimTxt = $(if ($cClaim -gt 0) { Format-Money $cClaim -Short } else { '—' })
                $cRoleTxt = ''
                if ("$($c.Role)" -match 'defendant') { $cRoleTxt = 'Ответчик' }
                elseif ("$($c.Role)" -match 'plaintiff') { $cRoleTxt = 'Истец' }
                elseif ($c.Ист -and (("$($c.Ист | ConvertTo-Json -Compress -Depth 3)") -match [regex]::Escape("$innRaw"))) { $cRoleTxt = 'Истец' }
                elseif ($c.Ответ -and (("$($c.Ответ | ConvertTo-Json -Compress -Depth 3)") -match [regex]::Escape("$innRaw"))) { $cRoleTxt = 'Ответчик' }
                else { $cRoleTxt = 'Другое' }
                $cStatus = Get-HtmlSafe $(if ($c.Outcome) { $c.Outcome } elseif ($c.ИсходТекст) { $c.ИсходТекст } else { '' })
                $trs += "    <tr><td>$cNum</td><td>$cDate</td><td>$cCourt</td><td>$cRoleTxt</td><td>$cClaimTxt</td><td>$cStatus</td></tr>"
            }
            $details = "  <details class=`"details`"><summary>Подробно ($($casesAll.Count))</summary><div class=`"dlist dtable`"><table class=`"dt`"><thead><tr><th>Номер</th><th>Дата</th><th>Суд</th><th>Роль</th><th>Сумма</th><th>Исход</th></tr></thead><tbody>`n$($trs -join "`n")`n</tbody></table></div></details>"
        }

        $parts += @"
<div class="manual-block">
  <div class="bh"><div class="bt">Арбитражные дела</div><span class="tag">авто</span></div>
  <div class="rowline"><span class="cap">Всего дел</span><span class="num">$total</span></div>
  <div class="rowline"><span class="cap">Актуальных (незавершённых)</span><span class="num">$active</span></div>
  <div class="txt" style="margin-top:8px;font-weight:600">Разбивка по ролям</div>
  <div class="rowline"><span class="cap">Ответчик</span><span class="num">$cntDef дел · $(if ($sumDef -gt 0) { Format-Money $sumDef -Short } else { '—' })</span></div>
  <div class="rowline"><span class="cap">Истец</span><span class="num">$cntPl дел · $(if ($sumPl -gt 0) { Format-Money $sumPl -Short } else { '—' })</span></div>
  <div class="rowline"><span class="cap">Другое</span><span class="num">$cntOther дел · $(if ($sumOther -gt 0) { Format-Money $sumOther -Short } else { '—' })</span></div>
  <div class="txt">Источник: $srcTag.</div>
$details
</div>
"@
    } else {
        $parts += @"
<div class="manual-block">
  <div class="bh"><div class="bt">Арбитражные дела</div><span class="tag manual">вручную</span></div>
  <div class="empty">Картотека арбитражных дел защищена капчей — нужна ручная проверка.</div>
  <div class="pillrow">
    <a class="p on" href="https://kad.arbitr.ru/" target="_blank" rel="noopener">Открыть kad.arbitr.ru</a>
    <span class="p">искать по ИНН $inn</span>
  </div>
</div>
"@
    }

    # Суды общей юрисдикции — исключены из отчёта по решению пользователя.
    # Код сохранён как запасной путь (вручную). Раскомментируйте, если вернуть.
    # $parts += @"
# <div class="manual-block">
#   <div class="bh"><div class="bt">Суды общей юрисдикции</div><span class="tag manual">вручную</span></div>
#   <div class="empty">Единого открытого реестра нет — проверяется на двух сайтах.</div>
#   <div class="pillrow">
#     <a class="p on" href="https://sudrf.ru/" target="_blank" rel="noopener">Суды РФ</a>
#     <a class="p" href="https://xn--90afdbaav0bd1afy6eub5d.xn--p1ai/" target="_blank" rel="noopener">Судебные решения.рф</a>
#   </div>
# </div>
# "@

    # Госзакупки и РНП: ЧЕККО даёт контракты и признак РНП из карточки
    if ($auto) {
        $lc2 = $ck.Contracts
        $rnp = if ($ck.Company -and $ck.Company.NedoPost) { 'включена' } else { 'не в реестре' }
        $contr = if ($lc2) { $lc2.Total } else { '—' }
        $sumC = if ($lc2 -and $lc2.SumPrice) { Format-Money $lc2.SumPrice -Short } else { '—' }
        $parts += @"
<div class="manual-block">
  <div class="bh"><div class="bt">Госзакупки и РНП</div><span class="tag">авто</span></div>
  <div class="rowline"><span class="cap">Контрактов (44-ФЗ, поставщик)</span><span class="num">$contr</span></div>
  <div class="rowline"><span class="cap">Сумма контрактов</span><span class="num">$sumC</span></div>
  <div class="rowline"><span class="cap">Реестр недобросовестных поставщиков</span><span class="num">$(if ($ck.Company -and $ck.Company.NedoPost) { 'В реестре' } else { 'не найдена' })</span></div>
  <div class="pillrow">
    <a class="p on" href="https://zakupki.gov.ru/epz/order/extendedsearch/results.html?searchString=$q" target="_blank" rel="noopener">Контракты</a>
    <a class="p" href="https://zakupki.gov.ru/epz/dishonestsupplier/search/results.html?searchString=$q" target="_blank" rel="noopener">РНП</a>
  </div>
</div>
"@
    } else {
        $parts += @"
<div class="manual-block">
  <div class="bh"><div class="bt">Госзакупки и РНП</div><span class="tag manual">вручную</span></div>
  <div class="empty">Единая информационная система: контракты и реестр недобросовестных поставщиков.</div>
  <div class="pillrow">
    <a class="p on" href="https://zakupki.gov.ru/epz/order/extendedsearch/results.html?searchString=$q" target="_blank" rel="noopener">Контракты</a>
    <a class="p" href="https://zakupki.gov.ru/epz/dishonestsupplier/search/results.html?searchString=$q" target="_blank" rel="noopener">РНП</a>
  </div>
</div>
"@
    }

    # Залоги — исключены из отчёта по решению пользователя. Код сохранён как
    # запасной путь (вручную). Раскомментируйте, если вернуть.
    # $parts += @"
# <div class="manual-block">
#   <div class="bh"><div class="bt">Залоги движимого имущества</div><span class="tag manual">вручную</span></div>
#   <div class="empty">Реестр уведомлений о залоге — проверка по ИНН залогодателя.</div>
#   <div class="pillrow">
#     <a class="p on" href="https://www.reestr-zalogov.ru/search/index" target="_blank" rel="noopener">reestr-zalogov.ru</a>
#   </div>
# </div>
# "@

    # ФССП — автоматизирован через ЧЕККО, если есть ключ; резерв — bank-checkup
    if ($auto -or $hasBankEnf) {
        $fs = $ck.Enforcements
        if ($fs) {
            $cnt = $fs.Count
            $sumn = Format-Money $fs.Sum -Short
            $remn = Format-Money $fs.Remaining -Short
            $details = ''
            $items = @($fs.Items)
            if ($items.Count -gt 0) {
                $trs = @()
                if ($fs.Source -eq 'bank-checkup') {
                    # bank-checkup: свои имена полей (number/subject/debt/remaining)
                    foreach ($it in $items) {
                        $num = Get-HtmlSafe $it.Number
                        $d = if ($it.Date) { Get-HtmlSafe $it.Date } else { '—' }
                        $subj = Get-HtmlSafe $it.Subject
                        $sum = if ($null -ne $it.Debt) { Format-Money $it.Debt -Short } else { '—' }
                        $ost = if ($null -ne $it.Remaining) { Format-Money $it.Remaining -Short } else { '—' }
                        $trs += "    <tr><td>$num</td><td>$d</td><td>$subj</td><td>$sum</td><td>$ost</td></tr>"
                    }
                } else {
                    foreach ($it in $items) {
                        $num = Get-HtmlSafe $it.ИспПрНомер
                        $d = if ($it.ИспПрДата) { Get-HtmlSafe $it.ИспПрДата } else { '—' }
                        $subj = Get-HtmlSafe $it.ПредмИсп
                        $sum = if ($null -ne $it.СумДолг) { Format-Money $it.СумДолг -Short } else { '—' }
                        $ost = if ($null -ne $it.ОстЗадолж) { Format-Money $it.ОстЗадолж -Short } else { '—' }
                        $trs += "    <tr><td>$num</td><td>$d</td><td>$subj</td><td>$sum</td><td>$ost</td></tr>"
                    }
                }
                $details = "  <details class=`"details`"><summary>Подробно ($cnt)</summary><div class=`"dlist dtable`"><table class=`"dt`"><thead><tr><th>Номер</th><th>Дата</th><th>Предмет</th><th>Сумма долга</th><th>Остаток</th></tr></thead><tbody>`n$($trs -join "`n")`n</tbody></table></div></details>"
            }
            $srcTag = if ($fs.Source -eq 'bank-checkup') { 'bank-checkup (ФССП)' } else { 'ФССП (ЧЕККО)' }
            $parts += @"
<div class="manual-block">
  <div class="bh"><div class="bt">Исполнительные производства (ФССП)</div><span class="tag">авто</span></div>
  <div class="rowline"><span class="cap">Производств</span><span class="num">$cnt</span></div>
  <div class="rowline"><span class="cap">Сумма долгов</span><span class="num">$sumn</span></div>
  <div class="rowline"><span class="cap">Остаток задолженности</span><span class="num">$remn</span></div>
  <div class="pillrow">
    <a class="p on" href="https://fssp.gov.ru/iss/ip" target="_blank" rel="noopener">fssp.gov.ru</a>
  </div>
$details
</div>
"@
        } else {
            $parts += @"
<div class="manual-block">
  <div class="bh"><div class="bt">Исполнительные производства (ФССП)</div><span class="tag manual">вручную</span></div>
  <div class="empty">Сведения ФССП не получены — проверьте на официальном сайте.</div>
  <div class="pillrow">
    <a class="p on" href="https://fssp.gov.ru/iss/ip" target="_blank" rel="noopener">fssp.gov.ru</a>
  </div>
</div>
"@
        }
    } else {
        $parts += @"
<div class="manual-block">
  <div class="bh"><div class="bt">Исполнительные производства (ФССП)</div><span class="tag manual">вручную</span></div>
  <div class="empty">Проверяется на официальном сайте ФССП по ИНН организации.</div>
  <div class="pillrow">
    <a class="p on" href="https://fssp.gov.ru/iss/ip" target="_blank" rel="noopener">fssp.gov.ru</a>
  </div>
</div>
"@
    }

    $parts += '</div>'
    return (New-Html $parts)
}

# ─────────────────────────── подписка ───────────────────────────

function Get-SubscriptionBlocks {
    <#
      Блок «Доступно по подписке». Если задан ключ ЧЕККО и данные собраны —
      рендерим РЕАЛЬНЫЕ сведения (связи/бенефициары, история, риски, надёжность,
      проверки органов). Тег ставим «авто», источник — ЧЕККО.
      Без ЧЕККО остаёмся на статичном блоке «по подписке Контур.Фокус» (запасной путь).
    #>
    param($Data)

    $ck = $Data.Checko
    if ($ck -and $ck.Available) {
        return (Get-CheckoSubscriptionBlocks -Data $Data)
    }

    $items = @(
        @{ Title = 'Скоринг надёжности'; Note = 'Готовый балл надёжности с разбивкой по факторам.' },
        @{ Title = 'Бенефициары'; Note = 'Конечные владельцы по цепочке участия. В ЕГРЮЛ видны только прямые учредители.' },
        @{ Title = 'История участников'; Note = 'Смены учредителей и руководителей за всё время существования.' },
        @{ Title = 'Правовые риски'; Note = 'Массовость адреса и руководителя, недостоверность сведений, негативная история.' },
        @{ Title = '28 перечней недобросовестности'; Note = 'Сводка признаков из официальных и отраслевых перечней.' },
        @{ Title = 'Проверки контролирующих органов'; Note = 'Проверки ФНС, Роструда, Роспотребнадзора, МЧС и решения по ним.' },
        @{ Title = 'Связанные компании'; Note = 'Аффилированность по адресу, телефону, руководителю и учредителям.' }
    )
    $lock = Get-LockSvg
    $parts = @()
    $parts += '<div class="blocks">'
    foreach ($i in $items) {
        $title = Get-HtmlSafe $i.Title
        $note = Get-HtmlSafe $i.Note
        $parts += @"
  <div class="block">
    <div class="bh"><div class="bt">$title</div><span class="tag sub">подписка</span></div>
    <div class="sub-required">
      <span class="lock">$lock Требуется платная подписка</span>
      <div class="sub-note">$note</div>
    </div>
  </div>
"@
    }
    $parts += '</div>'
    return (New-Html $parts)
}

<#
  Рендер блоков «по подписке» из реальных данных ЧЕККО.
  Использует $ck.Company (риски, связи, санкции, РНП, лицензии), Reliability,
  Timeline, Inspections. При отсутствии отдельных данных пишем «нет данных/не проверено».
#>
function Get-CheckoSubscriptionBlocks {
    <#
      Блок «Расширенные сведения» из данных ЧЕККО. Семь карточек.
      Правило: если по конкретной карточке ЧЕККО дал данные — выводим их
      с тегом «авто». Плашка «Требуется подписка Контур.Фокус» появляется
      ТОЛЬКО там, где данных ЧЕККО нет (источник не дал сведений), как
      запасной путь. Никаких сплошных заглушек подписки, если ЧЕККО работает.
    #>
    param($Data)
    $ck = $Data.Checko
    $comp = if ($ck) { $ck.Company } else { $null }
    $lock = Get-LockSvg
    $parts = @()
    $parts += '<div class="blocks">'

    # Блоки «Оценка надёжности» и «Правовые риски» из отчёта убраны по решению
    # пользователя (итоговый балл дублируется сводной карточкой «Итоговая
    # надёжность»). Код оставлен в программе на случай возврата: отключаем
    # флагом ниже.
    $hideRelRisks = $true

    # ── 1. Оценка надёжности (reliability) ──
    $rel = if ($ck) { $ck.Reliability } else { $null }
    if ($rel -and $rel.Checked -and $rel.Balance -and -not $hideRelRisks) {
        $pos = [double]$rel.Balance.Полож
        $warn = [double]$rel.Balance.ТрВним
        $neg = [double]$rel.Balance.Негатив
        # Вердикт по негативу: <30% хорошо, 30–50% средне, >=50% плохо
        if ($neg -lt 30) { $vCls = 'good'; $vIco = '✓'; $vTitle = 'Хорошо'; $vSub = 'Положительные факторы преобладают над негативными' }
        elseif ($neg -lt 50) { $vCls = 'mid'; $vIco = '∼'; $vTitle = 'Средне'; $vSub = 'Есть и сильные стороны, и негативные сигналы' }
        else { $vCls = 'bad'; $vIco = '!'; $vTitle = 'Плохо'; $vSub = 'Негативные факторы доминируют — нужна особая проверка' }
        $vSub = Get-HtmlSafe $vSub

        # Индикаторы
        $scaleVal = if ($null -ne $rel.Scale) { $rel.Scale } else { '—' }
        $nomSt = $nomCls = ''
        if ($rel.Nominal -and $rel.Nominal.Наим) {
            if ($rel.Nominal.Уровень -le 1) { $nomCls = 'pos'; $nomSt = Get-HtmlSafe $rel.Nominal.Наим }
            else { $nomCls = 'warn'; $nomSt = Get-HtmlSafe $rel.Nominal.Наим }
        }
        $finSt = $finCls = ''
        if ($rel.Fins -and $rel.Fins.Наим) {
            if ($rel.Fins.Уровень -le 2) { $finCls = 'pos'; $finSt = Get-HtmlSafe $rel.Fins.Наим }
            elseif ($rel.Fins.Уровень -le 4) { $finCls = 'warn'; $finSt = Get-HtmlSafe $rel.Fins.Наим }
            else { $finCls = 'neg'; $finSt = Get-HtmlSafe $rel.Fins.Наим }
        }

        # Балансовая шкала (относительные ширины)
        $tot = [math]::Max(1.0, $pos + $warn + $neg)
        $wP = [int][math]::Round(($pos / $tot) * 100)
        $wW = [int][math]::Round(($warn / $tot) * 100)
        $wN = [int][math]::Round(($neg / $tot) * 100)

        # Категории факторов
        $catPos = @($rel.Factors | Where-Object { $_.Тип -eq 'Полож' })
        $catWarn = @($rel.Factors | Where-Object { $_.Тип -eq 'ТрВним' })
        $catNeg = @($rel.Factors | Where-Object { $_.Тип -eq 'Негатив' })
        function Invoke-RelItems {
            param($Items, [string]$Tone)
            $out = @()
            foreach ($f in $Items) {
                $mark = switch ($Tone) { 'pos' { '✓' } 'warn' { '∼' } default { '!' } }
                $w = if ($null -ne $f.Вес) { [int]$f.Вес } else { 0 }
                $wLabel = if ($w -ge 40) { 'значимый' } elseif ($w -ge 15) { 'средний' } else { 'небольшой' }
                $out += "<div class=`"rel-item $Tone`"><span class=`"ri-mark`">$mark</span><span class=`"ri-body`">$(Get-HtmlSafe $f.Текст)<span class=`"ri-weight`">вес фактора: $wLabel ($w)</span><span class=`"ri-bar`"><i style=`"width:${w}%`"></i></span></span></div>"
            }
            return ($out -join '')
        }
        $panePos = Invoke-RelItems -Items $catPos -Tone 'pos'
        $paneWarn = Invoke-RelItems -Items $catWarn -Tone 'warn'
        $paneNeg = Invoke-RelItems -Items $catNeg -Tone 'neg'
        $nPos = $catPos.Count; $nWarn = $catWarn.Count; $nNeg = $catNeg.Count

        $body = @"
      <div class="reliability">
        <div class="rel-verdict $vCls"><span class="rv-ico">$vIco</span><span class="rv-txt">Надёжность: $vTitle<span class="rv-sub">$vSub</span></span></div>
        <div class="rel-gauges">
          <div class="rel-gauge"><div class="rg-cap">Масштаб бизнеса</div><div class="rg-val">$scaleVal<span style="font-size:11px;color:var(--soft)">/7</span></div><div class="rg-st">оценка компании</div></div>
          <div class="rel-gauge"><div class="rg-cap">Номинальность</div><div class="rg-val" style="display:block;font-size:12px">$(if($nomSt){$nomSt}else{'—'})</div><div class="rg-st $nomCls">$(if($nomSt){'оценка компании'}else{'нет данных'})</div></div>
          <div class="rel-gauge"><div class="rg-cap">Финансовые риски</div><div class="rg-val" style="display:block;font-size:12px">$(if($finSt){$finSt}else{'—'})</div><div class="rg-st $finCls">$(if($finSt){'оценка компании'}else{'нет данных'})</div></div>
        </div>
        <div class="rel-scale">
          <div class="rs-bar"><i class="ok" style="width:${wP}%"></i><i class="warn" style="width:${wW}%"></i><i class="bad" style="width:${wN}%"></i></div>
          <span class="rs-tag g">+$pos%</span><span class="rs-tag b">−$neg%</span>
        </div>
        <div class="rel-tabs">
          <div class="rel-tab t-pos active" data-tab="pos"><i></i>Положительные <span class="n">$nPos</span></div>
          <div class="rel-tab t-warn" data-tab="warn"><i></i>Требуют внимания <span class="n">$nWarn</span></div>
          <div class="rel-tab t-neg" data-tab="neg"><i></i>Негативные <span class="n">$nNeg</span></div>
        </div>
        <div class="rel-pane active" data-pane="pos">$panePos</div>
        <div class="rel-pane" data-pane="warn">$paneWarn</div>
        <div class="rel-pane" data-pane="neg">$paneNeg</div>
      </div>
"@
        $parts += "<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Оценка надёжности</div><span class=`"tag`">авто</span></div>$body</div>"
    }

    # ── 2. Правовые риски (company) ──
    if ($comp -and -not $hideRelRisks) {
        $risks = @()
        if ($comp.AddressNedo) { $risks += 'Сведения о юр. адресе недостоверны' }
        if ($comp.MassHead) { $risks += 'Массовый руководитель' }
        if ($comp.MassUch) { $risks += 'Массовый учредитель' }
        if ($comp.Sanctions) { $risks += 'В санкционных списках' }
        if ($comp.NedoPost) { $risks += 'В реестре недобросовестных поставщиков' }
        if ($comp.DisqHead) { $risks += 'Дисквалифицированный руководитель' }
        $riskBody = if ($risks.Count -gt 0) {
            (@($risks | ForEach-Object { "  <div class=`"riskline neg`">$(Get-HtmlSafe $_)</div>" })) -join ''
        } else { '  <div class="empty">Явных правовых рисков не выявлено.</div>' }
        $parts += "<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Правовые риски</div><span class=`"tag`">авто</span></div>$riskBody</div>"
    } 

    # ── 3. Связанные компании (company.Relations) ──
    if ($comp -and @($comp.Relations).Count -gt 0) {
        $rows = @()
        foreach ($r in @($comp.Relations | Select-Object -First 12)) {
            # ИП (элемент с ОГРНИП) или организация (ОГРН)
            if ($r.ОГРНИП) {
                $nm = Get-HtmlSafe $(if ($r.ФИО) { $r.ФИО } else { $r.НаимСокр })
                $inn = Get-HtmlSafe $r.ИНН
                $ogrn = Get-HtmlSafe $r.ОГРНИП
            } else {
                $nm = Get-HtmlSafe $(if ($r.НаимСокр) { $r.НаимСокр } else { $r.НаимПолн })
                $inn = Get-HtmlSafe $r.ИНН
                $ogrn = Get-HtmlSafe $r.ОГРН
            }
            $st = "$($r.Статус)"
            $statusLine = ''
            if ($st) {
                if ($st -match 'ликвидир|прекращ|не действ') {
                    $dtext = $null
                    if ($r.ДатаЛикв) { $dtext = $r.ДатаЛикв }
                    elseif ($r.ДатаПрекращ) { $dtext = $r.ДатаПрекращ }
                    $statusLine = "  <div class=`"relsub`" style=`"color:#A9352C`">Ликвидировано" + $(if ($dtext) { " — $dtext" } else { '' }) + '</div>'
                } else {
                    $statusLine = "  <div class=`"relsub`">Статус: $st</div>"
                }
            }
            if ($r.ОГРНИП) {
                # ИП: показываем тип, ИНН и ОГРНИП
                $meta = "ИНН $inn"
                if ($ogrn) { $meta += " · $ogrn" }
                $rows += "<div class=`"relrow`"><div class=`"relname`">$nm</div><div class=`"relmeta`">$meta</div>$statusLine</div>"
            } else {
                $rows += "<div class=`"relrow`"><div class=`"relname`">$nm</div><div class=`"relmeta`">ИНН $inn · ОГРН $ogrn</div>$statusLine</div>"
            }
        }
        $body = ($rows -join '')
        $parts += "<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Связанные компании</div><span class=`"tag`">авто</span></div>$body</div>"
    } elseif ($comp) {
        $parts += "<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Связанные компании</div><span class=`"tag`">авто</span></div><div class=`"empty`">Связанных компаний не найдено.</div></div>"
    } else {
        $parts += ("<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Связанные компании</div><span class=`"tag sub`">подписка</span></div>" +
                   "<div class=`"sub-required`"><span class=`"lock`">$lock Сведения не получены — требуется платная подписка</span></div></div>")
    }

    # ── 4. Бенефициары (company: учредители + руководители) ──
    if ($comp) {
        $benef = @()
        foreach ($u in @($comp.Founders)) {
            if ($u.ФИО) { $benef += (Get-TitleCaseName $u.ФИО) }
            elseif ($u.НаимПолн) { $benef += $u.НаимПолн }
        }
        if ($benef.Count -gt 0) {
            $bl = (@($benef | Select-Object -First 8 | ForEach-Object { "  <div class=`"relrow`">$(Get-HtmlSafe $_)</div>" })) -join ''
            $parts += "<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Бенефициары и ключевые участники</div><span class=`"tag`">авто</span></div>$bl</div>"
        } else {
            $parts += "<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Бенефициары и ключевые участники</div><span class=`"tag`">авто</span></div><div class=`"empty`">Данные отсутствуют.</div></div>"
        }
    } else {
        $parts += ("<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Бенефициары</div><span class=`"tag sub`">подписка</span></div>" +
                   "<div class=`"sub-required`"><span class=`"lock`">$lock Сведения не получены — требуется платная подписка</span></div></div>")
    }

    # ── 5. Приостановление операций по счетам (reliability: фактор-негатив) ──
    # Бесплатный API ЧЕККО не отдаёт отдельный список решений по ст.76 НК.
    # Признак «есть приостановление операций» берём из текстового фактора
    # надёжности (/reliability): негативный фактор про приостановление или
    # блокировку счетов. Детали решений — только на сайте ФНС (кнопка).
    $blkFactor = $null
    if ($rel -and $rel.Checked) {
        # Сначала точный фактор «приостановление операций по счетам» (ст.76 НК),
        # затем общий «блокировка счетов».
        $f1 = $null; $f2 = $null
        foreach ($f in @($rel.Factors)) {
            if ($f.Тип -eq 'Негатив') {
                if ($f.Текст -match 'приостановлени\w+ операций по счет\w*') { $f1 = $f; break }
                elseif ($f.Текст -match 'блокировк\w+ счет\w*') { $f2 = $f }
            }
        }
        $blkFactor = if ($f1) { $f1 } else { $f2 }
    }
    if ($rel -and $rel.Checked) {
        if ($blkFactor) {
            $ftext = (Get-HtmlSafe $blkFactor.Текст).TrimEnd('.')
            $parts += ("<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Приостановление операций по счетам</div><span class=`"tag`">авто</span></div>" +
                       "<div class=`"empty`" style=`"background:#FBEDEC;color:#A9352C`">Имеются решения ФНС о приостановлении операций по расчетным счетам: $ftext.</div>" +
                       "<div class=`"pillrow`"><a class=`"p on`" href=`"https://service.nalog.ru/bi.do?amp&amp&amp&amp&ysclid=mxaeanotz4529537578`" target=`"_blank`" rel=`"noopener`">Подробно на сайте ФНС</a></div></div>")
        } else {
            $parts += ("<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Приостановление операций по счетам</div><span class=`"tag`">авто</span></div>" +
                       "<div class=`"empty`">Решения ФНС о приостановлении операций по расчетным счетам отсутствуют.</div></div>")
        }
    } else {
        $parts += ("<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Приостановление операций по счетам</div><span class=`"tag sub`">подписка</span></div>" +
                   "<div class=`"sub-required`"><span class=`"lock`">$lock Сведения не получены — требуется платная подписка</span></div></div>")
    }

    # ── 6. 28 перечней недобросовестности ──
    $flags = @()
    if ($comp) {
        if ($comp.NedoPost) { $flags += 'Реестр недобросовестных поставщиков (РНП)' }
        if ($comp.Sanctions) { $flags += 'Санкционные списки' }
        if ($comp.SanctionUch) { $flags += 'Санкции в отношении учредителя (правило 50 %)' }
        if ($comp.DisqHead) { $flags += 'Дисквалифицированный руководитель' }
        if ($comp.NelegalFin) { $flags += 'Нелегальная деятельность на финансовом рынке (ЦБ)' }
    }
    if ($flags.Count -gt 0) {
        $fl = (@($flags | ForEach-Object { "  <div class=`"riskline neg`">$(Get-HtmlSafe $_)</div>" })) -join ''
        $parts += "<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Перечни недобросовестности</div><span class=`"tag`">авто</span></div>$fl</div>"
    } else {
        $parts += "<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Перечни недобросовестности</div><span class=`"tag`">авто</span></div><div class=`"empty`">Совпадений с перечнями не выявлено.</div></div>"
    }

    # ── 7. Проверки контролирующих органов (inspections) ──
    # По решению: карточка из отчёта убрана, код и вызов оставлены на будущее.
    # При необходимости включить — раскомментировать блок ниже.
    if ($false) {
        $insp = if ($ck) { $ck.Inspections } else { $null }
        if ($insp -and $insp.Checked) {
            $cnt = $insp.Count
            $viol = $insp.WithViol
            $body = "<div class=`"rowline`"><span class=`"cap`">Проверок</span><span class=`"num`">$cnt</span></div>
                     <div class=`"rowline`"><span class=`"cap`">С нарушениями</span><span class=`"num`">$viol</span></div>"
            $parts += "<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Проверки контролирующих органов</div><span class=`"tag`">авто</span></div>$body</div>"
        } else {
            $parts += ("<div class=`"block`"><div class=`"bh`"><div class=`"bt`">Проверки контролирующих органов</div><span class=`"tag sub`">подписка</span></div>" +
                       "<div class=`"sub-required`"><span class=`"lock`">$lock Сведения не получены — требуется платная подписка</span></div></div>")
        }
    }

    $parts += '</div>'
    return (New-Html $parts)
}

# ─────────────────────────── сборка ───────────────────────────

function Build-ReportHtml {
    param(
        [Parameter(Mandatory)]$Data,
        [string]$ReportNumber,
        [string]$ReportId
    )

    $s = $Data.Subject
    if (-not $ReportNumber) { $ReportNumber = 'AP-' + (Get-Date -Format 'yyyyMMdd-HHmm') }

    $riskCls = switch ($Data.Risk.Level) {
        'high' { 'risk-high' }
        'medium' { 'risk-medium' }
        default { 'risk-low' }
    }

    $statusCls = if ($s.Status -match 'прекращ|ликвидац') { 'badge bad' } else { 'badge' }
    $statusTxt = if ($s.Status) { Get-HtmlSafe $s.Status } else { 'Действующая' }

    # название: отделяем организационно-правовую форму
    $rawName = if ($s.ShortName) { $s.ShortName } else { $s.Name }
    $formPrefix = ''
    $displayName = $rawName
    if ($rawName -match '^(ООО|АО|ПАО|ЗАО|ОАО|ИП)\s+(.+)$') {
        $formPrefix = $Matches[1]
        $displayName = $Matches[2]
    }

    $metaParts = @()
    $metaParts += "<span class=`"$statusCls`"><i></i>$statusTxt</span>"
    if ($s.RegDate) { $metaParts += "с $($s.RegDate)" }
    $metaParts += '<span class="sep">·</span>'
    $metaParts += "ИНН <b>$(Get-HtmlSafe $s.Inn)</b>"
    if ($s.Ogrn) {
        $metaParts += '<span class="sep">·</span>'
        $ogrnLabel = if ($s.Type -eq 'ip') { 'ОГРНИП' } else { 'ОГРН' }
        $metaParts += "$ogrnLabel <b>$(Get-HtmlSafe $s.Ogrn)</b>"
    }
    if ($s.Okved) {
        $metaParts += '<span class="sep">·</span>'
        $metaParts += "ОКВЭД <b>$(Get-HtmlSafe $s.Okved)</b>"
    }
    if ($s.Region) {
        $metaParts += '<span class="sep">·</span>'
        $metaParts += Get-HtmlSafe $s.Region
    }
    $metaLine = $metaParts -join ' '

    $now = Get-Date
    $yearsLabel = if ($Data.Finance -and $Data.Finance.Year) { ", отчётность — за $($Data.Finance.Year) год" } else { '' }

    # Кнопки нужны только в веб-версии: из браузера можно скачать PDF и начать
    # новую проверку. В PDF и в файле на диске они бесполезны - там их нет.
    $actionsHtml = ''
    if ($ReportId) {
        $pdfHref = "/pdf?id=$ReportId"
        $actionsHtml = @"
      <div class="actions">
        <a class="btn btn-line" href="$pdfHref">Скачать PDF</a>
        <a class="btn btn-navy" href="/">Новая проверка</a>
      </div>
"@
    }
    $shield = Get-BrandShieldSvg
    $h1Prefix = if ($formPrefix) { "<span class=`"form`">$formPrefix</span> " } else { '' }
    # ФИО предпринимателя показываем в обычном регистре, название компании - как есть
    $titleName = if ($s.Type -eq 'ip') { Get-TitleCaseName $displayName } else { $displayName }
    $pageTitle = "АНТИРИСК PRO — $(Get-HtmlSafe $displayName) — отчёт о проверке"

    $head = @"
<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<link rel="icon" href="/favicon.png" type="image/png">
<title>$pageTitle</title>
<style>
$script:ReportCss
</style>
</head>
<body>
<div class="sheet">

  <div class="letterhead">
    <div class="lh-brand">
      <div class="lh-shield">$shield</div>
      <div>
        <div class="lh-title"><span class="n">АНТИРИСК</span><span class="lp">PRO</span></div>
        <div class="lh-sub">Сервис проверки контрагента · отчёт</div>
      </div>
    </div>
    <div class="lh-right">
      <div class="lh-meta">
        <b>Отчёт № $(Get-HtmlSafe $ReportNumber)</b>
        Дата проверки: $($now.ToString('dd.MM.yyyy, HH:mm'))
      </div>
      <div class="risk-pill $riskCls"><i></i>Риск: $($Data.Risk.LevelText.ToLower())</div>
    </div>
  </div>

  <div class="company">
    <div class="company-top">
      <div>
        <h1>$h1Prefix$(Get-HtmlSafe $titleName)</h1>
        <div class="meta-line">$metaLine</div>
      </div>
      $actionsHtml
    </div>

    <div class="metrics">
$(Get-MetricTiles -Data $Data)
    </div>

$(Get-OverallReliability -Data $Data)

    <div class="report-note">
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="12" r="9"/><path d="M12 8h.01M11 12h1v4h1"/></svg>
      Данные ЕГРЮЛ актуальны на $($now.ToString('dd.MM.yyyy'))$yearsLabel
    </div>
  </div>

  <div class="section">
    <div class="sec-title">Главное о компании</div>
    <div class="summary">$(Get-HtmlSafe $Data.Summary)</div>
  </div>

  <div class="section">
    <div class="sec-title">Риски и находки <span class="hint">по автоматическим источникам</span></div>
$(Get-RiskSection -Data $Data)
  </div>

  <div class="section">
    <div class="sec-title">Реквизиты <span class="hint">ЕГРЮЛ · ФНС России</span></div>
$(Get-RequisitesSection -Data $Data)
  </div>

  <div class="section">
    <div class="sec-title">Ключевые показатели <span class="hint">проверено автоматически</span></div>
$(Get-AutoBlocks -Data $Data)
  </div>

  <div class="section">
$(Get-ManualSection -Data $Data)
  </div>

  <div class="section">
$(Get-SubscriptionBlocks -Data $Data)
  </div>

  <div class="legend">
    <span><i class="dotl a"></i>проверено автоматически</span>
    <span><i class="dotl m"></i>требуется ручная проверка</span>
    <span><i class="dotl s"></i>доступно по подписке</span>
  </div>

  <div class="rfoot">
    <div class="src">
      <b>Источники:</b> ЕГРЮЛ и сервисы ФНС России, ГИР БО, реестр МСП, реестр дисквалифицированных лиц,
      реестр обеспечительных мер, ЕФРСБ, Росфинмониторинг.
      Отчёт сформирован автоматически $($now.ToString('dd.MM.yyyy')) в $($now.ToString('HH:mm')) и не является официальным документом.
      Категория риска определена по открытым источникам и требует подтверждения специалистом.
    </div>
    <div>
      <b>АНТИРИСК PRO</b> · v 4.9<br>
      Проверка выполнена локально
    </div>
  </div>

</div>
<script>
(function(){
  var tabs = document.querySelectorAll('.rel-tab');
  if(!tabs.length) return;
  tabs.forEach(function(tab){
    tab.addEventListener('click', function(){
      var name = tab.getAttribute('data-tab');
      var owner = tab.closest('.reliability');
      if(!owner) return;
      owner.querySelectorAll('.rel-tab').forEach(function(t){ t.classList.remove('active'); });
      owner.querySelectorAll('.rel-pane').forEach(function(p){ p.classList.remove('active'); });
      tab.classList.add('active');
      var pane = owner.querySelector('.rel-pane[data-pane="'+name+'"]');
      if(pane) pane.classList.add('active');
    });
  });
})();
</script>
</body>
</html>
"@

    return $head
}

function Save-ReportHtml {
    param(
        [Parameter(Mandatory)]$Data,
        [Parameter(Mandatory)][string]$OutPath,
        [string]$ReportNumber
    )
    # при сохранении в файл кнопок нет: ReportId не передаём
    $html = Build-ReportHtml -Data $Data -ReportNumber $ReportNumber
    $dir = Split-Path -Parent $OutPath
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($OutPath, $html, (New-Object Text.UTF8Encoding($false)))
    Write-CheckLog -Stage 'Отчёт' -Message "HTML сохранён: $OutPath" -Level 'ok'
    return $OutPath
}
