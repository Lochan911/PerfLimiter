#!/usr/bin/env python3
"""Is the release that the website offers really the tested one? Reads only, changes nothing.

Usage: python3 web/release.py            (needs `gh`; downloads the public files and forgets them)
The page itself asks GitHub for the newest stable release. This looks behind that answer: one stable
release, a tag that belongs to a tested commit, the expected files and no others, and checksums that
match the files people get. A checksum shows that a file is unchanged, not who made it."""
import hashlib, json, re, subprocess, sys, urllib.request
REPO = "OpenIteration/PerfLimiter"

def judge(rel, commit, runs, sums, digests):
    """Every reason not to offer this release. Pure, so that it can be tested."""
    bad = []; tag = rel.get("tag_name") or ""; v = tag[1:]
    if not re.fullmatch(r"v\d+\.\d+\.\d+", tag): return [f"tag {tag!r} is not a stable version"]
    if rel.get("draft") or rel.get("prerelease"): bad.append("draft or prerelease")
    if not re.fullmatch(r"[0-9a-f]{40}", commit or ""): bad.append("the tag belongs to no commit")
    if not any(r.get("conclusion") == "success" and r.get("head_sha") == commit for r in runs): bad.append(f"no successful test run for {commit}")
    base = f"PerfLimiter-{v}"; want = {base + ".dmg", base + ".zip"}
    names = {a["name"]: a for a in rel.get("assets", [])}
    for n in sorted(want | {base + ".dmg.sha256"}):
        if n not in names: bad.append(f"missing {n}")
        elif names[n]["browser_download_url"] != f"https://github.com/{REPO}/releases/download/{tag}/{n}": bad.append(f"{n}: unexpected address")
    for n in sorted(want & set(names)):
        size, digest = digests.get(n, (0, ""))
        if size != names[n]["size"]: bad.append(f"{n}: {size} bytes instead of {names[n]['size']}")
        if n in sums and sums[n] != digest: bad.append(f"{n}: checksum differs from the published one")
    if base + ".dmg" in names and base + ".dmg" not in sums: bad.append("no published checksum for the DMG")
    return bad

def api(path): return json.loads(subprocess.run(["gh", "api", f"repos/{REPO}/{path}"], check=True, capture_output=True, text=True, timeout=60).stdout)
def get(url):
    h, n, first = hashlib.sha256(), 0, b""
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "release-check"}), timeout=60) as r:
        while part := r.read(1 << 20): h.update(part); n += len(part); first = first or part[:4096]
    return n, h.hexdigest(), first

def main():
    rel = api("releases/latest"); tag = rel["tag_name"]
    commit = api(f"commits/{tag}")["sha"]; runs = api(f"actions/runs?head_sha={commit}&per_page=50")["workflow_runs"]
    sums, digests = {}, {}
    for a in rel["assets"]:
        if a["name"].endswith(".sha256"):
            for line in get(a["browser_download_url"])[2].decode().splitlines():
                m = re.fullmatch(r"([0-9a-f]{64})\s+\*?(?:.*/)?([^/]+)", line.strip())
                if m: sums[m[2]] = m[1]
        elif a["name"].endswith((".dmg", ".zip")): digests[a["name"]] = get(a["browser_download_url"])[:2]
    bad = judge(rel, commit, runs, sums, digests)
    print(f"{tag} · commit {commit} · published {rel['published_at']}")
    for n, (size, digest) in sorted(digests.items()): print(f"  {n}  {size} bytes  {digest}")
    print("\n".join("FAIL  " + b for b in bad) if bad else "The offered release is the tested one."); return 1 if bad else 0

if __name__ == "__main__": sys.exit(main())
