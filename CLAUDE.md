# Notes for Claude sessions

## Testing never touches the real Firestore

`index.html` reads and writes the live Firebase project (`afss-df164`)
through the Worker's `/db`, with `fbGet`, `fbSet`, `fbPatch`, `fbDelete`, `fbList` and `fbQuery`.
Anything a test does while signed in (search logging, saved searches,
shares, user activity) lands in real users' data and shows up in
Admin → Search history.

When you drive the app in Playwright or any other browser test:

- Intercept every request to `firestore.googleapis.com` and answer it from
  an in-memory fake, e.g.
  `page.route('**/firestore.googleapis.com/**', route => ...)`.
  Fail the test, loudly, on any request that reaches the real host.
- Do the same for the worker's endpoints (`*.workers.dev`), `/db` above all.
- Never sign in as a real user, and never invent a test user (like `u2`)
  that the page could write to the live database under.
- Never write to, patch or delete real Firestore documents to set up or clean
  up a test. If real data needs changing, ask the user first.
