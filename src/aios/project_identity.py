"""The user's own identity requirements, enforced on every generated project.

The model only proposes a product brief; a small local model often ignores the
name, colours and language the user asked for. These requirements are read
from the user's own words and applied deterministically after the model:

* the project name the user chose is the product's title;
* colours the user named (Arabic or English words, or #hex codes) become the
  palette, in the order they were named;
* an objective written in Arabic yields an Arabic, right-to-left interface;
* the logo is drawn for this project from its own name and palette.

``requirements_coverage`` then says plainly, for the user and the reviewers,
which requests were applied and which were not delivered, so a generic result
is never presented as what was asked for.
"""
from __future__ import annotations

import copy
import html
import re
from collections.abc import Mapping
from typing import Any

# Colour words, Arabic (with and without the article and common spellings) and
# English, mapped to a reviewed hex value. Order inside the table is irrelevant:
# the user's own order of mention decides the palette.
_COLOURS: tuple[tuple[str, str, tuple[str, ...]], ...] = (
    ("black", "#0A0A0A", ("اسود", "أسود", "سوداء", "سودا", "black")),
    ("white", "#FFFFFF", ("ابيض", "أبيض", "بيضاء", "بيضا", "white")),
    ("red", "#DC2626", ("احمر", "أحمر", "حمراء", "حمرا", "red")),
    ("blue", "#2563EB", ("ازرق", "أزرق", "زرقاء", "زرقا", "blue")),
    ("navy", "#1E3A8A", ("كحلي", "كحلى", "navy")),
    ("sky", "#0EA5E9", ("سماوي", "سماوى", "لبني", "لبنى", "sky blue", "cyan")),
    ("green", "#16A34A", ("اخضر", "أخضر", "خضراء", "خضرا", "green")),
    ("yellow", "#EAB308", ("اصفر", "أصفر", "صفراء", "صفرا", "yellow")),
    ("orange", "#EA580C", ("برتقالي", "برتقالى", "orange")),
    ("purple", "#7C3AED", ("بنفسجي", "بنفسجى", "موف", "purple", "violet")),
    ("pink", "#DB2777", ("وردي", "وردى", "بمبي", "بمبى", "pink")),
    ("gray", "#6B7280", ("رمادي", "رمادى", "رصاصي", "رصاصى", "gray", "grey")),
    ("gold", "#CA8A04", ("ذهبي", "ذهبى", "دهبي", "دهبى", "gold", "golden")),
    ("silver", "#9CA3AF", ("فضي", "فضى", "silver")),
    # Arabic "بني" (brown) also means "built", so only the English word counts.
    ("brown", "#92400E", ("brown",)),
)
_NEUTRAL = {"black", "white", "gray", "silver"}
_ARABIC_LETTER = re.compile(r"[؀-ۿ]")
_LATIN_LETTER = re.compile(r"[A-Za-z]")
_HEX = re.compile(r"(?<![0-9A-Za-z])#([0-9A-Fa-f]{6})(?![0-9A-Fa-f])")
_TEMPLATE_WORDS = ("قالب", "template")
_MOBILE_WORDS = ("تطبيق", "ابلكيشن", "أبلكيشن", "موبايل", "اندرويد", "أندرويد", "ايفون", "آيفون", "mobile app", "android", "ios", "iphone")
_LOGO_WORDS = ("لوجو", "لوغو", "شعار", "logo")


def requested_language(objective: str) -> str:
    """'ar' when the user wrote mostly in Arabic, otherwise 'en'."""
    arabic = len(_ARABIC_LETTER.findall(objective or ""))
    latin = len(_LATIN_LETTER.findall(objective or ""))
    return "ar" if arabic > 0 and arabic >= latin else "en"


def _word_positions(text: str, word: str) -> list[int]:
    if _ARABIC_LETTER.search(word):
        # Arabic words may carry the article (ال) or a conjunction (و) in front.
        pattern = r"(?<![؀-ۿ])(?:و?ال|و|ب|ل)?" + re.escape(word) + r"(?![؀-ۿ])"
    else:
        pattern = r"(?i)(?<![A-Za-z])" + re.escape(word) + r"(?![A-Za-z])"
    return [match.start() for match in re.finditer(pattern, text)]


def requested_colours(objective: str) -> list[tuple[str, str]]:
    """Colours the user named, as (name, hex), in the order they were mentioned."""
    text = objective or ""
    found: list[tuple[int, str, str]] = []
    for name, value, words in _COLOURS:
        positions = [position for word in words for position in _word_positions(text, word)]
        if positions:
            found.append((min(positions), name, value))
    for match in _HEX.finditer(text):
        found.append((match.start(), f"#{match.group(1).upper()}", f"#{match.group(1).upper()}"))
    found.sort()
    seen: set[str] = set()
    result: list[tuple[str, str]] = []
    for _, name, value in found:
        if value not in seen:
            seen.add(value)
            result.append((name, value))
    return result


