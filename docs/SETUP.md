# Owner setup: Supabase, Sign in with Apple, Google, signing

Leafy runs fully offline and signed-out with none of this. These steps turn on end-to-end
encrypted sync with Leafy for Mac and Android. The Mac app's repo (`rivertide-leafy`) holds the database files and
the sync protocol (`docs/SYNC.md`).

All three apps use sync record format v2. An app that uses another version can't read these records.

## 1. Apple Developer team (needed for a real iPhone)

1. Join the Apple Developer Program (paid) — required for Sign in with Apple, App Groups on
   device, Live Activities on device and TestFlight.
2. Put your team id in `Config/Secrets.xcconfig`: `LEAFY_DEVELOPMENT_TEAM = ABCDE12345`.
3. In Certificates, Identifiers & Profiles create (or let Xcode create automatically):
   - App ID `org.codethecure.leafy` with capabilities **Sign in with Apple** and **App Groups**
     (`group.org.codethecure.leafy`).
   - App ID `org.codethecure.leafy.widgets` with **App Groups** (`group.org.codethecure.leafy`).
4. Open `Leafy.xcodeproj`, select the Leafy and LeafyWidgets targets → Signing & Capabilities →
   check that both resolve with your team.

## 2. Supabase project

1. Create a new project at supabase.com (pick a region near your users).
2. In the SQL editor, run both files from the Mac app repo's `supabase/migrations`, in order (or run
   `supabase db push` there): `20261126000000_sync.sql`, then `20261222000000_account_deletion.sql`.
   The first creates `key_vault`, `records`, the
   `push_records` RPC, Row Level Security policies and adds `records` to the Realtime publication. The
   second adds account deletion (section 7).
3. Project Settings → API: copy the **Project URL** and the **anon public** key into
   `Config/Secrets.xcconfig` (copy `Config/Secrets.example.xcconfig` first):

   ```
   SUPABASE_URL = https:/$()/abcdefghijkl.supabase.co
   SUPABASE_ANON_KEY = eyJhbGciOi...
   ```

   (`/$()/` keeps xcconfig from treating `//` as a comment.) Never put the service-role key in the app.
4. Authentication → URL Configuration → **Redirect URLs**: add `leafy://auth-callback`.

## 3. Email one-time codes

Authentication → Providers → Email: enable. Authentication → Email Templates → "Magic Link":
include the 6-digit code so people can type it, e.g. `Your Leafy code is {{ .Token }}`.
Leafy asks for the email, then the code (`verifyOTP(type: .email)`).

## 4. Sign in with Apple (native, ID token)

1. Apple Developer → Identifiers → your App ID → enable **Sign in with Apple**.
2. Supabase → Authentication → Providers → **Apple**: enable, and add `org.codethecure.leafy` to
   **Client IDs** (the native bundle id is the audience of the ID token). The Services ID / secret
   key fields are only needed for web sign-in (the Mac app's browser flow).
3. Leafy sends a hashed nonce with the request and the raw nonce to Supabase
   (`signInWithIdToken(provider: .apple, idToken:, nonce:)`).

## 5. Google

Leafy uses the Supabase OAuth web flow inside `ASWebAuthenticationSession` with PKCE (no Google
SDK in the app):

1. Google Cloud Console → APIs & Services → Credentials → **Create OAuth client ID** → type
   **Web application**. Authorized redirect URI: `https://<project-ref>.supabase.co/auth/v1/callback`.
2. Supabase → Authentication → Providers → **Google**: enable, paste the web client id + secret.
3. Make sure `leafy://auth-callback` is in Supabase's Redirect URLs (step 2.4).

Optional native alternative: add the GoogleSignIn SDK, create an **iOS** OAuth client, put its
reversed client id in `GOOGLE_REVERSED_CLIENT_ID`, add it as a URL scheme, add the iOS client id to
Supabase's Google "Client IDs", and call `signInWithIdToken(provider: .google, …)`.

## 6. Check it works

1. Build and run on a device or simulator, open Settings → Account & sync → sign in.
2. First device: Leafy creates the data key and shows the recovery key — save it (copy, file,
   print, or keep the QR on screen for the next device).
3. Second device (Mac, Android or another iPhone): sign in with the same account → enter or scan the
   recovery key → data appears. A wrong key shows "That recovery key doesn't match."

## 7. Account deletion

1. `20261222000000_account_deletion.sql` (section 2) adds `delete_account()` and makes `push_records` take a per-person lock.
2. Sign in with Apple token revocation: Apple asks apps with account deletion to revoke the person's
   Apple tokens. This needs your Sign in with Apple private key, which must never be in the app. Run it
   on a server (for example a Supabase Edge Function that holds the key, exchanges a fresh
   authorization code and calls `https://appleid.apple.com/auth/revoke`) before `delete_account()`.
   This is **not built yet**.

## 8. App Store notes

- Privacy nutrition label: health & fitness data, user content; linked to the user only when sync
  is on; not used for tracking. Sync data is end-to-end encrypted.
- Export compliance: the app uses standard encryption (CryptoKit AES-GCM) to protect the user's own
  data; `ITSAppUsesNonExemptEncryption` is set to `false` — confirm this matches your own legal review.
- Speech and on-device AI run on the iPhone; Claude/Groq are only used with the person's own keys.
