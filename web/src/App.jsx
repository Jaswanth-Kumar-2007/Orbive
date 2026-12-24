import { useEffect, useState } from "react";
import { GoogleAuthProvider, onAuthStateChanged, sendPasswordResetEmail, getRedirectResult, signInWithEmailAndPassword, signInWithPopup, signInWithRedirect, signOut } from "firebase/auth";
import { doc, getDoc, onSnapshot } from "firebase/firestore";
import { auth, configured, db } from "./firebase.js";
import { usePhones, useUsers } from "./data.js";
import Chat from "./Chat.jsx";
import Devices from "./Devices.jsx";
import Overview from "./Overview.jsx";
import Phones from "./Phones.jsx";
import PhoneCard from "./Phone.jsx";
import Skills from "./Skills.jsx";
import Users, { UserDetail } from "./Users.jsx";

// Google sign-in: a pop-up first; if the browser blocks it (Edge often does), continue in this same tab with a redirect.
async function googleSignIn() {
  const provider = new GoogleAuthProvider();
  try { await signInWithPopup(auth, provider); } catch (e) {
    const c = e?.code ?? "";
    if (c.includes("popup-blocked") || c.includes("operation-not-supported")) { await signInWithRedirect(auth, provider); return; }
    throw e;
  }
}

function Login() {
  const [email, setEmail] = useState("");
  const [pass, setPass] = useState("");
  const [err, setErr] = useState("");
  const [info, setInfo] = useState("");
  const [busy, setBusy] = useState(false);
  useEffect(() => { // back from the Google page after a redirect sign-in: show why it failed, if it did
    if (auth) getRedirectResult(auth).catch((e) => setErr(`Google sign-in did not finish (${e?.code ?? "unknown"}).`));
  }, []);
  async function run(f, failed) {
    setErr("");
    setInfo("");
    setBusy(true);
    try { await f(); } catch (e) {
      const c = e?.code ?? "";
      setErr(c.includes("popup-closed") || c.includes("cancelled") ? "" : c.includes("network") ? "No internet connection."
        : c.includes("unauthorized-domain") ? `Firebase blocks this address (${location.hostname}). Add exactly this host in Firebase Authentication, Settings, Authorized domains.`
        : c.includes("popup-blocked") ? "Your browser blocked the Google window. Allow pop-ups for this site and try again."
        : c.includes("operation-not-allowed") ? "Google sign-in is switched off. Turn on the Google provider in Firebase Authentication, Sign-in method."
        : c.includes("api-key") || c.includes("invalid-api-key") ? "The Firebase web key in this deployment is wrong or missing."
        : c ? `${failed} (${c})` : failed);
    } finally { setPass(""); setBusy(false); }
  }
  return (
    <main className="login">
      <h1>ORBIVE</h1>
      <p className="muted">Sign in with the account you use on your phone.</p>
      <form onSubmit={(e) => { e.preventDefault(); run(() => signInWithEmailAndPassword(auth, email.trim(), pass), "Wrong email or password."); }}>
        <label>Email<input type="email" required autoComplete="username" value={email} onChange={(e) => setEmail(e.target.value)} /></label>
        <label>Password<input type="password" required autoComplete="current-password" value={pass} onChange={(e) => setPass(e.target.value)} /></label>
        <button disabled={busy}>{busy ? "Signing in…" : "Sign in"}</button>
        <button type="button" className="ghost" disabled={busy} onClick={() => run(googleSignIn, "Google sign-in did not work.")}>Continue with Google</button>
        <button type="button" className="link" disabled={busy} onClick={() => (email.includes("@")
          ? run(async () => { await sendPasswordResetEmail(auth, email.trim()); setInfo("If that email has an account, a reset link is on its way."); }, "The reset email could not be sent.")
          : setErr("Type your email first."))}>Forgot password</button>
      </form>
      {info && <p className="muted">{info}</p>}
      {err && <p className="err" role="alert">{err}</p>}
    </main>
  );
}

function Shell({ user, tabs, tab, go, children }) {
  return (
    <div className="shell">
      <aside>
        <h1>ORBIVE</h1>
        <nav>{tabs.map(([k, label]) => <button key={k} className={k === tab ? "active" : ""} aria-current={k === tab ? "page" : undefined} onClick={() => go(k)}>{label}</button>)}</nav>
        <div className="me"><small>{user.email}</small><button className="ghost" onClick={() => signOut(auth)}>Sign out</button></div>
      </aside>
      <main>{children}</main>
    </div>
  );
}

