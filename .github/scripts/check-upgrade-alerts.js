#!/usr/bin/env node
// Text people about new upgrade space on their saved searches.
//
// Runs after each new upgrade download (update-upgrade-history.yml). For every
// account whose saved searches have an alert on and whose alert settings say
// "Text message", it works out which flights each of those searches shows now
// that it didn't the last time this ran, and texts them through an
// email-to-text gateway with Resend, as the Worker sends its own texts.
//
// The matching is not repeated here: it is the AlertMatch block of index.html,
// cut out by its marker comments, so a text and the app's "New since your last
// visit" card always agree on what counts.
//
// What it keeps, on each saved_searches/<user> record, in one field the app
// never writes: alertTexted = { <search id>: { keys:[...], day:"YYYY-MM-DD" } },
// the flights already texted about and the day of the last text.
//
// Secrets (GitHub → Settings → Secrets and variables → Actions):
//   FIREBASE_SERVICE_ACCOUNT  the JSON key of a service account on afss-df164
//                             (Firebase console → Project settings → Service
//                             accounts → Generate new private key). The app's
//                             own key can't list everyone's saved searches.
//   RESEND_API_KEY            the same Resend key the Worker uses.
// Without them it says so and stops, and the data refresh carries on.
//
//   node .github/scripts/check-upgrade-alerts.js            check and text
//   node .github/scripts/check-upgrade-alerts.js --dry-run  print, send nothing, save nothing

"use strict";
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const ROOT = path.resolve(__dirname, "..", "..");
const PROJECT = "afss-df164";
const FS_BASE = `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents`;
const FROM = "support@ech-technicalsolutions.com";
const APP_URL = "https://ech-technicalsolutions.com/flights/";
const DRY = process.argv.includes("--dry-run");
const KEEP = 3000;           // keys kept per search, as the app keeps
const LINES_PER_TEXT = 3;    // flights listed in one text; the rest are counted

function loadAlertMatch() {
  const html = fs.readFileSync(path.join(ROOT, "index.html"), "utf8");
  const a = html.indexOf("// <alert-match>"), b = html.indexOf("// </alert-match>");
  if (a < 0 || b < 0) throw new Error("index.html has no // <alert-match> block");
  return new Function(html.slice(a, b) + "\nreturn AlertMatch;")();
}

// ── The upgrade data, as the app loads it ──
function parseCSV(text) {
  const lines = text.split("\n").filter(Boolean), out = [];
  for (let i = 1; i < lines.length; i++) {
    const c = lines[i].split(",");
    if (c.length < 7) continue;
    out.push({ departure_date:c[0].trim(), last_seen:c[1].trim(), flight_number:c[2].trim(),
               aircraft:c[3].trim(), origin_airport:c[4].trim(), destination_airport:c[5].trim(),
               inventory:c[6].trim(), fare_class:c[6].trim().replace(/[0-9]/g, "") });
  }
  return out;
}

function readJSON(name) {
  try { return JSON.parse(fs.readFileSync(path.join(ROOT, name), "utf8")); } catch (e) { return null; }
}

function loadData(AM) {
  // The PZ file may hold every class (a phone import is one combined export);
  // a class with a file of its own takes that file, as fetchUpgradeExtraCSVs does.
  const byClass = {};
  AM.CLASSES.forEach(fc => { byClass[fc] = []; });
  parseCSV(fs.readFileSync(path.join(ROOT, "PNPZ_Data_PZ.csv"), "utf8")).forEach(r => {
    const fc = r.fare_class.toUpperCase();
    if (byClass[fc]) byClass[fc].push(r);
  });
  AM.CLASSES.forEach(fc => {
    if (fc === "PZ") return;
    const f = path.join(ROOT, `PNPZ_Data_${fc}.csv`);
    if (!fs.existsSync(f)) return;
    const rows = parseCSV(fs.readFileSync(f, "utf8"));
    if (rows.length) byClass[fc] = rows;
  });
  const regions = {}, names = { NA:"North America", SA:"South America", EU:"Europe", AF:"Africa", AS:"Asia", OC:"Oceania" };
  const ar = readJSON("airport_regions.json") || {};
  Object.keys(ar).forEach(k => { if (names[k]) ar[k].split(" ").forEach(c => { regions[c] = names[k]; }); });
  const us = new Set((ar.USA || "").split(" "));
  const country = {};   // airport -> ISO country, for a region narrowed to countries
  Object.keys(ar.countries || {}).forEach(iso => { ar.countries[iso].split(" ").forEach(c => { country[c] = iso; }); });
  return {
    byClass: AM.withThroughLegs(byClass, readJSON("through_routes.json")),
    regionOf: code => regions[String(code || "").toUpperCase()] || null,
    isUS: code => us.has(String(code || "").toUpperCase()),
    countryOf: code => country[String(code || "").toUpperCase()] || null,
    schedule: readJSON("ua_schedule.json") || {}
  };
}

// ── Firestore, as the service account ──
async function accessToken(sa) {
  const b64 = o => Buffer.from(JSON.stringify(o)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const head = b64({ alg:"RS256", typ:"JWT" });
  const claim = b64({ iss:sa.client_email, scope:"https://www.googleapis.com/auth/datastore",
                      aud:"https://oauth2.googleapis.com/token", iat:now, exp:now + 3600 });
  const sig = crypto.createSign("RSA-SHA256").update(head + "." + claim).sign(sa.private_key, "base64url");
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method:"POST", headers:{ "Content-Type":"application/x-www-form-urlencoded" },
    body:"grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=" + head + "." + claim + "." + sig
  });
  const j = await res.json();
  if (!j.access_token) throw new Error("Service account sign-in failed: " + (j.error_description || j.error || res.status));
  return j.access_token;
}

