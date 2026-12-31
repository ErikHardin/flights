# AFSS for iPhone

A native shell around the site (`https://ech-technicalsolutions.com/flights/`)
that also refreshes the upgrade data from seats.aero by itself. The site is
loaded live, so web changes reach the app without a new build. Only changes
under `ios/` need one.

## What it adds to the site

- Booking links (United, Delta, Aeroplan) and the `x-safari-https://` links open
  in Safari. The site and seats.aero sign-in stay in the app.
- **Sign in with Google** opens in the system sign-in sheet, because Google
  refuses to run in an app's own web view. Builds without this can't sign in and ask for an update.
- The page's CSV exports and Million Miler videos open a share sheet.
- **Admin → Upgrade data → In the app**: a **Refresh now** button and status
  line. After the first successful refresh, the app refreshes by itself when
  it's opened and the data is over two hours old, and tries in the background
  when iOS allows. See `docs/upgrade-data.md`.

- **United Upgrades**, a medium Home Screen widget (iOS 17 or later): a page
  for each alerted saved search, with its flights that have space now by date,
  ten at a time, and the ones that opened in the last 24 hours in bold. Tap the
  plane for the first page and the latest results. It signs in through the app
  and asks the Worker for its list once an hour (`/widget-updates`). The Worker
  also sends the layout (`widgetLayout` in `worker/index.js`), so changing how
  it looks needs no new build; `AFSSWidget/WidgetLayout.swift` draws it, and a
  new kind of element or button does need one.

## First-time setup (on the Mac)

1. Open `ios/AFSS.xcodeproj` in Xcode. Under the AFSS target's **Signing &
   Capabilities**, pick your team; Xcode registers the bundle ID
   `com.ech-technicalsolutions.afss` (change it there if you'd rather use
   another). Commit and push that change (`DEVELOPMENT_TEAM` in
   `project.pbxproj`).
2. **App Store Connect → Apps → +**: a new iOS app with that bundle ID.
3. **Product → Xcode Cloud → Create Workflow**, for the AFSS scheme:
   - **Start condition**: branch changes on `main`, and under **Files and
     Folders** limit it to `ios/`. The upgrade data is committed to this repo
     several times a day; without this, every data commit starts a build.
   - **Actions**: Archive, iOS, with **Distribution Preparation** set to
     **App Store Connect**. Don't pick *TestFlight (Internal Testing Only)*:
     builds made that way can never go to external testers.
   - **Post-Actions**: TestFlight Internal Testing, with your internal group,
     and TestFlight External Testing, with your external group.
4. Start a build. Xcode Cloud sets the build number itself.
5. **External testers**: in App Store Connect, under **TestFlight → Test
   Information**, fill in the beta app description, feedback email and
   reviewer contact. Add a sign-in Apple's reviewer can use, and set a
   privacy policy URL under **App Information**. The first build sent to an
   external group goes through Beta App Review, which usually takes about a
   day.

The widget is its own target, `AFSSWidget`, with the bundle ID
`com.ech-technicalsolutions.afss.widget`. Open the project in Xcode once after
it's added and check that **Signing & Capabilities** shows no errors for both
targets, so Xcode registers the new ID before Xcode Cloud builds it.

## Files

| File | What it does |
|---|---|
| `AFSS/AFSSApp.swift` | App entry; refreshes on open and schedules background refreshes |
| `AFSS/RootView.swift` | The full-screen site, plus the seats.aero sign-in sheet |
| `AFSS/SiteController.swift` | Links, dialogs, downloads and the page ↔ app messages |
| `AFSS/UpgradeRefresher.swift` | The hidden seats.aero view: pull, check, save, status |
| `AFSS/ExportScript.swift` | The script that pulls the four classes (the Shortcut's) |
| `AFSS/Config.swift` | URLs, hosts and timings |
| `AFSSWidget/UpdatesWidget.swift` | The widget: timeline, page buttons and layout |
| `AFSSWidget/UpdatesStore.swift` | Fetches the widget's list and keeps the last one |
| `Shared/WidgetKey.swift` | The widget's sign-in key, in a keychain group both targets read |
| `AFSS-Info.plist` | Background refresh and save-to-Photos permissions, and the export-compliance answer |
