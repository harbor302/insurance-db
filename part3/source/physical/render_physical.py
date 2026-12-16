#!/usr/bin/env python3
# Name: Yuhan Ma | NetID: ym3447
# Team: Yuhan Ma and Harbor Liu
"""Render the complete deployed physical schema directly from read-only SQLite metadata."""
import argparse
from collections import defaultdict
from html import escape
import hashlib
import json
from pathlib import Path
import sqlite3
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[2]
ap=argparse.ArgumentParser(description=__doc__)
ap.add_argument('--database',type=Path,default=ROOT / 'database/insurance_part3.sqlite')
ap.add_argument('--output',type=Path,default=ROOT / 'reproduced/diagrams')
args=ap.parse_args();out=args.output;out.mkdir(parents=True,exist_ok=True)
DOT=shutil.which('dot')
if DOT is None:raise SystemExit('Graphviz dot is required to render ERD PDFs. Install Graphviz and ensure dot is on PATH.')
before=hashlib.sha256(args.database.read_bytes()).hexdigest()
db=sqlite3.connect(args.database.resolve().as_uri()+'?mode=ro',uri=True)
names=[r[0] for r in db.execute("SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name")]
entities={};relationships=[]
for name in names:
 fields=[dict(zip(['cid','name','type','notnull','default','pk'],r)) for r in db.execute('SELECT * FROM pragma_table_info(?)',(name,))]
 uniques=[]
 for ix in db.execute('SELECT * FROM pragma_index_list(?)',(name,)):
  if ix[2] and not ix[4]:uniques.append([r[2] for r in db.execute('SELECT * FROM pragma_index_info(?)',(ix[1],))])
 groups=defaultdict(list)
 for row in db.execute('SELECT * FROM pragma_foreign_key_list(?)',(name,)):groups[row[0]].append(row)
 fknames=set()
 for ident,rows in groups.items():
  rows.sort(key=lambda r:r[1]);child=[r[3] for r in rows];parent=[r[4] for r in rows];target=rows[0][2]
  fknames.update(child)
  if any(x is None for x in parent):
   parent=[r[1] for r in sorted(db.execute('SELECT * FROM pragma_table_info(?)',(target,)),key=lambda r:r[5]) if r[5]]
  assert len(parent)==len(child)
  target_uniques=[]
  for ix in db.execute('SELECT * FROM pragma_index_list(?)',(target,)):
   if ix[2] and not ix[4]:target_uniques.append([r[2] for r in db.execute('SELECT * FROM pragma_index_info(?)',(ix[1],))])
  assert any(cols==parent for cols in target_uniques),(name,target,parent,target_uniques)
  required=all(next(f for f in fields if f['name']==col)['notnull'] for col in child)
  at_most_one=any(set(u).issubset(set(child)) for u in uniques)
  relationships.append({'id':f'{name}__fk_{ident}','child':name,'parent':target,'child_columns':child,'parent_columns':parent,'parent_per_child':'1' if required else '0..1','children_per_parent':'0..1' if at_most_one else '0..N'})
 entities[name]={'fields':fields,'keys':[f for f in fields if f['pk'] or f['name'] in fknames],'fk_names':fknames}
db.close()
analytics={'AnalyticsRun','AnalyticsDocument','AnalyticsTopic','AnalyticsTopicTerm','AnalyticsDocumentTopic','CountyModelEvaluation'}
colors={'core':'#315c7a','lake':'#326b57','analytics':'#915732','physical':'#69518c'}

