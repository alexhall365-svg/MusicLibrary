#!/usr/bin/env python3
"""Builds the website's privacy and support pages from the Markdown in docs/.

Run after changing docs/privacy-policy.md or docs/group-guide.md:

    python3 scripts/build_website_docs.py

It writes website/privacy/index.html and website/support/index.html. Only the
small amount of Markdown these documents use is supported: headings, paragraphs,
bullet lists, **bold**, *italic* and [links](url).
"""
import html
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "website"
DOMAIN = "https://quiremusic.app"
EMAIL = "alexhall365@gmail.com"


def inline(text: str) -> str:
    text = html.escape(text, quote=False)
    text = re.sub(r"\*\*([^*]*?)\*([^*]+?)\*\*\*", r"<strong>\1<em>\2</em></strong>", text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])_(.+?)_(?!\w)", r"<em>\1</em>", text)
    text = re.sub(r"(?<!\*)\*(?!\*)(.+?)(?<!\*)\*(?!\*)", r"<em>\1</em>", text)
    text = re.sub(r"\[(.+?)\]\((.+?)\)", r'<a href="\2">\1</a>', text)
    text = text.replace(EMAIL, f'<a href="mailto:{EMAIL}">{EMAIL}</a>')
    return text


def markdown(md: str, skip_title: bool = True) -> str:
    out, in_list = [], False
    for line in md.splitlines():
        line = line.rstrip()
        if line.startswith("- "):
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{inline(line[2:])}</li>")
            continue
        if in_list:
            out.append("</ul>")
            in_list = False
        if not line:
            continue
        if line.startswith("# "):
            if not skip_title:
                out.append(f"<h1>{inline(line[2:])}</h1>")
        elif line.startswith("## "):
            out.append(f"<h2>{inline(line[3:])}</h2>")
        else:
            out.append(f"<p>{inline(line)}</p>")
    if in_list:
        out.append("</ul>")
    return "\n".join(out)


def page(title: str, description: str, body: str, path: str) -> str:
    return f"""<!doctype html>
<html lang="en-GB">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} · Quire</title>
<meta name="description" content="{description}">
<meta name="theme-color" content="#0E0D0B">
<link rel="canonical" href="{DOMAIN}/{path}/">
<link rel="icon" href="/favicon.ico" sizes="any">
<link rel="icon" href="/favicon-32.png" type="image/png">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<link rel="stylesheet" href="/style.css">
</head>
<body>
<a class="skip" href="#main">Skip to content</a>
<header class="wrap site-header">
  <a class="brand" href="/"><span class="wordmark">Quire</span><span class="tagline">a sheet music library for iPad &amp; iPhone</span></a>
  <nav class="site-nav" aria-label="Main">
    <a href="/#groups">Groups</a>
    <a href="/support/">Support</a>
  </nav>
</header>
<main id="main" class="wrap doc">
{body}
</main>
<footer class="site-footer">
  <div class="wrap">
    <span class="wordmark">Quire</span>
    <nav aria-label="Footer">
      <a href="/support/">Support</a>
      <a href="/privacy/">Privacy policy</a>
      <a href="mailto:{EMAIL}">{EMAIL}</a>
    </nav>
  </div>
</footer>
</body>
</html>
"""


def main() -> None:
    # Privacy: the policy, with its "Last updated" line styled as a subtitle.
    policy = (ROOT / "docs/privacy-policy.md").read_text()
    updated = re.search(r"^_(Last updated: .+)_$", policy, re.M)
    policy = re.sub(r"^_Last updated: .+_$", "", policy, flags=re.M)
    body = "<h1>Privacy policy</h1>\n"
    if updated:
        body += f'<p class="updated">{html.escape(updated.group(1))}</p>\n'
    body += markdown(policy)
    write("privacy", page("Privacy policy", "Quire collects no data. Your music and markings stay on your devices and in your own iCloud.", body, "privacy"))

    # Support: how to get help, then the group guide.
    guide = (ROOT / "docs/group-guide.md").read_text()
    # The guide's own sections sit one level below "Shared groups".
    guide_html = markdown(guide).replace("<h2>", "<h3>").replace("</h2>", "</h3>")
    body = f"""<h1>Support</h1>
<p class="updated">Help with Quire on iPad and iPhone</p>
<h2>Get in touch</h2>
<p>Email <a href="mailto:{EMAIL}">{EMAIL}</a> with your question. If something went wrong, it helps to include a problem report: in the app, open <strong>Settings → Problem Reports → Share</strong>. Reports contain a short list of recent actions, never your music, titles or names.</p>
<h2>Purchases</h2>
<p>To get Pro back on a new device, open <strong>Unlock Pro</strong> in the sidebar and tap <strong>Restore Purchase</strong>, signed in with the Apple Account you bought it with. Family Sharing members get Pro too. Purchases and refunds are handled by Apple at <a href="https://reportaproblem.apple.com">reportaproblem.apple.com</a>.</p>
<h2>iCloud sync</h2>
<p>Your library, setlists and markings sync through your own iCloud. If a device seems behind, open <strong>iCloud &amp; Groups</strong> to check its status, and make sure iCloud Drive is on for the device in Settings.</p>
<h2>Shared groups</h2>
{guide_html}
"""
    write("support", page("Support", "Get help with Quire: contact, purchases, iCloud sync and a guide to shared groups.", body, "support"))


def write(folder: str, content: str) -> None:
    path = SITE / folder / "index.html"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)
    print("wrote", path.relative_to(ROOT))


if __name__ == "__main__":
    main()
