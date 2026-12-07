const vcache={};
async function vname(id){ if(!vcache[id]){ const v=await figma.variables.getVariableByIdAsync(id); vcache[id]=v?v.name:id; } return vcache[id]; }
async function fillTok(n,prop){ const arr=n[prop]; if(!arr||arr===figma.mixed||!arr.length) return ''; const out=[]; for(const p of arr){ if(p.visible===false) continue; if(p.type==='SOLID'){ const b=p.boundVariables&&p.boundVariables.color; out.push(b?await vname(b.id):('#'+[p.color.r,p.color.g,p.color.b].map(x=>Math.round(x*255).toString(16).padStart(2,'0')).join('').toUpperCase())+(p.opacity<1?'@'+(+p.opacity.toFixed(2)):'')); } else out.push(p.type);} return out.join('+'); }
async function L(n,depth,ind,lines){
  if(n.type==='VECTOR'||n.name==='Spacer') return;
  let l='  '.repeat(ind)+n.id+' '+n.type[0]+':'+n.name+' '+Math.round(n.width*10)/10+'x'+Math.round(n.height*10)/10+'@'+Math.round(n.x*10)/10+','+Math.round(n.y*10)/10;
  if(n.visible===false) l+=' HIDDEN';
  if(n.opacity!==undefined&&n.opacity<1) l+=' op'+(+n.opacity.toFixed(2));
  if('layoutMode' in n && n.layoutMode!=='NONE') l+=' AL'+n.layoutMode[0]+' g'+n.itemSpacing+' p'+[n.paddingLeft,n.paddingTop,n.paddingRight,n.paddingBottom].join('/');
  let stop=false;
  if(n.type==='INSTANCE'){ const mc=await n.getMainComponentAsync(); const nm=mc?mc.name:'?'; const pn=mc&&mc.parent&&mc.parent.type==='COMPONENT_SET'?mc.parent.name:nm; l+=' <'+pn+(pn!==nm?'/'+nm:'')+'>'; const cp=n.componentProperties; if(cp) l+=' {'+Object.entries(cp).filter(([k,v])=>v.type!=='INSTANCE_SWAP'&&k.split('#')[0]!=='State'&&k.split('#')[0]!=='Type').map(([k,v])=>k.split('#')[0]+'='+String(v.value).slice(0,50)).join('; ')+'}'; stop=!(pn==='Menu'||pn==='Tab Pane'||pn==='Document Window'||pn==='Utility Window'||pn==='Alert'||pn==='Dialog'||pn==='List Box'); if(pn==='Watt / Menu Bar'){ const si=n.children.find(c=>c.name==='Status Item'); if(si){ lines.push(l); await L(si,0,ind+1,lines); return; } } }
  if('fills' in n && n.type!=='TEXT'){ const f=await fillTok(n,'fills'); if(f) l+=' f['+f+']'; }
  if('strokes' in n && n.strokes.length){ l+=' s['+await fillTok(n,'strokes')+' w'+(n.strokeWeight===figma.mixed?[n.strokeTopWeight,n.strokeRightWeight,n.strokeBottomWeight,n.strokeLeftWeight].join('/'):n.strokeWeight)+']'; }
  if('cornerRadius' in n && n.cornerRadius) l+=' r'+(n.cornerRadius===figma.mixed?'mix':n.cornerRadius);
  if(n.type==='TEXT'){ l+=' "'+n.characters.slice(0,90).replace(/\n/g,'\\n')+'" '+(n.fontName===figma.mixed?'mixed':n.fontName.family.replace('Pixelify Sans','PS')+'/'+n.fontName.style)+' '+n.fontSize+' '+await fillTok(n,'fills'); }
  lines.push(l);
  if(depth>0&&'children' in n&&!stop) for(const c of n.children) await L(c,depth-1,ind+1,lines);
}
async function board(n,depth){ const vm=n.explicitVariableModes; let h='BOARD '+n.id+' '+n.name+' modes:'; const o=[]; for(const [cid,mid] of Object.entries(vm||{})){ const c=await figma.variables.getVariableCollectionByIdAsync(cid); const m=c&&c.modes.find(m=>m.modeId===mid); o.push((c?c.name:cid)+'='+(m?m.name:mid)); } h+=o.join(','); const lines=[h]; await L(n,depth,0,lines); return lines.join('\n'); }

const ids='92:5619 92:5632 92:5644 92:5661 92:5674 92:5685 92:5695 92:5706 92:5717 92:5721 92:5725 92:5729'.split(' '); const out=[]; for(const id of ids){ const n=await figma.getNodeByIdAsync(id); if(!n){out.push('MISSING '+id);continue;} out.push(await board(n,9)); } return out.join('\n');