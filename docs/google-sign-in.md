# Sign in with Google

Google is the only way in; the PINs and the admin passcode are gone. Firebase Auth
(project `afss-df164`) confirms the Google email, and the `approved_users` record
with that email opens. The device keeps the session for 30 days. An email with no
approved record is turned away.

## The admin

The Google account whose address is in the Worker's `ADMIN_EMAIL` setting gets the
Admin tools when it signs in with Google. It must be the same address as on the
admin's user record.

`ADMIN_EMAIL` is also where access and update requests are sent, so **changing it
changes who the admin is**.

The Worker checks Google's signed token itself on every admin request (`isAdminRequest`).
It ignores anything stored in Firestore.

## The database

The Firestore rules (`firestore.rules`) refuse everyone. The site sends each read and
write to the Worker's `POST /db` with its Google ID token, and the Worker checks who
it is (`requestUser`) and what they may touch (`dbAllowed`) before using its own key,
which the rules don't apply to:

- **Anyone:** read the transfer bonuses. Ask for access (`/notify-registration`).
- **Approved users:** their own saved searches, activity and search log; shared
  searches and comparisons they own (read, write, delete) or that are shared with
  them (read, or take themselves off); everyone's first and last names, to share with.
- **The admin:** everything.

Removing someone in Admin shuts them out within a minute.

`https://seats-proxy.erikchardin.workers.dev/db-status` says in plain words whether
the Worker's key works and whether the public is shut out.

### Setting it up (in this order)

1. [Firebase → Project settings → Service accounts](https://console.firebase.google.com/project/afss-df164/settings/serviceaccounts/adminsdk)
   → **Generate new private key**. A `.json` file downloads. It opens the whole
   database, so don't share it or commit it.
2. Cloudflare → Workers → **seats-proxy** → **Settings → Variables and Secrets** →
   **Add**, type **Secret**, name `FIREBASE_SERVICE_ACCOUNT`, value the whole contents
   of that file. **Deploy**, then delete the file.
3. Merge the change. Open `/db-status`: the first line must say **working**. Sign in
   with Google and check that saved searches and Admin load.
4. [Firestore → Rules](https://console.firebase.google.com/project/afss-df164/firestore/rules):
   replace everything with `firestore.rules`, **Publish**. `/db-status` should then
   say public access is **closed** (it can take a minute).
5. The `AFSS_PASSCODE` secret in Cloudflare is no longer used; delete it.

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
