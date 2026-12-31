#!/usr/bin/env node
// Publishes approved items from the control page through Zernio, and keeps
// their status up to date.
//
//   node marketing/studio/publish.js            # schedule everything approved, update published ones
//   node marketing/studio/publish.js --draft <item-id>   # make a Zernio draft only (a test; nothing is posted)
//   node marketing/studio/publish.js --dry      # say what would happen
//
// What it does:
//   1. For each item with status "approved" (or "pending" whose kind autopilot
//      covers), on the networks in marketing/channels.json "auto":
//      downloads its media from the control page, uploads it to Zernio, and
//      schedules one post per item in the next free slot (see SLOTS), with
//      each network's own caption. The item becomes "scheduled" with `when`.
//   2. For each "scheduled" item, asks Zernio how it went: "published" with
//      links to the live posts, or back to "changes" with the error.
//
// Keys: the proxy adds both (quiremusic.app and api.zernio.com), so this
// sends placeholders. Outside the cloud set QUIRE_AGENT_TOKEN and ZERNIO_API_KEY.

const fs = require("fs");
const os = require("os");
const path = require("path");
const crypto = require("crypto");
const { execFileSync } = require("child_process");

if (process.env.HTTPS_PROXY && !process.env.NODE_USE_ENV_PROXY) {
  const { spawnSync } = require("child_process");
  const r = spawnSync(process.execPath, process.argv.slice(1), { stdio: "inherit", env: { ...process.env, NODE_USE_ENV_PROXY: "1", NODE_NO_WARNINGS: "1" } });
  process.exit(r.status ?? 1);
}

const SITE = process.env.QUIRE_ADMIN_URL || "https://quiremusic.app";
const QUIRE = "Bearer " + (process.env.QUIRE_AGENT_TOKEN || "placeholder");
const ZERNIO = "https://api.zernio.com/v2";
const ZKEY = "Bearer " + (process.env.ZERNIO_API_KEY || "placeholder");
const CHANNELS = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "channels.json"), "utf8"));
const TZ = "Europe/London";
// Times posts go out (UK). One post per slot; the next free one is used.
const SLOTS = ["08:15", "12:30", "19:30"];
const MAX_UPLOAD = 4.4e6; // one-call upload limit; bigger videos are re-encoded to fit
const args = process.argv.slice(2);
const DRY = args.includes("--dry");
const DRAFT = args.includes("--draft") ? args[args.indexOf("--draft") + 1] : null;

async function quire(method, route, body) {
  const r = await fetch(SITE + "/api/" + route, { method, headers: { Authorization: QUIRE, "Content-Type": "application/json" }, body: body && JSON.stringify(body) });
  if (!r.ok) throw new Error(`control page ${method} ${route}: ${r.status} ${await r.text()}`);
  return r.json();
}

async function zernio(method, route, body, headers = {}) {
  const r = await fetch(ZERNIO + route, {
    method,
    headers: { Authorization: ZKEY, ...(body && !(body instanceof Buffer) ? { "Content-Type": "application/json" } : {}), ...headers },
    body: body instanceof Buffer ? body : body && JSON.stringify(body),
  });
  const text = await r.text();
  const data = text ? JSON.parse(text) : {};
  if (!r.ok) throw new Error(`Zernio ${method} ${route}: ${r.status} ${data.error?.message || text.slice(0, 300)}`);
  return data;
}

async function accounts() {
  const data = await zernio("GET", "/accounts");
  const list = Array.isArray(data) ? data : Object.values(data).find(Array.isArray) || [];
  return Object.fromEntries(list.filter(a => a.isActive !== false).map(a => [a.platform, a.id]));
}

// Uploads one of the control page's media files to Zernio; returns a media item.
async function upload(name) {
  const r = await fetch(SITE + "/api/media/" + encodeURIComponent(name), { headers: { Authorization: QUIRE } });
  if (!r.ok) throw new Error(`media ${name}: ${r.status}`);
  let bytes = Buffer.from(await r.arrayBuffer());
  const video = /\.mp4$/i.test(name);
  if (video && bytes.length > MAX_UPLOAD) bytes = shrink(bytes, name);
  const type = video ? "video/mp4" : /\.png$/i.test(name) ? "image/png" : "image/jpeg";
  const done = await zernio("POST", "/media/uploads", bytes, {
    "Content-Type": type, "X-Filename": encodeURIComponent(name), "Idempotency-Key": crypto.createHash("sha256").update(bytes).digest("hex").slice(0, 40),
  });
  return { type: video ? "video" : "image", url: done.url };
}

// Re-encodes a video to fit the one-call upload limit, keeping 1080 wide.
function shrink(bytes, name) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "quire-"));
  const input = path.join(dir, "in.mp4"), output = path.join(dir, "out.mp4");
  fs.writeFileSync(input, bytes);
  const seconds = Number(execFileSync("ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", input]).toString()) || 20;
  const kbps = Math.floor((MAX_UPLOAD * 8 * 0.92) / seconds / 1000);
  execFileSync("ffmpeg", ["-y", "-loglevel", "error", "-i", input, "-c:v", "libx264", "-b:v", kbps + "k", "-maxrate", kbps + "k", "-bufsize", kbps * 2 + "k",
    "-pix_fmt", "yuv420p", "-movflags", "+faststart", "-an", output]);
  const out = fs.readFileSync(output);
  console.log(`  ${name}: re-encoded ${(bytes.length / 1e6).toFixed(1)} → ${(out.length / 1e6).toFixed(1)} MB`);
  return out;
}

