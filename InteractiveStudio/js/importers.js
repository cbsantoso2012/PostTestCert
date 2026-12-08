/* Local browser rendering, no external conversion service. Never executes PPT macros. */
(() => {
'use strict';
const EMU=914400, MIME='application/vnd.openxmlformats-officedocument.presentationml.presentation';
const children=(el,n)=>Array.from(el?.children||[]).filter(x=>x.localName===n), child=(el,n)=>children(el,n)[0], all=(el,n)=>Array.from(el?.getElementsByTagNameNS('*',n)||[]);
function xml(s){const d=new DOMParser().parseFromString(s,'application/xml');if(d.querySelector('parsererror'))throw Error('XML PowerPoint tidak valid.');return d;}
function path(base,rel){const a=(rel.startsWith('/')?rel.slice(1):base+'/'+rel).split('/'),o=[];for(const x of a){if(x==='..'){if(!o.length)throw Error('Path PPTX tidak valid');o.pop();}else if(x&&x!=='.')o.push(x);}return o.join('/');}
function rid(el){return Array.from(el?.attributes||[]).find(a=>a.localName==='id'&&a.namespaceURI?.includes('relationships'))?.value;}
function attr(el,n){return Array.from(el?.attributes||[]).find(a=>a.localName===n)?.value;}
function canvasBlob(c){return new Promise((res,rej)=>c.toBlob(b=>b?res(b):rej(Error('Gagal render gambar')),'image/png'));}
function color(el,fallback){const sr=all(el,'srgbClr')[0]?.getAttribute('val');return sr&&/^[0-9a-f]{6}$/i.test(sr)?'#'+sr:fallback;}
function wrap(ctx,text,width){const result=[];for(const line of text.split('\n')){let row='';for(const word of line.split(/\s+/)){const candidate=row?row+' '+word:word;if(row&&ctx.measureText(candidate).width>width){result.push(row);row=word;}else row=candidate;}result.push(row);}return result;}
async function ppt(file,progress){if(!window.JSZip)throw Error('Library JSZip gagal dimuat.');const zip=await JSZip.loadAsync(await file.arrayBuffer());const entries=Object.values(zip.files).filter(e=>!e.dir);if(entries.length>5000||entries.reduce((sum,e)=>sum+(e._data?.uncompressedSize||0),0)>180*1024*1024)throw Error('PPTX terlalu besar setelah diekstrak.');
 const read=async p=>{const f=zip.file(p);if(!f)throw Error('Bagian PPTX tidak ditemukan: '+p);return xml(await f.async('string'));};
 const relationships=async p=>{const dir=p.slice(0,p.lastIndexOf('/')),name=p.slice(p.lastIndexOf('/')+1),r=dir+'/_rels/'+name+'.rels';if(!zip.file(r))return new Map();const x=await read(r);return new Map(all(x,'Relationship').filter(e=>e.getAttribute('TargetMode')!=='External').map(e=>[e.getAttribute('Id'),path(dir,e.getAttribute('Target'))]));};
 const pres=await read('ppt/presentation.xml'),rels=await relationships('ppt/presentation.xml'),size=all(pres,'sldSz')[0],W=Number(size?.getAttribute('cx'))||12192000,H=Number(size?.getAttribute('cy'))||6858000;
 if(W<=0||H<=0||W/H>10||H/W>10)throw Error('Ukuran slide tidak didukung.');
 const slides=all(pres,'sldId').map(e=>rels.get(rid(e))).filter(Boolean);if(!slides.length||slides.length>200)throw Error('PPTX harus berisi 1–200 slide.');
 const results=[];let warnings=0;
 for(let i=0;i<slides.length;i++){progress(i+1,slides.length);const sp=slides[i],doc=await read(sp),sr=await relationships(sp),c=document.createElement('canvas');c.width=Math.round(1280*Math.min(1,W/H));c.height=Math.round(c.width*H/W);const ctx=c.getContext('2d'),sx=c.width/W,sy=c.height/H;ctx.fillStyle=color(all(doc,'bg')[0],'#ffffff');ctx.fillRect(0,0,c.width,c.height);const tree=all(doc,'spTree')[0];const titles=[];let fallbackY=30;
 for(const sh of Array.from(tree?.children||[])){const type=sh.localName;if(['nvGrpSpPr','grpSpPr'].includes(type))continue;if(!['sp','pic','cxnSp'].includes(type)){warnings++;continue;}
  const pr=child(sh,'spPr'),xf=child(pr,'xfrm'),off=child(xf,'off'),ext=child(xf,'ext');let x=Number(off?.getAttribute('x'))*sx,y=Number(off?.getAttribute('y'))*sy,w=Number(ext?.getAttribute('cx'))*sx,h=Number(ext?.getAttribute('cy'))*sy;
  const body=child(sh,'txBody'),paras=children(body,'p');const lines=paras.map(p=>all(p,'t').map(t=>t.textContent).join(''));const text=lines.join('\n').trim();if(text)titles.push(text);
  if(!off||!ext||!Number.isFinite(w)||w<=0||h<=0){if(!text){warnings++;continue;}x=35;y=fallbackY;w=c.width-70;h=Math.min(c.height-y,Math.max(55,lines.length*38));fallbackY+=h+12;warnings++;}
  if(w<=0||h<=0)continue;ctx.save();ctx.beginPath();ctx.rect(x,y,w,h);ctx.clip();const fill=child(pr,'solidFill');if(fill){ctx.fillStyle=color(fill,'#e7e9f4');ctx.fillRect(x,y,w,h);}
  if(type==='pic'){const blip=all(sh,'blip')[0],target=sr.get(attr(blip,'embed')),entry=target&&zip.file(target);if(entry&&/\.(png|jpe?g|gif|webp|bmp)$/i.test(target)){try{const img=await createImageBitmap(new Blob([await entry.async('uint8array')]));ctx.drawImage(img,x,y,w,h);img.close();}catch{warnings++;}}else warnings++;}
  if(text){let yy=y+Math.max(4,Math.min(10,h*.08));for(const p of paras){const t=all(p,'t').map(e=>e.textContent).join('');if(!t){yy+=12;continue;}const r=all(p,'rPr')[0]||all(p,'defRPr')[0],sz=Number(r?.getAttribute('sz'))/100||22;let px=Math.max(9,Math.min(95,sz*EMU/72*sy));const bold=r?.getAttribute('b')==='1';ctx.font=`${bold?'700':'400'} ${px}px Arial`;ctx.fillStyle=color(r,'#17243a');ctx.textBaseline='top';const alignment=child(p,'pPr')?.getAttribute('algn');ctx.textAlign=alignment==='ctr'?'center':alignment==='r'?'right':'left';const xx=alignment==='ctr'?x+w/2:alignment==='r'?x+w-5:x+5;for(const row of wrap(ctx,t,Math.max(1,w-10))){if(yy+px>y+h+2){warnings++;break;}ctx.fillText(row,xx,yy,Math.max(1,w-10));yy+=px*1.23;}}}
  ctx.restore();
 }
 if(!titles.length&&!all(doc,'pic').length)warnings++;
 results.push({title:(titles[0]||`Slide ${i+1}`).split('\n')[0].slice(0,150),blob:await canvasBlob(c),page:i+1});}
 return {pages:results,warnings,kind:'pptx',mime:MIME};
}
async function pdf(file,progress){const base='https://cdn.jsdelivr.net/npm/pdfjs-dist@4.10.38/build/';const pdfjs=await import(base+'pdf.mjs');pdfjs.GlobalWorkerOptions.workerSrc=base+'pdf.worker.mjs';const doc=await pdfjs.getDocument({data:new Uint8Array(await file.arrayBuffer()),isEvalSupported:false,enableXfa:false}).promise;try{if(doc.numPages<1||doc.numPages>200)throw Error('PDF harus berisi 1–200 halaman.');const pages=[];for(let i=1;i<=doc.numPages;i++){progress(i,doc.numPages);const page=await doc.getPage(i),orig=page.getViewport({scale:1}),scale=Math.min(1280/orig.width,1280/orig.height),view=page.getViewport({scale}),c=document.createElement('canvas');c.width=Math.ceil(view.width);c.height=Math.ceil(view.height);await page.render({canvasContext:c.getContext('2d'),viewport:view,background:'white'}).promise;pages.push({title:`Halaman ${i}`,blob:await canvasBlob(c),page:i});page.cleanup();}return{pages,warnings:0,kind:'pdf',mime:'application/pdf'};}finally{await doc.destroy();}}
window.IPSImport={async render(file,progress){if(!file||file.size<1||file.size>25*1024*1024)throw Error('Ukuran file maksimal 25 MB.');if(/\.pdf$/i.test(file.name))return pdf(file,progress);if(/\.pptx$/i.test(file.name))return ppt(file,progress);throw Error('Gunakan file .pptx atau .pdf. Format .ppt tidak didukung.');}};
})();
