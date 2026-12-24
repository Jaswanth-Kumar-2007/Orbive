import { useEffect, useMemo, useState } from "react";
import { collection, collectionGroup, onSnapshot } from "firebase/firestore";
import { db } from "./firebase.js";

export const LANGS = { auto: "Automatic", en: "English", te: "Telugu", hi: "Hindi" };
export const PERMISSIONS = {
  accessibility: "Accessibility", overlay: "Display over apps", notifications: "Notifications",
  microphone: "Microphone", answerCalls: "Answer calls", callLog: "Call log",
};

export const millis = (t) => (t?.toMillis ? t.toMillis() : 0);

export function ago(ms, now = Date.now()) {
  if (!ms) return "never";
  const s = Math.max(0, (now - ms) / 1000);
  if (s < 90) return "just now";
  if (s < 5400) return `${Math.round(s / 60)} min ago`;
  if (s < 129600) return `${Math.round(s / 3600)} h ago`;
  return new Date(ms).toLocaleDateString();
}

/** Re-renders every 30 s, so "online" turns off by itself when a phone goes quiet. */
export function useNow() {
  const [now, setNow] = useState(Date.now());
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 30000);
    return () => clearInterval(t);
  }, []);
  return now;
}

function useLive(make, deps) {
  const [rows, setRows] = useState(null);
  const [err, setErr] = useState("");
  useEffect(() => onSnapshot(make(), (snap) => {
    setErr("");
    setRows(snap.docs.map((d) => ({ ...d.data({ serverTimestamps: "estimate" }), id: d.id, path: d.ref.path })));
  }, (e) => { setRows((r) => r ?? []); setErr(e.message ?? String(e)); }), deps); // eslint-disable-line
  return [rows, err];
}

/** Phones joined with their saved settings. An admin gets everyone's, anyone else only their own. */
export function usePhones(user, admin) {
  const [remote, e1] = useLive(() => (admin ? collectionGroup(db, "remote") : collection(db, "users", user.uid, "remote")), [user.uid, admin]);
  const [settings, e2] = useLive(() => (admin ? collectionGroup(db, "settings") : collection(db, "users", user.uid, "settings")), [user.uid, admin]);
  const now = useNow();
  const phones = useMemo(() => {
    if (!remote || !settings) return null;
    const by = new Map();
    for (const r of remote) by.set(`${r.path.split("/")[1]}/${r.id}`, { remote: r });
    for (const s of settings) {
      const k = `${s.path.split("/")[1]}/${s.id}`;
      by.set(k, { ...by.get(k), settings: s });
    }
    return [...by.entries()].map(([key, p]) => {
      const seen = Math.max(millis(p.remote?.lastSeen), millis(p.settings?.updatedAt));
      return {
        key, uid: key.split("/")[0], ...p, seen,
        name: p.settings?.status?.model || p.remote?.name || "Unknown phone",
        email: p.remote?.email || "",
        controllable: p.remote?.enabled === true,
        online: p.remote?.enabled === true && now - millis(p.remote?.lastSeen) < 150000,
      };
    }).sort((a, b) => b.online - a.online || b.seen - a.seen);
  }, [remote, settings, now]);
  return [phones, e1 || e2];
}

/** Every account, including ones that only show up through a linked phone. */
export function useUsers(phones) {
  const [docs, err] = useLive(() => collection(db, "users"), []);
  const users = useMemo(() => {
    if (!docs || !phones) return null;
    const by = new Map(docs.map((d) => [d.id, { ...d, uid: d.id }]));
    for (const p of phones) if (!by.has(p.uid)) by.set(p.uid, { uid: p.uid });
    return [...by.values()].map((u) => {
      const mine = phones.filter((p) => p.uid === u.uid);
      return {
        ...u, phones: mine, email: u.email || mine.find((p) => p.email)?.email || "",
        role: u.role === "admin" ? "admin" : "user", blocked: u.blocked === true,
        seen: Math.max(millis(u.lastSeen), ...mine.map((p) => p.seen), 0),
      };
    }).sort((a, b) => b.seen - a.seen);
  }, [docs, phones]);
  return [users, err];
}

/** What stops this phone from working fully, in words. */
export function problems(p) {
  const perm = p.settings?.status?.permissions;
  if (!perm) return [];
  return ["accessibility", "overlay", "microphone", "notifications"].filter((k) => perm[k] === false).map((k) => `${PERMISSIONS[k]} is off`)
    .concat((p.settings.status.providers ?? []).length === 0 ? ["No AI provider key"] : []);
}
