# Quire marketing and agents

Two Claude agents run Quire, on schedules, with the owner approving what goes
out at **https://quiremusic.app/admin** (private, password-protected).

| | What it does | Instructions |
|---|---|---|
| Developer agent | Fixes bugs and asks, runs CI, sends passing builds to TestFlight, writes release notes | agents/developer.md |
| Marketing agent | Makes posts, carousels, videos and articles; posts what's approved to nine networks; reports the numbers | agents/marketing.md |

Setup: SETUP.md. Strategy: playbook.md. Voice and facts: brand.md.

## The control page

`worker/` in the repo root is the website's Worker: it serves the static site
and adds `/admin` (approval queue, activity, numbers, asks, settings) and
`/api/` (used by the page and the agents). Data lives in Cloudflare KV.
Local testing: put `ADMIN_PASSWORD=...` and `AGENT_TOKEN=...` in `.dev.vars`
(git-ignored) and run `npx wrangler dev`.

## The studio

Posts and videos are made from a JSON spec per piece, in
`content/<NN>-<slug>/spec.json`:

```
node marketing/studio/render.js marketing/content/<folder>/spec.json   # → out/slide-N.png or out/video.mp4
node marketing/studio/stock.js photo "organ console" --portrait         # → assets/stock/pixabay-….jpg
node marketing/studio/queue.js marketing/content/<folder>               # → the approval queue
```

Layouts (`"layout"` per slide): `hook` (headline, optional device), `device`
(headline over an app screenshot), `list`, `photo` (big words over a photo or
video `bg`), `pov` (a caption box over `bg`), `tip` (a numbered tip on a colour:
`dark`, `red`, `paper`), `line` (one big line), `end` (the App Store card).
`*word*` puts a word in Quire red. Formats: `portrait` 1080×1350, `story`
1080×1920, `square`, `wide`. Screenshots come from
Screenshots/app-store/1.2.0/; `assets/made/` holds backgrounds made from them.
Rendered output (`out/`) and stock downloads are not committed.