function AdminPanel({ user }) {
  const [tab, setTab] = useState("overview");
  const [open, setOpen] = useState("");
  const [phone, setPhone] = useState("");
  const [phones, e1] = usePhones(user, true);
  const [users, e2] = useUsers(phones);
  const go = (t) => { setTab(t); setOpen(""); };
  const openUser = (uid) => { setTab("users"); setOpen(uid); };
  const chat = (p) => { setPhone(p.key); go("chat"); };
  const chosen = open && users?.find((u) => u.uid === open);
  const err = e1 || e2;
  return (
    <Shell user={user} tab={tab} go={go} tabs={[["overview", "Overview"], ["users", "Users"], ["phones", "Phones"], ["chat", "Live chat"], ["skills", "Skills"], ["devices", "Button maps"]]}>
      {err && <p className="err" role="alert">Some data could not be loaded: {err}</p>}
      {tab === "overview" && <Overview users={users} phones={phones} onOpen={openUser} go={go} />}
      {tab === "users" && (chosen ? <UserDetail me={user} user={chosen} back={() => setOpen("")} onChat={chat} /> : <Users users={users} onOpen={openUser} />)}
      {tab === "phones" && <Phones phones={phones} users={users} onOpenUser={openUser} onChat={chat} />}
      {tab === "chat" && <Chat user={user} admin phones={phones} selected={phone} select={setPhone} />}
      {tab === "skills" && <><h2>Skills</h2><Skills /></>}
      {tab === "devices" && <Devices />}
    </Shell>
  );
}

function MyPanel({ user }) {
  const [tab, setTab] = useState("chat");
  const [phone, setPhone] = useState("");
  const [phones, err] = usePhones(user, false);
  return (
    <Shell user={user} tab={tab} go={setTab} tabs={[["chat", "Live chat"], ["phones", "My phones"]]}>
      {err && <p className="err" role="alert">Your phones could not be loaded: {err}</p>}
      {tab === "chat" ? <Chat user={user} admin={false} phones={phones} selected={phone} select={setPhone} /> : (
        <><h2>My phones</h2>{!phones ? <p className="muted">Loading…</p> : phones.length === 0 ? <p className="empty">No phone is signed in yet.</p>
          : phones.map((p) => <PhoneCard key={p.key} phone={p} onChat={(x) => { setPhone(x.key); setTab("chat"); }} />)}</>
      )}
    </Shell>
  );
}

function Signed({ user }) {
  const [access, setAccess] = useState(null); // live, so a role change or block takes effect at once
  useEffect(() => {
    let old = false; // admins/<uid>, the older way to mark an admin
    let last = {};
    let alive = true;
    const show = () => alive && setAccess({ admin: old || last.role === "admin", blocked: last.blocked === true });
    getDoc(doc(db, "admins", user.uid)).then((a) => { old = a.exists(); show(); }).catch(() => {});
    const stop = onSnapshot(doc(db, "users", user.uid), (s) => { last = s.data() ?? {}; show(); }, show);
    return () => { alive = false; stop(); };
  }, [user.uid]);
  if (!access) return <main className="login"><p className="muted">Checking access…</p></main>;
  if (access.blocked) {
    return <main className="login"><h1>ORBIVE</h1><p>An administrator has blocked this account.</p><button className="ghost" onClick={() => signOut(auth)}>Sign out</button></main>;
  }
  return access.admin ? <AdminPanel user={user} /> : <MyPanel user={user} />;
}

export default function App() {
  const [user, setUser] = useState(undefined);
  useEffect(() => (auth ? onAuthStateChanged(auth, setUser) : undefined), []);
  if (!configured) return <main className="login"><h1>ORBIVE</h1><p className="err">Configuration is missing. Set VITE_FIREBASE_API_KEY, VITE_FIREBASE_AUTH_DOMAIN and VITE_FIREBASE_PROJECT_ID, then build again.</p></main>;
  if (user === undefined) return <main className="login"><p className="muted">Loading…</p></main>;
  return user ? <Signed key={user.uid} user={user} /> : <Login />;
}
