#!/usr/bin/env python3
"""Builds docs/guide.html (the website's guide page) from GUIDE.md.

Run from the project folder after editing GUIDE.md:  python3 tools/make-guide-page.py

No dependencies: it converts the small Markdown subset GUIDE.md uses (headings, paragraphs,
lists, tables, fenced code, inline code, bold, italics, links) and wraps it in the site's style.
"""
import html
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "GUIDE.md"
OUT = ROOT / "docs" / "guide.html"


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def inline(text):
    """Inline Markdown to HTML. Code spans are cut out first so their contents stay literal."""
    spans = []

    def keep(m):
        content = m.group(1).strip() if m.group(0).startswith("``") else m.group(1)
        # Short names stay on one line; long JSON examples may wrap.
        cls = ' class="long"' if len(content) > 24 else ""
        spans.append(f"<code{cls}>{html.escape(content)}</code>")
        return f"\x00{len(spans) - 1}\x00"

    text = re.sub(r"``(.+?)``", keep, text)
    text = re.sub(r"`([^`]+)`", keep, text)
    text = html.escape(text, quote=False)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", text)
    text = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', text)
    return re.sub(r"\x00(\d+)\x00", lambda m: spans[int(m.group(1))], text)


def highlight_json(code):
    """Colors JSON keys, strings and literals, matching the home page."""
    out = []
    for m in re.finditer(r'("(?:\\.|[^"\\])*")(\s*:)?|\b(true|false|null)\b|\b(\d+)\b|([^"\w]+|\w+)', code):
        s, colon, lit, num, other = m.groups()
        if s is not None:
            cls = "tok-k" if colon else "tok-s"
            out.append(f'<span class="{cls}">{html.escape(s)}</span>{colon or ""}')
        elif lit or num:
            out.append(f'<span class="tok-b">{lit or num}</span>')
        else:
            out.append(html.escape(other))
    return "".join(out)


def convert(md):
    lines = md.splitlines()
    body, toc, title = [], [], "Guide"
    i = 0
    while i < len(lines):
        line = lines[i]
        if line.startswith("```"):
            lang = line[3:].strip()
            i += 1
            code = []
            while i < len(lines) and not lines[i].startswith("```"):
                code.append(lines[i])
                i += 1
            i += 1
            text = "\n".join(code)
            inner = highlight_json(text) if lang == "json" else html.escape(text)
            body.append(f'<pre><button class="copy" type="button">Copy</button><code>{inner}</code></pre>')
            continue
        m = re.match(r"(#{1,3}) (.*)", line)
        if m:
            level, text = len(m.group(1)), m.group(2)
            if level == 1:
                title = text
                body.append(f"<h1>{inline(text)}</h1>")
            else:
                anchor = slug(text)
                toc.append((level, anchor, re.sub(r"`", "", text)))
                body.append(f'<h{level} id="{anchor}"><a class="anchor" href="#{anchor}">#</a>{inline(text)}</h{level}>')
            i += 1
            continue
        if line.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].startswith("|"):
                rows.append([c.strip() for c in lines[i].strip().strip("|").split(" | ")])
                i += 1
            head, rest = rows[0], [r for r in rows[1:] if not re.fullmatch(r"[-:| ]+", "|".join(r))]
            t = ["<div class=\"table\"><table><thead><tr>"] + [f"<th>{inline(c)}</th>" for c in head] + ["</tr></thead><tbody>"]
            for r in rest:
                t.append("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>")
            t.append("</tbody></table></div>")
            body.append("".join(t))
            continue
        if line.startswith("- "):
            items = []
            while i < len(lines) and lines[i].startswith("- "):
                items.append(f"<li>{inline(lines[i][2:])}</li>")
                i += 1
            body.append("<ul>" + "".join(items) + "</ul>")
            continue
        if not line.strip():
            i += 1
            continue
        para = []
        while i < len(lines) and lines[i].strip() and not re.match(r"(```|#{1,3} |\||- )", lines[i]):
            para.append(lines[i])
            i += 1
        body.append(f"<p>{inline(' '.join(para))}</p>")
    return title, toc, "\n".join(body)


