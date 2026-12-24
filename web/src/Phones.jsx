import { useEffect, useMemo, useState } from "react";
import { doc, getDoc } from "firebase/firestore";
import { db } from "./firebase.js";
import { PERMISSIONS, ago, millis, problems } from "./data.js";
import PhoneCard, { Online } from "./Phone.jsx";

const KEYS = Object.keys(PERMISSIONS);
const accessOf = (p) => { const perm = p.settings?.status?.permissions; return perm ? KEYS.filter((k) => perm[k]).length : null; };

/** The apps this phone has learned (button maps), read from its saved map. Package names only; no screen text. */
function AppsKnown({ phone }) {
  const [apps, setApps] = useState(null); // null = loading, [] = none
  const [info, setInfo] = useState(null);
  const [q, setQ] = useState("");
  const [err, setErr] = useState("");
  const id = phone.key.split("/")[1];
  useEffect(() => {
    let live = true;
    setApps(null); setErr("");
    (async () => {
      const snap = await getDoc(doc(db, "users", phone.uid, "devices", id));
      if (!snap.exists()) return live && (setApps([]), setInfo(null));
      const d = snap.data();
      const bytes = Uint8Array.from(atob(d.maps || ""), (c) => c.charCodeAt(0));
      const text = await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).text();
      const j = JSON.parse(text);
      const list = Object.entries(j.apps ?? {}).map(([pkg, v]) => ({ pkg, n: v && typeof v === "object" ? Object.keys(v).length : 0 })).sort((a, b) => a.pkg.localeCompare(b.pkg));
      if (live) { setApps(list); setInfo({ screen: d.screen, android: d.android, at: millis(d.updatedAt) }); }
    })().catch((e) => live && (setApps([]), setErr(e.message ?? String(e))));
    return () => { live = false; };
  }, [phone.uid, id]);
  const shown = (apps ?? []).filter((a) => a.pkg.includes(q.toLowerCase()));
  return (
    <section className="card">
      <h3>Apps Orbive has checked on this phone</h3>
      {apps === null ? <p className="muted">Loading…</p> : apps.length === 0 ? <p className="empty">{err || "This phone has not saved its app list yet. It uploads after Orbive learns an app."}</p> : (
        <>
          <p className="muted">{apps.length} apps{info?.screen ? ` · screen ${info.screen}` : ""} · saved {ago(info?.at)}. These are the apps whose buttons Orbive has learned, so it can open and use them.</p>
          <input aria-label="Filter apps" placeholder="Filter apps" value={q} onChange={(e) => setQ(e.target.value)} />
          <div className="chips applist">{shown.map((a) => <span key={a.pkg} className="chip" title={`${a.n} saved details`}>{a.pkg}</span>)}</div>
        </>
      )}
    </section>
  );
}

export default function Phones({ phones, users, onOpenUser, onChat }) {
  const [q, setQ] = useState("");
  const [show, setShow] = useState("all");
  const [sel, setSel] = useState("");
  const list = useMemo(() => (phones ?? []).filter((p) => {
    const hay = `${p.name} ${p.email} ${p.settings?.status?.android ?? ""}`.toLowerCase();
    const bad = problems(p).length > 0;
    return hay.includes(q.trim().toLowerCase())
      && (show === "all" || (show === "online" ? p.online : show === "issues" ? bad : show === "quiet" ? Date.now() - p.seen > 7 * 86400000 : accessOf(p) !== null && !p.settings.status.permissions.accessibility));
  }), [phones, q, show]);
  if (!phones) return <p className="muted">Loading…</p>;
  const cur = phones.find((p) => p.key === sel);
  if (cur) {
    const owner = users?.find((u) => u.uid === cur.uid);
    return (
      <>
        <button className="ghost" onClick={() => setSel("")}>Back to phones</button>
        <h2>{cur.name}</h2>
        <p className="muted">{cur.email || "Unknown owner"} · {cur.online ? "online now" : `last seen ${ago(cur.seen)}`}{owner ? ` · ${owner.role === "admin" ? "admin" : "user"}` : ""}</p>
        <div className="row">
          {owner && <button className="ghost" onClick={() => onOpenUser(cur.uid)}>Open the user</button>}
          {cur.remote && <button className="ghost" onClick={() => onChat(cur)}>Open chat</button>}
        </div>
        <PhoneCard phone={cur} />
        <AppsKnown phone={cur} />
      </>
    );
  }
  return (
    <>
      <h2>Phones</h2>
      <p className="muted">Every phone signed in to Orbive: its model, Android and Orbive version, what access it has given, and how many apps and skills it has.</p>
      <div className="row">
        <input aria-label="Search phones" placeholder="Search by model, email or Android version" value={q} onChange={(e) => setQ(e.target.value)} />
        <select aria-label="Show" value={show} onChange={(e) => setShow(e.target.value)}>
          <option value="all">All phones</option><option value="online">Online now</option><option value="issues">Needs attention</option>
          <option value="noa11y">Accessibility off</option><option value="quiet">Quiet for 7 days+</option>
        </select>
      </div>
      {list.length === 0 ? <p className="empty">{phones.length ? "No phone matches." : "No phone has signed in yet."}</p> : (
        <div className="tablewrap"><table>
          <thead><tr><th>Phone</th><th>Owner</th><th>Status</th><th>Android · Orbive</th><th>Access</th><th>Apps</th><th>Skills</th><th>AI key</th></tr></thead>
          <tbody>{list.map((p) => {
            const st = p.settings?.status; const a = accessOf(p);
            return (
              <tr key={p.key} onClick={() => setSel(p.key)}>
                <td><button className="link" onClick={(e) => { e.stopPropagation(); setSel(p.key); }}>{p.name}</button></td>
                <td>{p.email || "—"}</td>
                <td><Online phone={p} /></td>
                <td>{st ? `${st.android || "?"} · ${st.appVersion || "?"}` : "—"}</td>
                <td>{a === null ? "—" : <span className={a === KEYS.length ? "chip good" : "chip bad"}>{a}/{KEYS.length} on</span>}</td>
                <td>{st?.appsChecked ?? "—"}</td>
                <td>{st?.skills ? `${st.skills.total} (${st.skills.downloaded} downloaded)` : "—"}</td>
                <td>{st ? ((st.providers ?? []).length ? "Yes" : <span className="warn">None</span>) : "—"}</td>
              </tr>
            );
          })}</tbody>
        </table></div>
      )}
    </>
  );
}
