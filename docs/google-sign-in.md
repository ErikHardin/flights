# Sign in with Google

The lock screen offers Google beside the PIN. Firebase Auth (project `afss-df164`)
confirms the Google email, and the `approved_users` record with that email opens
exactly as its PIN would, so saves stay with the account. An email with no
approved record is turned away.

## The admin

The Google account in the Worker's `ADMIN_GOOGLE_EMAIL` variable gets the Admin tools
when it signs in with Google. Set it in Cloudflare: **Workers & Pages → seats-proxy →
Settings → Variables and Secrets → Add**, type **Text**, then **Deploy**. It must be the
same address as on the admin's user record. Until it's set, only the admin passcode opens
the tools, and the passcode keeps working after.

The Worker checks Google's signed token itself on every admin request (`isAdminRequest`).
It ignores anything stored in Firestore, which anyone could write.

This does not secure the database by itself. The Firestore rules still have to
allow requests with no sign-in for the PIN to work.

## One-time setup

1. [Firebase console](https://console.firebase.google.com/project/afss-df164/authentication)
   → **Authentication** → **Get started** → **Google** → **Enable**, pick a support
   email, **Save**.
2. **Authentication → Settings → Authorized domains** → add
   `ech-technicalsolutions.com`.
3. [Google Cloud credentials](https://console.cloud.google.com/apis/credentials?project=afss-df164)
   → **Web client (auto created by Google Service)** → **Authorized redirect URIs**
   → add both, exactly:
   - `https://ech-technicalsolutions.com/flights/google-signin.html`
   - `https://ech-technicalsolutions.com/flights/google-signin-app.html`

## Who has used it

**Admin → Users →** a user shows **Google sign-in** with the last time, or
"Not used yet" (`lastGoogle` on `user_activity`).
