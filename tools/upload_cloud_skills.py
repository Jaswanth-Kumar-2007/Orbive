"""Uploads cloud_skills/skills/* to the public Firestore collection `cloud_skills`.
Uses the sign-in the Firebase CLI already holds (run `firebase login` first). Replaces documents with the same name.
Usage: python tools/upload_cloud_skills.py
"""
import json, os, sys, urllib.request, urllib.parse

PROJECT = 'orbit-assistant-25a84'
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
src = os.path.join(root, 'cloud_skills', 'skills')
# The Firebase CLI's own public OAuth client (published in firebase-tools).
CID = '563584335869-fgrhgmd47bqnekij5i8b5pr03ho849e6.apps.googleusercontent.com'
CSEC = 'j9iVZfS8kkCEFUPaAeJV0sAi'

cfg = json.load(open(os.path.expanduser('~/.config/configstore/firebase-tools.json'), encoding='utf-8'))
data = urllib.parse.urlencode({'grant_type': 'refresh_token', 'refresh_token': cfg['tokens']['refresh_token'],
                               'client_id': CID, 'client_secret': CSEC}).encode()
tok = json.load(urllib.request.urlopen(urllib.request.Request('https://oauth2.googleapis.com/token', data)))['access_token']

def s(v): return {'stringValue': v}
def put(name, fields):
    url = f'https://firestore.googleapis.com/v1/projects/{PROJECT}/databases/(default)/documents/cloud_skills/{name}'
    req = urllib.request.Request(url, json.dumps({'fields': fields}).encode(), method='PATCH',
        headers={'Authorization': 'Bearer ' + tok, 'Content-Type': 'application/json', 'x-goog-user-project': PROJECT})
    urllib.request.urlopen(req).read()

index = json.load(open(os.path.join(src, 'index.json'), encoding='utf-8'))
n = 0
for e in index:
    d = os.path.join(src, e['name'])
    body = open(os.path.join(d, 'SKILL.md'), encoding='utf-8').read()
    mf = os.path.join(d, 'manifest.yaml')
    f = {'name': s(e['name']), 'version': s(e.get('version') or ''), 'description': s(e.get('description') or ''),
         'author': s(e.get('author') or ''), 'tier': s(e.get('tier') or 'optional'), 'body': s(body),
         'manifest': s(open(mf, encoding='utf-8').read() if os.path.isfile(mf) else '')}
    put(e['name'], f)
    n += 1
print('uploaded', n, 'skills')
