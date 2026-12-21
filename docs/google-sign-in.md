# Sign in with Google

The lock screen offers Google beside the PIN. Firebase Auth (project `afss-df164`)
confirms the Google email, and the `approved_users` record with that email opens
exactly as its PIN would, so saves stay with the account. An email with no
approved record is turned away.

The admin passcode is separate: Google opens the admin's own user account, without
the Admin tools.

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
