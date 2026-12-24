import { useEffect, useState } from "react";
import { collection, getCountFromServer } from "firebase/firestore";
import { db } from "./firebase.js";
import { ago, problems } from "./data.js";

export default function Overview({ users, phones, onOpen, go }) {
  const [catalog, setCatalog] = useState(null);
  useEffect(() => { getCountFromServer(collection(db, "cloud_skills")).then((s) => setCatalog(s.data().count)).catch(() => setCatalog(-1)); }, []);
  if (!users || !phones) return <p className="muted">Loading…</p>;
  const week = Date.now() - 7 * 86400000;
  const attention = phones.filter((p) => p.seen > week).map((p) => ({ p, list: problems(p) })).filter((x) => x.list.length);
  const sum = (f) => phones.reduce((n, p) => n + (Number(f(p.settings?.status)) || 0), 0);
  const reporting = phones.filter((p) => p.settings?.status?.appsChecked != null).length; // phones on the newer app version
  const tiles = [["Users", users.length], ["Phones", phones.length], ["Online now", phones.filter((p) => p.online).length], ["Blocked", users.filter((u) => u.blocked).length]];
  const withStatus = phones.filter((p) => p.settings?.status?.permissions);
  const a11yOn = withStatus.filter((p) => p.settings.status.permissions.accessibility).length;
  const noKey = withStatus.filter((p) => !(p.settings.status.providers ?? []).length).length;
  const quiet = phones.filter((p) => Date.now() - p.seen > 7 * 86400000).length;
  const access = [
    ["Accessibility on", withStatus.length ? `${a11yOn}/${withStatus.length}` : "—", "phones that let Orbive control the screen"],
    ["No AI key", withStatus.length ? noKey : "—", "phones that cannot use AI commands yet"],
    ["Quiet 7 days+", quiet, "phones not seen for a week"],
  ];
  const extra = [
    ["Apps checked", reporting ? sum((s) => s?.appsChecked) : "—", "apps whose buttons the phones have learned"],
    ["Skills in catalog", catalog == null ? "…" : catalog < 0 ? "?" : catalog, "available to download"],
    ["Skills downloaded", reporting ? sum((s) => s?.skills?.downloaded) : "—", "on users' phones, all together"],
  ];
  return (
    <>
      <h2>Overview</h2>
      <div className="tiles">{tiles.map(([k, v]) => <button key={k} className="tile" onClick={() => go(k === "Phones" || k === "Online now" ? "chat" : "users")}><b>{v}</b><span>{k}</span></button>)}</div>
      <div className="tiles">{extra.map(([k, v, hint]) => <button key={k} className="tile" title={hint} onClick={() => go(k === "Apps checked" ? "devices" : "skills")}><b>{v}</b><span>{k}</span></button>)}</div>
      <div className="tiles">{access.map(([k, v, hint]) => <button key={k} className="tile" title={hint} onClick={() => go("phones")}><b>{v}</b><span>{k}</span></button>)}</div>
      {reporting < phones.length && <p className="muted">Apps and downloads show only for phones on the latest app version ({reporting} of {phones.length} so far).</p>}
      <h3>Needs attention</h3>
      {attention.length === 0 ? <p className="empty">Every phone active this week has the access it needs.</p> : (
        <ul>
          {attention.map(({ p, list }) => (
            <li key={p.key} className="card click" onClick={() => onOpen(p.uid)}>
              <b>{p.name}</b> <span className="muted">{p.email} · seen {ago(p.seen)}</span>
              <small className="warn">{list.join(" · ")}</small>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}
