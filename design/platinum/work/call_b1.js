const vcache={};
async function vname(id){ if(!vcache[id]){ const v=await figma.variables.getVariableByIdAsync(id); vcache[id]=v?v.name:id; } return vcache[id]; }
const H=x=>Math.round(x*255).toString(16).padStart(2,'0').toUpperCase();
const hx=(c,o)=>'#'+H(c.r)+H(c.g)+H(c.b)+((o!==undefined&&o<1)?'@'+(+o.toFixed(2)):'');
async function paints(arr){ if(!arr||arr===figma.mixed) return 'mixed'; const out=[]; for(const p of arr){ if(p.visible===false) continue; if(p.type==='SOLID'){ let s=hx(p.color,p.opacity); const b=p.boundVariables&&p.boundVariables.color; if(b) s=await vname(b.id)+'('+s+')'; out.push(s);} else if(p.type==='IMAGE'){out.push('IMAGE '+p.scaleMode+' '+(p.imageHash||'').slice(0,6));} else out.push(p.type); } return out.join('+'); }
async function ser(n,depth,ind){
  const pad='  '.repeat(ind); let l=pad+n.id+' '+n.type[0]+':'+n.name+' '+Math.round(n.width*100)/100+'x'+Math.round(n.height*100)/100+' @'+Math.round(n.x*100)/100+','+Math.round(n.y*100)/100;
  if(n.visible===false) l+=' HIDDEN';
  if(n.opacity!==undefined&&n.opacity<1) l+=' op'+n.opacity;
  if('layoutMode' in n && n.layoutMode!=='NONE'){ l+=' AL:'+n.layoutMode[0]+' gap'+n.itemSpacing+' pad'+n.paddingLeft+','+n.paddingTop+','+n.paddingRight+','+n.paddingBottom+' al'+n.primaryAxisAlignItems+'/'+n.counterAxisAlignItems; }
  if('layoutPositioning' in n && n.layoutPositioning==='ABSOLUTE') l+=' ABS';
  if('layoutSizingHorizontal' in n && n.parent && n.parent.layoutMode && n.parent.layoutMode!=='NONE') l+=' sz:'+n.layoutSizingHorizontal[0]+n.layoutSizingVertical[0];
  if('fills' in n){ const f=await paints(n.fills); if(f) l+=' fill['+f+']'; }
  if('strokes' in n && n.strokes.length){ l+=' stroke['+await paints(n.strokes)+' w'+(n.strokeWeight===figma.mixed?('T'+n.strokeTopWeight+'R'+n.strokeRightWeight+'B'+n.strokeBottomWeight+'L'+n.strokeLeftWeight):n.strokeWeight)+' '+n.strokeAlign+(n.dashPattern&&n.dashPattern.length?' dash'+n.dashPattern:'')+']'; }
  if('cornerRadius' in n && n.cornerRadius){ l+=' r'+(n.cornerRadius===figma.mixed?[n.topLeftRadius,n.topRightRadius,n.bottomRightRadius,n.bottomLeftRadius].join('/'):n.cornerRadius); }
  if('clipsContent' in n && n.clipsContent && n.type!=='TEXT') l+=' clip';
  if('effects' in n && n.effects.length){ let es=''; try{ if(n.effectStyleId){const st=await figma.getStyleByIdAsync(n.effectStyleId); es=st?st.name:''; } }catch(e){} l+=' fx['+(es?es+':':'')+n.effects.map(e=>e.type[0]+(e.color?hx(e.color,e.color.a):'')+' '+(e.offset?e.offset.x+','+e.offset.y:'')+' r'+e.radius+(e.spread?' s'+e.spread:'')).join(';')+']'; }
  if(n.type==='TEXT'){ let ts=''; try{ if(n.textStyleId && n.textStyleId!==figma.mixed){const st=await figma.getStyleByIdAsync(n.textStyleId); ts=st?st.name:'';} }catch(e){} l+=' "'+n.characters.slice(0,60)+'" '+(n.fontName===figma.mixed?'mixedfont':n.fontName.family+'/'+n.fontName.style)+' '+(n.fontSize===figma.mixed?'mix':n.fontSize)+' lh'+(n.lineHeight===figma.mixed?'mix':n.lineHeight.unit==='AUTO'?'auto':n.lineHeight.value)+' ls'+(n.letterSpacing===figma.mixed?'mix':n.letterSpacing.value)+' ta'+n.textAlignHorizontal[0]+(n.textDecoration&&n.textDecoration!=='NONE'?' '+n.textDecoration:'')+(ts?' style['+ts+']':''); }
  if(n.type==='INSTANCE'){ const mc=await n.getMainComponentAsync(); l+=' <'+(mc?(mc.parent&&mc.parent.type==='COMPONENT_SET'?mc.parent.name+'/':'')+mc.name:'?')+'>'; const cp=n.componentProperties; if(cp){ l+=' props{'+Object.entries(cp).map(([k,v])=>k.split('#')[0]+'='+(v.type==='INSTANCE_SWAP'?'swap':v.value)).join(', ')+'}'; } }
  if(n.type==='VECTOR'||n.type==='BOOLEAN_OPERATION'||n.type==='LINE'||n.type==='ELLIPSE'||n.type==='RECTANGLE'||n.type==='POLYGON'||n.type==='STAR'){ }
  const lines=[l];
  let stop=false; if(n.type==='INSTANCE'){ const mc=await n.getMainComponentAsync(); const nm=mc?mc.name:''; const pn=mc&&mc.parent&&mc.parent.type==='COMPONENT_SET'?mc.parent.name:nm; stop = !(pn.startsWith('Watt')||pn==='Menu Bar'||pn==='Menu'||pn==='Tab Pane'||pn==='Alert'||pn==='Dialog'||pn==='Document Window'||pn==='Utility Window'); }
  if(depth>0 && 'children' in n && !stop){ for(const c of n.children) lines.push(...await ser(c,depth-1,ind+1)); }
  return lines;
}

async function board(n,depth){ const vm=n.explicitVariableModes; let h='BOARD '+n.id+' '+n.name+' modes:'; try{ const o=[]; for(const [cid,mid] of Object.entries(vm||{})){ const c=await figma.variables.getVariableCollectionByIdAsync(cid); const m=c&&c.modes.find(m=>m.modeId===mid); o.push((c?c.name:cid)+'='+(m?m.name:mid)); } h+=o.join(','); }catch(e){h+='err'} return [h,...await ser(n,depth,0)]; }

const ids='87:1215 87:1531 87:1675 87:1767'.split(' '); const out=[]; for(const id of ids){ const n=await figma.getNodeByIdAsync(id); if(!n){out.push('MISSING '+id);continue;} out.push(...await board(n,8)); } return out.join('\n');