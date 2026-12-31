// The quiremusic.app Worker. Serves the website's static files, plus a private
// control page at /admin and the API behind it at /api/.
//
// Who can use the API:
//   - the owner, signed in at /admin with ADMIN_PASSWORD (a cookie, 30 days)
//   - the agents, with "Authorization: Bearer <AGENT_TOKEN>"
// Both are Worker secrets, set in Cloudflare (Workers → quire → Settings →
// Variables and Secrets). Without them, /admin says so and the API refuses
// everything.
//
// Storage is one KV namespace, bound as ADMIN:
//   item:<id>    an item in the queue (post, video, article, email, ...)
//   media:<name> a picture or video an item shows
//   log:<time>   one line of what an agent did (kept 90 days)
//   stats        the numbers, written by the agents
//   settings     the owner's settings (paused agents, autopilot)
//   ask:<id>     something the owner asked the agents to do

import adminPage from "./admin.html";
import loginPage from "./login.html";

const COOKIE = "quire_admin";
const SESSION_DAYS = 30;
const NOINDEX = { "X-Robots-Tag": "noindex, nofollow", "Cache-Control": "no-store" };

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;
    if (path === "/admin" || path.startsWith("/admin/")) return admin(request, env, url);
    if (path.startsWith("/api/")) return api(request, env, url);
    return env.ASSETS.fetch(request);
  },
};

// ---------- /admin ----------

async function admin(request, env, url) {
  if (!env.ADMIN_PASSWORD || !env.AGENT_TOKEN || !env.ADMIN) {
    return html(loginPage.replace("<!--MESSAGE-->", "The control page isn't set up yet: it needs the ADMIN_PASSWORD and AGENT_TOKEN secrets and the ADMIN storage. See marketing/SETUP.md."), 503);
  }
  if (url.pathname === "/admin/login" && request.method === "POST") {
    const form = await request.formData();
    const password = String(form.get("password") || "");
    if (!(await same(password, env.ADMIN_PASSWORD))) {
      await new Promise(r => setTimeout(r, 800));
      return html(loginPage.replace("<!--MESSAGE-->", "That password isn't right."), 401);
    }
    const expires = Date.now() + SESSION_DAYS * 864e5;
    const value = `${expires}.${await sign(String(expires), env)}`;
    return new Response(null, {
      status: 303,
      headers: {
        Location: "/admin",
        "Set-Cookie": `${COOKIE}=${value}; Path=/; Max-Age=${SESSION_DAYS * 86400}; HttpOnly; Secure; SameSite=Strict`,
        ...NOINDEX,
      },
    });
  }
  if (url.pathname === "/admin/logout" && request.method === "POST") {
    return new Response(null, {
      status: 303,
      headers: { Location: "/admin", "Set-Cookie": `${COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Strict`, ...NOINDEX },
    });
  }
  if (!(await signedIn(request, env))) return html(loginPage.replace("<!--MESSAGE-->", ""), 200);
  return html(adminPage, 200);
}

// ---------- /api ----------

