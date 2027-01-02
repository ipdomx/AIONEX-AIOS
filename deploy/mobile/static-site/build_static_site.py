#!/usr/bin/env python3
"""P-11: the small static site that stays on vip-e.net / ai.vip-e.net after the website is retired.

Apple, Google and Meta keep needing public pages after the web portal goes away:
privacy, terms, the Meta data-deletion page (and its status lookup), and the
app-link files under /.well-known. This builds them from the same message files
the website used, at the same URLs, so links already registered with the stores
and Meta keep working.

    python3 deploy/mobile/static-site/build_static_site.py --output deploy/mobile/static-site/public

The output is plain files for nginx; nothing here runs on the server.
"""

from __future__ import annotations

import argparse
import html
import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
MESSAGES = ROOT / "vip-frontend" / "src" / "messages"
WELL_KNOWN = ROOT / "deploy" / "mobile" / "well-known"
LICENSES = ROOT / "app" / "assets" / "legal"
LOCALES = ("en", "ar", "fr", "de", "es", "tr")
RTL = {"ar"}
API_BASE = "https://api.vip-e.net/api/v1"

STYLE = """
:root{color-scheme:light dark;--fg:#16161a;--muted:#5b5b66;--bg:#fafafa;--line:#e3e3e8;--accent:#b4123a}
@media (prefers-color-scheme:dark){:root{--fg:#f1f1f4;--muted:#a3a3ad;--bg:#0d0d10;--line:#26262c;--accent:#ff5a7a}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.7 system-ui,-apple-system,"Segoe UI",Tahoma,sans-serif}
main{max-width:46rem;margin:0 auto;padding:2.5rem 1rem 4rem}h1{font-size:1.9rem;line-height:1.25;margin:.4rem 0 1rem}
h2{font-size:1.15rem;margin:2rem 0 .5rem;padding-top:1.5rem;border-top:1px solid var(--line)}p,li{color:var(--muted);white-space:pre-line}
.eyebrow{font-size:.8rem;letter-spacing:.08em;text-transform:uppercase;color:var(--accent)}a{color:var(--accent)}
nav{display:flex;flex-wrap:wrap;gap:.75rem 1.25rem;margin-top:3rem;padding-top:1.5rem;border-top:1px solid var(--line);font-size:.9rem}
form{display:flex;flex-wrap:wrap;gap:.5rem;margin-top:.75rem}input{flex:1 1 14rem;padding:.6rem .75rem;border:1px solid var(--line);border-radius:.5rem;background:transparent;color:var(--fg);font:inherit}
button{padding:.6rem 1.1rem;border:0;border-radius:.5rem;background:var(--accent);color:#fff;font:inherit;cursor:pointer}
#result{margin-top:1rem}.card{border:1px solid var(--line);border-radius:.75rem;padding:1rem}
"""

# Fetches only the public status route and writes text nodes (never HTML from the response).
STATUS_SCRIPT = """
(function(){
  var form=document.getElementById('status-form'); if(!form) return;
  var input=document.getElementById('code'); var out=document.getElementById('result');
  var t=JSON.parse(document.getElementById('status-text').textContent);
  function line(text){var p=document.createElement('p');p.textContent=text;return p;}
  function show(nodes){out.replaceChildren.apply(out,nodes);}
  function when(v){try{return new Date(v).toLocaleString(document.documentElement.lang);}catch(e){return v;}}
  function check(code){
    if(!/^[A-Za-z0-9_-]{8,32}$/.test(code)){show([line(t.invalid)]);return;}
    fetch(API+'/social/meta/data-deletion/status?code='+encodeURIComponent(code),{headers:{'Accept':'application/json'}})
      .then(function(r){if(r.status===404)throw 'nf';if(!r.ok)throw 'e';return r.json();})
      .then(function(d){
        var box=document.createElement('div');box.className='card';
        var head=document.createElement('strong');
        head.textContent=(d.kind==='deletion'?t.kindDeletion:t.kindDeauthorize)+' \\u00b7 '+(d.status==='completed'?t.completed:t.received);
        box.appendChild(head);
        if(d.requested_at)box.appendChild(line(t.requestedAt.replace('{date}',when(d.requested_at))));
        if(d.completed_at)box.appendChild(line(t.completedAt.replace('{date}',when(d.completed_at))));
        box.appendChild(line(t.counts.replace('{connections}',d.connections_revoked||0).replace('{accounts}',d.accounts_cleared||0).replace('{conversations}',d.conversations_deleted||0)));
        show([box]);
      })
      .catch(function(e){show([line(e==='nf'?t.notFound:t.error)]);});
  }
  form.addEventListener('submit',function(ev){ev.preventDefault();check(input.value.trim());});
  var initial=new URLSearchParams(location.search).get('code'); if(initial){input.value=initial;check(initial);}
})();
""".replace("API", json.dumps(API_BASE), 1)


