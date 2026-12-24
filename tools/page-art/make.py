"""Draws the banner and the "What it does" cards on the README. Run from anywhere: python3 tools/page-art/make.py

Writes docs/assets/hero.svg, cards-dark.svg and cards-light.svg. Plain SVG with CSS animations: no scripts and
nothing loaded from elsewhere, so GitHub shows them. helix-logo.png is the app icon's strands and rungs layers.
"""
import base64, pathlib

HERE = pathlib.Path(__file__).parent
OUT = HERE.parent.parent / "docs" / "assets"
FONT = """.s{font-family:-apple-system,BlinkMacSystemFont,"SF Pro Display","Segoe UI",Inter,sans-serif}"""
STILL = "@media (prefers-reduced-motion:reduce){*{animation:none!important}}"
GRAD = ('<linearGradient id="hx" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ffb35a"/>'
        '<stop offset=".5" stop-color="#ff6f91"/><stop offset="1" stop-color="#a77bff"/></linearGradient>')


def svg(name, w, h, label, css, defs, body):
    OUT.mkdir(parents=True, exist_ok=True)
    OUT.joinpath(name).write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" '
        f'width="{w}" height="{h}" role="img" aria-label="{label}">\n<title>{label}</title>\n'
        f"<defs><style>{FONT}\n{css}\n{STILL}</style>\n{defs}</defs>\n{body}\n</svg>\n",
        encoding="utf-8")


