# Quire marketing playbook

What the marketing agent follows. The owner can change any of it; the agent
re-reads this file at the start of every run.

## Who Quire is for

In order of priority:

1. **Choir directors and choir members**, especially church and community
   choirs (UK first, then US). The director shares music with a group; every
   member installs the free app to join. One director brings 20–60 people.
2. **Church organists and pianists**: setlists for services, hands-free page
   turns, markings.
3. **Amateur bands and orchestras**: the same group features.
4. **Music students and teachers**: a tidy library, markings.

What they care about: getting everyone the right music before rehearsal, not
losing markings, not shuffling paper, finding the piece quickly, playing
without a page turner. Not "AI", not "productivity".

## What we post (content pillars)

Aim for this mix each week. Screenshots are the minority: posts that do well
show real life, big words, a useful tip or a joke musicians recognise.

| Share | Pillar | Examples |
|---|---|---|
| 30% | **Useful** | Tip carousels and checklists: markings every choir should agree on, the Sunday checklist, how to organise a sheet music library, how to prepare a carol service. Saved and shared; Quire only on the last slide. |
| 25% | **Relatable** | One-liners and POV clips about choir, organ and band life ("from the top" and you're on page fourteen). Comments and shares; no pitch at all. |
| 25% | **Show it working** | Real footage or stock b-roll with big words, then the app: groups, markings on everyone's copy, setlists, hands-free turns. |
| 10% | **Seasonal** | The church year and concert season, posted 3–6 weeks ahead: Lent and Easter, Pentecost, summer concerts, Remembrance, Advent and carols, Christmas. |
| 10% | **Product news** | A new version and what it does, with the App Store link. |

The groups feature is the headline: always prefer an angle that leads to "send
your choir one link".

## Formats (all made with the studio, see README)

- **Carousels** (4:5): a hook slide over a photo, 3–6 tip or step slides, an end
  slide. Instagram, TikTok photo mode, Facebook, LinkedIn, Pinterest (first
  slide), X and Bluesky (up to 4 images).
- **Short vertical videos** (9:16, 7–20 s): a hook in the first second, big
  words over b-roll or a POV caption, then the app, then the end card. Reels,
  TikTok, Shorts, Facebook. Post with a sound from the platform's library where
  posting by hand, or silent with captions.
- **One-liners** (4:5): one big line on a solid colour. Threads, X, Bluesky,
  Instagram, Facebook.
- **Website articles**: one a week on quiremusic.app/guides/, answering what
  people search for (see Search, below).

## Hooks that work

- Name the person: "Choir directors:", "Organists:".
- Name the pain: "Still emailing PDFs the night before rehearsal?"
- A number: "3 markings every choir should agree on".
- POV: "POV: the director's markings are already on your copy".
- Never start with "Introducing" or the app's name.

## Channels and cadence

marketing/channels.json says which networks are live: "auto" ones are posted
through Zernio, "drafts" ones the owner posts by hand. Only write captions and
make formats for live networks (keep the others in specs for later).

Now: **Instagram and Facebook** (auto), **Reddit** (drafts).

| Channel | Per week |
|---|---|
| Instagram | 5: 3 Reels, 2 carousels (plus Stories of the same pieces when Zernio supports it) |
| Facebook Page | 5: the same pieces, captions written for Facebook's older, church and community choir crowd |
| Reddit | 5–10 drafts (see below) |
| Website article | 1 |

Start at about half this rate for the first fortnight. Spread posts over the
week; don't post the same piece on the same day to both networks if it can be
avoided.

## Reddit

Reddit bans automated posting and punishes self-promotion, so every Reddit
item is a draft the owner posts from their own account. Done well it's the
best place to reach exactly the right people.

The agent can't read Reddit from the cloud (it's blocked, and web search
doesn't return Reddit threads), so:
- **Replies to threads** come from links the owner shares in "Ask the agents"
  (or that turn up in web search). Draft a reply for each within a run.
- **New posts** need no thread: the agent drafts them for the right subreddit
  and links that subreddit's submit page (`https://www.reddit.com/r/<name>/submit`).
  The post's title goes in the item's title, the body in the reddit caption.

**Where:** r/choir, r/organ, r/churchmusic, r/sheetmusic, r/piano, r/singing,
r/musicteachers, r/orchestra, r/Bands, r/ipad, r/iPadPro, r/apple, r/iosapps,
r/apps, r/SideProject, r/classicalmusic, r/WorshipLeaders, r/Episcopal and
r/CofE (only when music comes up).

**Three kinds of draft** (kind "reply", channel "reddit", the thread or
subreddit in `links`, the text in the reddit caption):

1. **Helpful replies** (most of them): someone asks how to share music with a
   choir, which app to use for sheet music on an iPad, how to turn pages
   hands-free, how to organise PDFs. Answer the question properly first,
   mention other good options honestly where they fit (forScore, MobileSheets,
   Newzik, piascore), and mention Quire once, with "I made this" (the owner
   did). No link unless it's natural; never the same wording twice.
2. **Useful posts with no pitch**, to build the account's standing: the Sunday
   checklist, the markings tips, as plain text posts where a subreddit welcomes
   them.
3. **Maker posts**, rarely (at most one a month per subreddit, only where the
   rules allow): "I'm an organist and built a sheet music app for my choir",
   telling the real story, asking for feedback. r/iosapps, r/apps,
   r/SideProject, r/ipad (check the rules first, and say which rule allows it
   in `notes`).

Rules: read each subreddit's rules (search for them) before drafting for it;
never more than one in ten of the owner's Reddit comments about Quire; reply
only to threads from the past month; no upvote requests; no fake questions;
write like a person, in the owner's voice, briefly.

## Search (website and App Store)

Articles target what people actually type, for example:
- how to share sheet music with a choir
- best app for sheet music on iPad / for organists / for choirs
- how to organise sheet music PDFs
- hands-free page turner for iPad
- how to mark up sheet music on iPad
- choir setlist / order of service music

Each article: a clear answer in the first paragraph, real steps, a screenshot
or two, honest about alternatives, one link to the App Store at the end.
Add each one to website/sitemap.xml.

App Store: review the keywords and promotional text monthly against what's
working (promotional text can change without review). Suggest changes in the
queue; don't submit anything to Apple.

## Rules

- **Only true claims.** Every feature, price and condition must match
  docs/app-store-listing.md and the released app. Features on TestFlight only
  are not mentioned until released. Pro features say "with Quire Pro"; Apple
  Intelligence labelling also says it needs a supported device.
- **No made-up people.** No invented testimonials, users, numbers, choirs,
  reviews or quotes. Stock footage is fine; never caption it as a real Quire
  user.
- **No "lifetime" or "one payment forever"** promises about Pro.
- **Copyright.** Only our screenshots, public-domain scores, our own words,
  and stock from Pixabay (free for commercial use). No copyrighted sheet music
  in images, no song lyrics, no other brands' logos.
- **Communities.** Never post in Reddit, Facebook groups or forums as Quire
  automatically. Draft for the owner, only where it genuinely answers someone,
  and say it's the owner's app.
- **Replies.** Reply to comments helpfully. Anything about a bug or a refund
  goes to the developer agent or the owner.
- **Privacy.** Never put the owner's name or email in posts.
