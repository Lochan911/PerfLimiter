"""What web/release.py must refuse. No network. Usage: python3 web/release.test.py"""
import copy, importlib.util, os, sys
s = importlib.util.spec_from_file_location("release", os.path.join(os.path.dirname(os.path.abspath(__file__)), "release.py")); r = importlib.util.module_from_spec(s); s.loader.exec_module(r)
C, D, Z = "a" * 40, "d" * 64, "e" * 64
def asset(n, size=10, tag="v9.8.7", repo=r.REPO): return {"name": n, "size": size, "browser_download_url": f"https://github.com/{repo}/releases/download/{tag}/{n}"}
B = "PerfLimiter-9.8.7"
good = dict(rel={"tag_name": "v9.8.7", "draft": False, "prerelease": False, "assets": [asset(B + ".dmg"), asset(B + ".zip"), asset(B + ".dmg.sha256")]}, commit=C,
            runs=[{"conclusion": "success", "head_sha": C}], sums={B + ".dmg": D}, digests={B + ".dmg": (10, D), B + ".zip": (10, Z)})
bad = []
def case(name, change, word):
    g = copy.deepcopy(good); change(g); out = r.judge(**g)
    ok = any(word in x for x in out) if word else out == []
    print(("ok    " if ok else "FAIL  ") + name); bad.extend([] if ok else [f"{name}: {out}"])
case("the tested release", lambda g: None, "")
case("a prerelease", lambda g: g["rel"].update(prerelease=True), "prerelease")
case("a draft", lambda g: g["rel"].update(draft=True), "draft")
case("a preview tag", lambda g: g["rel"].update(tag_name="v9.8.7-beta.1"), "stable")
case("a Windows tag", lambda g: g["rel"].update(tag_name="windows-0.1.0"), "stable")
case("a missing DMG", lambda g: g["rel"]["assets"].pop(0), "missing")
case("no checksum file", lambda g: (g["rel"]["assets"].pop(2), g.update(sums={})), "missing")
case("a stale checksum", lambda g: g.update(sums={B + ".dmg": Z}), "differs")
case("an empty checksum file", lambda g: g.update(sums={}), "no published checksum")
case("half a download", lambda g: g["digests"].update({B + ".dmg": (4, D)}), "bytes instead")
case("another repository", lambda g: g["rel"]["assets"].__setitem__(0, asset(B + ".dmg", repo="somebody/PerfLimiter")), "address")
case("a file of another version", lambda g: g["rel"]["assets"].__setitem__(0, asset(B + ".dmg", tag="v9.8.6")), "address")
case("tests of another commit", lambda g: g.update(runs=[{"conclusion": "success", "head_sha": "b" * 40}]), "no successful test run")
case("failed tests", lambda g: g.update(runs=[{"conclusion": "failure", "head_sha": C}]), "no successful test run")
case("a tag without a commit", lambda g: g.update(commit=None), "no commit")
print("\n".join(bad) or "all passed"); sys.exit(bool(bad))
