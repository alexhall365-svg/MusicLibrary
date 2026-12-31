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

## 2. Social accounts

Now: **Instagram** (a Professional account) and a **Facebook Page** called
Quire, linked to it (Instagram → Settings → Accounts Center). Reddit uses your
own account; you post the agent's drafts yourself.

Same name, picture, bio and link everywhere:

> A sheet music library for iPad and iPhone. Share music with your choir with one link. Free on the App Store.

https://quiremusic.app

Later, any of TikTok, YouTube, Threads, X, Bluesky, Pinterest, LinkedIn: make
the account, connect it in Zernio, and move it to "auto" in
marketing/channels.json (or ask the agent to).

## 3. The posting service: Zernio (10 minutes)

Zernio (formerly Late) posts to Instagram, Facebook and seven other networks
from one API. The first two connected accounts are free, so Instagram and
Facebook cost nothing; each extra network is $6 a month.

1. Sign up at https://zernio.com.
2. Connect Instagram and the Facebook Page.
3. Create an API key (Settings → API keys).
4. Tell Claude. It shows a secure form for host `api.zernio.com`; paste the
   key there.

## 4. Stock photos and video: Pixabay (5 minutes, free)

(Pexels has paused new API keys.)

1. Make an account at https://pixabay.com/accounts/register/
2. Signed in, open https://pixabay.com/api/docs/ and find **key** under
   "Search Images" → Parameters: your key is shown there in green.
3. In this Claude environment's settings (the environment name at the top of
   the session → Edit → **Environment variables**), add:
   `PIXABAY_API_KEY=` followed by the key.
4. Save. Sessions started after this pick it up.

## 5. Optional, later

- Short phone clips of your own (an iPad on a music stand at rehearsal, a
  page turn at the organ) are the most convincing footage there is. Drop them
  in a Google Drive folder called "Quire marketing" and tell the agent.
- Apple Search Ads with a small monthly cap, once the organic posts are going.
- Cloudflare Web Analytics for the website (cookie-free; needs a line in the
  privacy policy).