def esc(value: object) -> str:
    return html.escape(str(value), quote=True)


def page(locale: str, title: str, body: str, *, script: str | None = None) -> str:
    direction = "rtl" if locale in RTL else "ltr"
    scripts = f'\n<script src="{script}" defer></script>' if script else ""
    return (
        f'<!doctype html>\n<html lang="{locale}" dir="{direction}">\n<head>\n<meta charset="utf-8">\n'
        '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
        f"<title>{esc(title)} · AIONEX AIOS</title>\n"
        '<link rel="stylesheet" href="/static-site.css">\n'
        f"</head>\n<body>\n<main>\n{body}\n</main>{scripts}\n</body>\n</html>\n"
    )


def nav(locale: str, m: dict) -> str:
    links = [
        (f"/{locale}/legal/privacy/", m["footer"]["privacy"]),
        (f"/{locale}/legal/terms/", m["footer"]["terms"]),
        (f"/{locale}/legal/data-deletion/", m["legal"]["dataDeletionLink"]),
    ]
    others = " ".join(f'<a href="/{code}/" hreflang="{code}">{code.upper()}</a>' for code in LOCALES if code != locale)
    return "<nav>" + "".join(f'<a href="{href}">{esc(text)}</a>' for href, text in links) + f"<span>{others}</span></nav>"


def sections(pairs: list[tuple[str, str]]) -> str:
    return "\n".join(f"<h2>{esc(title)}</h2>\n<p>{esc(copy)}</p>" for title, copy in pairs)


def legal(locale: str, m: dict, kind: str) -> str:
    legal_m = m["legal"]
    count = 6 if kind == "terms" else 4
    pairs = [(legal_m[f"{kind}{i}Title"], legal_m[f"{kind}{i}Copy"]) for i in range(1, count + 1)]
    if kind == "privacy":
        # Meta App Review: data use and deletion are always on the privacy notice.
        pairs += [(legal_m[f"privacy{i}Title"], legal_m[f"privacy{i}Copy"]) for i in (5, 6)]
    extra = ""
    if kind == "terms":
        extra = (
            f'<p><a href="/legal/tencent-hunyuan-3d-2.1-license.txt">{esc(legal_m["hunyuanLicense"])}</a><br>'
            f'<a href="/legal/triposr-mit-license.txt">{esc(legal_m["triposrLicense"])}</a></p>'
        )
    body = (
        f'<span class="eyebrow">{esc(legal_m["effective"])}</span>\n<h1>{esc(legal_m[f"{kind}Title"])}</h1>\n'
        f'<p>{esc(legal_m[f"{kind}Intro"])}</p>\n{sections(pairs)}\n{extra}\n{nav(locale, m)}'
    )
    return page(locale, legal_m[f"{kind}Title"], body)