async function api(request, env, url) {
  if (!env.ADMIN || !env.AGENT_TOKEN) return json({ error: "not set up" }, 503);
  const who = await caller(request, env);
  if (!who) return json({ error: "sign in" }, 401);
  // A signed-in browser may only write from the page itself.
  if (who === "owner" && request.method !== "GET" && request.headers.get("Origin") !== url.origin) {
    return json({ error: "bad origin" }, 403);
  }
  const parts = url.pathname.split("/").filter(Boolean).slice(1); // after "api"
  const [section, id] = parts;
  const method = request.method;
  const kv = env.ADMIN;

  try {
    if (section === "whoami") return json({ who });

    if (section === "items") {
      if (!id && method === "GET") {
        const status = url.searchParams.get("status");
        const items = await listValues(kv, "item:", 300);
        const shown = status ? items.filter(i => status.split(",").includes(i.status)) : items;
        shown.sort((a, b) => (b.updated || b.created || "").localeCompare(a.updated || a.created || ""));
        return json({ items: shown });
      }
      if (!id && method === "POST") {
        const body = await request.json();
        const item = {
          id: body.id || newID(),
          kind: body.kind || "post",
          title: body.title || "Untitled",
          agent: body.agent || who,
          status: body.status || "pending",
          channels: body.channels || [],
          captions: body.captions || {},
          media: body.media || [],
          body: body.body || "",
          notes: body.notes || "",
          when: body.when || "",
          links: body.links || [],
          created: now(),
          updated: now(),
          history: [{ at: now(), who, text: "Added" }],
        };
        await kv.put("item:" + item.id, JSON.stringify(item), { metadata: { status: item.status } });
        return json(item, 201);
      }
      if (id) {
        const key = "item:" + id;
        const item = await kv.get(key, "json");
        if (!item) return json({ error: "not found" }, 404);
        if (method === "GET") return json(item);
        if (method === "PATCH") {
          const change = await request.json();
          const allowed = who === "owner"
            ? ["status", "captions", "comment", "when", "body", "title"]
            : ["status", "captions", "media", "body", "notes", "title", "when", "links", "published", "channels"];
          for (const field of allowed) if (field in change && field !== "comment") item[field] = change[field];
          const text = change.comment || (change.status ? `Marked ${change.status}` : "Edited");
          item.history = [...(item.history || []), { at: now(), who, text }].slice(-30);
          item.updated = now();
          await kv.put(key, JSON.stringify(item), { metadata: { status: item.status } });
          return json(item);
        }
        if (method === "DELETE") {
          await kv.delete(key);
          return json({ deleted: id });
        }
      }
    }

    if (section === "media" && id) {
      const key = "media:" + id;
      if (method === "GET") {
        const { value, metadata } = await kv.getWithMetadata(key, "stream");
        if (!value) return json({ error: "not found" }, 404);
        return new Response(value, { headers: { "Content-Type": metadata?.type || "application/octet-stream", "Cache-Control": "private, max-age=86400", ...NOINDEX } });
      }
      if (method === "PUT" && who === "agent") {
        const type = request.headers.get("Content-Type") || "application/octet-stream";
        await kv.put(key, request.body, { metadata: { type } });
        return json({ name: id, url: "/api/media/" + id }, 201);
      }
      if (method === "DELETE" && who === "agent") { await kv.delete(key); return json({ deleted: id }); }
    }

    if (section === "log") {
      if (method === "GET") {
        const entries = await listValues(kv, "log:", 200);
        entries.sort((a, b) => b.at.localeCompare(a.at));
        return json({ entries });
      }
      if (method === "POST" && who === "agent") {
        const body = await request.json();
        const entry = { at: now(), agent: body.agent || "agent", text: String(body.text || "").slice(0, 2000), link: body.link || "" };
        await kv.put(`log:${entry.at}:${newID()}`, JSON.stringify(entry), { expirationTtl: 90 * 86400 });
        return json(entry, 201);
      }
    }

    if (section === "stats" || section === "settings") {
      if (method === "GET") return json((await kv.get(section, "json")) || {});
      if (method === "PUT" && (section === "settings" ? true : who === "agent")) {
        const body = await request.json();
        body.updated = now();
        await kv.put(section, JSON.stringify(body));
        return json(body);
      }
    }

    if (section === "asks") {
      if (!id && method === "GET") {
        const asks = await listValues(kv, "ask:", 100);
        asks.sort((a, b) => b.created.localeCompare(a.created));
        return json({ asks });
      }
      if (!id && method === "POST" && who === "owner") {
        const body = await request.json();
        const ask = { id: newID(), text: String(body.text || "").slice(0, 4000), agent: body.agent || "marketing", status: "open", reply: "", created: now() };
        await kv.put("ask:" + ask.id, JSON.stringify(ask));
        return json(ask, 201);
      }
      if (id && method === "PATCH") {
        const ask = await kv.get("ask:" + id, "json");
        if (!ask) return json({ error: "not found" }, 404);
        const body = await request.json();
        if ("status" in body) ask.status = body.status;
        if ("reply" in body && who === "agent") ask.reply = body.reply;
        ask.updated = now();
        await kv.put("ask:" + id, JSON.stringify(ask));
        return json(ask);
      }
      if (id && method === "DELETE" && who === "owner") { await kv.delete("ask:" + id); return json({ deleted: id }); }
    }

    return json({ error: "no such thing" }, 404);
  } catch (error) {
    return json({ error: String(error?.message || error) }, 400);
  }
}

// ---------- helpers ----------

async function caller(request, env) {
  const auth = request.headers.get("Authorization") || "";
  if (auth.startsWith("Bearer ") && (await same(auth.slice(7), env.AGENT_TOKEN))) return "agent";
  if (env.ADMIN_PASSWORD && (await signedIn(request, env))) return "owner";
  return null;
}

async function signedIn(request, env) {
  const cookie = (request.headers.get("Cookie") || "").split(/;\s*/).find(c => c.startsWith(COOKIE + "="));
  if (!cookie) return false;
  const [expires, signature] = cookie.slice(COOKIE.length + 1).split(".");
  if (!expires || !signature || Number(expires) < Date.now()) return false;
  return same(signature, await sign(expires, env));
}

// The session is signed with a key made from the password, so changing the
// password signs everyone out.
async function sign(text, env) {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode("quire-admin:" + env.ADMIN_PASSWORD + ":" + env.AGENT_TOKEN),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(text));
  return btoa(String.fromCharCode(...new Uint8Array(mac))).replace(/[+/=]/g, c => ({ "+": "-", "/": "_", "=": "" }[c]));
}

// Compares in constant time (by comparing hashes).
async function same(a, b) {
  const hash = s => crypto.subtle.digest("SHA-256", new TextEncoder().encode(String(s)));
  const [x, y] = await Promise.all([hash(a), hash(b)]);
  return crypto.subtle.timingSafeEqual ? crypto.subtle.timingSafeEqual(x, y) : btoa(String.fromCharCode(...new Uint8Array(x))) === btoa(String.fromCharCode(...new Uint8Array(y)));
}

async function listValues(kv, prefix, max) {
  const keys = [];
  let cursor;
  do {
    const page = await kv.list({ prefix, cursor });
    keys.push(...page.keys);
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor && keys.length < max);
  const values = await Promise.all(keys.slice(-max).map(k => kv.get(k.name, "json")));
  return values.filter(Boolean);
}

const now = () => new Date().toISOString();
const newID = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", ...NOINDEX } });
const html = (body, status) => new Response(body, {
  status,
  headers: {
    "Content-Type": "text/html; charset=utf-8",
    "Content-Security-Policy": "default-src 'self'; img-src 'self' blob: data:; media-src 'self' blob:; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; frame-ancestors 'none'",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    ...NOINDEX,
  },
});
