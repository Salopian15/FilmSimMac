# Regenerating the data tables

Run these from a scratch directory, with a Python venv that has `colour-science` and `scipy` installed:

```
curl -LO https://125px.com/docs/film/kodak/e55-2009_06.pdf
mkdir -p dl && mv e55-2009_06.pdf dl/
for p in 3 4 5; do pdftocairo -svg -f $p -l $p dl/e55-2009_06.pdf dl/pg$p.svg; done
mv dl/pg4.svg dl/k64.svg
python3 svgpaths.py dl/pg3.svg dl/pg3paths.json
python3 svgpaths.py dl/k64.svg dl/k64paths.json
python3 svgpaths.py dl/pg5.svg dl/pg5paths.json
python3 extract_all.py              # -> e55_data.json (checks dyes sum to Kodak's visual neutral)
python gen_tables.py                # -> SpectralTables.swift, E55Data.swift (+ MTF fits)
```

`extract_all.py` hard-codes the index of each graph's path in the SVG. Those indices are only valid for the June 2009 PDF.

## Other stocks (2nd generation tools)
- `vecgraph.py`: SVG path extraction, frame detection, and axis calibration from the PDF's tick labels.
- `raster.py`: scanned-graph tracer, with gridline masking and band-aware multi-curve tracking.
- `build_data.py`: extracts every stock into `stock_data.json`. It expects the sheets in `ds/` and the embedded images in `ds/img/` (from `pdfimages -png`).
- `v3dyes.py`: traces the VISION3 250D dye curves.
- `negdyes.py`: fits each negative's neutral with shifted VISION3 dyes.
- `gen_stocks.py`: fits the MTF models and writes `SheetsData.swift`.

## Accuracy pass 2
- `metamer.py`, `metamer_eval.py`, `metamer_xval.py`: fit smooth (Jakob–Hanika) spectra to the measured Munsell, forest and ColorChecker reflectances, then evaluate linear and quadratic metamerism corrections. They use `colour-datasets` (Zenodo 3269912, 3269920).
- The training reflectances are embedded in `Sources/FilmCore/Model/ReflectanceTraining.swift` (Float16, base64). The app fits each stock's correction at runtime against its own upsampler.

## Batch 3
Sheets come from <https://125px.com/docs/> (`motionpicture/kodak_2018/5203_ti2657.pdf`, `5207_ti2650.pdf`, `5213_TI2653.pdf`, `2383_ti2397.pdf`, `5222_ti0299.pdf`; `film/kodak/E7023_max_400-2016.pdf`, `f4016_tmax_100-2018.pdf`; `film/fuji/NeopanAcros100.pdf`; `film/ilford/*_201811.pdf`). Put them in `ds3/`, then run `pdfimages -png` for the Ilford sheets into `ds3/img/`.
- `v3ti.py`: VISION3 50D/250D/200T and 2383 (vector) → `stock_v3ti.json`.
- `um.py`: UltraMax 400 → `stock_um.json`.
- `bw3.py` + `bwsens.py`: T-Max 100 and Double-X. Kodak's B&W sensitivity axes use bar notation below 0.0.
- `acros.py`: Acros graphs are embedded bitmaps. Render page 5 at 400 dpi (`-x 500 -y 1530 -W 1700 -H 800`) and page 4 (`-x 380 -y 1580 -W 1200 -H 1100`) into `pv3/`.
- `ilford.py`: Ilford graphs. Wedge spectrograms are read as log response, 2.0 log units per full scale.
- `gen_batch3.py`: MTF fits, VISION3 grain at the normal exposure, UltraMax dye fit → `SheetsData3.swift`.