def palette(colours: list[tuple[str, str]]) -> dict[str, str] | None:
    """A brand palette honouring the requested colours, or None when none were named."""
    if not colours:
        return None
    names = {name for name, _ in colours}
    chromatic = [value for name, value in colours if name not in _NEUTRAL]
    neutral_dark = "#0A0A0A" if "black" in names else None
    primary = chromatic[0] if chromatic else ("#FFFFFF" if "white" in names else colours[0][1])
    secondary = chromatic[1] if len(chromatic) > 1 else primary
    accent = (
        "#FFFFFF" if "white" in names
        else chromatic[2] if len(chromatic) > 2
        else "#F8FAFC"
    )
    surface = neutral_dark or "#0A0A0A"
    return {"primary": primary, "secondary": secondary, "accent": accent, "surface": surface}


def _initials(title: str) -> str:
    words = [word for word in re.split(r"\s+", title.strip()) if word]
    letters = [word[0] for word in words if word[0].isalnum()]
    if not letters:
        return "A"
    if _ARABIC_LETTER.match(letters[0]):
        return letters[0]
    return "".join(letters[:2]).upper()


def logo_svg(title: str, brand: Mapping[str, str]) -> str:
    """This project's own mark: its initials in its own palette (no stock icon)."""
    initials = html.escape(_initials(title))
    name = html.escape(title)
    primary = brand["primary"]
    secondary = brand["secondary"]
    accent = brand["accent"]
    surface = brand["surface"]
    size = 54 if len(initials) == 1 else 44
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128" role="img" '
        f'aria-label="{name}">'
        '<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">'
        f'<stop stop-color="{primary}"/><stop offset="1" stop-color="{secondary}"/></linearGradient></defs>'
        f'<rect width="128" height="128" rx="30" fill="{surface}"/>'
        '<path d="M64 12 108 37v54L64 116 20 91V37Z" fill="none" stroke="url(#g)" stroke-width="7" stroke-linejoin="round"/>'
        f'<circle cx="64" cy="64" r="33" fill="url(#g)" opacity=".18"/>'
        f'<text x="64" y="64" dy=".35em" text-anchor="middle" font-family="system-ui,-apple-system,Segoe UI,Tahoma,sans-serif" '
        f'font-size="{size}" font-weight="800" fill="{accent}">{initials}</text>'
        "</svg>"
    )


def apply_identity(project: str, objective: str, spec: Mapping[str, Any]) -> dict[str, Any]:
    """The specification with the user's own name and colours, whatever the model chose."""
    result = copy.deepcopy(dict(spec))
    title = re.sub(r"\s+", " ", (project or "").strip())[:100]
    if len(title) >= 2:
        result["title"] = title
    chosen = palette(requested_colours(objective))
    if chosen is not None:
        brand = dict(result.get("brand") or {})
        brand.update(chosen)
        brand.setdefault("logo_concept", "Project initials in the requested palette")
        result["brand"] = brand
    return result


def requirements_coverage(
    project: str, objective: str, spec: Mapping[str, Any]
) -> dict[str, Any]:
    """What the user asked for, and whether this delivery honours it."""
    text = objective or ""
    lowered = text.casefold()
    colours = requested_colours(text)
    language = requested_language(text)
    applied: list[str] = [f"name: {spec.get('title') or project}"]
    if colours:
        applied.append("colours: " + ", ".join(name for name, _ in colours))
    applied.append("interface language: " + ("Arabic (right to left)" if language == "ar" else "English"))
    if any(word in lowered for word in _LOGO_WORDS):
        applied.append("logo: drawn for this project from its name and colours")
    not_delivered: list[str] = []
    if any(word in lowered for word in _MOBILE_WORDS):
        not_delivered.append(
            "native store app: the delivery is a web application that installs on a phone "
            "from the browser; App Store and Google Play builds are not generated"
        )
    if any(word in lowered for word in _TEMPLATE_WORDS):
        not_delivered.append(
            "fully custom design: the delivery is AIONEX's reviewed application base for this "
            "kind of product, customised with the project's name, colours, language and logo"
        )
    if spec.get("application_type") == "realtime_communications":
        not_delivered.append(
            "calls over the internet: need a TURN relay server and HTTPS hosting, which are "
            "not part of the download"
        )
    # Stable codes for the app to show in the user's own language.
    applied_codes: list[dict[str, str]] = [{"code": "name", "value": str(spec.get("title") or project)}]
    if colours:
        applied_codes.append({"code": "colours", "value": " ".join(name for name, _ in colours)})
    applied_codes.append({"code": "language", "value": language})
    if any(word in lowered for word in _LOGO_WORDS):
        applied_codes.append({"code": "logo", "value": ""})
    missing_codes = [
        code
        for code, present in (
            ("native_app", any(word in lowered for word in _MOBILE_WORDS)),
            ("custom_design", any(word in lowered for word in _TEMPLATE_WORDS)),
            ("internet_calls", spec.get("application_type") == "realtime_communications"),
        )
        if present
    ]
    return {
        "language": language,
        "colours": [value for _, value in colours],
        "applied": applied,
        "not_delivered": not_delivered,
        "applied_codes": applied_codes,
        "not_delivered_codes": missing_codes,
    }


