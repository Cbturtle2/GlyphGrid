GlyphGrid source code is MIT licensed. The FIGlet renderer and the bundled
FIGfonts have their own notices.

- The browser driver in `Sources/GlyphCore/Fonts/figlet.cjs` is unmodified
  [figlet.js 1.12.0](https://github.com/patorjk/figlet.js) (MIT). Its original
  license is alongside the file.
- The standard FIGfonts are from the
  [FIGlet 2.2.5 distribution](https://github.com/cmatsuoka/figlet/tree/2.2.5/fonts).
  See `FIGFONT-LICENSE.txt` and the individual font headers.
- Additional fonts from the figlet.js distribution retain their original
  author credits and license grants in their headers. The TOIlet fonts also
  reference the full WTFPL 2.0 text included with the resources.
- The editor and PNG path use [Rune][rune] (MIT), pinned to commit
  [eb5ae6c9][rune-pin]. Its Inter and IBM Plex Mono font notices are included when
  assembling the app and CLI. The Rust dependency versions are recorded in
  `Rune/Cargo.lock`.

[rune]: https://github.com/anomalyco/rune
[rune-pin]: https://github.com/anomalyco/rune/commit/eb5ae6c9f77b1a0051d8e1e5ee936ebea086bb90
