import { useState } from "react";
import { doc, serverTimestamp, setDoc } from "firebase/firestore";
import { db } from "./firebase.js";
import { ago, problems } from "./data.js";
import PhoneCard from "./Phone.jsx";

const title = (u) => u.email || u.name || `User ${u.uid.slice(0, 6)}`;

function Access({ me, user }) {
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState("");
  const self = me.uid === user.uid;

  async function change(next, question) {
    if (!window.confirm(question)) return;
    setBusy(true);
    setMsg("");
    try {
      await setDoc(doc(db, "users", user.uid), { role: user.role, blocked: user.blocked, ...next, accessBy: me.uid, accessAt: serverTimestamp() }, { merge: true });
    } catch (e) { setMsg(`Not changed: ${e.message ?? e}`); } finally { setBusy(false); }
  }

  return (
    <section className="card">
      <h3>Access</h3>
      <p className="muted">
        {self ? "This is you. Another admin has to change your access."
          : user.blocked ? "Blocked. This account cannot use the website, cloud saving or remote chat. Orbive itself still works on the phone."
          : user.role === "admin" ? "Admin. Can see and control every phone, and change other people's access."
          : "User. Can see and control only their own phones."}
      </p>
      {!self && (
        <div className="row">
          {user.role === "admin"
            ? <button className="ghost" disabled={busy} onClick={() => change({ role: "user" }, `Remove admin access from ${title(user)}?`)}>Remove admin</button>
            : <button className="ghost" disabled={busy || user.blocked} onClick={() => change({ role: "admin" }, `Make ${title(user)} an admin? They will be able to see and control every phone.`)}>Make admin</button>}
          {user.blocked
            ? <button disabled={busy} onClick={() => change({ blocked: false }, `Unblock ${title(user)}?`)}>Unblock</button>
            : <button className="danger" disabled={busy} onClick={() => change({ blocked: true, role: "user" }, `Block ${title(user)}? They lose website and cloud access, and any admin role, until you unblock them.`)}>Block user</button>}
        </div>
      )}
      {msg && <p className="err">{msg}</p>}
    </section>
  );
}

export function UserDetail({ me, user, back, onChat }) {
  return (
    <>
      <button className="ghost" onClick={back}>Back to users</button>
      <h2>{title(user)}</h2>
      <p className="muted">{user.name && user.email ? `${user.name} · ` : ""}Last active {ago(user.seen)}</p>
      <Access me={me} user={user} />
      {user.phones.length === 0 ? <p className="empty">No phone is signed in to this account.</p> : user.phones.map((p) => <PhoneCard key={p.key} phone={p} onChat={user.blocked ? null : onChat} />)}
    </>
  );
}

export default function Users({ users, onOpen }) {
  const [q, setQ] = useState("");
  const [show, setShow] = useState("all");
  if (!users) return <p className="muted">Loading…</p>;
  const list = users.filter((u) => `${u.email} ${u.name ?? ""}`.toLowerCase().includes(q.trim().toLowerCase())
    && (show === "all" || (show === "admin" ? u.role === "admin" : show === "blocked" ? u.blocked : u.phones.some((p) => p.online))));
  return (
    <>
      <h2>Users</h2>
      <div className="row">
        <input aria-label="Search users" placeholder="Search by email or name" value={q} onChange={(e) => setQ(e.target.value)} />
        <select aria-label="Show" value={show} onChange={(e) => setShow(e.target.value)}>
          <option value="all">Everyone</option><option value="online">Online</option><option value="admin">Admins</option><option value="blocked">Blocked</option>
        </select>
      </div>
      {list.length === 0 ? <p className="empty">{users.length ? "Nobody matches that search." : "Nobody has signed in yet."}</p> : (
        <div className="tablewrap"><table>
          <thead><tr><th>User</th><th>Access</th><th>Phones</th><th>Last active</th><th>Needs attention</th></tr></thead>
          <tbody>
            {list.map((u) => {
              const bad = u.phones.flatMap(problems).length;
              return (
                <tr key={u.uid} onClick={() => onOpen(u.uid)}>
                  <td><button className="link" onClick={(e) => { e.stopPropagation(); onOpen(u.uid); }}>{title(u)}</button></td>
                  <td>{u.blocked ? <span className="chip bad">Blocked</span> : u.role === "admin" ? <span className="chip good">Admin</span> : "User"}</td>
                  <td>{u.phones.length ? `${u.phones.length}${u.phones.some((p) => p.online) ? ", online" : ""}` : "None"}</td>
                  <td>{ago(u.seen)}</td>
                  <td>{bad ? <span className="warn">{bad} {bad === 1 ? "issue" : "issues"}</span> : ""}</td>
                </tr>
              );
            })}
          </tbody>
        </table></div>
      )}
    </>
  );
}
