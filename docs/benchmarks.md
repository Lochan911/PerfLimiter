# PerfLimiter benchmarks

Measured on 2026-12-20. Every number below can be reproduced with the scripts in this repository.

**Hardware:** MacBook Pro, Apple M4 Max (12 performance + 4 efficiency CPU cores, 40-core GPU, 48 GB), on AC power.
**Software:** macOS 27.3, PerfLimiter 1.1.0. **Runs:** 2 per setting, mean shown.
"Limits off" means PerfLimiter's switch was off and macOS managed everything. Limits come in 10 % steps; at this
Mac's calibrated 70 W reference, GPU 80 % = 56 W, 50 % = 35 W, 30 % = 21 W and 10 % = 7 W.

> **Correction (2026-12-20):** the first version of this page labelled two settings "75 %" and "25 %". The app rounds
> to 10 % steps, so those runs actually used **80 %** and **30 %** (the caps shown, 56 W and 21 W, were always right).
> The measurements are unchanged; only the labels were fixed.

## GPU power limit: synthetic Metal load

`scripts/benchmark.sh gpu`: a Metal matrix multiply (`plbench gpu`). Each setting runs for 22 s. After 8 s of
settling, 10 s are averaged from the helper's telemetry (powermetrics GPU power, SMC chip and whole-Mac power,
SoC temperature) and from plbench's throughput.

| Setting | GPU power | Throughput | Kept | Energy efficiency | Whole Mac |
|---|---:|---:|---:|---:|---:|
| Limits off | 67.1 W | 2,382 GFLOP/s | 100 % | 35.5 GFLOP/J | 109 W |
| GPU 80 % (cap 56 W) | 53.2 W | 2,240 GFLOP/s | 94 % | 42.1 GFLOP/J (+19 %) | 89 W |
| GPU 50 % (cap 35 W) | 33.4 W | 1,883 GFLOP/s | 79 % | 56.4 GFLOP/J (+59 %) | 58 W |
| GPU 30 % (cap 21 W) | 20.1 W | 1,474 GFLOP/s | 62 % | 73.3 GFLOP/J (+107 %) | 36 W |

Run-to-run spread was under 1 W. A fixed job of 100,000 GFLOP takes 42 s with limits off and 53 s at 50 %, and uses
2.8 kJ vs 1.8 kJ of GPU energy.

## Local LLM: real inference

`scripts/llm-benchmark.py` against oMLX serving **Qwen4-35B-A3B, 4-bit MLX** (a mixture-of-experts model with about
3B active parameters). The prompts are the same at every level, temperature is 0, and a unique first line defeats
prompt caching. **Prompt processing** uses a ~4,500-token prompt (time to first token). **Generation** produces
1,500 tokens. Power is sampled every second during generation.

| Setting | Generation | Prompt processing | 1,500 tokens in | GPU power | Chip power | Tokens per joule (chip) |
|---|---:|---:|---:|---:|---:|---:|
| Limits off | 138.7 tok/s | 1,576 tok/s | 10.8 s | 33.0 W | 86.0 W | 1.61 |
| GPU 50 % (cap 35 W) | 136.7 tok/s | 1,391 tok/s | 11.0 s | 38.4 W | 81.7 W | 1.67 |
| GPU 30 % (cap 21 W) | 132.9 tok/s (−4 %) | 1,132 tok/s (−28 %) | 11.3 s | 22.8 W | 66.2 W (−23 %) | 2.01 (+25 %) |
| GPU 10 % (cap 7 W) | 82.4 tok/s (−41 %) | 556 tok/s (−65 %) | 18.2 s | 8.1 W | 32.1 W (−63 %) | 2.57 (+60 %) |

**Re-check (3 more runs, same day):** limits off 139.1 tok/s, 1,582 tok/s prompt, 87.8 W chip; GPU 30 % 133.2 tok/s,
1,123 tok/s prompt, 65.8 W chip. Across all 5 runs at GPU 30 %, generation was 130.7–135.6 tok/s (mean −4.2 %) and
chip power −23 to −25 %. Results will vary if something else is using the GPU at the same time.

Why the shape: generating tokens is limited mostly by memory bandwidth, so it barely slows until the GPU limit gets
low. Prompt processing is compute-bound and slows sooner. This model draws only about 33 W of GPU power by itself,
so at 50 % (35 W) the cap barely applies. In that run the 1-second average went slightly above the cap while the
firmware settled. Chip power also includes the CPU, memory and the rest of the SoC. This model streamed some weights
from the SSD.

## CPU limit: synthetic integer load

`scripts/benchmark.sh cpu`: 16 threads of integer work (`plbench cpu 16`).

| Setting | CPU busy | Throughput | CPU power | Whole Mac |
|---|---:|---:|---:|---:|
| Limits off | 93 % | 5,591 Mops/s | 31.2 W | 37 W |
| CPU 80 % | 77 % | 4,513 Mops/s | 24.7 W | 31 W |
| CPU 50 % | 48 % | 2,224 Mops/s | 7.6 W | 12 W |
| CPU 30 % | 24 % | 428 Mops/s | 0.3 W | 4 W |

The CPU limit is **approximate**. It is a CPU-time budget that pauses and resumes heavy apps in 100 ms slices.
At 50 % and below, macOS Low Power Mode is also switched on, which is why power drops much more than the busy
share. At 30 % and below the throttled work is also confined to the 4 efficiency cores (4 of 16 cores, which is why it reads about 24 % busy).

## Limitations

- One Mac, one macOS version. Other M-series chips will differ.
- Synthetic throughput is **not** game FPS. LLM results depend on the model, quantization and server.
- Lower power does **not** mean proportionally longer battery life. The display and other parts use power too.
- Room temperature and run order were not controlled, so temperatures are indicative only.
- Not measured here: macOS Low Power Mode on its own (it needs an administrator command outside PerfLimiter), games,
  video export and compilation.

## Reproduce

```bash
swift build -c release
scripts/benchmark.sh all                 # GPU and CPU, about 10 minutes, limits switched off afterwards
scripts/llm-benchmark.py --url http://127.0.0.1:8000/v1 --model <model-id> --levels default,50,30,10
```

Raw results are written to `build/bench/`. Please share yours with a
[Results from my Mac](https://github.com/OpenIteration/PerfLimiter/issues/new?template=mac_results.yml) issue.
