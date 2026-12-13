/* Outpatient Clinics: self-contained aggregate-only XLSX and Arabic PDF reports.
   No patient-level records are accepted by reporting controls. */
(function(){
"use strict";
const ORG="مستشفى الرس العام · العيادات الخارجية";
const FOOT="Prepared by Khalid Rumayh Alrumayh";
const $enc=new TextEncoder();
function xml(s){return String(s??"").replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;").replace(/'/g,"&apos;");}
function save(bytes,name,type){
 const blob=new Blob([bytes],{type});const url=URL.createObjectURL(blob);
 const a=document.createElement("a");a.href=url;a.download=name;document.body.append(a);a.click();a.remove();
 setTimeout(()=>URL.revokeObjectURL(url),30000);
}
function checked(sections){
 if(!Array.isArray(sections)||!sections.length)throw Error("لا تتوفر بيانات مجمعة للتصدير");
 return sections.map(s=>{
  const headers=(s.headers||[]).map(v=>String(v));
  if(headers.some(h=>/اسم المريض|اسم المراجع|رقم الهوية|رقم الملف|تاريخ ميلاد|patient.*name|patient.*id|patient.*file|mobile.*number|اسم الأم|mother.*name/i.test(h)))
    throw Error("تم منع تصدير بيانات المرضى الشخصية");
  const rows=(s.rows||[]).map(row=>(row||[]).map((v,i)=>{
   if(typeof v==="number")return v;
   const text=String(v??"");
   if(i>0 && /^-?(?:0|[1-9]\\d*)(?:\\.\\d+)?$/.test(text.trim()) && Number.isFinite(Number(text)))return Number(text);
   return text;
  }));
  return {title:String(s.title||"مؤشرات"),headers,rows};
 });
}
function ascii(s){return $enc.encode(s);}
function concat(chunks){const total=chunks.reduce((s,b)=>s+b.length,0),out=new Uint8Array(total);let i=0;for(const b of chunks){out.set(b,i);i+=b.length;}return out;}
const CRC_TABLE=Array.from({length:256},(_,n)=>{let c=n;for(let k=0;k<8;k++)c=c&1?0xedb88320^(c>>>1):c>>>1;return c>>>0;});
function crc32(buf){let c=-1;for(const b of buf)c=CRC_TABLE[(c^b)&255]^(c>>>8);return(c^-1)>>>0;}
function zip(files){
 const local=[],central=[];let offset=0;
 for(const [path,value] of Object.entries(files)){
  const name=ascii(path),body=ascii(value),crc=crc32(body),l=new Uint8Array(30),v=new DataView(l.buffer);
  v.setUint32(0,0x04034b50,true);v.setUint16(4,20,true);v.setUint16(6,2048,true);
  v.setUint32(14,crc,true);v.setUint32(18,body.length,true);v.setUint32(22,body.length,true);
  v.setUint16(26,name.length,true);local.push(l,name,body);
  const c=new Uint8Array(46),d=new DataView(c.buffer);
  d.setUint32(0,0x02014b50,true);d.setUint16(4,20,true);d.setUint16(6,20,true);d.setUint16(8,2048,true);
  d.setUint32(16,crc,true);d.setUint32(20,body.length,true);d.setUint32(24,body.length,true);
  d.setUint16(28,name.length,true);d.setUint32(42,offset,true);central.push(c,name);
  offset+=l.length+name.length+body.length;
 }
 const cd=concat(central),end=new Uint8Array(22),v=new DataView(end.buffer),n=Object.keys(files).length;
 v.setUint32(0,0x06054b50,true);v.setUint16(8,n,true);v.setUint16(10,n,true);
 v.setUint32(12,cd.length,true);v.setUint32(16,offset,true);
 return concat([...local,cd,end]);
}
function colName(i){let s="";for(i++;i;i=Math.floor((i-1)/26))s=String.fromCharCode(65+(i-1)%26)+s;return s;}
function cells(row,idx,style){
 return '<row r="'+idx+'">'+row.map((v,j)=>{
  const coord=colName(j)+idx,styl=' s="'+style+'"';
  if(typeof v==="number"&&Number.isFinite(v))return'<c r="'+coord+'"'+styl+'><v>'+v+'</v></c>';
  const str=xml(v);
  return'<c r="'+coord+'" t="inlineStr"'+styl+'><is><t xml:space="preserve">'+str+'</t></is></c>';
 }).join("")+'</row>';
}
function sheetXml(section,period){
 let rows=[],r=1;
 rows.push(cells([ORG],r++,1));rows.push(cells([section.title],r++,1));
 rows.push(cells(["الفترة: "+String(period||"جميع الفترات")],r++,0));
 rows.push(cells([FOOT],r++,0));r++;
 if(section.headers.length)rows.push(cells(section.headers,r++,2));
 for(const row of section.rows)rows.push(cells(row,r++,0));
 return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'+
 '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'+
 '<sheetViews><sheetView workbookViewId="0" rightToLeft="1"/></sheetViews>'+
 '<sheetFormatPr defaultRowHeight="20"/><cols>'+
 Array.from({length:Math.max(section.headers.length,2)},(_,i)=>'<col min="'+(i+1)+'" max="'+(i+1)+'" width="'+(i===0?34:22)+'" customWidth="1"/>').join("")+
 '</cols><sheetData>'+rows.join("")+'</sheetData></worksheet>';
}
function excel(title,sections,period){
 const data=checked(sections),sheets=data.map((s,i)=>({name:(s.title.replace(/[\\/*?:\[\]]/g,"").slice(0,25)||"تقرير")+" "+(i+1),xml:sheetXml(s,period)}));
 const files={
 "[Content_Types].xml":'<?xml version="1.0" encoding="UTF-8"?>'+
 '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'+
 '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'+
 '<Default Extension="xml" ContentType="application/xml"/>'+
 '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'+
 '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'+
 sheets.map((_,i)=>'<Override PartName="/xl/worksheets/sheet'+(i+1)+'.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>').join("")+'</Types>',
 "_rels/.rels":'<?xml version="1.0" encoding="UTF-8"?>'+
 '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'+
 '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
 "xl/workbook.xml":'<?xml version="1.0" encoding="UTF-8"?>'+
 '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'+
 '<sheets>'+sheets.map((s,i)=>'<sheet name="'+xml(s.name)+'" sheetId="'+(i+1)+'" r:id="rId'+(i+1)+'"/>').join("")+'</sheets></workbook>',
 "xl/_rels/workbook.xml.rels":'<?xml version="1.0" encoding="UTF-8"?>'+
 '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'+
 sheets.map((_,i)=>'<Relationship Id="rId'+(i+1)+'" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet'+(i+1)+'.xml"/>').join("")+
 '<Relationship Id="rId'+(sheets.length+1)+'" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>',
 "xl/styles.xml":'<?xml version="1.0" encoding="UTF-8"?>'+
 '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'+
 '<fonts count="2"><font><sz val="11"/><name val="Arial"/></font><font><b/><sz val="12"/><name val="Arial"/><color rgb="FF0B515B"/></font></fonts>'+
 '<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFE1EFF1"/><bgColor indexed="64"/></patternFill></fill></fills>'+
 '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'+
 '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'+
 '<cellXfs count="3"><xf fontId="0" fillId="0" borderId="0" xfId="0"/>'+
 '<xf fontId="1" fillId="0" borderId="0" xfId="0"/>'+
 '<xf fontId="1" fillId="2" borderId="0" xfId="0"/></cellXfs></styleSheet>'
 };
 sheets.forEach((s,i)=>files["xl/worksheets/sheet"+(i+1)+".xml"]=s.xml);
 save(zip(files),fileName(title,"xlsx"),"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");
}
/* ===== قالب PDF الموحد (13-12-2026) =====
   الشكل كله من assets/opd-report/opd-report.css (أصناف opd-* كما في report-template.html). لا ألوان ولا خطوط هنا.
   التقرير يُبنى داخل إطار مخفي مستقل، فملف التصميم ما يوصل لصفحة المنصة ولا يغيّر شكلها. */
const BASE=(document.currentScript&&document.currentScript.src)?new URL(".",document.currentScript.src).href:"../assets/";
const CSS_URL=BASE+"opd-report/opd-report.css";
let D=document;
function el(tag,cls,text){const n=D.createElement(tag);if(cls)n.className=cls;if(text!==undefined)n.textContent=String(text);return n;}
function svgEl(tag,attrs,text){const n=D.createElementNS("http://www.w3.org/2000/svg",tag);for(const k in attrs)n.setAttribute(k,attrs[k]);if(text!==undefined)n.textContent=String(text);return n;}
function ddmmyyyy(iso){const m=/^(\d{4})-(\d{2})-(\d{2})/.exec(iso||"");return m?m[3]+"-"+m[2]+"-"+m[1]:String(iso||"");}
function todayIso(){const f=new Intl.DateTimeFormat("en-GB",{timeZone:"Asia/Riyadh",year:"numeric",month:"2-digit",day:"2-digit"}).formatToParts(new Date());const g=k=>f.find(x=>x.type===k).value;return g("year")+"-"+g("month")+"-"+g("day");}
const LRM="\u200E";
function periodText(p){return String(p||"جميع الفترات").replace(/(\d{4})-(\d{2})-(\d{2})/g,(_,y,m,d)=>LRM+d+"-"+m+"-"+y+LRM);}
function fileName(t,ext){return String(t||"تقرير").replace(/[\\/:*?"<>|]/g,"").replace(/[\s—–\-·]+/g,"_").replace(/_+/g,"_").replace(/^_|_$/g,"").slice(0,80)+"_"+todayIso()+"."+ext;}
function loadScript(doc,src){return new Promise((res,rej)=>{const sc=doc.createElement("script");sc.src=src;sc.onload=res;sc.onerror=()=>rej(Error("تعذر تحميل أداة التقرير"));doc.head.append(sc);});}
/* إطار مخفي بعرض A4 فيه ملف التصميم فقط */
async function stage(){
 const f=document.createElement("iframe");f.setAttribute("aria-hidden","true");f.tabIndex=-1;
 f.style.cssText="position:fixed;left:-10000px;top:0;width:794px;height:1200px;border:0";
 document.body.append(f);
 const doc=f.contentDocument;doc.open();doc.write('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body></body></html>');doc.close();
 await new Promise((res,rej)=>{const l=doc.createElement("link");l.rel="stylesheet";l.href=CSS_URL;l.onload=res;l.onerror=()=>rej(Error("تعذر تحميل ملف التصميم"));doc.head.append(l);});
 /* أداة التصوير تعمل داخل الإطار نفسه حتى تقيس النص بخط التقرير */
 await loadScript(doc,BASE+"vendor/html2canvas-1.4.1.min.js");
 const fam=(f.contentWindow.getComputedStyle(doc.body).fontFamily.split(",")[0]||"").trim();
 if(doc.fonts){try{await Promise.all(["400","600","700"].map(w=>doc.fonts.load(w+" 14px "+fam,"عربي 123")));await doc.fonts.ready;}catch(_){}}
 return f;
}
function num(v){if(typeof v==="number")return v;const t=String(v??"").replace(/[,%٬]/g,"").trim();return t!==""&&Number.isFinite(Number(t))?Number(t):null;}
function fmt(v){return typeof v==="number"?v.toLocaleString("en-US",{maximumFractionDigits:2}):String(v??"");}
/* رسم لقسم: العمود الأول تسمية والثاني رقم، تسميات غير مكررة؛ الأقسام الزمنية تبقى بترتيبها */
const TIME_RE=/^\d{4}-\d{2}|^(يناير|فبراير|مارس|أبريل|ابريل|مايو|يونيو|يوليو|أغسطس|اغسطس|سبتمبر|أكتوبر|اكتوبر|نوفمبر|ديسمبر)/;
function chartOf(s,limit){
 if(/ملخص/.test(s.title))return null;
 const pts=s.rows.map(r=>({label:String(r[0]??"").trim(),value:num(r[1])})).filter(x=>x.value!==null&&x.label);
 if(pts.length<2||new Set(pts.map(p=>p.label)).size<pts.length)return null;
 const timed=pts.every(p=>TIME_RE.test(p.label));
 const list=timed?pts.slice(-limit):[...pts].sort((a,b)=>b.value-a.value).slice(0,limit);
 const note=(s.headers[1]||"")+(pts.length>limit?(timed?" · آخر ":" · أعلى ")+limit+" من "+pts.length:"");
 return {title:s.title,note,points:list,section:s};
}
/* الملخص التنفيذي من نفس الأرقام المجمعة، أو من opts إن مررتها الصفحة */
function summaryOf(data,opts){
 const first=data[0]||{headers:[],rows:[]};
 const kpis=opts.kpis||first.rows.filter(r=>num(r[1])!==null||String(r[1]??"").trim()).slice(0,4).map(r=>({label:r[0],value:fmt(r[1])}));
 let chart=opts.chart||null;
 if(!chart){for(const s of data){chart=chartOf(s,8);if(chart)break;}}
 let points=opts.points;
 if(!points){points=[];
  if(chart){const sorted=[...chart.points].sort((a,b)=>b.value-a.value);
   points.push("الأعلى في «"+chart.title+"»: "+sorted[0].label+" ("+fmt(sorted[0].value)+").");
   points.push("الأقل: "+sorted[sorted.length-1].label+" ("+fmt(sorted[sorted.length-1].value)+").");}
  points.push("عدد الأقسام التشغيلية: "+data.length+"، بإجمالي "+data.reduce((n,s)=>n+s.rows.length,0)+" صفاً، والتفاصيل في الصفحات التالية.");}
 const required=opts.required||"مراجعة الأقسام التشغيلية في الصفحات التالية وتحديد الإجراء لكل بند دون المستهدف.";
 return {kpis,chart,points,required};
}
function chartSvg(chart){
 const W=640,n=chart.points.length,max=Math.max(...chart.points.map(p=>p.value),1);
 const hi=chart.points.reduce((a,p,i)=>p.value>chart.points[a].value?i:a,0);
 const gap=14,bw=Math.min(56,(W-20-gap*(n-1))/n),fitChars=Math.floor((bw+gap)/8);
 const longest=Math.max(...chart.points.map(p=>p.label.length));
 if(longest>fitChars){ /* تسميات طويلة: أشرطة أفقية والتسمية يمين الشريط */
  const rowH=24,H=n*rowH+6,labW=250,barMax=W-labW-60;
  const svg=svgEl("svg",{viewBox:"0 0 "+W+" "+H,width:W,height:H,role:"img","aria-label":chart.title,direction:"ltr"});
  chart.points.forEach((p,i)=>{const y=i*rowH+4,w=Math.max(2,barMax*p.value/max),x=W-labW-8-w;
   const lab=p.label.length>34?p.label.slice(0,33)+"…":p.label;
   svg.append(svgEl("text",{class:"opd-axis",x:W-2,y:y+14,"text-anchor":"start",direction:"rtl"},lab));
   svg.append(svgEl("rect",{class:i===hi?"opd-bar-hi":"opd-bar",x,y:y+3,width:w,height:rowH-9,rx:3}));
   svg.append(svgEl("text",{class:"opd-val",x:x-6,y:y+14,"text-anchor":"end"},fmt(p.value)));});
  return svg;
 }
 const H=200,top=30,bottom=26,x0=(W-(bw*n+gap*(n-1)))/2;
 const svg=svgEl("svg",{viewBox:"0 0 "+W+" "+H,width:W,height:H,role:"img","aria-label":chart.title,direction:"ltr"});
 chart.points.forEach((p,i)=>{const h=Math.max(2,(H-top-bottom)*p.value/max),x=W-x0-bw-i*(bw+gap),y=H-bottom-h; /* من اليمين لليسار */
  svg.append(svgEl("rect",{class:i===hi?"opd-bar-hi":"opd-bar",x,y,width:bw,height:h,rx:3}));
  svg.append(svgEl("text",{class:"opd-val",x:x+bw/2,y:y-6,"text-anchor":"middle"},fmt(p.value)));
  svg.append(svgEl("text",{class:"opd-axis",x:x+bw/2,y:H-8,"text-anchor":"middle",direction:"rtl"},p.label));});
 return svg;
}
function sec(title,note){const w=el("div","opd-sec"),row=el("div","opd-sec-row");row.append(el("h2","opd-sec-title",title));if(note)row.append(el("span","opd-sec-note",note));w.append(row,el("div","opd-sig"));return w;}
const PAGE_H=1123;
function newPage(root,title,period,source){
 const page=el("section","opd-page"),hd=el("div","opd-hd"),tx=el("div","opd-hd-text");
 tx.append(el("span","opd-org",ORG),el("h1","opd-title",title),el("span","opd-period",period));hd.append(tx);
 const spacer=el("div","opd-spacer"),ft=el("div","opd-ft");
 ft.append(el("span","","Prepared by Khalid Rumayh Alrumayh"),el("span","",ddmmyyyy(todayIso())));
 page.append(hd,el("div","opd-sig opd-sig-strong"),spacer,el("span","opd-src",source),el("div","opd-sig"),ft);root.append(page);
 return {page,add:n=>page.insertBefore(n,spacer),over:()=>page.getBoundingClientRect().height>PAGE_H+0.5,items:()=>page.children.length-6};
}
function buildReport(root,title,data,period,opts){
 const per=periodText(period),src=opts.source||"المصدر: منصة العيادات الخارجية · أرقام مجمعة دون بيانات المرضى · آخر تحديث "+LRM+ddmmyyyy(todayIso())+LRM;
 const sum=summaryOf(data,opts);
 const fresh=()=>newPage(root,title,per,src);
 /* يضيف العنصر، وإذا ما وسع ينقله لصفحة جديدة */
 const place=(pg,n)=>{pg.add(n);if(pg.over()&&pg.items()>1){n.remove();pg=fresh();pg.add(n);}return pg;};
 /* الصفحة 1: الملخص التنفيذي */
 let pg=fresh();
 if(sum.kpis.length){const k=el("div","opd-kpis");for(const x of sum.kpis){const c=el("div","opd-kpi"+(x.status?" opd-kpi-"+x.status:""));
  c.append(el("span","opd-kpi-label",x.label),el("span","opd-kpi-value",x.value));
  c.append(el("span","opd-badge opd-badge-"+(x.status||"none"),x.badge||"بلا مستهدف معتمد"));if(x.change)c.append(el("span","opd-kpi-change",x.change));k.append(c);}pg.add(k);}
 if(sum.chart){const box=el("div","opd-box");box.append(sec(sum.chart.title,sum.chart.note),chartSvg(sum.chart));pg.add(box);}
 const pts=el("div","opd-points");pts.append(sec("أهم النقاط"));for(const p of sum.points)pts.append(el("p","",p));pg.add(pts);
 const req=el("div","opd-req");req.append(el("b","","المطلوب: "),D.createTextNode(sum.required));pg.add(req);
 /* لوحة المؤشرات: رسم لكل قسم مع أعلى 10 */
 const dash=data.filter(s=>!(sum.chart&&sum.chart.section===s)).map(s=>chartOf(s,10)).filter(Boolean);
 if(dash.length){pg=fresh();for(const c of dash){const box=el("div","opd-box");box.append(sec(c.title,c.note),chartSvg(c));pg=place(pg,box);}}
 /* الملحق: الجداول الكاملة */
 pg=fresh();pg.add(sec("الملحق: الجداول الكاملة","كل الصفوف للفترة المختارة"));
 const tableShell=(s,cont)=>{const t=el("table","opd-table");t.append(el("caption","",s.title+(cont?" (تابع)":"")+" · "+s.rows.length+" صف"));
  const th=el("thead"),tr=el("tr");for(const h of (s.headers.length?s.headers:["القيمة"]))tr.append(el("th","",h));th.append(tr);t.append(th,el("tbody"));return t;};
 for(const s of data){
  let t=tableShell(s,false);pg=place(pg,t);
  const rows=s.rows.length?s.rows:[["لا توجد بيانات"]];
  for(const r of rows){const tr=el("tr");const cols=Math.max(s.headers.length,1);for(let i=0;i<cols;i++)tr.append(el("td","",fmt((r||[])[i]??"")));
   t.tBodies[0].append(tr);
   if(pg.over()){tr.remove();if(!t.tBodies[0].rows.length)t.remove();
    pg=fresh();t=tableShell(s,true);pg.add(t);t.tBodies[0].append(tr);}
  }
 }
 const pages=[...root.querySelectorAll(".opd-page")];
 pages.forEach((p,i)=>{p.querySelector(".opd-period").textContent=per+" · صفحة "+(i+1)+" من "+pages.length;});
 return pages;
}
/* لون عناصر الرسم يُقرأ من ملف التصميم نفسه ويُثبّت قبل التصوير */
function pinSvg(doc){for(const n of doc.querySelectorAll("svg *")){const cs=doc.defaultView.getComputedStyle(n);
 n.setAttribute("fill",cs.fill);n.setAttribute("stroke",cs.stroke);if(cs.strokeDasharray&&cs.strokeDasharray!=="none")n.setAttribute("stroke-dasharray",cs.strokeDasharray);
 if(n.tagName==="text"){n.setAttribute("font-family",cs.fontFamily);n.setAttribute("font-size",cs.fontSize);n.setAttribute("font-weight",cs.fontWeight);}}}
async function pdf(title,sections,period,opts){
 const data=checked(sections);opts=opts||{};
 const frame=await stage();const pages=[];
 try{
  D=frame.contentDocument;
  const els=buildReport(D.body,title,data,period,opts);
  pinSvg(D);
  for(const p of els){
   const canvas=await frame.contentWindow.html2canvas(p,{scale:1240/794,backgroundColor:frame.contentWindow.getComputedStyle(p).backgroundColor,logging:false,width:794,height:PAGE_H,windowWidth:794,windowHeight:PAGE_H,useCORS:false});
   const binary=atob(canvas.toDataURL("image/jpeg",0.9).split(",")[1]);const jpg=new Uint8Array(binary.length);
   for(let k=0;k<binary.length;k++)jpg[k]=binary.charCodeAt(k);
   pages.push({jpg,width:canvas.width,height:canvas.height});
  }
 }finally{D=document;frame.remove();}
 const objects=new Map(),ids=[];
 objects.set(1,ascii("<< /Type /Catalog /Pages 2 0 R >>"));
 for(let i=0;i<pages.length;i++){
  const pageId=3+i*3,contentId=pageId+1,imageId=pageId+2;ids.push(pageId);
  const jpg=pages[i].jpg;
  const media="<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] /Resources << /XObject << /Im0 "+imageId+" 0 R >> >> /Contents "+contentId+" 0 R >>";
  const draw=ascii("q 595.28 0 0 841.89 0 0 cm /Im0 Do Q");
  objects.set(pageId,ascii(media));
  objects.set(contentId,concat([ascii("<< /Length "+draw.length+" >>\nstream\n"),draw,ascii("\nendstream")]));
  objects.set(imageId,concat([ascii("<< /Type /XObject /Subtype /Image /Width "+pages[i].width+" /Height "+pages[i].height+" /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length "+jpg.length+" >>\nstream\n"),jpg,ascii("\nendstream")]));
 }
 objects.set(2,ascii("<< /Type /Pages /Count "+ids.length+" /Kids ["+ids.map(id=>id+" 0 R").join(" ")+"] >>"));
 const parts=[ascii("%PDF-1.4\n%PDF-REPORT\n")],offsets=[0];let pos=parts[0].length;
 const count=2+pages.length*3;
 for(let i=1;i<=count;i++){
  offsets[i]=pos;
  const bytes=concat([ascii(i+" 0 obj\n"),objects.get(i),ascii("\nendobj\n")]);
  parts.push(bytes);pos+=bytes.length;
 }
 const xref=pos;let tail="xref\n0 "+(count+1)+"\n0000000000 65535 f \n";
 for(let i=1;i<=count;i++)tail+=String(offsets[i]).padStart(10,"0")+" 00000 n \n";
 tail+="trailer\n<< /Size "+(count+1)+" /Root 1 0 R >>\nstartxref\n"+xref+"\n%%EOF";
 parts.push(ascii(tail));
 save(concat(parts),fileName(title,"pdf"),"application/pdf");
 return true;
}
window.OPDExport={downloadExcel:excel,downloadPDF:pdf,header:ORG,footer:FOOT};
})();
