"""Builds cloud_skills/skills/ (index.json + one folder per skill) from the skills/ folder.
Upload the contents of cloud_skills/skills to Firebase Storage under the path skills/.
Usage: python tools/build_cloud_catalog.py [skill-name ...]   (default: every skill)
"""
import json, os, re, shutil, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
srcs = [os.path.join(root, 'skills'), os.path.join(root, 'extra_skills')]
out = os.path.join(root, 'cloud_skills', 'skills')
only = set(sys.argv[1:])
shutil.rmtree(out, ignore_errors=True)
os.makedirs(out)
index = []
for src, name in sorted((a, b) for a in srcs if os.path.isdir(a) for b in os.listdir(a)):
    d = os.path.join(src, name)
    md = os.path.join(d, 'SKILL.md')
    if not os.path.isfile(md) or (only and name not in only):
        continue
    text = open(md, encoding='utf-8').read()
    front = text.split('---')[1] if text.startswith('---') else ''
    def field(k):
        m = re.search(r'^%s:\s*(.*)$' % k, front, re.M)
        return m.group(1).strip().strip('"\'') if m else ''
    mf = os.path.isfile(os.path.join(d, 'manifest.yaml'))
    os.makedirs(os.path.join(out, name))
    shutil.copy(md, os.path.join(out, name, 'SKILL.md'))
    if mf:
        shutil.copy(os.path.join(d, 'manifest.yaml'), os.path.join(out, name, 'manifest.yaml'))
    index.append({'name': field('name') or name, 'version': field('version'), 'description': field('description'),
                  'author': field('author'), 'manifest': mf,
                  'tier': 'required' if src == srcs[0] else 'optional'})
json.dump(index, open(os.path.join(out, 'index.json'), 'w', encoding='utf-8'), indent=2)
print(len(index), 'skills ->', out)
