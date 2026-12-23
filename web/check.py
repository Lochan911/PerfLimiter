#!/usr/bin/env python3
"""Checks a staged site without a browser. Usage: web/stage.sh && python3 web/check.py [build/site]"""
import hashlib, json, os, re, sys
from html.parser import HTMLParser

root = os.path.join(sys.argv[1] if len(sys.argv) > 1 else "build/site", "PerfLimiter")
bad = []
def need(ok, msg):
    if not ok: bad.append(msg)

class Page(HTMLParser):
    def __init__(s, name):
        super().__init__(); s.name, s.ids, s.refs, s.rows, s.table, s.cell, s.h, s.meta = name, [], [], {}, None, None, [], {}
        s.section, s.cell2, s.printed = None, None, {}
        s.feed(open(os.path.join(root, name), encoding="utf-8").read())
    def handle_starttag(s, tag, attrs):
        a = dict(attrs)
        if "id" in a: s.ids.append(a["id"])
        for k in ("href", "src", "poster", "data-zoom"):
            if a.get(k): s.refs.append(a[k])
        s.refs += [x.split()[0] for x in a.get("srcset", "").split(",") if x.strip()]
        for k in ("data-v", "data-was"):
            if k in a: s.cell2 = (s.section, k, a[k]); s.printed[s.cell2] = ""
        if tag == "section": s.section = a.get("id")
        if tag == "img": need("alt" in a, f"{s.name}: image without alt {a.get('src')}"); need("width" in a or a.get("src", "").startswith("data:"), f"{s.name}: image without size {a.get('src')}")
        if tag == "meta": s.meta[a.get("name") or a.get("property")] = a.get("content")
        need("style" not in a and not any(k.startswith("on") for k in a), f"{s.name}: inline style or handler on <{tag}>")
        if re.fullmatch("h[1-6]", tag): s.h.append(int(tag[1]))
        if tag == "table": s.table = a.get("id"); s.rows[s.table] = []
        if tag == "tr" and s.table: s.rows[s.table].append([])
        if tag in ("td", "th") and s.table: s.cell = ""
    def handle_endtag(s, tag):
        if tag in ("strong", "small"): s.cell2 = None
        if tag == "table": s.table = None
        if tag in ("td", "th") and s.cell is not None: s.rows[s.table][-1].append(s.cell.strip()); s.cell = None
    def handle_data(s, d):
        if s.cell is not None: s.cell += d
        if s.cell2: s.printed[s.cell2] += d

pages = {n: Page(n) for n in ("index.html", "guide.html", "404.html")}
for n, p in pages.items():
    dup = {i for i in p.ids if p.ids.count(i) > 1}
    need(not dup, f"{n}: duplicate ids {dup}")
    need(p.h.count(1) == 1 and all(b - a <= 1 for a, b in zip(p.h, p.h[1:])), f"{n}: heading order {p.h}")
    for r in p.refs:
        if r.startswith(("https://", "data:")): continue
        need(not r.startswith("http:"), f"{n}: insecure {r}")
        path, _, frag = r.partition("#")
        if path.startswith("/"):
            need(path.startswith("/PerfLimiter/"), f"{n}: outside the project path {r}"); path = path[len("/PerfLimiter/"):]
        path = re.sub(r"^\./", "", path.split("?")[0]) or ("index.html" if r.startswith(("./", "/")) else n)
        need(os.path.isfile(os.path.join(root, path)), f"{n}: missing file {r}")
        if frag and path in pages: need(frag in pages[path].ids, f"{n}: missing target {r}")

# Addresses people already use.
for i in "apps demo measurements controls monitoring compatibility install security faq releases support tip-start donate no-crypto film overclock".split():
    need(i in pages["index.html"].ids, f"index.html: old link #{i} is gone")
for i in "apps apps-units apps-protected install compatibility overclock controls gpu-control cpu-control fan-control ai-memory core-20 restore monitoring demo measurements bench-table llm-table security faq releases support".split():
    need(i in pages["guide.html"].ids, f"guide.html: old link #{i} is gone")

# The Overclock film: a wide and a tall version, each with its captions and poster, on both pages. The first film keeps its address.
def size(path):  # width and height of the picture track of an mp4, or of a WebP
    b = open(path, "rb").read()
    if path.endswith(".webp"):
        if b[12:16] == b"VP8X": return int.from_bytes(b[24:27], "little") + 1, int.from_bytes(b[27:30], "little") + 1
        if b[12:16] == b"VP8L": n = int.from_bytes(b[21:25], "little"); return (n & 0x3FFF) + 1, (n >> 14 & 0x3FFF) + 1
        return int.from_bytes(b[26:28], "little") & 0x3FFF, int.from_bytes(b[28:30], "little") & 0x3FFF
    return max(((int.from_bytes(b[m.end() + n:m.end() + n + 4], "big") >> 16, int.from_bytes(b[m.end() + n + 4:m.end() + n + 8], "big") >> 16) for m in re.finditer(b"tkhd", b) for n in [88 if b[m.end()] else 76]), default=(0, 0))
