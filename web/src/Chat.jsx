import { useEffect, useRef, useState } from "react";
import { addDoc, collection, deleteDoc, doc, limitToLast, onSnapshot, orderBy, query, serverTimestamp } from "firebase/firestore";
import { db } from "./firebase.js";
import { Online } from "./Phone.jsx";

const STATUS = { pending: "Waiting for the phone", running: "Working on it", failed: "Did not work", expired: "Too old, not run" };

export default function Chat({ user, admin, phones, selected, select }) {
  const [msgs, setMsgs] = useState([]);
  const [text, setText] = useState("");
  const [err, setErr] = useState("");
  const endRef = useRef(null);
  const linked = (phones ?? []).filter((p) => p.remote);
  const cur = linked.find((p) => p.key === selected) ?? linked[0];
  const path = cur?.remote.path;

  useEffect(() => {
    setMsgs([]);
    setErr("");
    if (!path) return undefined;
    return onSnapshot(query(collection(db, path, "chat"), orderBy("at", "asc"), limitToLast(200)),
      (snap) => setMsgs(snap.docs.map((d) => ({ ...d.data(), id: d.id }))), (e) => setErr(e.message ?? String(e)));
  }, [path]);
  useEffect(() => { endRef.current?.scrollIntoView({ block: "nearest" }); }, [msgs.length]);

  async function send(e) {
    e.preventDefault();
    const t = text.trim();
    if (!t || !path) return;
    setErr("");
    setText("");
    try {
      await addDoc(collection(db, path, "chat"), { role: "user", text: t.slice(0, 6000), at: serverTimestamp(), status: "pending" });
    } catch (x) { setText(t); setErr(`Not sent: ${x.message ?? x}`); }
  }
  // The phone is waiting for a yes or no. Only the phone's own owner can answer from here (an admin cannot approve on someone else's phone).
  const waiting = msgs.length > 0 && msgs[msgs.length - 1].status === "approval" ? msgs[msgs.length - 1] : null;
  async function answer(yes) {
    setErr("");
    try {
      await addDoc(collection(db, path, "chat"), { role: "user", text: yes ? "yes" : "no", at: serverTimestamp(), status: "answer" });
    } catch (x) { setErr(`Not sent: ${x.message ?? x}`); }
  }
  async function clear() {
    if (!window.confirm("Delete the messages shown here?")) return;
    try { await Promise.all(msgs.map((m) => deleteDoc(doc(db, path, "chat", m.id)))); } catch (x) { setErr(`Not deleted: ${x.message ?? x}`); }
  }

  if (!phones) return <p className="muted">Loading…</p>;
  if (!cur) return <><h2>Live chat</h2><p className="empty">No phone is linked yet. On the phone, open Orbive, then Settings, then Account &amp; website, and sign in.</p></>;
  return (
    <>
      <h2>Live chat</h2>
      <div className="split">
        <div className="phonelist">
          {linked.map((p) => (
            <button key={p.key} className={p.key === cur.key ? "phone active" : "phone"} aria-pressed={p.key === cur.key} onClick={() => select(p.key)}>
              <b>{p.name}</b>{admin && <small>{p.email}</small>}<Online phone={p} />
            </button>
          ))}
        </div>
        <div className="talk">
          <div className="chat" aria-live="polite">
            {msgs.length === 0 && <p className="empty">Type a command, such as “open YouTube”.</p>}
            {msgs.map((m) => (
              <div key={m.id} className={`bubble ${m.role}`}>{m.text}{m.role === "user" && STATUS[m.status] && <small>{STATUS[m.status]}</small>}</div>
            ))}
            {waiting && (
              <div className="row">
                {cur.uid === user.uid
                  ? <><button onClick={() => answer(true)}>Approve</button><button className="ghost" onClick={() => answer(false)}>Deny</button></>
                  : <p className="muted">Waiting for the phone owner to approve on the phone.</p>}
              </div>
            )}
            <div ref={endRef} />
          </div>
          <form onSubmit={send} className="row">
            <input aria-label="Command" placeholder={cur.online ? "Tell this phone what to do" : cur.controllable ? "Offline. Runs if it returns within 10 minutes" : "Website control is off on this phone"} value={text} onChange={(e) => setText(e.target.value)} disabled={!cur.controllable} />
            <button disabled={!cur.controllable || !text.trim()}>Send</button>
          </form>
          {err && <p className="err">{err}</p>}
          {!cur.controllable && <p className="err">Sending is locked. On this phone, open Orbive → Settings → Account &amp; website and switch on “Control from website”.</p>}
          {cur.controllable && !cur.online && <p className="muted">This phone is offline. Your message waits and runs only if the phone comes back within 10 minutes.</p>}
          <div className="row spread">
            <p className="muted">Sending messages and posting need a yes: say it or tap it on the phone, or tap Approve here (phone owner only).</p>
            {cur.uid === user.uid && msgs.length > 0 && <button className="ghost" onClick={clear}>Clear chat</button>}
          </div>
        </div>
      </div>
    </>
  );
}
