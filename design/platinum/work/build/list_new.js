const out=[];
for (const s of PAGE.children.filter(n=>n.type==='SECTION' && n.name.startsWith('Platinum / Parity additions'))) {
  out.push('SECTION '+s.id+' '+s.name+' '+Math.round(s.width)+'x'+Math.round(s.height)+' @'+Math.round(s.x)+','+Math.round(s.y)+' n='+s.children.length);
  for (const c of s.children) out.push(c.id+'|'+c.name+'|'+Math.round(c.width)+'x'+Math.round(c.height)+'|'+Math.round(c.x)+','+Math.round(c.y)+'|'+JSON.stringify(c.explicitVariableModes).slice(-12));
}
return out.join('\n');
