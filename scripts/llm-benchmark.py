#!/usr/bin/env python3
"""llm-benchmark.py — local LLM speed and energy at different PerfLimiter GPU levels.

Sends the same prompt to a local OpenAI-compatible server (oMLX, LM Studio, llama.cpp server,
Ollama's /v1 endpoint…) at each GPU level and records, per run:
  prompt processing time (time to first token), decode speed (tokens/s), GPU and chip power,
  SoC temperature, and tokens per joule of chip energy.
Power comes from `plctl watch --helper` running alongside the request. Limits are switched off
at the end, also on error or Ctrl-C.

Usage:
  scripts/llm-benchmark.py --url http://127.0.0.1:8000/v1 --model MODEL_ID [--levels default,80,50,30] [--runs 2]
Output: JSON lines on stdout and in build/bench/llm.jsonl.
"""
import argparse, json, os, subprocess, sys, threading, time, urllib.request, uuid

CTL = os.environ.get("CTL", "/usr/local/bin/plctl")
PROMPT = ("Write a detailed, well-structured essay of about 1,500 words on how a laptop's power limits "
          "affect sustained performance, temperature, fan noise and battery life. Use plain language.")
FILLER = ("Apple Silicon Macs share one pool of memory between the CPU, GPU and Neural Engine. The firmware "
          "balances power between them and raises or lowers clocks to stay within thermal and power budgets. ")


def plctl(*args):
    subprocess.run([CTL, *args], check=True, stdout=subprocess.DEVNULL)


class Watch:
    """Runs `plctl watch` for as long as the request runs and keeps one sample per second."""
    def __init__(self):
        self.rows = []
        self.p = subprocess.Popen([CTL, "watch", "600", "--helper"], stdout=subprocess.PIPE, text=True)
        self.t = threading.Thread(target=self._read, daemon=True)
        self.t.start()

    def _read(self):
        for line in self.p.stdout:
            f = line.split()
            if len(f) >= 13 and f[0].endswith("s"):
                try:
                    self.rows.append(dict(gpu_w=float(f[5]), soc_c=float(f[10]), chip_w=float(f[11]), mac_w=float(f[12])))
                except ValueError:
                    pass

    def stop(self):
        self.p.terminate()
        self.p.wait()
        return self.rows


def stream(url, model, max_tokens, prompt=PROMPT):
    # A unique first line defeats prompt caching, so every run really processes its prompt.
    prompt = f"Request {uuid.uuid4()}.\n" + prompt
    body = json.dumps({
        "model": model, "stream": True, "temperature": 0, "max_tokens": max_tokens,
        "stream_options": {"include_usage": True},
        "messages": [{"role": "user", "content": prompt}],
    }).encode()
    req = urllib.request.Request(url.rstrip("/") + "/chat/completions", data=body,
                                 headers={"Content-Type": "application/json"})
    t0 = time.time(); first = None; chunks = 0; usage = None
    with urllib.request.urlopen(req, timeout=600) as r:
        for raw in r:
            line = raw.decode("utf-8", "ignore").strip()
            if not line.startswith("data:"):
                continue
            data = line[5:].strip()
            if data == "[DONE]":
                break
            try:
                obj = json.loads(data)
            except json.JSONDecodeError:
                continue
            if obj.get("usage"):
                usage = obj["usage"]
            for ch in obj.get("choices", []):
                delta = ch.get("delta", {})
                if delta.get("content") or delta.get("reasoning_content") or delta.get("reasoning"):
                    if first is None:
                        first = time.time()
                    chunks += 1
    end = time.time()
    tokens = (usage or {}).get("completion_tokens") or chunks
    prompt_tokens = (usage or {}).get("prompt_tokens")
    decode_s = max(end - (first or end), 1e-6)
    ttft = (first or end) - t0
    return dict(ttft_s=round(ttft, 3), prefill_tok_per_s=round(prompt_tokens / ttft, 1) if prompt_tokens and ttft > 0 else None, decode_s=round(decode_s, 2), tokens=tokens,
                prompt_tokens=prompt_tokens, tok_per_s=round(tokens / decode_s, 2), total_s=round(end - t0, 2))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", required=True)
    ap.add_argument("--model", required=True)
    ap.add_argument("--levels", default="default,80,50,30")
    ap.add_argument("--runs", type=int, default=2)
    ap.add_argument("--max-tokens", type=int, default=1500)
    ap.add_argument("--long-prompt", type=int, default=120, help="filler repetitions for the prefill test (0 = skip)")
    ap.add_argument("--cool", type=int, default=15)
    a = ap.parse_args()
    os.makedirs("build/bench", exist_ok=True)
    log = open("build/bench/llm.jsonl", "w")
    try:
        bad = [l for l in a.levels.split(",") if l != "default" and (not l.isdigit() or int(l) % 10 or int(l) > 100)]
        if bad:
            sys.exit(f"Levels must be 0-100 in 10 % steps (the app rounds anything else): {', '.join(bad)}")
        print("warm-up…", file=sys.stderr)
        plctl("off")
        stream(a.url, a.model, 32)
        for run in range(1, a.runs + 1):
            for level in a.levels.split(","):
                if level == "default":
                    plctl("off")
                else:
                    plctl("set", "--unlink", "--cpu", "100", "--gpu", level)
                time.sleep(2)
                pre = {}
                if a.long_prompt:
                    long = FILLER * a.long_prompt + "\n\nSummarise the text above in one sentence."
                    r = stream(a.url, a.model, 16, long)
                    pre = dict(long_prompt_tokens=r["prompt_tokens"], long_ttft_s=r["ttft_s"], long_prefill_tok_per_s=r["prefill_tok_per_s"])
                    time.sleep(3)
                w = Watch()
                try:
                    res = stream(a.url, a.model, a.max_tokens)
                finally:
                    samples = w.stop()
                res.update(pre)
                n = len(samples) or 1
                avg = {k: round(sum(s[k] for s in samples) / n, 2) for k in ("gpu_w", "soc_c", "chip_w", "mac_w")} if samples else {}
                row = dict(kind="llm", level=level, run=run, model=a.model, **res, **avg)
                if avg.get("chip_w"):
                    row["tok_per_joule_chip"] = round(res["tok_per_s"] / avg["chip_w"], 3)
                print(json.dumps(row)); log.write(json.dumps(row) + "\n"); log.flush()
                plctl("off")
                time.sleep(a.cool)
    finally:
        plctl("off")


if __name__ == "__main__":
    main()
