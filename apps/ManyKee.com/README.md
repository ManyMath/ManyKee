# ManyKee.com

ManyKee.com packages its website and app in one static distribution:

- `/` briefly introduces ManyKee and the wider ManyMath product family.
- `/web/` is the canonical ManyKee Flutter application.

The older `apps/web` host is a legacy reference and is not part
of this distribution. The app at `apps/ManyKee` is the current product entry
point for web and native targets.

## Build and verify

From the ManyKee repository root:

```sh
./apps/ManyKee.com/tool/build_web.sh
./apps/ManyKee.com/tool/verify_web_dist.sh
```

The build compiles the KeePassXC WebAssembly worker, builds Flutter with a
`/web/` base href, and assembles the landing page and app at:

```text
apps/ManyKee.com/build/dist
```

To preview the build locally:

```sh
python3 -m http.server 8080 --directory apps/ManyKee.com/build/dist
```

Open `http://127.0.0.1:8080/` for the product site or
`http://127.0.0.1:8080/web/` for ManyKee. For a manual Cloudflare Pages
deployment, upload the contents of `apps/ManyKee.com/build/dist`.

The production host must serve `.wasm` files as `application/wasm` and must
not rewrite missing JavaScript or WASM requests to an HTML entry point. The
verification script checks those conditions using a local static server.

## Source layout

- `site/` contains the HTML, responsive CSS, brand mark, and light and dark
  screenshots of the ManyKee app in `site/assets/shots/`.
- `tool/build_web.sh` compiles both the app and its KeePassXC worker before
  assembling the distribution.
- `tool/assemble_web_dist.sh` can reassemble an existing Flutter build.
- `tool/capture_showcase.sh` regenerates those screenshots (see below), and
  `tool/showcase.py` writes the page markup for them from `site/showcase.json`.
  It also writes the header's GitHub link and the open source band from
  `site/opensource.json`, and the family list from its own table.
- `tool/verify_web_dist.sh` validates files, paths, content types, and live
  static-server responses; `tool/verify_font_notices.py` checks the fonts
  against their licences and provenance.

Building requires Flutter and `wasm-pack`. ManyUI is fetched by `flutter pub
get` from its pinned git revision (see the root `pubspec.yaml`). For now it
comes from the ManyMath Gitea over SSH, so you need an SSH key with read access
to it.

## Screenshots

The page shows ManyKee on desktop, on the web and on a phone. Each platform has
light and dark screenshots in `site/assets/shots/`, captured from real builds
with an invented example vault:

```sh
./apps/ManyKee.com/tool/build_web.sh
(cd apps/ManyKee && flutter build linux --release)
NODE_PATH=<node_modules with playwright> ./apps/ManyKee.com/tool/capture_showcase.sh
python3 apps/ManyKee.com/tool/showcase.py apps/ManyKee.com/site
```

`capture_showcase.sh` captures every platform; `--only desktop`, `--only web`
or `--only phone` (repeatable) recaptures just those:

- desktop: the native Linux build at 1152x720 with `GDK_SCALE=2`, run under
  `xvfb-run` and driven with `xdotool` (`tool/capture_showcase_desktop.sh`).
  Needs xvfb-run, xdotool and ImageMagick. `SHOWCASE_DISPLAY` picks the X
  display number (default 99).
- web and phone: the web build in Google Chrome through Playwright
  (`tool/capture_showcase_browser.js`), at 1152x720, scale 2, for the web
  and at 390x844, scale 2, with touch for the phone. `SHOWCASE_PORT` picks the local
  server port (default 8080).

The example vault comes from `tool/make_showcase_vault.mjs`, which writes it
with ManyKee's own WebAssembly module. Nothing is fetched from off the
machine. `showcase.py` checks that light and dark shots exist and match, and
`tool/verify_web_dist.sh` runs it with `--check` so a stale page fails.
`showcase.py` is vendored from the brand repository; change it there and copy
it back.