async function listRecords(token) {
  const out = [];
  let page = "";
  do {
    const res = await fetch(`${FS_BASE}/saved_searches?pageSize=300${page ? "&pageToken=" + encodeURIComponent(page) : ""}`,
                            { headers:{ Authorization:"Bearer " + token } });
    const j = await res.json();
    if (!res.ok) throw new Error("Could not list saved searches: " + JSON.stringify(j.error || j));
    (j.documents || []).forEach(d => out.push(d));
    page = j.nextPageToken || "";
  } while (page);
  return out;
}

async function saveTexted(token, docName, texted) {
  const res = await fetch(`https://firestore.googleapis.com/v1/${docName}?updateMask.fieldPaths=alertTexted`, {
    method:"PATCH", headers:{ Authorization:"Bearer " + token, "Content-Type":"application/json" },
    body:JSON.stringify({ fields:{ alertTexted:{ stringValue:JSON.stringify(texted) } } })
  });
  if (!res.ok) throw new Error("Could not save alertTexted: " + res.status + " " + (await res.text()));
}

function field(f, k) {
  const v = f[k];
  if (!v) return undefined;
  if (v.stringValue !== undefined) return v.stringValue;
  if (v.integerValue !== undefined) return parseInt(v.integerValue, 10);
  if (v.booleanValue !== undefined) return v.booleanValue;
  return undefined;
}

function parseJSON(s, fallback) {
  try { const v = JSON.parse(s); return v == null ? fallback : v; } catch (e) { return fallback; }
}

async function sendText(to, text) {
  const res = await fetch("https://api.resend.com/emails", {
    method:"POST",
    headers:{ Authorization:"Bearer " + process.env.RESEND_API_KEY, "Content-Type":"application/json" },
    body:JSON.stringify({ from:FROM, to:[to], subject:"Upgrade space", text })
  });
  if (!res.ok) throw new Error("Resend refused the text: " + res.status + " " + (await res.text()));
}

// One text per person: up to three flights, then how many more.
function message(AM, news) {
  const all = [];
  news.forEach(n => n.hits.forEach(h => all.push({ h, name:n.search.name })));
  const lines = all.slice(0, LINES_PER_TEXT).map(x =>
    `${x.h.fc} ${x.h.seats}: ${x.h.flight} ${x.h.o}-${x.h.d} ${AM.shortDate(x.h.date)} ("${x.name}")`);
  const more = all.length - LINES_PER_TEXT;
  return "Upgrade space opened:\n" + lines.join("\n") +
         (more > 0 ? `\n+${more} more` : "") + "\n" + APP_URL;
}

async function main() {
  const AM = loadAlertMatch();
  const sa = process.env.FIREBASE_SERVICE_ACCOUNT;
  if (!sa) { console.log("No FIREBASE_SERVICE_ACCOUNT secret: upgrade alert texts are off."); return; }
  if (!process.env.RESEND_API_KEY && !DRY) { console.log("No RESEND_API_KEY secret: upgrade alert texts are off."); return; }

  const data = loadData(AM);
  const today = new Date().toISOString().slice(0, 10);
  const token = await accessToken(JSON.parse(sa));
  const records = await listRecords(token);
  let texts = 0, people = 0;

  for (const doc of records) {
    const f = doc.fields || {};
    const searches = parseJSON(field(f, "searches"), []).filter(s => s && s.alert);
    if (!searches.length) continue;
    const delivery = field(f, "alertDelivery") || "app";
    const to = AM.textAddress(field(f, "alertPhone"), field(f, "alertCarrier"));
    if (delivery !== "text" || !to) continue;
    people++;
    const min = field(f, "alertMin") || 1;
    const daily = field(f, "alertDaily") !== false;
    const seenInApp = parseJSON(field(f, "alertSeen"), {});
    const before = parseJSON(field(f, "alertTexted"), {});
    const after = {}, news = [];

    searches.forEach(s => {
      const hits = AM.hitsFor(s, data, today, min);
      const keys = hits.slice(0, KEEP).map(h => h.key);
      const prev = before[s.id] ? before[s.id].keys : seenInApp[s.id];
      // First look at a search: start from what it shows now, as the app does.
      if (!prev) { after[s.id] = { keys, day:"" }; return; }
      const known = new Set(prev);
      const fresh = hits.filter(h => !known.has(h.key));
      const lastDay = before[s.id] ? before[s.id].day : "";
      if (fresh.length && daily && lastDay === today) {
        // Already texted today: hold these for tomorrow's first run by not
        // counting them as known, and keep the rest of the list current.
        after[s.id] = { keys:keys.filter(k => !fresh.some(h => h.key === k)), day:lastDay };
        return;
      }
      after[s.id] = { keys, day: fresh.length ? today : lastDay };
      if (fresh.length) news.push({ search:s, hits:fresh });
    });

    const who = doc.name.split("/").pop();
    if (news.length) {
      const text = message(AM, news);
      if (DRY) console.log(`-- would text ${who}:\n${text}`);
      else {
        try { await sendText(to, text); texts++; }
        catch (e) {
          // Not sent: keep the old record so the same flights are tried next run.
          console.error(`Text to ${who} failed: ${e.message}`);
          continue;
        }
      }
    }
    if (!DRY) await saveTexted(token, doc.name, after);
  }
  console.log(`Upgrade alerts: ${people} ${people === 1 ? "person" : "people"} with texts on, ${texts} text${texts === 1 ? "" : "s"} sent${DRY ? " (dry run)" : ""}.`);
}

main().catch(e => { console.error(e.message || e); process.exit(1); });