def render(stem,selected,title):
 links=[r for r in relationships if r['child'] in selected and r['parent'] in selected]
 lines=['digraph ERD {','graph [rankdir=LR, bgcolor="white", pad=0.5, nodesep=0.45, ranksep=1.0, splines=true, outputorder=edgesfirst, fontname="Helvetica", fontsize=18, labelloc=t, label='+json.dumps(title+'\nName: Yuhan Ma | NetID: ym3447 | Team: Yuhan Ma and Harbor Liu (hl6597)\n'+f'{len(selected)} tables; {len(links)} declared FK relationships. Keys only; all attributes in complete_physical_schema.sql.\nPK primary key; FK foreign key; ? nullable. Edge P/C = parents per child / children per parent.\nComposite FK edge labels list all child columns; edges are grouped by the declared constraint, not individual columns.')+'];',
 'node [shape=plain, fontname="Helvetica", fontsize=11];',
 'edge [fontname="Helvetica", fontsize=8.5, color="#637b8b", fontcolor="#263d50", penwidth=0.65, arrowsize=0.45];']
 for name in sorted(selected):
  entity=entities[name]
  category='analytics' if name in analytics else 'physical' if name in {'PhysicalRefreshRun','PlanMeasureSummary'} else 'lake' if name.startswith('Lake') or name.startswith('PlanEvidence') else 'core'
  color=colors[category]
  html=['<TABLE BORDER="1" CELLBORDER="0" CELLSPACING="0" CELLPADDING="5" COLOR="'+color+'">',f'<TR><TD BGCOLOR="{color}" PORT="header"><FONT COLOR="white"><B>{escape(name)}</B></FONT></TD></TR>']
  for field in entity['keys']:
   key=('PK ' if field['pk'] else '')+('FK ' if field['name'] in entity['fk_names'] else '')
   html.append(f'<TR><TD ALIGN="LEFT" PORT="f{field["cid"]}">{key}{escape(field["name"])} [{field["type"]}]'+(' ?' if not field['notnull'] else '')+'</TD></TR>')
  html.append('</TABLE>');lines.append(json.dumps(name)+' [label=<'+''.join(html)+'>];')
 for rel in links:
  pcid=next(f['cid'] for f in entities[rel['parent']]['fields'] if f['name']==rel['parent_columns'][0])
  ccid=next(f['cid'] for f in entities[rel['child']]['fields'] if f['name']==rel['child_columns'][0])
  label=rel['parent_per_child']+' / '+rel['children_per_parent']
  if len(rel['child_columns'])>1:label+='\n('+', '.join(rel['child_columns'])+')'
  # One central P/C label avoids ambiguous overlapping labels at high-degree key ports.
  lines.append(f'{json.dumps(rel["parent"])}:f{pcid}:e -> {json.dumps(rel["child"])}:f{ccid}:w [id={json.dumps(rel["id"])}, label={json.dumps(label)}, tooltip={json.dumps(str(rel))}];')
 lines.append('}')
 path=out/f'{stem}.dot';path.write_text('\n'.join(lines)+'\n')
 subprocess.run([DOT,'-Tpdf',str(path),'-o',str(out/f'{stem}.pdf')],check=True)
 geometry=json.loads(subprocess.check_output([DOT,'-Tjson',str(path)]))
 actual_nodes={n['name'] for n in geometry['objects']};assert actual_nodes==set(selected)
 actual_edges={e['id'] for e in geometry['edges']};assert actual_edges=={r['id'] for r in links}
 nodes=[]
 for n in geometry['objects']:
  x,y=map(float,n['pos'].split(','));w=float(n['width'])*72;h=float(n['height'])*72
  nodes.append({'name':n['name'],'x':x,'y':y,'width':w,'height':h})
 overlaps=[]
 for i,a in enumerate(nodes):
  for b in nodes[i+1:]:
   if abs(a['x']-b['x'])<(a['width']+b['width'])/2-0.1 and abs(a['y']-b['y'])<(a['height']+b['height'])/2-0.1:overlaps.append([a['name'],b['name']])
 assert not overlaps,overlaps
 (out/f'{stem}-layout.json').write_text(json.dumps({'bounds':geometry['bb'],'nodes':nodes,'relationships':links},indent=2))
 return {'tables':len(selected),'foreign_keys':len(links),'composite_foreign_keys':sum(len(r['child_columns'])>1 for r in links),'key_fields':sum(len(entities[n]['keys']) for n in selected),'node_set_match':True,'edge_constraint_set_match':True,'all_parent_keys_complete':True,'no_entity_box_overlap':True,'pdf_sha256':hashlib.sha256((out/f'{stem}.pdf').read_bytes()).hexdigest(),'pdf_geometry_bounds':geometry['bb']}
all_result=render('complete_physical_erd',set(names),'Complete deployed Part III physical ERD')
anchors={r['parent'] for r in relationships if r['child'] in analytics}
focused=render('analytics_physical_erd',analytics|anchors,'Part III analytics relations and parent anchors')
assert before==hashlib.sha256(args.database.read_bytes()).hexdigest()
result={'status':'structural_pass_visual_pending','database_sha256':before,'database_unchanged':True,'complete':all_result,'analytics':focused,'legend':'Edge P/C denotes parents per child and children per parent respectively; central label belongs to its exact FK edge. Composite column labels supplement all key fields shown in boxes.'}
(out/'diagram-validation.json').write_text(json.dumps(result,indent=2)+'\n')
print(json.dumps(result,indent=2))
