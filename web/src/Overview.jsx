import { ago, problems } from "./data.js";

export default function Overview({ users, phones, onOpen, go }) {
  if (!users || !phones) return <p className="muted">Loading…</p>;
  const week = Date.now() - 7 * 86400000;
  const attention = phones.filter((p) => p.seen > week).map((p) => ({ p, list: problems(p) })).filter((x) => x.list.length);
  const tiles = [["Users", users.length], ["Phones", phones.length], ["Online now", phones.filter((p) => p.online).length], ["Blocked", users.filter((u) => u.blocked).length]];
  return (
    <>
      <h2>Overview</h2>
      <div className="tiles">{tiles.map(([k, v]) => <button key={k} className="tile" onClick={() => go(k === "Phones" || k === "Online now" ? "chat" : "users")}><b>{v}</b><span>{k}</span></button>)}</div>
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