# ---------------------------------------------------------------- the banner
def hero():
    logo = base64.b64encode(HERE.joinpath("helix-logo.png").read_bytes()).decode()
    css = """
.fl{animation:fl 6s ease-in-out infinite}
.gl{animation:gl 6s ease-in-out infinite;transform-origin:170px 172px}
.w{fill:none;stroke-linecap:round;stroke-dasharray:22 78;animation:w 7s linear infinite}
.e{animation:e 5s ease-out infinite;opacity:0}
@keyframes fl{0%,100%{transform:translateY(6px) rotate(-1.5deg)}50%{transform:translateY(-7px) rotate(1.5deg)}}
@keyframes gl{0%,100%{opacity:.55;transform:scale(.92)}50%{opacity:1;transform:scale(1.07)}}
@keyframes w{from{stroke-dashoffset:100}to{stroke-dashoffset:0}}
@keyframes e{0%{opacity:0;transform:translate(0,0)}15%{opacity:.95}100%{opacity:0;transform:translate(var(--x),-190px)}}"""
    defs = f"""<linearGradient id="bg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#3a2619"/><stop offset=".5" stop-color="#1d1218"/><stop offset="1" stop-color="#0b080f"/></linearGradient>
<radialGradient id="glow"><stop offset="0" stop-color="#ff6f91" stop-opacity=".5"/><stop offset=".55" stop-color="#a77bff" stop-opacity=".16"/><stop offset="1" stop-color="#a77bff" stop-opacity="0"/></radialGradient>
<linearGradient id="beam" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="900" y2="0"><stop offset="0" stop-color="#ffb35a" stop-opacity="0"/><stop offset=".45" stop-color="#ff8a80"/><stop offset="1" stop-color="#a77bff" stop-opacity="0"/></linearGradient>
<linearGradient id="word" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#ffc9b8"/></linearGradient>
{GRAD}
<clipPath id="card"><rect width="900" height="340" rx="22"/></clipPath>"""
    beams = [("M-40 92 C180 30,330 150,520 84 S800 40,960 92", 2.2, .5, 0, 8),
             ("M-40 150 C160 210,360 90,560 158 S820 200,960 140", 1.4, .35, -2.5, 9.5),
             ("M-40 262 C200 210,380 318,600 258 S820 220,960 272", 2.6, .45, -4, 8.5),
             ("M-40 306 C220 340,420 262,640 310 S840 320,960 296", 1.3, .3, -1.2, 11),
             ("M-40 40 C240 74,420 8,640 44 S840 66,960 30", 1.2, .3, -5.5, 10)]
    b = ['<g clip-path="url(#card)"><rect width="900" height="340" fill="url(#bg)"/>']
    for d, sw, op, delay, dur in beams:
        b.append(f'<path class="w" pathLength="100" d="{d}" stroke="url(#beam)" stroke-width="{sw}" opacity="{op}" '
                 f'style="animation-delay:{delay}s;animation-duration:{dur}s"/>')
    b.append('<circle class="gl" cx="170" cy="172" r="185" fill="url(#glow)"/>')
    colours = ("#ffb35a", "#ff6f91", "#a77bff")
    for i in range(16):
        x, y = 84 + (i * 53) % 170, 300 - (i * 29) % 70
        b.append(f'<circle class="e" cx="{x}" cy="{y}" r="{1.1 + (i % 4) * .55:.2f}" fill="{colours[i % 3]}" '
                 f'style="--x:{(i * 37) % 90 - 30}px;animation-delay:{-i * .61:.2f}s;animation-duration:{4 + i % 4}s"/>')
    # The strand is 286x460; shown at 186x300.
    b.append(f'<g class="fl" style="transform-origin:170px 170px"><image x="77" y="20" width="186" height="300" href="data:image/png;base64,{logo}"/></g>')
    b.append('<text x="336" y="152" class="s" font-size="84" font-weight="750" letter-spacing="-2.5" fill="url(#word)">Helix</text>'
             '<text x="340" y="190" class="s" font-size="21" font-weight="550" fill="#ffe9e1">A console-style home for your iOS games.</text>'
             '<text x="340" y="217" class="s" font-size="14.5" fill="#e3a9b4">For iPhone and iPad, built on LiveContainer. No accounts, no tracking.</text>')
    x = 340
    for t, w in (("iOS &amp; iPadOS 27", 128), ("Built-in JIT", 104), ("Play Together", 114), ("Open source", 102)):
        b.append(f'<rect x="{x}" y="242" width="{w}" height="30" rx="15" fill="#fff" fill-opacity=".08" stroke="#ff9a8a" stroke-opacity=".4"/>'
                 f'<text x="{x + w / 2}" y="262" text-anchor="middle" class="s" font-size="13" font-weight="600" fill="#ffe9e1">{t}</text>')
        x += w + 9
    b.append('</g><rect x=".5" y=".5" width="899" height="339" rx="21.5" fill="none" stroke="#ff9a8a" stroke-opacity=".22"/>')
    svg("hero.svg", 900, 340, "Helix: a console-style home for your iOS games, with its DNA strand logo floating in a warm glow",
        css, defs, "\n".join(b))


THEMES = {
    "dark": dict(bg0="#0e0a10", bg1="#22141c", line="#ffffff", lo=".10", ink="#f7f3f5", dim="#b3a6ad", card="#ffffff", co=".045",
                 key="#ffffff", ko=".13", screen="#07050a", so=".22", ok="#34d399"),
    "light": dict(bg0="#fffaf7", bg1="#fbeef3", line="#3a1a2a", lo=".13", ink="#1c1218", dim="#6b5a63", card="#ffffff", co=".85",
                  key="#3a1a2a", ko=".10", screen="#ffffff", so=".30", ok="#059669"),
}