def readme_section(coverage: Mapping[str, Any]) -> str:
    lines = ["", "## What you asked for", ""]
    lines += [f"- Applied: {item}" for item in coverage.get("applied") or []]
    lines += [f"- Not delivered: {item}" for item in coverage.get("not_delivered") or []]
    return "\n".join(lines) + "\n"


# Fixed interface text of the reviewed bases, in Arabic. Exact English strings
# only, so no code or identifier is touched.
ARABIC_UI: dict[str, str] = {
    ">Secure member calling<": ">اتصال آمن بين الأعضاء<",
    ">Sign out<": ">تسجيل الخروج<",
    ">AIONEX governed realtime application<": ">تطبيق اتصال مباشر من AIONEX<",
    "<span>Registered members</span><span>Audio + video</span><span>Same-origin signaling</span>": "<span>أعضاء مسجلون</span><span>صوت وصورة</span><span>اتصال مباشر آمن</span>",
    "<h2>Create member account</h2>": "<h2>إنشاء حساب عضو</h2>",
    ">Username<input": ">اسم المستخدم<input",
    ">Password<input": ">كلمة المرور<input",
    '<button type="submit">Register</button>': '<button type="submit">تسجيل</button>',
    "<h2>Sign in</h2>": "<h2>تسجيل الدخول</h2>",
    '<button type="submit">Sign in</button>': '<button type="submit">دخول</button>',
    '<span class="eyebrow">Members</span><h2>Available people</h2>': '<span class="eyebrow">الأعضاء</span><h2>المتاحون الآن</h2>',
    'type="button">Refresh</button>': 'type="button">تحديث</button>',
    '<span class="eyebrow">Call</span><h2 id="peer-name">Select a member</h2>': '<span class="eyebrow">المكالمة</span><h2 id="peer-name">اختر عضوًا</h2>',
    '<span id="call-badge" class="badge">Idle</span>': '<span id="call-badge" class="badge">جاهز</span>',
    "<figcaption>Remote</figcaption>": "<figcaption>الطرف الآخر</figcaption>",
    "<figcaption>You</figcaption>": "<figcaption>أنت</figcaption>",
    ">Start secure call</button>": ">بدء مكالمة آمنة</button>",
    ">Hang up</button>": ">إنهاء المكالمة</button>",
    ">Sign in and select a member.</p>": ">سجّل الدخول واختر عضوًا.</p>",
    "<h2>Runtime boundary</h2>": "<h2>حدود التشغيل</h2>",
    "<p>This delivery contains functional local member authentication, signaling and browser WebRTC. Public-internet reliability still requires operator-provided STUN/TURN infrastructure and HTTPS deployment; no external relay credential is embedded.</p>": "<p>يحتوي هذا التسليم على تسجيل دخول الأعضاء والاتصال المباشر بالصوت والصورة داخل المتصفح. لتعمل المكالمات عبر الإنترنت يلزم خادم TURN واستضافة HTTPS، ولا توجد بيانات اعتماد خارجية مضمّنة.</p>",
    "<footer>Generated from a governed plan. Production deployment is not claimed.</footer>": "<footer>أُنشئ من خطة مراجَعة. لم يُنشر على الإنترنت بعد.</footer>",
    "`Signed in as ${me.username}`": "`تم الدخول باسم ${me.username}`",
    "`Ready to call ${member.username}`": "`جاهز للاتصال بـ ${member.username}`",
    "`Connection: ${peer.connectionState}`": "`الاتصال: ${peer.connectionState}`",
    '`Calling ${selected.username}...`,"Calling"': '`جارٍ الاتصال بـ ${selected.username}...`,"يتصل"',
    '`Incoming call from ${sender.username}`,"Incoming"': '`مكالمة واردة من ${sender.username}`,"وارد"',
    '`Connected with ${sender.username}`,"Connected"': '`متصل مع ${sender.username}`,"متصل"',
    '"ICE candidate could not be applied","Network"': '"تعذّر إكمال الاتصال بالشبكة","الشبكة"',
    '`Ready to call ${selected.username}`:"Select a member","Idle"': '`جاهز للاتصال بـ ${selected.username}`:"اختر عضوًا","جاهز"',
    '"Account created. Sign in to continue."': '"تم إنشاء الحساب. سجّل الدخول للمتابعة."',
    '"Request failed"': '"تعذّر تنفيذ الطلب"',
    '"Error"': '"خطأ"',
    # The general application base.
    'aria-label="Prototype navigation"': 'aria-label="التنقل"',
    'data-target="overview">Overview</button>': 'data-target="overview">نظرة عامة</button>',
    'data-target="workflow">Workflow</button>': 'data-target="workflow">طريقة العمل</button>',
    'data-target="evidence">Evidence</button>': 'data-target="evidence">الأدلة</button>',
    'data-target="workspace">Workspace</button>': 'data-target="workspace">مساحة العمل</button>',
    ">AIONEX AIOS governed full-stack prototype<": ">نموذج تطبيق من AIONEX AIOS<",
    'aria-label="Feature search"': 'aria-label="البحث"',
    ">Search prototype features</label>": ">ابحث في المزايا</label>",
    ">Local application data<": ">بيانات التطبيق<",
    ">Working records</h2>": ">السجلات</h2>",
    "<p>Create and remove records through the built-in Python API and SQLite database.</p>": "<p>أضف السجلات واحذفها، وتُحفظ في قاعدة بيانات التطبيق.</p>",
    ">New record</label>": ">سجل جديد</label>",
    '<button type="submit">Add record</button>': '<button type="submit">إضافة</button>',
    ">Connecting to local API...</p>": ">جارٍ الاتصال بخادم التطبيق...</p>",
    ">Controlled prototype boundaries</h2>": ">حدود هذا النموذج</h2>",
    "<footer>Generated from governed evidence. No production deployment is claimed.</footer>": "<footer>أُنشئ من خطة مراجَعة. لم يُنشر على الإنترنت بعد.</footer>",
    "`${visible} sections visible`": "`${visible} أقسام ظاهرة`",
    'make("button","Remove")': 'make("button","حذف")',
    "`Local API healthy · ${payload.items.length} records`": "`الخادم يعمل · ${payload.items.length} سجلات`",
    "`${event.currentTarget.textContent}: this governed prototype records intent without contacting an external service.`": "`${event.currentTarget.textContent}: هذا النموذج يسجّل طلبك دون الاتصال بأي خدمة خارجية.`",
}

