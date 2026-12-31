#!/usr/bin/env node
// Finds and downloads stock photos and videos from Pixabay (free for
// commercial use, no credit needed) into marketing/assets/stock/, for "bg" in
// a spec.
//
//   node marketing/studio/stock.js photo "choir rehearsal" [--portrait|--landscape] [--count 6]
//   node marketing/studio/stock.js video "pipe organ" [--count 4]
//
// Prints one line per file: its path (use it as "bg"), size, tags, and the
// page it came from. Downloads are skipped when the file is already there.
//
// The key is kept in the control page's private settings (keys.pixabay) and
// read with the agent token; PIXABAY_API_KEY overrides it. Pixabay asks that files are downloaded, not hotlinked: they
// are, into assets/stock/ (not committed).

const fs = require("fs");
const path = require("path");

const OUT = path.join(__dirname, "..", "assets", "stock");
const args = process.argv.slice(2);
const kind = args[0];
const query = args[1];
const flag = name => args.includes("--" + name);
const count = Math.max(3, Number(args[args.indexOf("--count") + 1]) || (kind === "video" ? 4 : 6));
const orientation = flag("landscape") ? "horizontal" : flag("any") ? "all" : "vertical";
let KEY = process.env.PIXABAY_API_KEY;

if (!["photo", "video"].includes(kind) || !query) {
  console.error('Usage: node marketing/studio/stock.js photo|video "search words" [--portrait|--landscape|--any] [--count n]');
  process.exit(1);
}
if (process.env.HTTPS_PROXY && !process.env.NODE_USE_ENV_PROXY) {
  const { spawnSync } = require("child_process");
  const r = spawnSync(process.execPath, process.argv.slice(1), { stdio: "inherit", env: { ...process.env, NODE_USE_ENV_PROXY: "1", NODE_NO_WARNINGS: "1" } });
  process.exit(r.status ?? 1);
}

(async () => {
  // The key lives in the control page's private settings (keys.pixabay), read
  // with the agent token, unless PIXABAY_API_KEY is set.
  if (!KEY) {
    const r = await fetch("https://quiremusic.app/api/settings", { headers: { Authorization: "Bearer placeholder" } }).catch(() => null);
    KEY = r?.ok ? (await r.json()).keys?.pixabay : null;
  }
  if (!KEY) { console.error("No Pixabay key: none in the control page's settings (keys.pixabay) or PIXABAY_API_KEY."); process.exit(1); }
  fs.mkdirSync(OUT, { recursive: true });
  const base = kind === "video" ? "https://pixabay.com/api/videos/" : "https://pixabay.com/api/";
  const params = new URLSearchParams({ key: KEY, q: query.slice(0, 100), per_page: String(count), safesearch: "true", order: "popular" });
  if (kind === "photo") { params.set("image_type", "photo"); params.set("orientation", orientation); params.set("min_width", "1080"); }
  const response = await fetch(`${base}?${params}`);
  if (!response.ok) {
    console.error(`Pixabay said ${response.status}: ${(await response.text()).slice(0, 200)}`);
    process.exit(1);
  }
  const { hits } = await response.json();
  if (!hits?.length) { console.error("Nothing found. Try other words."); process.exit(1); }

  for (const hit of hits) {
    let source, file, size;
    if (kind === "video") {
      const v = hit.videos.large?.url ? hit.videos.large : hit.videos.medium;
      if (!v?.url) continue;
      source = v.url;
      size = `${v.width}×${v.height}, ${hit.duration}s`;
      file = path.join(OUT, `pixabay-video-${hit.id}.mp4`);
    } else {
      source = hit.largeImageURL;
      size = `${hit.imageWidth}×${hit.imageHeight}`;
      file = path.join(OUT, `pixabay-${hit.id}.jpg`);
    }
    if (!fs.existsSync(file)) {
      const download = await fetch(source);
      if (!download.ok) { console.error(`  couldn't download ${hit.id}: ${download.status}`); continue; }
      fs.writeFileSync(file, Buffer.from(await download.arrayBuffer()));
    }
    console.log(`${path.relative(path.join(__dirname, "..", ".."), file)}  ${size}  ${String(hit.tags).slice(0, 60)}  ${hit.pageURL}`);
  }
})().catch(e => { console.error(e.message); process.exit(1); });
