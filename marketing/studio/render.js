#!/usr/bin/env node
// Renders a post or video from a spec into marketing/content/<name>/out/.
//
//   node marketing/studio/render.js marketing/content/<name>/spec.json [more specs...]
//
// A spec (JSON):
//   {
//     "kind": "carousel" | "post" | "video",
//     "format": "portrait" (1080×1350) | "story" (1080×1920) | "square" | "wide",
//     "title": "What the post is about (for the queue)",
//     "slides": [ { "layout": "hook"|"device"|"list"|"end", "title", "body",
//                   "kicker", "items": [...], "image": "iphone-reader-dark.png",
//                   "seconds": 3, "scroll": 0.2 } ],
//     "captions": { "instagram": "...", "tiktok": "...", ... },
//     "notes": "Why this post, for the owner"
//   }
// Images: one PNG per slide (slide-1.png ...). Videos: video.mp4 (H.264, 30 fps,
// silent: a sound is added on the platform) plus cover.jpg from the first slide.
// Screenshots come from Screenshots/app-store/<version>/.

const { chromium } = require("playwright");
const { spawn } = require("child_process");
const fs = require("fs");
const path = require("path");

const STUDIO = "file://" + path.join(__dirname, "studio.html");
const SIZES = { portrait: [1080, 1350], story: [1080, 1920], square: [1080, 1080], wide: [1600, 900] };
const FPS = 30;

async function renderSpec(browser, specPath) {
  const spec = JSON.parse(fs.readFileSync(specPath, "utf8"));
  const out = path.join(path.dirname(specPath), "out");
  fs.rmSync(out, { recursive: true, force: true });
  fs.mkdirSync(out, { recursive: true });
  const [width, height] = SIZES[spec.format || "portrait"];
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 });
  page.on("pageerror", e => console.error("  page error:", e.message));
  await page.goto(STUDIO);
  await page.evaluate(s => { window.SPEC = s; }, spec);
  const frame = page.locator("#frame");

  if (spec.kind === "video") {
    const seconds = await page.evaluate(() => window.duration());
    const frames = Math.round(seconds * FPS);
    const file = path.join(out, "video.mp4");
    const ffmpeg = spawn("ffmpeg", ["-y", "-loglevel", "error", "-f", "image2pipe", "-framerate", String(FPS), "-c:v", "mjpeg", "-i", "-",
      "-c:v", "libx264", "-pix_fmt", "yuv420p", "-preset", "slow", "-crf", "20", "-movflags", "+faststart", file]);
    const done = new Promise((resolve, reject) => ffmpeg.on("close", c => c === 0 ? resolve() : reject(new Error("ffmpeg " + c))));
    for (let i = 0; i < frames; i++) {
      await page.evaluate(t => window.seek(t), i / FPS);
      const shot = await frame.screenshot({ type: "jpeg", quality: 92 });
      if (!ffmpeg.stdin.write(shot)) await new Promise(r => ffmpeg.stdin.once("drain", r));
      if (i === Math.round(FPS * 1.2)) fs.writeFileSync(path.join(out, "cover.jpg"), shot);
    }
    ffmpeg.stdin.end();
    await done;
    console.log(`  ${path.relative(process.cwd(), file)} (${seconds}s, ${(fs.statSync(file).size / 1e6).toFixed(1)} MB)`);
  } else {
    for (let i = 0; i < spec.slides.length; i++) {
      await page.evaluate(n => window.show(n), i);
      const file = path.join(out, `slide-${i + 1}.png`);
      await frame.screenshot({ path: file });
      console.log("  " + path.relative(process.cwd(), file));
    }
  }
  await page.close();
}

(async () => {
  const specs = process.argv.slice(2);
  if (!specs.length) { console.error("Usage: node marketing/studio/render.js <spec.json>..."); process.exit(1); }
  const browser = await chromium.launch({ args: ["--allow-file-access-from-files"] });
  try {
    for (const spec of specs) { console.log(spec); await renderSpec(browser, spec); }
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
