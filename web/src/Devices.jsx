import { useEffect, useState } from "react";
import { collectionGroup, deleteDoc, doc, getDocs } from "firebase/firestore";
import { db } from "./firebase.js";
import { ago, millis } from "./data.js";

export default function Devices() {
  const [items, setItems] = useState(null);
  const [msg, setMsg] = useState("");
  async function load() {
    try {
      const snap = await getDocs(collectionGroup(db, "devices"));
      setItems(snap.docs.map((d) => ({ path: d.ref.path, ...d.data() })));
    } catch (e) { setItems([]); setMsg(e.message ?? String(e)); }
  }
  useEffect(() => { load(); }, []);
  async function remove(path) {
    if (!window.confirm("Delete this record? The phone can upload it again.")) return;
    try { await deleteDoc(doc(db, path)); await load(); } catch (e) { setMsg(`Not deleted: ${e.message ?? e}`); }
  }
  return (
    <>
      <h2>Button maps</h2>
      <p className="muted">Where each phone has learned that app buttons are. No screen text or messages.</p>
      {items && items.length > 0 && <p><b>{items.reduce((n, d) => n + (d.appCount ?? 0), 0)}</b> apps checked on <b>{items.length}</b> phones.</p>}
      {msg && <p className="err">{msg}</p>}
      {items === null ? <p className="muted">Loading…</p> : items.length === 0 ? <p className="empty">No phone has saved its button map yet.</p> : (
        <ul>{items.map((d) => (
          <li key={d.path} className="card row spread">
            <div><b>{d.model || "Unknown phone"}</b><small>Android {d.android} · {d.screen} · {d.appCount ?? 0} apps · {ago(millis(d.updatedAt))}</small></div>
            <button className="ghost" onClick={() => remove(d.path)}>Delete</button>
          </li>
        ))}</ul>
      )}
    </>
  );
}
