# Setting up Quire's agents: the owner's checklist

About an hour, once. After this, the agents run on their own and you approve
things at https://quiremusic.app/admin.

## 1. The control page (10 minutes)

1. Claude makes two secrets for you and puts them in the chat as code blocks:
   a password for you, and a token for the agents.
2. In Cloudflare: **Workers & Pages → quire → Settings → Variables and Secrets
   → Add**. Add both, type **Secret**:
   - `ADMIN_PASSWORD`: your password
   - `AGENT_TOKEN`: the agents' token
3. Tell Claude it's done. Claude deploys the website (which adds /admin and
   creates its storage), then shows a secure form for the agents' token. Paste
   the token there too; it's stored for the agents and never shown in the chat.
4. Open https://quiremusic.app/admin on your phone, sign in, and add it to your
   Home Screen (Share → Add to Home Screen).

## 2. Social accounts (30 minutes)

Use the handle **quiremusic** everywhere (or the closest available), the app
icon as the picture, and this bio:

> A sheet music library for iPad and iPhone. Share music with your choir with one link. Free on the App Store.

Link: https://quiremusic.app

| Network | Make | Notes |
|---|---|---|
| Instagram | A **Professional** account (Creator or Business), category "App page" | Needed for posting through the API. |
| Facebook | A **Page** called Quire, linked to the Instagram account | Instagram's API posting needs the Page link. |
| Threads | Sign in with the Instagram account | |
| TikTok | An account; switch to a **Business** account in settings | |
| YouTube | A channel called Quire (on a Google account you control) | For Shorts. |
| X | An account | |
| Bluesky | An account | |
| Pinterest | A **Business** account | |
| LinkedIn | A **Company Page** for Quire (from your personal LinkedIn) | |
| Reddit | Optional: your own account, for posts you make yourself | Never automated. |

## 3. The posting service: Zernio (10 minutes)

Zernio (formerly Late) posts to all nine networks from one API.
Pricing: first two connected accounts free, then $6 a month per account
(about $42 a month for all nine; X posts with links cost a few pence each extra).

1. Sign up at https://zernio.com, connect each account from step 2.
2. Create an API key (Settings → API keys).
3. Tell Claude. It shows a secure form for host `api.zernio.com`; paste the
   key there.

## 4. Stock photos and video: Pexels (5 minutes, free)

1. Sign up at https://www.pexels.com/api/ and copy your API key.
2. In this Claude environment's settings (the environment menu at the top of
   the session → Edit → Network secrets), add: host `api.pexels.com`, header
   `Authorization`, value: the key on its own (no "Bearer").

## 5. Optional, later

- Short phone clips of your own (an iPad on a music stand at rehearsal, a
  page turn at the organ) are the most convincing footage there is. Drop them
  in a Google Drive folder called "Quire marketing" and tell the agent.
- Apple Search Ads with a small monthly cap, once the organic posts are going.
- Cloudflare Web Analytics for the website (cookie-free; needs a line in the
  privacy policy).
