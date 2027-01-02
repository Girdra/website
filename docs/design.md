# Design

The site follows the design charter of the Girdra app, which is the source of truth: sober, lean and dense, made for
people who work in IT. It takes its cues from Linear and Macro.

- Near-black and white surfaces with hairline borders. Depth comes from borders, not from shadows.
- No accent colour: the primary action is the inverse of the page. Colour is kept for status.
- Inter for text, a serif (Instrument Serif) for page titles, Geist Mono for code and identifiers.
- The mark of the app is a white G on a near-black rounded square: `public/favicon.svg` is the same file as the app icon. Icons are thin strokes (Phosphor, light weight).
- A small radius (6px), light and dark themes, no motion other than short transitions.

The values are in [`src/styles/custom.css`](../src/styles/custom.css): the `--g-*` variables are the tokens of the app,
and the `--sl-*` variables map them onto Starlight. To change a colour, change it in the app charter first, then copy the
value here.
