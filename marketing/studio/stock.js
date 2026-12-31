#!/usr/bin/env node
// Finds and downloads stock photos and videos from Pexels (free for commercial
// use, no credit needed) into marketing/assets/stock/, for "bg" in a spec.
//
//   node marketing/studio/stock.js photo "choir rehearsal" [--portrait|--landscape|--square] [--count 6]
//   node marketing/studio/stock.js video "pipe organ" [--portrait] [--count 4]
//
// Prints one line per file: its path (use it as "bg"), size, and the page it
// came from. Downloads are skipped when the file is already there.
//
// The Pexels API key is a network secret on the cloud environment (host
// api.pexels.com, header Authorization, no prefix), added by the proxy, so this
// script sends a placeholder. Outside the cloud, set PEXELS_API_KEY.

const fs = require("fs");
const path = require("path");

const OUT = path.join(__dirname, "..", "assets", "stock");
const args = process.argv.slice(2);
const kind = args[0];
const query = args[1];
const flag = name => args.includes("--" + name);
const count = Number(args[args.indexOf("--count") + 1]) || (kind === "video" ? 4 : 6);
const orientation = flag("landscape") ? "landscape" : flag("square") ? "square" : "portrait";

if (!["photo", "video"].includes(kind) || !query) {
  console.error('Usage: node marketing/studio/stock.js photo|video "search words" [--portrait|--landscape|--square] [--count n]');
  process.exit(1);
}
if (process.env.HTTPS_PROXY && !process.env.NODE_USE_ENV_PROXY) {
  // Node's fetch only uses the proxy (which adds the key) when asked to.
  const { spawnSync } = require("child_process");
  const r = spawnSync(process.execPath, process.argv.slice(1), { stdio: "inherit", env: { ...process.env, NODE_USE_ENV_PROXY: "1" } });
  process.exit(r.status ?? 1);
}

(async () => {
  fs.mkdirSync(OUT, { recursive: true });
  const base = kind === "video" ? "https://api.pexels.com/videos/search" : "https://api.pexels.com/v1/search";
  const url = `${base}?query=${encodeURIComponent(query)}&orientation=${orientation}&per_page=${count}`;
  const response = await fetch(url, { headers: { Authorization: process.env.PEXELS_API_KEY || "placeholder-replaced-by-proxy" } });
  if (!response.ok) {
    console.error(`Pexels said ${response.status}. ${response.status === 401 ? "The API key isn't set up yet (see marketing/SETUP.md)." : await response.text()}`);
    process.exit(1);
  }
  const data = await response.json();
  const results = kind === "video" ? data.videos : data.photos;
  if (!results?.length) { console.error("Nothing found."); process.exit(1); }

  for (const item of results) {
    let source, file;
    if (kind === "video") {
      // The largest file no bigger than 1080 on its short side, for 1080-wide output.
      const files = item.video_files.filter(f => f.file_type === "video/mp4" && f.width && Math.min(f.width, f.height) <= 1080)
        .sort((a, b) => b.width * b.height - a.width * a.height);
      if (!files.length) continue;
      source = files[0].link;
      file = path.join(OUT, `pexels-video-${item.id}.mp4`);
    } else {
      source = item.src.large2x || item.src.original;
      file = path.join(OUT, `pexels-${item.id}.jpg`);
    }
    if (!fs.existsSync(file)) {
      const download = await fetch(source);
      if (!download.ok) { console.error(`  couldn't download ${item.id}: ${download.status}`); continue; }
      fs.writeFileSync(file, Buffer.from(await download.arrayBuffer()));
    }
    const size = kind === "video" ? `${item.width}×${item.height}, ${item.duration}s` : `${item.width}×${item.height}`;
    const about = (item.alt || item.url.split("/").filter(Boolean).pop() || "").slice(0, 70);
    console.log(`${path.relative(path.join(__dirname, "..", ".."), file)}  ${size}  ${about}  ${item.url}`);
  }
})().catch(e => { console.error(e.message); process.exit(1); });