PAGE = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Guide: keys, actions and recipes · KeyRouter</title>
<meta name="description" content="Every key name and action KeyRouter supports, with recipes such as a Microsoft Teams mute button.">
<link rel="icon" type="image/png" href="assets/favicon.png">
<!-- Generated from GUIDE.md by tools/make-guide-page.py. Edit GUIDE.md, then rerun the script. -->
<style>
  :root {{ --bg:#0f1428; --panel:#1b2340; --line:rgba(255,255,255,.09); --text:#e8ecf6; --muted:#9aa5c4; --accent:#5ee6d0;
          --mono:ui-monospace,"SF Mono",SFMono-Regular,Menlo,Consolas,monospace; }}
  * {{ box-sizing:border-box; }}
  html {{ scroll-behavior:smooth; scroll-padding-top:76px; }}
  body {{ margin:0; font:16px/1.65 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Helvetica,Arial,sans-serif; color:var(--text);
         background:radial-gradient(900px 500px at 0% 0%,rgba(42,58,120,.5),transparent 60%),var(--bg); -webkit-font-smoothing:antialiased; }}
  a {{ color:var(--accent); text-decoration:none; }} a:hover {{ text-decoration:underline; }}
  header {{ position:sticky; top:0; z-index:10; backdrop-filter:blur(12px); background:rgba(15,20,40,.78); border-bottom:1px solid var(--line); }}
  header .wrap {{ display:flex; align-items:center; gap:20px; height:60px; }}
  .wrap {{ max-width:1180px; margin:0 auto; padding:0 24px; }}
  .brand {{ display:flex; align-items:center; gap:10px; font-weight:650; color:var(--text); font-size:17px; }}
  .brand img {{ width:30px; height:30px; }} .brand:hover {{ text-decoration:none; }}
  header nav {{ margin-left:auto; display:flex; gap:22px; font-size:14px; }} header nav a {{ color:var(--muted); }}
  .layout {{ display:grid; grid-template-columns:230px minmax(0,1fr); gap:48px; padding-top:40px; padding-bottom:80px; }}
  aside {{ position:sticky; top:84px; align-self:start; max-height:calc(100vh - 100px); overflow:auto; font-size:14px; }}
  aside .label {{ font-size:11px; font-weight:700; letter-spacing:.07em; text-transform:uppercase; color:var(--muted); margin-bottom:8px; }}
  aside a {{ display:block; color:var(--muted); padding:4px 0 4px 10px; border-left:2px solid transparent; }}
  aside a.l3 {{ padding-left:22px; font-size:13px; }}
  aside a:hover, aside a.on {{ color:var(--text); border-left-color:var(--accent); text-decoration:none; }}
  article {{ min-width:0; max-width:820px; }}
  h1 {{ font-size:clamp(32px,4.4vw,46px); line-height:1.1; letter-spacing:-.02em; margin:0 0 16px; }}
  h2 {{ font-size:28px; letter-spacing:-.015em; margin:56px 0 12px; padding-top:20px; border-top:1px solid var(--line); }}
  h3 {{ font-size:19px; margin:36px 0 8px; }}
  h2, h3 {{ position:relative; }}
  .anchor {{ position:absolute; left:-22px; color:var(--muted); opacity:0; font-weight:400; }}
  h2:hover .anchor, h3:hover .anchor {{ opacity:1; text-decoration:none; }}
  p, li {{ color:#c9d1e6; }} strong {{ color:var(--text); }}
  ul {{ padding-left:22px; }} li {{ margin:4px 0; }}
  code {{ font-family:var(--mono); font-size:.86em; background:rgba(94,230,208,.08); color:var(--accent); padding:1px 6px; border-radius:5px; }}
  pre {{ position:relative; margin:14px 0 20px; background:#0b1022; border:1px solid var(--line); border-radius:12px; padding:18px 20px; overflow:auto; font-size:13.5px; line-height:1.6; }}
  pre code {{ background:none; color:#d7def0; padding:0; font-size:inherit; }}
  .tok-k {{ color:#8fb4ff; }} .tok-s {{ color:#5ee6d0; }} .tok-b {{ color:#f7b267; }}
  .copy {{ position:absolute; top:10px; right:10px; font:600 12px -apple-system,sans-serif; color:var(--muted); background:rgba(255,255,255,.07);
          border:1px solid var(--line); border-radius:7px; padding:4px 10px; cursor:pointer; opacity:0; transition:opacity .15s; }}
  pre:hover .copy, .copy:focus-visible {{ opacity:1; }} .copy.done {{ color:var(--accent); }}
  .table {{ overflow-x:auto; margin:14px 0 20px; border:1px solid var(--line); border-radius:12px; background:var(--panel); }}
  table {{ width:100%; border-collapse:collapse; font-size:14.5px; }}
  th, td {{ text-align:left; padding:10px 14px; border-bottom:1px solid var(--line); vertical-align:top; }}
  tr:last-child td {{ border-bottom:0; }}
  th {{ color:var(--muted); font-size:13px; font-weight:600; }}
  td code {{ white-space:nowrap; }} td code.long {{ white-space:normal; overflow-wrap:anywhere; }}
  td:first-child {{ white-space:nowrap; }}
  footer {{ border-top:1px solid var(--line); padding:30px 0 44px; color:var(--muted); font-size:14px; }}
  @media (max-width:900px) {{ .layout {{ grid-template-columns:1fr; }} aside {{ display:none; }} header nav {{ display:none; }} }}
</style>
</head>
<body>
<header><div class="wrap">
  <a class="brand" href="./"><img src="assets/icon.png" alt="">KeyRouter</a>
  <nav><a href="./#features">Features</a><a href="./#demo">Try it</a><a href="guide.html" style="color:var(--text)">Guide</a><a href="./#install">Install</a><a href="https://github.com/SmugZombie/KeyRouter">GitHub</a></nav>
</div></header>
<div class="wrap layout">
  <aside><div class="label">On this page</div>
{toc}
  </aside>
  <article>
{body}
  </article>
</div>
<footer><div class="wrap">KeyRouter guide · <a href="https://github.com/SmugZombie/KeyRouter/blob/main/GUIDE.md">View as Markdown</a> · <a href="./">Home</a></div></footer>
<script>
  // Copy buttons on code blocks.
  document.querySelectorAll("pre .copy").forEach((b) => b.addEventListener("click", async () => {{
    await navigator.clipboard.writeText(b.nextElementSibling.innerText);
    b.textContent = "Copied"; b.classList.add("done");
    setTimeout(() => {{ b.textContent = "Copy"; b.classList.remove("done"); }}, 1400);
  }}));
  // Highlight the section being read in the table of contents.
  const links = [...document.querySelectorAll("aside a")];
  const obs = new IntersectionObserver((entries) => {{
    for (const e of entries) if (e.isIntersecting) {{
      links.forEach((a) => a.classList.toggle("on", a.getAttribute("href") === "#" + e.target.id));
    }}
  }}, {{ rootMargin: "-80px 0px -70% 0px" }});
  document.querySelectorAll("article h2, article h3").forEach((h) => obs.observe(h));
</script>
</body>
</html>
"""


def main():
    title, toc, body = convert(SRC.read_text(encoding="utf-8"))
    toc_html = "\n".join(f'    <a class="l{lvl}" href="#{a}">{html.escape(t)}</a>' for lvl, a, t in toc)
    OUT.write_text(PAGE.format(toc=toc_html, body=body), encoding="utf-8")
    print(f"Wrote {OUT.relative_to(ROOT)} ({len(toc)} sections)")


if __name__ == "__main__":
    sys.exit(main())