RTL_CSS = (
    "\n[dir=rtl] body{font-family:Tahoma,'Segoe UI','Noto Naskh Arabic',system-ui,sans-serif}"
    "[dir=rtl] .member-list button{text-align:right}"
    "[dir=rtl] figure.local{right:auto;left:1rem}"
    "[dir=rtl] figcaption{left:auto;right:.8rem}\n"
)


def localize_files(files: Mapping[str, str], language: str) -> dict[str, str]:
    """The fixed interface text in the user's language, right to left for Arabic."""
    result = dict(files)
    if language != "ar":
        return result
    for name in ("index.html", "app.js"):
        if name not in result:
            continue
        text = result[name]
        for english, arabic in ARABIC_UI.items():
            text = text.replace(english, arabic)
        if name == "index.html":
            text = text.replace('<html lang="en">', '<html lang="ar" dir="rtl">', 1)
        result[name] = text
    if "styles.css" in result:
        result["styles.css"] = result["styles.css"].rstrip("\n") + RTL_CSS
    return result


def brand_css(brand: Mapping[str, str]) -> str:
    """Palette overrides for the general application base (its stylesheet is fixed)."""
    primary, secondary, accent, surface = (brand[k] for k in ("primary", "secondary", "accent", "surface"))
    return (
        f"\n:root{{background:{surface}}}"
        f"body{{background:radial-gradient(circle at 12% 8%,color-mix(in srgb,{primary} 24%,transparent),transparent 32%),"
        f"radial-gradient(circle at 90% 20%,color-mix(in srgb,{secondary} 20%,transparent),transparent 36%),{surface}}}"
        f".topbar{{background:color-mix(in srgb,{surface} 88%,transparent)}}"
        f"button{{background:linear-gradient(135deg,{primary},{secondary});color:{accent};border-color:transparent}}"
        f"nav button,.secondary{{background:rgba(255,255,255,.05);color:{accent}}}"
        f".eyebrow{{color:{secondary}}}"
        f"input:focus{{border-color:{primary}}}"
        ".brand-logo{width:40px;height:40px;vertical-align:middle;margin-inline-end:.6rem}\n"
    )


def logo_data_uri(title: str, brand: Mapping[str, str]) -> str:
    import base64

    return "data:image/svg+xml;base64," + base64.b64encode(logo_svg(title, brand).encode("utf-8")).decode("ascii")
