# PerfLimiter website

`site/` is published at <https://openiteration.github.io/PerfLimiter/>. Plain HTML, CSS and small JavaScript modules. Only the 3D scene has a build step, and its results are kept in `site/`. This folder holds the tools around it and is never published.

| Path | What it is |
| --- | --- |
| `site/index.html`, `assets/home.css`, `assets/js/` | Home page. `demo.js` is the measured example, `support.js` the tip box, `lib.js` shared helpers |
| `site/assets/tour.css`, `assets/js/{mode,tour,timeline}.js` | The tour. `mode.js` chooses 3D or the simple view before the first paint, `timeline.js` holds cameras, steps and the movement of every part as plain numbers, `tour.js` connects them to the page: chapters, the comparison, history and focus |
| `site/assets/apps.css`, `assets/js/apps.js` | The “Manage one app” example. Fixed sample numbers, no reading of the visitor’s Mac. Its units, limits and words follow `AppResources.swift` in the app |
| `web/scene/` | Source of the 3D instrument: `build.py` (Blender), `pack.mjs`, `src/world.js` (three.js), `shots.mjs` (still pictures), `cards.mjs` with `cards.py` (the pictures on the five chapter plates) |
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
node web/test.mjs            # Chrome and WebKit; ONLY=support or ONLY=apps runs one group, ONLY=tour the 3D tour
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
node web/scene/cards.mjs         # path-traced close-ups for the chapter plates, from the same model and cameras
```

- A new camera or step belongs in `timeline.js`. Run `web/timeline.test.mjs`, then `shots.mjs`, so that pictures and scene stay the same. `shots.mjs` stops if a picture's name doesn't match the setting at its place in the tour.
- `look.mjs` also takes words: `c2` is the chapter collection with plate 2 in front, `c2o.5` half open, `c2g.5` that plate half way to the lens, `s3g.5` a long jump, `x.62` the comparison with its line at .62.
- `build.py` prints `FIT` lines. They must say that every moving part is clear, in every position the tour uses.
- Silver always means limits off, amber the chosen setting. Labels change only at measured settings. `check.py` compares the printed figures with `benchmarks.json`.
- One canvas serves the tour, the chapter collection and the comparison. Before a plate comes to the lens, the chapter behind it is drawn once into a texture, and the plate shows exactly that picture. A test compares the last frame of the plate with the first frame of the chapter.
- The page draws only while something moves. Fans and marks rest about three seconds after a change.
- Visitors get the simple view when they choose it, ask for reduced motion or less data, have a small or low window, or lack hardware 3D. It has the same words and controls with the matching pictures. A model that can't load or a lost graphics context leads there too, at the same chapter.
- There is no analytics and no live hardware reading. The tour changes only the page.

## Film

```sh
node web/film/render.mjs             # perflimiter-demo.mp4 and demo-poster.jpg, about 20 minutes
node web/film/render.mjs --reuse     # the same, keeping Blender frames that exist (delete build/film35/frames after changing scene.py)
node web/film/render.mjs --animatic  # quick half-size version in build/film35
node web/film/render.mjs --stills    # 15 checking frames in build/film35/stills
node web/film/render.mjs --social    # social.png; draws the website's 3D model
```

The film lives in `web/film/the-35w-test/` and uses nothing from the tour. `scene.py` is its own Blender scene, `edit.html` draws the frame for any time `t`, `sound.py` computes the sound and `make.mjs` joins them. It needs Blender 5.3.1, FFmpeg with libx264, Python 3 and Chrome. A graphics chip only makes it faster. Strip lengths and figures come from `benchmarks.json`. After a change, also update `perflimiter-demo.vtt` and the transcript in `index.html`.

It is an illustrated walkthrough, not a recording. The menu pictures are drawn by the app; the pointer, zooms and the measuring table are added. The figures are shown as separate averages, never as a live reading.

### New app pictures

`snapshot-states.patch` adds the menu states to the app's own snapshot mode. Use it in a scratch copy, never in a release:

```sh
git worktree add --detach ../PerfLimiter-shots && cd ../PerfLimiter-shots
git apply web/film/snapshot-states.patch
swift build -c release
PERFLIMITER_SNAPSHOT_DIR=/tmp/shots .build/release/PerfLimiter
cd - && node web/film/crop.mjs /tmp/shots       # pictures on the page
web/film/the-35w-test/crop.sh /tmp/shots        # pictures in the film
```

The first lines of `crop.sh` name three small changes for the film's larger pictures. Snapshot mode only draws. It can't send anything to the helper, so no limit is applied. Two things in these pictures are set for drawing: the "on" state, and the amber tint of its switch, which the snapshot leaves out.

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
