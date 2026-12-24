import { useEffect, useState } from "react";
import { doc, serverTimestamp, updateDoc } from "firebase/firestore";
import { db } from "./firebase.js";
import { LANGS, PERMISSIONS, ago } from "./data.js";

export function Online({ phone }) {
  if (phone.online) return <span className="dot on">Online</span>;
  return <span className="dot">{phone.remote && !phone.controllable ? "Website control off" : `Seen ${ago(phone.seen)}`}</span>;
}

const pick = (s) => ({
  language: s?.prefs?.language ?? "en", speakReplies: Boolean(s?.prefs?.speakReplies),
  speechRate: s?.prefs?.speechRate ?? 0.5, confirmEveryTap: Boolean(s?.prefs?.confirmEveryTap),
});

function Settings({ phone }) {
  const s = phone.settings;
  const saved = pick(s);
  const savedKey = JSON.stringify(saved);
  const [f, setF] = useState(saved);
  const [msg, setMsg] = useState("");
  const [busy, setBusy] = useState(false);
  // The phone changed something, or applied our request: show what it really has.
  useEffect(() => { setF(JSON.parse(savedKey)); }, [savedKey]);
  const waiting = Boolean(s.wanted);
  const changed = JSON.stringify(f) !== savedKey;

  async function save() {
    setBusy(true);
    setMsg("");
    const wanted = { at: serverTimestamp() };
    for (const k of Object.keys(f)) if (f[k] !== saved[k]) wanted[k] = f[k];
    try {
      await updateDoc(doc(db, s.path), { wanted });
      setMsg("");
    } catch (e) { setMsg(`Not sent: ${e.message ?? e}`); } finally { setBusy(false); }
  }

  return (
    <div className="settings">
      <label>Language
        <select value={f.language} onChange={(e) => setF({ ...f, language: e.target.value })}>
          {Object.entries(LANGS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
      </label>
      <label>Speech speed
        <input type="range" min="0.2" max="1" step="0.05" value={f.speechRate} onChange={(e) => setF({ ...f, speechRate: Number(e.target.value) })} />
      </label>
      <label className="check"><input type="checkbox" checked={f.speakReplies} onChange={(e) => setF({ ...f, speakReplies: e.target.checked })} /> Speak answers aloud</label>
      <label className="check" title="Can be switched off only on the phone">
        <input type="checkbox" checked={f.confirmEveryTap} disabled={saved.confirmEveryTap} onChange={(e) => setF({ ...f, confirmEveryTap: e.target.checked })} /> Ask before every tap
        {saved.confirmEveryTap && <small>Switch off on the phone</small>}
      </label>
      <div className="row">
        <button disabled={!changed || busy || !phone.controllable} onClick={save}>{busy ? "Sending…" : "Apply on phone"}</button>
        {changed && <button className="ghost" onClick={() => setF(saved)}>Undo</button>}
        <span className="muted">{waiting ? "Sent. Waiting for the phone to apply it (the phone must be on and online)…" : !phone.controllable ? "Locked: on the phone, open Orbive → Settings → Account & website and switch on “Control from website”." : !changed ? "Change a setting above, then press Apply." : ""}</span>
      </div>
      <p className="muted small">These are the phone’s own language and voice settings. They change on the phone itself a few seconds after you press Apply.</p>
      {msg && <p className="err">{msg}</p>}
    </div>
  );
}

export default function PhoneCard({ phone, onChat }) {
  const st = phone.settings?.status;
  return (
    <section className="card">
      <header className="cardhead">
        <div>
          <h3>{phone.name}</h3>
          <p className="muted">{st ? `Android ${st.android} · Orbive ${st.appVersion || "unknown"}` : "No settings uploaded yet"}</p>
        </div>
        <Online phone={phone} />
        {onChat && phone.remote && <button className="ghost" onClick={() => onChat(phone)}>Open chat</button>}
      </header>
      {!st ? <p className="muted">Settings appear after this phone runs Orbive 1.0.1 or newer while signed in.</p> : (
        <>
          <div className="chips">
            {Object.entries(PERMISSIONS).map(([k, label]) => <span key={k} className={`chip ${st.permissions?.[k] ? "good" : "bad"}`}>{label}: {st.permissions?.[k] ? "on" : "off"}</span>)}
          </div>
          <dl>
            {st.appsChecked != null && <><dt>Apps checked</dt><dd>{st.appsChecked}</dd></>}
            {st.skills && <><dt>Skills</dt><dd>{st.skills.total} on the phone · {st.skills.downloaded} downloaded · {st.skills.on} switched on</dd></>}
            <dt>AI providers</dt><dd>{st.providers?.length ? st.providers.join(", ") : "None set up"}</dd>
            <dt>Cursor</dt><dd>{st.cursor ? "On" : "Off"}</dd>
            <dt>Always listening</dt><dd>{st.alwaysListening ? "On" : "Off"}</dd>
            <dt>Call assistant</dt><dd>{st.callAssistant ? "On" : "Off"}</dd>
            <dt>Settings saved</dt><dd>{ago(phone.settings.updatedAt?.toMillis?.() ?? 0)}</dd>
          </dl>
          <Settings phone={phone} />
        </>
      )}
    </section>
  );
}