def deletion(locale: str, m: dict) -> str:
    d = m["dataDeletion"]
    s = d["status"]
    steps = "".join(f"<li>{esc(d[f'step{i}'])}</li>" for i in range(1, 5))
    status_text = json.dumps(
        {k: s[k] for k in ("invalid", "notFound", "error", "kindDeletion", "kindDeauthorize", "completed", "received", "requestedAt", "completedAt", "counts")},
        ensure_ascii=False,
    ).replace("</", "<\\/")
    body = (
        f'<span class="eyebrow">{esc(d["eyebrow"])}</span>\n<h1>{esc(d["title"])}</h1>\n<p>{esc(d["intro"])}</p>\n'
        f'<h2>{esc(d["stepsTitle"])}</h2>\n<ol>{steps}</ol>\n'
        f'<h2>{esc(d["whatTitle"])}</h2>\n<p>{esc(d["whatCopy"])}</p>\n'
        f'<h2>{esc(d["contactTitle"])}</h2>\n<p>{esc(d["contactCopy"])}</p>\n'
        f'<h2>{esc(s["title"])}</h2>\n<p>{esc(s["intro"])}</p>\n'
        f'<form id="status-form"><input id="code" name="code" maxlength="32" autocomplete="off" spellcheck="false" '
        f'aria-label="{esc(s["codeLabel"])}" placeholder="{esc(s["codeLabel"])}"><button type="submit">{esc(s["check"])}</button></form>\n'
        f'<div id="result" aria-live="polite"></div>\n'
        f'<script type="application/json" id="status-text">{status_text}</script>\n{nav(locale, m)}'
    )
    return page(locale, d["title"], body, script="/data-deletion.js")


def home(locale: str, m: dict) -> str:
    about = m["about"]
    body = (
        f'<span class="eyebrow">AIONEX AIOS</span>\n<h1>{esc(about["title"])}</h1>\n<p>{esc(about["description"])}</p>\n'
        f'{nav(locale, m)}'
    )
    return page(locale, "AIONEX AIOS", body)


def build(output: Path, *, apple_association: Path | None = None) -> list[str]:
    if output.exists():
        shutil.rmtree(output)
    written: list[str] = []

    def write(rel: str, text: str) -> None:
        target = output / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")
        written.append(rel)

    write("static-site.css", STYLE.strip() + "\n")
    write("data-deletion.js", STATUS_SCRIPT.strip() + "\n")
    for locale in LOCALES:
        messages = json.loads((MESSAGES / f"{locale}.json").read_text(encoding="utf-8"))
        write(f"{locale}/index.html", home(locale, messages))
        write(f"{locale}/legal/privacy/index.html", legal(locale, messages, "privacy"))
        write(f"{locale}/legal/terms/index.html", legal(locale, messages, "terms"))
        write(f"{locale}/legal/data-deletion/index.html", deletion(locale, messages))
    # The bare domain lands on English; the stores link to the localized pages.
    write("index.html", home("en", json.loads((MESSAGES / "en.json").read_text(encoding="utf-8"))))
    for name in ("tencent-hunyuan-3d-2.1-license.txt", "triposr-mit-license.txt"):
        write(f"legal/{name}", (LICENSES / name).read_text(encoding="utf-8"))
    write(".well-known/assetlinks.json", (WELL_KNOWN / "assetlinks.json").read_text(encoding="utf-8"))
    if apple_association is None and (WELL_KNOWN / "apple-app-site-association").exists():
        # Generated from the real Team ID with scripts/mobile/generate_apple_association.py.
        apple_association = WELL_KNOWN / "apple-app-site-association"
    if apple_association is not None:
        text = apple_association.read_text(encoding="utf-8")
        if "REPLACE_WITH" in text:
            raise SystemExit("The Apple association file still has the placeholder Team ID")
        json.loads(text)
        write(".well-known/apple-app-site-association", text)
    # nginx workers are not root, and the server's umask is 077: make the site readable on purpose.
    output.chmod(0o755)
    for path in output.rglob("*"):
        path.chmod(0o755 if path.is_dir() else 0o644)
    return written


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("--output", type=Path, default=Path(__file__).with_name("public"))
    parser.add_argument("--apple-association", type=Path, default=None)
    args = parser.parse_args()
    files = build(args.output, apple_association=args.apple_association)
    print(f"{len(files)} files written to {args.output}")


if __name__ == "__main__":
    main()
