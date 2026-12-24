# Orbive admin panel (React + Vite)

Sends text commands to your phone through Firestore. Sign-in is Firebase email/password.

## Run locally
```
cd web
npm install
cp .env.example .env.local   # fill VITE_FIREBASE_API_KEY (already filled if generated)
npm run dev
```

## Deploy to Vercel
1. Push the repo to GitHub, then import it in Vercel. Set **Root Directory** to `web` (if the repo root is `android-ai-assistant`) or `android-ai-assistant/web` (if the repo root is the parent folder). Framework: Vite (build `npm run build`, output `dist`; `vercel.json` already says so).
2. Add these environment variables in Vercel (Production and Preview). The values are in your Firebase console under Project settings > Your apps > Web app, and in your local `web/.env.local`:
   - `VITE_FIREBASE_API_KEY`
   - `VITE_FIREBASE_AUTH_DOMAIN`
   - `VITE_FIREBASE_PROJECT_ID`
3. Deploy, then in the Firebase console go to **Authentication > Settings > Authorized domains** and add your `*.vercel.app` domain. Sign-in fails until you do.
4. `vercel.json` sets security headers (CSP, no framing, HSTS). The web API key is a public identifier, not a secret; access is controlled by the Firestore rules.

## Security model
- Only users with an `admins/<uid>` document in Firestore are admins (create it in the Firebase console). Everyone else is denied.
- Public: anyone may read the skill catalog (`cloud_skills`). Only admins may write it, and writes are validated by the rules.
- Admins can list and delete the device records that phones write under `users/{uid}/devices/{id}`. Notifications, screen text and keys are never stored.
- Disable public sign-up: add your admin user under Authentication > Users and turn off "Allow users to sign up".
- Deploy rules from `android-ai-assistant`: `firebase login` then `firebase deploy --only firestore:rules`.

## Google sign-in in Microsoft Edge

Edge can block the Google pop-up and third-party storage. The site first tries the pop-up, then signs in on the same tab. For the most reliable sign-in, serve it from your own address:

1. In Google Cloud Console → APIs & Services → Credentials → the web client Firebase created, add `https://<your-site>/__/auth/handler` to **Authorized redirect URIs**.
2. In Vercel, set `VITE_FIREBASE_AUTH_PROXY=1` and redeploy. `vercel.json` already forwards `/__/auth` to Firebase.
3. Keep `<your-site>` in Firebase → Authentication → Settings → Authorized domains.