need(os.path.isfile(os.path.join(root, "assets/overclock.mp4")), "the first Overclock film is gone")
for shape, want in (("16x9", (1920, 1080)), ("9x16", (1080, 1920))):
    for end in (".mp4", "-poster.webp", ".vtt"):
        name = f"assets/overclock-mac-{shape}{end}"; path = os.path.join(root, name)
        if not os.path.isfile(path): need(False, f"film: {name} is missing"); continue
        if end == ".vtt": need(open(path, encoding="utf-8").read().startswith("WEBVTT"), f"film: {name} has no captions")
        else: fit = want if end == ".mp4" else (want[0] * 2 // 3, want[1] * 2 // 3); need(size(path) == fit, f"film: {name} is {size(path)}, not {fit}")
        for n in ("index.html", "guide.html"): need(end == ".vtt" or "./" + name in open(os.path.join(root, n), encoding="utf-8").read(), f"{n}: doesn't use {name}")

# App budgets came with 2.4.0: both places that explain them say from which version on, because older downloads don't have them.
for n in ("index.html", "guide.html"):
    part = open(os.path.join(root, n), encoding="utf-8").read().split('<section', 1)[1]
    part = next(x for x in part.split("<section") if re.match(r'[^>]*id="apps"', x))
    need("New in version 2.4.0" in part and "future release" not in part, f"{n}: #apps must say since which version")

# Every printed result must match data/benchmarks.json.
d = json.load(open(os.path.join(root, "data/benchmarks.json")))
f = lambda v, k=0: f"{v:,.{k}f}"
nm = lambda l: "Off" if l == 100 else f"{l}%"
gpu = {r["level"]: r for r in d["gpu"]}; cpu = {r["level"]: r for r in d["cpu"]}; llm = {r["level"]: r for r in d["llm"]["results"]}
order = lambda t: sorted(t, reverse=True)
index, guide = pages["index.html"].rows, pages["guide.html"].rows
want = {
    "gpu-table": [[nm(l), f(gpu[l]["power_w"], 1) + " W", f(gpu[l]["gflops"]) + " GFLOP/s", f"{round(100 * gpu[l]['gflops'] / gpu[100]['gflops'])}%"] for l in order(gpu)],
    "cpu-table": [[nm(l), f(cpu[l]["cpu_w"], 1) + " W", f(cpu[l]["mops"]) + " Mops/s", f"{round(100 * cpu[l]['mops'] / cpu[100]['mops'])}%"] for l in order(cpu)],
}
for t, rows in want.items(): need(index[t][1:] == rows, f"{t}: page {index[t][1:]} data {rows}")
for l, row in zip(order(llm), index["llm-table"][1:]):
    r = llm[l]; cells = " | ".join(row)
    for v in (nm(l), f(r["decode_tok_s"], 1), f(r["prefill_tok_s"]), f(r["chip_w"], 1)): need(v in cells, f"llm-table: {v} not in {cells}")
need(len(index["llm-table"]) == len(llm) + 1, "llm-table: row count")
need(guide["bench-table"][1:] == [[nm(l), f(gpu[l]["power_w"], 1) + " W", f(gpu[l]["gflops"]) + " GFLOP/s", f(cpu[l]["cpu_w"], 1) + " W", f(cpu[l]["busy_pct"], 1) + "%", f(cpu[l]["mops"]) + " Mops/s"] for l in order(gpu)], "guide bench-table differs from the data")

# The figures printed in the tour are the featured rows of the same data, with the limits-off value beside them.
seen = 0
for (section, kind, key), text in pages["index.html"].printed.items():
    rows, level = {"gpu": (gpu, 50), "cpu": (cpu, 50), "local-ai": (llm, 30)}[section]
    v = rows[100 if kind == "data-was" else level][key]; seen += 1
    need(f"{v:,}" in text or f(v) == text.strip("Of: ") or f(v, 1) in text, f"tour {section} {key}: page {text!r} data {v}")
need(seen == 16, f"tour: {seen} printed figures instead of 16")

# Donation files: fingerprints match, and no address is typed into the site.
ws = json.load(open(os.path.join(root, "donate/wallets.json")))["wallets"]
for w in ws: need(hashlib.sha256(open(os.path.join(root, "donate", w["qr"]), "rb").read()).hexdigest() == w["sha256"], f"{w['id']}: QR fingerprint")
total = 0
for dp, _, fs in os.walk(root):
    for n in fs:
        path = os.path.join(dp, n); total += os.path.getsize(path); rel = os.path.relpath(path, root)
        need(b"PLACEHOLDER" not in open(path, "rb").read(), f"placeholder: {rel}")
        need(not n.startswith(".") and not n.endswith((".swift", ".patch", ".sh", ".py", ".md", ".mjs")), f"should not be published: {rel}")
        if rel.startswith("donate") or not n.endswith((".html", ".js", ".css", ".json", ".xml", ".txt", ".svg", ".vtt")): continue
        text = open(path, encoding="utf-8").read()
        for w in ws: need(w["address"] not in text, f"{rel}: wallet address typed into the site")
        need("/Users/" not in text, f"{rel}: local path")
s = pages["index.html"].meta.get("perflimiter:support-url", "")
need(s == "" or s.startswith("https://"), "support URL must be empty or https")
print("\n".join(bad) if bad else f"OK: links, anchors, results, QR fingerprints ({len(ws)}) and published files. Total {total / 1e6:.1f} MB")
sys.exit(bool(bad))