# ---------------------------------------------------------------- what Helix does
def cards(theme, c):
    css = """
.ca{animation:ca 5s cubic-bezier(.5,0,.3,1) infinite}
.cl{animation:cl 5s linear infinite;opacity:0}
.ck{animation:ck 5s ease-out infinite;opacity:0;transform-box:fill-box;transform-origin:center}
.po{animation:po 1.6s linear infinite;opacity:0}
.pb{animation:pb 1.6s linear infinite;opacity:0}
.mi{animation:mi 6s linear infinite;opacity:0}
.ta{animation:ta 5s ease-out infinite;opacity:0;transform-box:fill-box;transform-origin:center}
.pp{animation:pp 5s linear infinite;transform-box:fill-box;transform-origin:center}
.jt{animation:jt 5s cubic-bezier(.3,1.5,.5,1) infinite;opacity:0}
.bo{animation:bo 5s linear infinite}
.fo{animation:fo 6s cubic-bezier(.4,0,.2,1) infinite}
.dr{animation:dr 6s linear infinite;opacity:0}
.wn{animation:wn 7s cubic-bezier(.4,0,.2,1) infinite;transform-box:fill-box;transform-origin:50% 100%}
.dk{animation:dk 7s linear infinite;opacity:0}
.sv{animation:sv 7s linear infinite;opacity:0}
.rw{animation:rw 7s ease-in-out infinite;transform-origin:212px 70px}
.hl{animation:hl 7s linear infinite;opacity:0}
@keyframes ca{0%,8%{transform:translateY(0);opacity:0}16%{opacity:1}42%,88%{transform:translateY(34px);opacity:1}96%,100%{transform:translateY(34px);opacity:0}}
@keyframes cl{0%,42%{opacity:0}46%,88%{opacity:1}96%,100%{opacity:0}}
@keyframes ck{0%,41%{opacity:0;transform:scale(.4)}43%{opacity:.9}60%,100%{opacity:0;transform:scale(1.5)}}
@keyframes po{0%{opacity:0;transform:translateX(0)}15%,80%{opacity:1}100%{opacity:0;transform:translateX(48px)}}
@keyframes pb{0%{opacity:0;transform:translateX(0)}15%,80%{opacity:1}100%{opacity:0;transform:translateX(-48px)}}
@keyframes mi{0%,10%{opacity:0}22%,90%{opacity:1}100%{opacity:0}}
@keyframes ta{0%,24%{opacity:0;transform:scale(.3)}27%{opacity:.8}40%,100%{opacity:0;transform:scale(1.6)}}
@keyframes pp{0%,25%{transform:scale(1)}28%{transform:scale(.92)}32%,100%{transform:scale(1)}}
@keyframes jt{0%,40%{opacity:0;transform:translateY(-14px)}48%,90%{opacity:1;transform:translateY(0)}97%,100%{opacity:0;transform:translateY(-14px)}}
@keyframes bo{0%,48%,90%,100%{fill-opacity:.35}58%,70%{fill-opacity:1}}
@keyframes fo{0%,14%{transform:translateX(0)}22%,38%{transform:translateX(52px)}46%,62%{transform:translateX(104px)}70%,86%{transform:translateX(156px)}94%,100%{transform:translateX(0)}}
@keyframes dr{0%,13%{opacity:0}15%,21%{opacity:1}23%,37%{opacity:0}39%,45%{opacity:1}47%,61%{opacity:0}63%,69%{opacity:1}71%,100%{opacity:0}}
@keyframes wn{0%,25%{transform:translate(0,0) scale(1);opacity:1}40%,70%{transform:translate(44px,12px) scale(.12);opacity:0}85%,100%{transform:translate(0,0) scale(1);opacity:1}}
@keyframes dk{0%,36%{opacity:0}42%,72%{opacity:1}80%,100%{opacity:0}}
@keyframes sv{0%{opacity:0;transform:translateY(-8px)}8%,92%{opacity:1;transform:translateY(0)}100%{opacity:0}}
@keyframes rw{0%,50%{transform:rotate(0)}64%,100%{transform:rotate(-360deg)}}
@keyframes hl{0%,62%{opacity:0}68%,92%{opacity:1}100%{opacity:0}}"""
    scr = f'fill="{c["screen"]}" stroke="{c["line"]}" stroke-opacity="{c["so"]}"'
    soft = f'fill="{c["key"]}" fill-opacity="{c["ko"]}"'
    defs = (f'<linearGradient id="bg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{c["bg0"]}"/><stop offset="1" stop-color="{c["bg1"]}"/></linearGradient>\n'
            f'{GRAD}\n'
            '<linearGradient id="hv" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffb35a"/><stop offset=".5" stop-color="#ff6f91"/><stop offset="1" stop-color="#a77bff"/></linearGradient>\n'
            '<clipPath id="lib"><rect x="36" y="16" width="200" height="104" rx="10"/></clipPath>')

    # A cartridge drops into the slot, and the light comes on.
    cart = (f'<g class="ca"><rect x="108" y="10" width="56" height="70" rx="7" fill="url(#hv)"/>'
            f'<rect x="116" y="18" width="40" height="30" rx="4" fill="#fff" fill-opacity=".85"/>'
            f'<rect x="116" y="54" width="28" height="5" rx="2.5" fill="#fff" fill-opacity=".6"/>'
            + "".join(f'<rect x="{117 + i * 7}" y="70" width="4" height="7" rx="1" fill="#fff" fill-opacity=".5"/>' for i in range(6)) + '</g>'
            f'<rect x="56" y="92" width="160" height="44" rx="12" fill="{c["bg0"]}"/><rect x="56" y="92" width="160" height="44" rx="12" {scr} stroke-width="1.5"/>'
            f'<rect x="102" y="88" width="68" height="8" rx="4" fill="{c["screen"]}" stroke="{c["line"]}" stroke-opacity="{c["so"]}"/>'
            f'<circle cx="194" cy="114" r="5" {soft}/><circle class="cl" cx="194" cy="114" r="5" fill="{c["ok"]}"/>'
            f'<rect class="ck" x="92" y="80" width="88" height="24" rx="12" fill="none" stroke="#ff6f91" stroke-width="2"/>'
            f'<rect x="72" y="108" width="24" height="12" rx="3" {soft}/>')

    # The host's game streams out; the guests' controllers come back.
    play = (f'<rect x="22" y="30" width="100" height="70" rx="9" fill="url(#hx)"/><rect x="32" y="40" width="44" height="30" rx="4" fill="#fff" fill-opacity=".85"/>'
            f'<rect x="82" y="52" width="30" height="36" rx="4" fill="#fff" fill-opacity=".45"/><rect x="22" y="30" width="100" height="70" rx="9" fill="none" stroke="{c["line"]}" stroke-opacity="{c["so"]}" stroke-width="1.5"/>'
            f'<text x="72" y="122" text-anchor="middle" class="s" font-size="11" fill="{c["dim"]}">Host</text>'
            f'<text x="216" y="132" text-anchor="middle" class="s" font-size="11" fill="{c["dim"]}">Friends</text>')
    for row, y in enumerate((22, 76)):
        play += (f'<rect x="180" y="{y}" width="72" height="40" rx="7" {scr} stroke-width="1.5"/>'
                 f'<g class="mi" style="animation-delay:{-row * .4}s"><rect x="181" y="{y + 1}" width="70" height="38" rx="6" fill="url(#hx)"/>'
                 f'<rect x="187" y="{y + 7}" width="30" height="16" rx="3" fill="#fff" fill-opacity=".85"/><rect x="221" y="{y + 15}" width="22" height="18" rx="3" fill="#fff" fill-opacity=".45"/></g>'
                 f'<path d="M126 {y + 16}H176" stroke="{c["line"]}" stroke-opacity="{c["lo"]}" stroke-dasharray="3 4"/>'
                 f'<path d="M126 {y + 26}H176" stroke="{c["line"]}" stroke-opacity="{c["lo"]}" stroke-dasharray="3 4"/>')
        for n in range(3):
            play += f'<rect class="po" x="126" y="{y + 13}" width="10" height="6" rx="3" fill="url(#hx)" style="animation-delay:{-n * .53 - row * .25:.2f}s"/>'
        play += f'<circle class="pb" cx="172" cy="{y + 26}" r="3" fill="{c["ok"]}" style="animation-delay:{-row * .8:.2f}s"/>'

    # Tap Play with JIT on, and the bubble says it's attached.
    jit = (f'<rect x="76" y="14" width="120" height="112" rx="14" {scr} stroke-width="1.5"/>'
           f'<rect x="88" y="26" width="96" height="44" rx="7" fill="url(#hx)" fill-opacity=".9"/>'
           f'<rect x="88" y="76" width="60" height="6" rx="3" {soft}/><rect x="88" y="87" width="40" height="5" rx="2.5" {soft}/>'
           f'<g class="pp"><rect x="88" y="100" width="64" height="18" rx="9" fill="{c["ink"]}"/>'
           f'<path d="M107 104.5v9l7-4.5z" fill="{c["bg0"]}"/><text x="126" y="113" class="s" font-size="10" font-weight="650" fill="{c["bg0"]}">Play</text></g>'
           f'<circle class="ta" cx="120" cy="109" r="16" fill="#ff6f91" fill-opacity=".35"/>'
           f'<g class="jt"><rect x="150" y="6" width="78" height="26" rx="13" fill="{c["bg0"]}"/>'
           f'<rect x="150" y="6" width="78" height="26" rx="13" {soft} stroke="{c["line"]}" stroke-opacity="{c["so"]}"/>'
           f'<circle cx="166" cy="19" r="8" fill="url(#hx)"/><path class="bo" d="M167.5 12.5l-5 7.5h4l-1.5 6 5-7.5h-4z" fill="#fff"/>'
           f'<text x="180" y="23" class="s" font-size="11.5" font-weight="650" fill="{c["ink"]}">JIT on</text></g>')

    # The focus moves along the row as the d-pad is pressed.
    pad = ""
    for i in range(4):
        pad += (f'<rect x="{44 + i * 52}" y="18" width="40" height="50" rx="6" fill="url(#hv)" fill-opacity="{.95 - i * .15:.2f}"/>'
                f'<rect x="{50 + i * 52}" y="24" width="28" height="22" rx="3" fill="#fff" fill-opacity=".75"/>')
    pad += f'<g class="fo"><rect x="40" y="14" width="48" height="58" rx="9" fill="none" stroke="{c["ink"]}" stroke-width="2.5"/></g>'
    pad += '<g transform="translate(-26 0)">'
    pad += (f'<path d="M96 88h80c22 0 30 40 18 46c-10 5-20-6-30-14h-56c-10 8-20 19-30 14c-12-6-4-46 18-46z" {soft} stroke="{c["line"]}" stroke-opacity="{c["so"]}"/>'
            f'<rect x="96" y="96" width="8" height="24" rx="2" fill="{c["dim"]}" fill-opacity=".7"/><rect x="88" y="104" width="24" height="8" rx="2" fill="{c["dim"]}" fill-opacity=".7"/>'
            f'<rect class="dr" x="104" y="104" width="8" height="8" rx="2" fill="url(#hx)"/>')
    for (x, y) in ((176, 98), (186, 108), (166, 108), (176, 118)):
        pad += f'<circle cx="{x}" cy="{y}" r="4" fill="{c["dim"]}" fill-opacity=".7"/>'
    pad += '</g>'
    # ...and the same with a keyboard's arrow keys.
    for (x, y, lit) in ((216, 96, 0), (198, 114, 0), (216, 114, 0), (234, 114, 1)):
        pad += f'<rect x="{x}" y="{y}" width="16" height="15" rx="3.5" {soft} stroke="{c["line"]}" stroke-opacity="{c["so"]}"/>'
        if lit:
            pad += f'<rect class="dr" x="{x}" y="{y}" width="16" height="15" rx="3.5" fill="url(#hx)"/>'
    pad += f'<path d="M239.5 118l4 3.5-4 3.5" fill="none" stroke="{c["ink"]}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>'

    # A game window shrinks to the dock and comes back.
    win = (f'<rect x="36" y="16" width="200" height="104" rx="10" {scr}/><g clip-path="url(#lib)">'
           + "".join(f'<rect x="{48 + i * 30}" y="28" width="22" height="28" rx="4" fill="url(#hv)" fill-opacity=".3"/>' for i in range(6))
           + f'<rect x="96" y="104" width="80" height="12" rx="6" {soft}/>'
           f'<rect class="dk" x="136" y="106" width="12" height="8" rx="2" fill="url(#hx)"/></g>'
           f'<g class="wn"><rect x="56" y="44" width="84" height="54" rx="7" fill="url(#hx)"/><rect x="56" y="44" width="84" height="10" rx="5" fill="{c["bg0"]}" fill-opacity=".35"/>'
           f'<rect x="64" y="60" width="36" height="22" rx="3" fill="#fff" fill-opacity=".8"/></g>'
           f'<rect x="150" y="36" width="72" height="48" rx="7" fill="url(#hv)" fill-opacity=".85"/><rect x="150" y="36" width="72" height="9" rx="4.5" fill="{c["bg0"]}" fill-opacity=".35"/>'
           f'<rect x="158" y="52" width="30" height="18" rx="3" fill="#fff" fill-opacity=".7"/>')

    # Copies stack up before each play; roll back to an earlier one.
    save = ""
    for i, (y, t) in enumerate(((22, "Today 21:40"), (52, "Today 18:05"), (82, "Before update"))):
        save += (f'<g class="sv" style="animation-delay:{i * .35:.2f}s"><rect x="30" y="{y}" width="150" height="24" rx="7" {soft} stroke="{c["line"]}" stroke-opacity="{c["so"]}"/>'
                 f'<rect x="38" y="{y + 6}" width="12" height="12" rx="3" fill="url(#hx)"/>'
                 f'<text x="58" y="{y + 16}" class="s" font-size="11" font-weight="600" fill="{c["ink"]}">{t}</text></g>')
    save += (f'<rect class="hl" x="30" y="52" width="150" height="24" rx="7" fill="none" stroke="#ff6f91" stroke-width="2"/>'
             f'<g class="rw"><path d="M212 52A18 18 0 1 0 230 70" fill="none" stroke="url(#hx)" stroke-width="4" stroke-linecap="round"/>'
             f'<path d="M224 71l6-6 6 6" fill="none" stroke="#a77bff" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/></g>')

    items = [("Games as cartridges", "Every game is a cartridge tinted from", "its art; Play drops it into the slot", cart),
             ("Play Together", "Friends join nearby or over Tailscale;", "in stream mode they don't need the game", play),
             ("Built-in JIT", "Tap Play with JIT on and Helix attaches", "the debugger itself, no other app", jit),
             ("Controller and keyboard", "Every screen, card and sheet works", "with a controller or Magic Keyboard", pad),
             ("Helix windows", "Games in floating windows, several at", "once, with a dock you can move", win),
             ("Saves kept safe", "A copy of a game's saves before it", "starts and before every update", save)]
    b = ['<rect width="900" height="494" rx="20" fill="url(#bg)"/>'
         f'<rect x=".5" y=".5" width="899" height="493" rx="19.5" fill="none" stroke="{c["line"]}" stroke-opacity="{c["lo"]}"/>']
    for i, (t, l1, l2, art) in enumerate(items):
        x, y = 24 + (i % 3) * 290, 24 + (i // 3) * 229
        b.append(f'<g transform="translate({x} {y})"><rect width="272" height="217" rx="16" fill="{c["card"]}" fill-opacity="{c["co"]}" stroke="{c["line"]}" stroke-opacity="{c["lo"]}"/>{art}'
                 f'<text x="18" y="163" class="s" font-size="15.5" font-weight="650" fill="{c["ink"]}">{t}</text>'
                 f'<text x="18" y="182" class="s" font-size="12.5" fill="{c["dim"]}">{l1}</text><text x="18" y="198" class="s" font-size="12.5" fill="{c["dim"]}">{l2}</text></g>')
    svg(f"cards-{theme}.svg", 900, 494, "What Helix does: games as cartridges, Play Together, built-in JIT, controller and keyboard, Helix windows, saves kept safe",
        css, defs, "\n".join(b))


hero()
for theme, colours in THEMES.items():
    cards(theme, colours)
