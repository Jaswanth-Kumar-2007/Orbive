import { useEffect, useMemo, useState } from "react";
import { collection, deleteDoc, doc, getDocs, setDoc } from "firebase/firestore";
import { db } from "./firebase.js";

const NAME_RE = /^[a-z0-9][a-z0-9-]{1,48}$/;

function frontmatterOf(body) {
  const m = /^---\n([\s\S]*?)\n---/.exec(body);
  const get = (k) => {
    const r = new RegExp(`^${k}:\\s*(.*)$`, "m").exec(m?.[1] ?? "");
    return r ? r[1].trim().replace(/^["']|["']$/g, "") : "";
  };
  return { name: get("name"), version: get("version"), description: get("description"), author: get("author") };
}

const BLANK = `---
name: my-skill
version: 1.0.0
author: admin
description: "One line on what it does."
platforms: [android]
permissions: [accessibility_service]
tools: [ui_observe]
requires: []
sensitivity: medium
---
# Instructions

1. ...
`;

export default function Skills() {
  const [items, setItems] = useState(null);
  const [sel, setSel] = useState(null); // {id, body, manifest, tier, isNew}
  const [msg, setMsg] = useState("");
  const [filter, setFilter] = useState("");

  async function load() {
    const snap = await getDocs(collection(db, "cloud_skills"));
    setItems(snap.docs.map((d) => ({ id: d.id, ...d.data() })).sort((a, b) => a.name.localeCompare(b.name)));
  }
  useEffect(() => { load().catch((e) => setMsg(String(e.message ?? e))); }, []);

  const shown = useMemo(() => (items ?? []).filter((i) => i.name.includes(filter.toLowerCase())), [items, filter]);

  async function save() {
    setMsg("");
    const fm = frontmatterOf(sel.body);
    if (!NAME_RE.test(fm.name)) return setMsg("The name in the skill header must be lowercase letters, digits and hyphens (2 to 49 characters).");
    if (!/^\d+\.\d+\.\d+$/.test(fm.version)) return setMsg("The version must look like 1.0.0.");
    if (/(api[_-]?key|secret|token|password)\s*[:=]\s*\S{8,}/i.test(sel.body)) return setMsg("The text looks like it contains a key or secret. Remove it.");
    if (sel.isNew && items.some((i) => i.name === fm.name)) return setMsg("A skill with that name already exists. Open it to edit.");
    try {
      await setDoc(doc(db, "cloud_skills", fm.name), {
      name: fm.name, version: fm.version, description: fm.description, author: fm.author,
      tier: sel.tier || "optional", body: sel.body, manifest: sel.manifest || "",
      });
    } catch (e) { return setMsg(`Not saved: ${e.message ?? e}`); }
    setMsg(`Saved ${fm.name} ${fm.version}.`);
    setSel(null);
    await load();
  }

  async function remove() {
    if (!window.confirm(`Delete "${sel.id}" from the public catalog? Phones that already imported it keep their copy.`)) return;
    try { await deleteDoc(doc(db, "cloud_skills", sel.id)); } catch (e) { return setMsg(`Not deleted: ${e.message ?? e}`); }
    setSel(null);
    await load();
  }

  if (sel) {
    return (
      <>
        <button className="ghost" onClick={() => setSel(null)}>← Back</button>
        <h2>{sel.isNew ? "New skill" : sel.id}</h2>
        <label className="muted">Skill (SKILL.md)</label>
        <textarea rows={22} value={sel.body} onChange={(e) => setSel({ ...sel, body: e.target.value })} spellCheck={false} />
        <label className="muted">manifest.yaml (optional)</label>
        <textarea rows={4} value={sel.manifest} onChange={(e) => setSel({ ...sel, manifest: e.target.value })} spellCheck={false} />
        <div className="row">
          <select value={sel.tier} onChange={(e) => setSel({ ...sel, tier: e.target.value })}>
            <option value="required">required</option>
            <option value="optional">optional</option>
          </select>
          <button onClick={save}>Save</button>
          {!sel.isNew && <button className="ghost" onClick={remove}>Delete</button>}
        </div>
        {msg && <p className="err">{msg}</p>}
        <p className="muted">Skills are Markdown only. Phones show every tool a skill wants and install it switched off until the user approves.</p>
      </>
    );
  }
  return (
    <>
      <div className="row">
        <input placeholder="Filter skills" value={filter} onChange={(e) => setFilter(e.target.value)} />
        <button onClick={() => setSel({ id: "", body: BLANK, manifest: "", tier: "optional", isNew: true })}>New</button>
      </div>
      {msg && <p className="muted">{msg}</p>}
      {items === null ? <p className="muted">Loading…</p> : (
        <ul>
          {shown.map((i) => (
            <li key={i.id} className="card click" onClick={() => setSel({ id: i.id, body: i.body ?? "", manifest: i.manifest ?? "", tier: i.tier || "optional" })}>
              <b>{i.name}</b> <span className="muted">{i.version} · {i.tier || "optional"}</span>
              <small>{i.description}</small>
            </li>
          ))}
        </ul>
      )}
      <p className="muted">{items?.length ?? 0} skills in the public catalog. Users can download them one by one, or all at once, from Skills → cloud icon in the app.</p>
    </>
  );
}
