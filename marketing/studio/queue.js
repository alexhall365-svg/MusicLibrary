#!/usr/bin/env node
// Puts rendered posts into the approval queue at quiremusic.app/admin.
//
//   node marketing/studio/queue.js marketing/content/<name> [more...]
//
// For each folder: uploads everything in out/ (slides, video, cover) and adds
// an item with the spec's title, notes and captions. The item id is the folder
// name, so running it twice doesn't add a second copy (it says so instead).
//
// The agent token is a network secret on the cloud environment (host
// quiremusic.app, Authorization: Bearer), added by the proxy. Outside the
// cloud, set QUIRE_AGENT_TOKEN. QUIRE_ADMIN_URL changes the site (for testing
// against `wrangler dev`).

const fs = require("fs");
const path = require("path");

if (process.env.HTTPS_PROXY && !process.env.NODE_USE_ENV_PROXY) {
  const { spawnSync } = require("child_process");
  const r = spawnSync(process.execPath, process.argv.slice(1), { stdio: "inherit", env: { ...process.env, NODE_USE_ENV_PROXY: "1" } });
  process.exit(r.status ?? 1);
}

const SITE = process.env.QUIRE_ADMIN_URL || "https://quiremusic.app";
const TOKEN = process.env.QUIRE_AGENT_TOKEN || "placeholder-replaced-by-proxy";
const TYPES = { ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".mp4": "video/mp4", ".webp": "image/webp" };
// Only the networks Quire posts to (marketing/channels.json) get a caption in the queue.
const ACTIVE = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "channels.json"), "utf8"));
const LIVE = [...ACTIVE.auto, ...ACTIVE.drafts];
const pick = captions => Object.fromEntries(Object.entries(captions || {}).filter(([c]) => LIVE.includes(c)));

async function call(method, route, body, type = "application/json") {
  const response = await fetch(SITE + "/api/" + route, {
    method,
    headers: { Authorization: "Bearer " + TOKEN, "Content-Type": type },
    body: body === undefined ? undefined : type === "application/json" ? JSON.stringify(body) : body,
  });
  const text = await response.text();
  if (!response.ok && response.status !== 404) throw new Error(`${method} ${route}: ${response.status} ${text.slice(0, 200)}`);
  return { status: response.status, body: text ? JSON.parse(text) : {} };
}

(async () => {
  const folders = process.argv.slice(2).filter(a => !a.startsWith("--"));
  if (!folders.length) { console.error("Usage: node marketing/studio/queue.js marketing/content/<name>..."); process.exit(1); }
  for (const folder of folders) {
    const id = path.basename(path.resolve(folder));
    const spec = JSON.parse(fs.readFileSync(path.join(folder, "spec.json"), "utf8"));
    const out = path.join(folder, "out");
    const exists = (await call("GET", "items/" + id)).status === 200;
    // --refresh: replace an item's pictures and video after a re-render, keeping
    // its captions, status and history (same slides, same names).
    if (exists && !process.argv.includes("--refresh")) { console.log(`${id}: already in the queue (use --refresh to update its media)`); continue; }
    // Slides in order, then the video; the cover is uploaded but listed last.
    const files = fs.readdirSync(out).filter(f => TYPES[path.extname(f)]).sort((a, b) =>
      (a === "cover.jpg") - (b === "cover.jpg") || a.localeCompare(b, undefined, { numeric: true }));
    const media = [];
    for (const file of files) {
      const name = `${id}-${file}`;
      await call("PUT", "media/" + name, fs.readFileSync(path.join(out, file)), TYPES[path.extname(file)]);
      media.push(name);
    }
    if (exists) { console.log(`${id}: media refreshed (${media.length} files)`); continue; }
    await call("POST", "items", {
      id, kind: spec.kind, title: spec.title, agent: "marketing", notes: spec.notes || "",
      captions: pick(spec.captions), channels: Object.keys(pick(spec.captions)),
      media: spec.kind === "video" ? media.filter(m => !m.endsWith("cover.jpg")) : media,
    });
    console.log(`${id}: queued with ${media.length} files`);
  }
})().catch(e => { console.error(e.message); process.exit(1); });