// The UTC offset of London at a given moment, as "+00:00" or "+01:00".
function londonOffset(date) {
  const parts = new Intl.DateTimeFormat("en-GB", { timeZone: TZ, timeZoneName: "longOffset" }).formatToParts(date);
  const name = parts.find(p => p.type === "timeZoneName").value; // "GMT" or "GMT+01:00"
  return name === "GMT" ? "+00:00" : name.replace("GMT", "");
}

// Next free slot after now (and at least 20 minutes away), skipping taken ones.
function nextSlot(taken) {
  const now = new Date();
  for (let day = 0; day < 60; day++) {
    const d = new Date(now.getTime() + day * 864e5);
    const ymd = new Intl.DateTimeFormat("en-CA", { timeZone: TZ }).format(d); // YYYY-MM-DD in London
    for (const time of SLOTS) {
      const iso = `${ymd}T${time}:00${londonOffset(d)}`;
      const at = new Date(iso);
      if (at - now > 20 * 60e3 && !taken.has(at.toISOString())) { taken.add(at.toISOString()); return iso; }
    }
  }
  throw new Error("no free slot in the next 60 days");
}

function postBody(item, media, ids, when) {
  const live = (item.channels?.length ? item.channels : Object.keys(item.captions || {})).filter(c => CHANNELS.auto.includes(c) && ids[c]);
  if (!live.length) return null;
  return {
    content: item.captions[live[0]] || item.title,
    mediaItems: media,
    ...(when ? { scheduledFor: when, timezone: TZ } : {}),
    platforms: live.map(c => ({ platform: c, accountId: ids[c], customContent: item.captions[c] || undefined })),
  };
}

(async () => {
  const ids = await accounts();
  console.log("Zernio accounts:", Object.keys(ids).join(", ") || "none");
  const settings = await quire("GET", "settings");
  const { items } = await quire("GET", "items");

  if (DRAFT) {
    const item = items.find(i => i.id === DRAFT);
    if (!item) throw new Error("no item " + DRAFT);
    const media = [];
    for (const m of item.media || []) media.push(await upload(m));
    const body = postBody(item, media, ids, null);
    const post = await zernio("POST", "/posts", body, { "Idempotency-Key": "draft-" + item.id + "-" + Date.now() });
    console.log(`Draft made in Zernio (not posted): ${post.id || post.post?.id} for ${body.platforms.map(p => p.platform).join(" + ")}, ${media.length} media`);
    return;
  }

  // 1. Schedule what's approved.
  const auto = { carousel: "social", post: "social", video: "social" };
  const ready = items.filter(i => (i.status === "approved" || (i.status === "pending" && settings.autopilot?.[auto[i.kind]]))
    && ["carousel", "post", "video"].includes(i.kind)).reverse(); // oldest first
  const taken = new Set(items.filter(i => i.status === "scheduled" && i.when).map(i => new Date(i.when).toISOString()));
  for (const item of ready) {
    const when = nextSlot(taken);
    if (DRY) { console.log(`would schedule ${item.id} at ${when}`); continue; }
    try {
      const media = [];
      for (const m of item.media || []) media.push(await upload(m));
      const body = postBody(item, media, ids, when);
      if (!body) { console.log(`${item.id}: none of its networks are connected; skipped`); continue; }
      const post = await zernio("POST", "/posts", body, { "Idempotency-Key": "quire-" + item.id });
      const postId = post.id || post.post?.id;
      await quire("PATCH", "items/" + item.id, { status: "scheduled", when, published: [{ label: "Zernio", zernio: postId }],
        comment: `Scheduled for ${when.slice(0, 16).replace("T", " ")} on ${body.platforms.map(p => p.platform).join(" and ")}` });
      await quire("POST", "log", { agent: "marketing", text: `Scheduled “${item.title}” for ${when.slice(0, 16).replace("T", " ")} (${body.platforms.map(p => p.platform).join(", ")})` });
      console.log(`${item.id}: scheduled ${when}`);
    } catch (e) {
      console.error(`${item.id}: ${e.message}`);
      await quire("POST", "log", { agent: "marketing", text: `Couldn't schedule “${item.title}”: ${e.message}` });
    }
  }

  // 2. Check on scheduled posts.
  for (const item of items.filter(i => i.status === "scheduled")) {
    const postId = (item.published || []).find(p => p.zernio)?.zernio;
    if (!postId) continue;
    const post = await zernio("GET", "/posts/" + postId).catch(e => ({ error: e.message }));
    const p = post.post || post;
    if (p.status === "published" || p.status === "partial" || p.status === "failed") {
      const links = (p.platforms || []).filter(x => x.platformPostUrl).map(x => ({ label: "On " + x.platform[0].toUpperCase() + x.platform.slice(1), url: x.platformPostUrl }));
      const errors = (p.platforms || []).filter(x => x.status === "failed").map(x => `${x.platform}: ${x.error?.message || "failed"}`);
      const status = p.status === "failed" ? "changes" : "published";
      if (!DRY) {
        await quire("PATCH", "items/" + item.id, { status, published: [...links, { label: "Zernio", zernio: postId }],
          comment: errors.length ? "Zernio: " + errors.join("; ") : "Published" });
        await quire("POST", "log", { agent: "marketing", text: `${status === "published" ? "Published" : "Failed to publish"} “${item.title}”${errors.length ? " (" + errors.join("; ") + ")" : ""}`, link: links[0]?.url || "" });
      }
      console.log(`${item.id}: ${p.status}`);
    }
  }
})().catch(e => { console.error(e.message); process.exit(1); });
