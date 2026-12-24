import { initializeApp } from "firebase/app";
import { getAuth } from "firebase/auth";
import { getFirestore } from "firebase/firestore";

// Public identifiers, not secrets: access is enforced by Auth + Firestore rules (admins only).
const cfg = {
  apiKey: import.meta.env.VITE_FIREBASE_API_KEY,
  // VITE_FIREBASE_AUTH_PROXY=1 serves Google sign-in from this site's own address (vercel.json forwards /__/auth to Firebase).
  // That is what keeps sign-in working in Edge and other browsers that block third-party storage.
  authDomain: import.meta.env.VITE_FIREBASE_AUTH_PROXY === "1" && typeof location !== "undefined" ? location.host : import.meta.env.VITE_FIREBASE_AUTH_DOMAIN,
  projectId: import.meta.env.VITE_FIREBASE_PROJECT_ID,
};
export const configured = Boolean(cfg.apiKey && cfg.authDomain && cfg.projectId);
const app = configured ? initializeApp(cfg) : null;
export const auth = app ? getAuth(app) : null;
export const db = app ? getFirestore(app) : null;
