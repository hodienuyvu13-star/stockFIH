# Chess textures

## One folder per theme, 12 images each:
```
  textures/<theme>/wK.svg wQ.svg wR.svg wB.svg wN.svg wP.svg   (white pieces)
                   bK.svg bQ.svg bR.svg bB.svg bN.svg bP.svg   (black pieces)
```
## Themes: classic, tropical, forest, ocean, midnight, sunset.
## The "custom" theme draws its pieces from your three chosen colors, so it has no folder.

## To restyle a theme: replace any of its files with your own SVG (square images look best), or edit the palette in make_textures.js and run:  node make_textures.js
## If a file is missing, the page draws that piece itself, so nothing breaks.
