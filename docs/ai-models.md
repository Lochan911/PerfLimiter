# Running AI models: GPU memory

On Apple Silicon the CPU and the GPU share one memory. macOS lets the GPU use only a part of it, and a language model runs
at full speed only when it fits into that part completely. PerfLimiter lets you choose the size of that part.

## The control

**GPU memory** in the menu-bar window, and **Settings → AI models**:

- **Auto:** macOS decides. On the measured 48 GB Mac that is 37.4 GB.
- **Custom:** a size in GB. **Comfortable** leaves 8 GB (or 15 % where that is more) for macOS and apps. **Maximum** leaves
  4 GB (or 10 %). Above Comfortable the app warns, because other apps can run short once a model fills the memory.

It is its own control, like the fans: it works with or without the limits and Sustained performance. Auto, Quit and a crash of the app
give macOS's own value back. **Set my size again whenever PerfLimiter opens** is off until you switch it on; macOS itself
forgets the size at every restart.

From the command line: `plctl gpu-memory 40`, `plctl gpu-memory auto`, `plctl gpu-memory info`.

## What it is, and what it is not

- It is a **ceiling, not a reservation.** No memory is taken from other apps until a program really uses it.
- It does **not make memory faster.** Apple fixes the memory clock.
- A program reads the size **when it starts.** Quit and reopen Ollama, LM Studio, llama.cpp or your MLX server after a
  change. The page lists the AI apps it recognises and says which ones were started too early. It never quits them.
- It uses the undocumented kernel setting `iogpu.wired_limit_mb` (0 = macOS decides). A macOS update can remove it; the
  control is then not shown.
- A size **below** macOS's own is possible too. It leaves more for your other apps, and big models may then not load.

## Does my model fit?

The page estimates the memory a model needs: the weights, the memory of the conversation, and about 1 GB of working space. The
answer is a range, because a conversation differs a lot between models, and it says *Likely fits*, *Tight* or *Likely too big*.
If you know the model's own numbers (layers, key-value heads, width of a head), open **I know the numbers of my model**. You can
also choose a `.gguf` file or a model folder; it is only measured, never opened. The table shows the middle of the range.

| Model | 4-bit | 8-bit |
|---|---|---|
| 8 billion parameters | about 6.5 GB | about 10 GB |
| 32 billion | about 21 GB | about 35 GB |
| 70 billion | about 43 GB | about 73 GB |

(With a conversation of 8k tokens.)

## Quieter or cooler while a model runs

In our own measurement, a 35-billion mixture-of-experts model at 4 bit kept 96 % of its speed with the GPU limited to 30 %, while
the whole chip used 23 % less power: [benchmarks.md](benchmarks.md). Other models and Macs can behave differently.
