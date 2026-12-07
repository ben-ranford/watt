const ids='87:1531 87:1675 87:1767 89:2441 89:2526 89:2611 89:2694 89:2777 89:2873 89:2982 89:3069 89:3112 90:3562 90:3697 90:3797 90:3886 90:4011 92:4645 92:4735 92:4822 92:4921 92:5009 92:5094 92:5177 92:5262 92:5347 92:5403 92:5453 92:5503'.split(' ');
const out={}; const fx={};
for(const id of ids){ const n=await figma.getNodeByIdAsync(id);
 const texts=n.findAll(x=>x.type==='TEXT').map(t=>t.characters).filter(t=>!/^(File|Edit|View|Special|Help|Finder|9:41 AM)$/.test(t));
 out[id]=texts;
 for(const x of n.findAll(y=>['Window','Status Panel','Menu','Submenu','Coach Mark','Desktop','Body','Pane'].includes(y.name)&&y.type==='FRAME')){ const e=(x.effects||[]).map(e=>e.type+' '+(e.color?('#'+[e.color.r,e.color.g,e.color.b].map(v=>Math.round(v*255).toString(16).padStart(2,'0')).join('')):'')+' '+(e.offset?e.offset.x+','+e.offset.y:'')+' r'+e.radius).join(';'); const k=x.name+'|'+e+'|'+(x.fills.length?x.fills.map(f=>f.type).join(','):'nofill'); fx[k]=(fx[k]||0)+1; }
 const tb=n.findOne(y=>y.name==='Title Bar'); if(tb){ const t=tb.findOne(z=>z.type==='TEXT'); out[id].unshift('TITLEBAR:'+(t?t.characters:'(none)')); }
}
return {out,fx};
