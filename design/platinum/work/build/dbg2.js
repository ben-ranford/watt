const cs = await figma.getNodeByIdAsync('102:1262');
const out=[cs.type+' '+cs.name];
if (cs.componentPropertyDefinitions) out.push(JSON.stringify(cs.componentPropertyDefinitions));
const b = await figma.getNodeByIdAsync('109:3618');
out.push('kids '+b.children.map(c=>c.name+'@'+Math.round(c.y)).join(' | '));
const ps = b.findOne(n=>n.name==='Percent slot'); out.push(ps.children.map(c=>c.type+':'+c.name+':'+(c.characters||'')).join(','));
const d = await figma.getNodeByIdAsync('109:3917'); out.push(d.name+' '+JSON.stringify(d.fills)+' modes '+JSON.stringify(d.explicitVariableModes));
out.push(JSON.stringify(b.fills));
return out.join('\n');
