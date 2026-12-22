# PerfLimiter website

`site/` is published at <https://openiteration.github.io/PerfLimiter/>. Plain HTML, CSS and small JavaScript modules. Only the 3D scene has a build step, and its results are kept in `site/`. This folder holds the tools around it and is never published.

| Path | What it is |
| --- | --- |
| `site/index.html`, `assets/home.css`, `assets/js/` | Home page. `demo.js` is the measured example, `support.js` the tip box, `lib.js` shared helpers |
| `site/assets/tour.css`, `assets/js/{mode,tour,timeline}.js` | The tour. `mode.js` chooses 3D or the simple view before the first paint, `timeline.js` holds cameras and steps as plain numbers, `tour.js` connects them to the page |
| `web/scene/` | Source of the 3D instrument: `build.py` (Blender), `pack.mjs`, `src/world.js` (three.js), `shots.mjs` (still pictures) |
| `site/guide.html`, `assets/guide.css`, `assets/js/guide.js` | User guide |
| `site/data/benchmarks.json` | The measured results. The tables in both pages must match it; `check.py` compares them |
| `Resources/donate/wallets.json`, `qr/` | The only source of addresses. The site never contains one itself |
| `web/film/` | Source of the 24-second film, its poster and the social image |
| `site/assets/overclock.mp4` | The older 20-second Overclock film with music. Its source isn't in this repository |

## Preview and check

```sh
web/stage.sh                 # same steps as the Pages workflow, into build/site/PerfLimiter
python3 web/check.py         # links, old anchors, results, QR fingerprints, no typed address
node web/serve.mjs           # http://127.0.0.1:8942/PerfLimiter/
```

Browser tests need the tools once: `cd web && npm install && npx playwright install webkit`, plus Google Chrome.

```sh
node web/timeline.test.mjs   # cameras, steps and reversals, without a browser
node web/test.mjs            # Chrome and WebKit; ONLY=support runs one group, ONLY=tour the 3D tour
```

The `tour` group needs a computer with hardware graphics. Without it, the group says it was skipped.

The tests answer every GitHub and CoinGecko request with a fixture and never send money.
For Lighthouse, start the preview and run `web/node_modules/.bin/lighthouse http://127.0.0.1:8942/PerfLimiter/`. GitHub allows 60 anonymous API requests an hour per address. After that it answers 403, the page keeps its plain download links, and Lighthouse reports a console error.

## The instrument

One model made by a script, so every part can be rebuilt and reviewed as text. Units are centimetres, Z is up.

```sh
blender --background --factory-startup --python-exit-code 1 --python web/scene/build.py -- --out build/scene   # Blender 5.3.1
node web/scene/pack.mjs          # quantizes and gzips the model, bundles three.js; --code for the code alone
web/stage.sh
node web/scene/look.mjs build/look 1440x900 0 .137 .26 .428 .553 .757 .876 1   # contact sheet of the camera path
node web/scene/shots.mjs         # still pictures for the first paint, the simple view and failures
```

- A new camera or step belongs in `timeline.js`. Run `web/timeline.test.mjs`, then `shots.mjs`, so that pictures and scene stay the same.
- Labels change only at measured settings. `check.py` compares the printed figures with `benchmarks.json`.
- The page draws only while something moves. Fans and marks rest about three seconds after a change.
- Visitors get the simple view when they choose it, ask for reduced motion or less data, have a very small window, or lack hardware 3D. It has the same words and controls with the matching pictures. A model that can't load or a lost graphics context leads there too, at the same chapter.
- There is no analytics and no live hardware reading. The tour changes only the page.

## Film

```sh
node web/film/render.mjs --stills   # 16 checking frames in build/film (each run clears that folder)
node web/film/render.mjs            # perflimiter-demo.mp4 and demo-poster.jpg (needs ffmpeg with libx264)
node web/film/render.mjs --social   # social.png
```

`scene.html` draws one frame for any time `t` with the website's own 3D scene. To watch it, run `node web/serve.mjs . 8943` and open <http://127.0.0.1:8943/web/film/scene.html>. Captions are in `site/assets/perflimiter-demo.vtt` and the transcript is in `index.html`; change both with the scene.

It is an illustrated walkthrough, not a recording. The menu pictures are drawn by the app; the gauge, pointer, zoom and charts are added. The watt figures come from `benchmarks.json` and are shown as separate averages, never as a live reading.

### New app pictures

`snapshot-states.patch` adds the menu states to the app's own snapshot mode. Use it in a scratch copy, never in a release:

```sh
git worktree add --detach ../PerfLimiter-shots && cd ../PerfLimiter-shots
git apply web/film/snapshot-states.patch
swift build -c release
PERFLIMITER_SNAPSHOT_DIR=/tmp/shots .build/release/PerfLimiter
cd - && node web/film/crop.mjs /tmp/shots
```

Snapshot mode only draws. It can't send anything to the helper, so no limit is applied. Two things in these pictures are set for drawing: the "on" state, and the amber tint of its switch, which the snapshot leaves out.

## Card or PayPal tips

Off by default. To show the button, put one address in `<meta name="perflimiter:support-url" content="">` in `index.html`. Only these forms are accepted (list in `support.js`); anything else stays hidden:

- `https://github.com/sponsors/NAME`
- `https://ko-fi.com/NAME`
- `https://buymeacoffee.com/NAME`
- `https://www.paypal.com/donate?hosted_button_id=ID`
- `https://paypal.me/NAME`

Create the account first and open the address yourself to confirm that it's yours. The page tells visitors that this service handles the payment.

To pause a wallet, set `"disabled": true` in `wallets.json`. A changed QR picture needs a new `sha256` and a real scan before `qr_payload_verified` may be `true`.

## Publish and undo

Merging to `main` runs `.github/workflows/pages.yml`, which stages the site, checks the QR fingerprints and deploys. Download buttons follow the newest stable GitHub release by themselves. Only these names are accepted: `PerfLimiter-<version>.dmg`, `.zip` and their `.sha256` files.

To undo, revert the merge commit and push it to `main`. The previous site returns with the next Pages run; app releases aren't affected.

After publishing, open the home page, one download, `#donate`, `guide.html` and a missing address.

## Is it working?

The site has no analytics or cookies. Once a week, note three things:

1. **Traffic**: repository → Insights → Traffic, or `gh api repos/OpenIteration/PerfLimiter/traffic/views` and `.../traffic/popular/referrers`. GitHub keeps 14 days and counts the repository, not this website.
2. **Downloads**: write down each file's total and subtract last week's:
   `gh api repos/OpenIteration/PerfLimiter/releases --jq '.[] | .tag_name as $t | .assets[] | [$t, .name, .download_count] | @tsv'`
3. **Tips**: the week's total per coin from your own wallet, or the hosted service's total. Don't record who sent it.

These numbers can't show how many people use the app, whether a visitor became a downloader, or which page led to a tip. Download counts include repeats, bots and your own tests. With small numbers, one post can explain a whole week, so compare several weeks before changing the page.
