# FilmSim

A macOS app that develops RAW files through a physical model of colour film, built from the manufacturers' published data instead of a LUT.

| Slide (reversal) | Colour negative | Black & white (printed on Ilford Multigrade IV RC) |
|---|---|---|
| Kodachrome 25, 64, 200 · Velvia 50, Velvia 100 · Provia 100F · Astia 100F · Ektachrome E100, E100VS, E100G | Portra 160, 400, 800 · Ektar 100 · Gold 200 · UltraMax 400 · Fujicolor Pro 400H · Superia X-TRA 400 · VISION3 50D, 250D, 200T, 500T · 50D and 500T with the rem-jet removed (what CineStill sells) | Tri-X 400 · T-Max 100, 400 · Double-X 5222 · Neopan 100 Acros · HP5 Plus · FP4 Plus · Pan F Plus · Delta 100, 400, 3200 |

Colour negatives print on Kodak ENDURA Premier paper or, for a cinema look, on Kodak VISION 2383 release-print film projected with a xenon lamp. The VISION3 cinema negatives default to 2383.

```
./scripts/build-app.sh          # -> build/FilmSim.app and build/filmsim-cli
open build/FilmSim.app
```
To work on the code, open `Package.swift` in Xcode and run the `FilmSim` scheme. You need macOS 14 or later.

## Using it
- **Open / drop** a RAW file (DNG, ProRAW, CR2/CR3, NEF, ARW, RAF…) or any photo.
- **Film strip** (bottom): pick a stock. **+ Add stock** opens the user stocks folder.
- **Inspector** (right):
  - **Stock charts**: the published curves, spectra and MTF.
  - **Exposure**: exposure, reciprocity failure (read from EXIF), white balance (*Film* = the stock's daylight balance), frame format.
  - **Development**: push.
  - **Emulsion**: grain, halation, interimage, MTF.
  - **Viewing & scan** (slides): lightbox 5000 K or projector 3200 K, scan exposure, warmth, tint, flare, and optional grey-card neutralisation.
  - **Print** (negatives): ENDURA paper or 2383 projection, print exposure and filtration; for B&W, the Multigrade filter.
- **Compare** (`\`), **Grain Microscope** (⇧⌘M), **Export** (⌘E: JPEG, HEIC, 16-bit or 32-bit float TIFF).

CLI:
- `filmsim-cli develop in.ARW out.jpg [--stock kodak.kodachrome25 --exposure -1 --view projector …]` develops a file.
- `filmsim-cli report <stock>` prints the validation numbers and the tone and colour response.
- `filmsim-cli spectrum-table <file>` calculates the RGB → spectrum table. `build-app.sh` runs it and puts the result in the app, so it isn't recalculated at every launch. `swift run` has no table and calculates it on start.
- `filmsim-cli selftest` checks the GPU against the CPU reference model.

## The model
Each step uses published physics or data. The parameters are built in `FilmCompiler.swift` and run in `Shaders.swift`.

| Step | How | Data |
|---|---|---|
| RAW decode | scene-linear, all Apple "look" processing off | — |
| RGB → spectrum | Jakob–Hanika 2019 sigmoid-polynomial upsampling, per pixel | CIE 1931, D65 |
| Exposure | spectrum × daylight × **published layer sensitivities** | E-55, CIE D-series |
| Reciprocity | per-layer log-H loss for long shutter times (from EXIF, converted to the film's ISO) | E-55 table |
| Optical spread | two-Gaussian fit to the **published MTF** | E-55 MTF |
| Halation | red light reflected from the base | *estimate* |
| Interimage | 3×3 in log-exposure | *estimate* |
| Development | **Status A characteristic curves**. At each exposure, the C/M/Y dye amounts are solved so they reproduce all three Status A readings through the real dye spectra. | E-55, ISO 5-3 Status A |
| Adjacency effect | developer-inhibition edge effect (the >100% part of the MTF) | fitted to E-55 MTF |
| Grain | binomial per layer, calibrated with Selwyn's law to the **published RMS granularity** at visual density 1.0 | E-55 |
| Dyes → light | transmittance through the **published spectral dye densities** | E-55 |
| Viewing | × lightbox (D50) or 3200 K projector × CIE observer → Bradford adaptation | CIE |

### Colour negatives: the print stage
Negatives aren't viewed directly, so the app prints them, as these films were designed to be seen:
1. **Negative.** The dyes sit on the published **D-min spectrum** (base + orange mask), and the curves are **Status M**.
2. **Printer.** Light from a 3200 K printer lamp passes through the negative onto **ENDURA Premier paper**, using that paper's published spectral sensitivity.
3. **Paper.** The paper's published Status A curves and dye spectra produce the print, viewed under D50.
4. **Grey balance.** The printer is balanced like a lab: the metered grey card prints as a neutral of reflection density 0.75.

*Print exposure* and *filtration* in the app are the printer controls.

**2383 projection** (`--print 2383` on the CLI) replaces steps 2–4 with KODAK VISION Color Print Film 2383: its published sensitivities, Status A curves and dyes. The printer is timed so the metered grey prints at Kodak's Laboratory Aim Density (visual 1.0), and the print is projected with a xenon lamp (D54). The eye adapts to the projector light through the print's own D-min, because clear areas of a print are never dye-free.

### Batch 3: what's measured, derived and estimated
- **VISION3 50D / 250D / 200T** are the best-measured negatives in the app. Kodak publishes everything for them: curves in camera stops, sensitivities, each dye, the D-min spectrum, per-layer MTF (fits 1.0–2.5%) and per-layer RMS granularity against exposure. Grain is read at each layer's density for a normally exposed grey: 50D 0.0048/0.0046/0.0088, 250D 0.0068/0.0065/0.0126, 200T 0.0060/0.0069/0.0147 (R/G/B). 50D's sheet prints inconsistent absolute exposure labels, so its axis uses the camera-stop scale, as for the others.
- **2383 print film**: Kodak's 2383 curves are parallel within ~0.03 log H at equal net density. Even so, printing a VISION3 negative on it gives warm highlights, b* ≈ +4 to +6 at 1–2 stops over. The same negatives stay neutral on ENDURA (b* −3 to 0), so the drift comes from the negative dyes meeting 2383's narrower sensitivities. That matches the usual description of the 2383 look, but part of it may come from this model, which keeps the orange mask constant instead of letting the coloured couplers fade as dye forms.
- **UltraMax 400**: Log H Ref −1.44, PGI 46. Dye shapes are fitted from the VISION3 bases (best: 500T, rms 0.016). Kodak publishes no MTF for it, so Portra 400's is used.
- **B&W push from the published development series.** Speed is taken from each curve's ISO speed:
  - T-Max 100 in D-76 gives 82 / 108 / 132 at 6 / 7½ / 10 min.
  - Double-X in D-96 gives 189 / 243 / 296 / 346 / 372 at 4–12 min.
  - Acros in D-76 gives 75 / 129 / 159 at 4 / 7 / 10 min.
  - Delta 3200's DD-X series (7–16 min) gains about one stop of real speed. Its 12- and 16-minute toes coincide in Ilford's graph.
- **Spectrograms are not sensitivities.**
  - Fuji publishes a "spectrogram to daylight (5400 K)" for Acros, and Ilford a "wedge spectrogram to tungsten light (2850 K)". Each is the film's response multiplied by that light, so the light is divided out.
  - Ilford's outline height is a log response, so it is read with 2.0 log units per full scale. That reading matches Kodak's measured Tri-X and T-Max sensitivities about twice as well as a linear one (rms 0.07–0.15 vs 0.16–0.30), and it roughly halves the Ilford ColorChecker error.
  - **This corrects HP5 Plus from batch 2**, which used the raw spectrogram and was too red-sensitive.
- **Ilford reuses graphs.** Delta 400 and Delta 3200 share one spectrogram image, as do HP5 Plus and XP2 Super. Ilford's exposure axes are relative, so each is placed so the curve's ISO speed equals the box speed. Delta 3200 is placed at ISO 1000, the speed Ilford states.
- **Estimated:**
  - Acros MTF (Fuji publishes only resolving power): T-Max 100's.
  - Ilford grain (none published): Delta 100 = T-Max 100's RMS 8, Delta 400 = T-Max 400's 10, Delta 3200 = T-Max P3200's published 18, FP4 Plus = Plus-X 125's 10, Pan F Plus = Acros' 7.
  - Ilford MTF: T-Max equivalents.
  - Print-film grain and MTF are not modelled.

### Batch 2: what's measured, derived and estimated
- **Measured push curves.**
  - Portra 800 uses Kodak's published EI 1600/3200 curves.
  - B&W push/pull interpolates between the published development times. Each time's speed comes from its curve's ISO speed: Tri-X in D-76 gives 245 / 364 / 466 / 566 at 6 / 8 / 10 / 12 min.
- **Black-and-white printing.**
  - Prints use Ilford's published Multigrade curves for every filter, 00–5.
  - Check: the ISO ranges recomputed from those curves (180/150/125/105/85/70/40) match Ilford's table (180/160/130/110/90/60/40).
  - Silver grain is mono, and σ grows as √(net density) (Nutting).
- **Fuji's fourth layer** (Pro 400H, Superia), using the published cyan-sensitive curve. It is a negative lobe on the red layer, with strength set so the lobe matches the CIE 1931 r̄ (α ≈ 0.25–0.29). A pure Luther-condition fit was tried and rejected: it is unbounded and drives the lobe to about twice the eye's.
- **Negative dye shapes** now come from VISION3 **500T**'s published individual dyes, which explain every still film's published neutral 2.5–3× better than 250D's. Neutral-fit rms is 0.012–0.038 D.
- **Base/curve reconciliation.** Where a sheet's D-min spectrum reads denser than its own curves' D-min (Superia, Pro 400H), the spectrum is scaled smoothly to match the curves. The report shows the gains.
- **Tungsten balance.** VISION3 500T is balanced to a 3200 K black body.
- **VISION3 500T base** is derived (no D-min published): Portra 800's spectrum scaled to 500T's Status M D-min.
- **Estimated:**
  - Halation, including a physical estimate for the rem-jet-removed version (total internal reflection at the back of a ~125 µm base).
  - HP5 Plus grain and MTF, borrowed from Tri-X; Ilford publishes neither.
  - Kodak still-negative grain level, anchored to VISION3. Fuji's own RMS 4 for its 400-speed negatives suggests this might be up to ~2× high.

### Data sources
- **Kodak E-55** (June 2009), *KODACHROME 25, 64, and 200 Professional Film*. The curves were taken from the PDF's vector graphics, not traced by eye, by `scripts/data/svgpaths.py` and `scripts/data/extract_all.py`. Copy used: <https://125px.com/docs/film/kodak/e55-2009_06.pdf>.
- **Fujifilm** data sheets (via the 125px.com archive): Velvia 50 (AF3-0221E2, scanned graphs), Velvia 100 (AF3-202E), Provia 100F (AF3-036E, scanned colour graphs), Astia 100F (AF3-149E).
- **Batch 2 sources:**
  - Kodak E-163 (E100VS), E-4024 (E100G), E-4040 (Portra 800), F-4017 (Tri-X), F-4043 (T-Max 400), VISION3 500T (2022)
  - Fujifilm AF3-176E (Pro 400H), AF3-151E (Superia X-TRA 400)
  - Ilford HP5 Plus (2018), Multigrade IV RC (2001)
  - Extraction scripts: `scripts/data/build_data2.py`, `build_fuji_neg.py`, `v5t.py`, `build_bw.py`, `gen_batch2.py`
- **Batch 3 sources** (via the 125px.com archive):
  - Kodak H-1-5203t, H-1-5207t, H-1-5213t (VISION3 50D/250D/200T, 2015), H-1-2383t (VISION Color Print Film 2383, 2015), E-7023 (UltraMax 400, 2016), F-4016 (T-Max 100, 2018), H-1-5222 (Double-X, 2015)
  - Fujifilm AF3-095E (Neopan 100 Acros)
  - Ilford Delta 100, 400, 3200, FP4 Plus, Pan F Plus (2018)
  - Extraction scripts: `scripts/data/v3ti.py`, `um.py`, `bw3.py`, `bwsens.py`, `acros.py`, `ilford.py`, `gen_batch3.py`
- **Kodak** data sheets:
  - Ektachrome E100: E-4000 (2018)
  - Portra 160: E-4051; Portra 400: E-4050; Ektar 100: E-4046; Gold 200: E-7022 (all 2016)
  - ENDURA Premier paper: E-4070 (2017)
  - VISION3 250D (H-1-5207) and 500T (motion-picture sheets)
- **Extraction method.** Vector graphs are read from the PDF paths, with axes calibrated from the printed tick labels or gridlines. Scanned graphs are traced from the embedded bitmaps:
  - For Provia, each colour curve is its own stencil layer.
  - Where curves overlap or cross, a slope-predicting tracker follows each line through the shared band.
  - Scripts are in `scripts/data/`.
- **Status A and Status M** spectral products: ANSI/ISO 5-3-1995 (IT2.18-1996), Tables 3 and 4, via law.resource.org.
- **CIE 1931 observer, CIE daylight basis, BabelColor ColorChecker spectra**: via `colour-science`. `scripts/data/gen_tables.py` regenerates `SpectralTables.swift` and `E55Data.swift`.

### Validation (`filmsim-cli report kodak.kodachrome64`)
- **Extraction check.** Kodak normalised the dyes so that C+M+Y form a visual neutral of density 1.0 under 3200 K. The model gets **0.996**, with chromaticity within **0.0005 xy** of neutral (K25: 0.997; K200: 0.989).
- **Status A solve.** The residual is 0 along all curves.
- **Speed from the curves (ISO 2240 method).** K25 ≈ 21, K64 ≈ 58, K200 ≈ 187. Box speeds are 25 / 64 / 200; Kodak conventionally rates slightly faster than the raw curve.
- **MTF model vs. published curve.** RMS error is 1.1% (K25) and 1.6% (K64, K200).
- **Per-pixel spectral upsampling vs. the measured ColorChecker spectra through the film.** Mean ΔE 3.9. A 3×3 matrix trained on the same patches does worse, at ΔE 4.4 (leave-one-out). Some loss is unavoidable, because film sees colour differently from a camera.
- **GPU vs. CPU reference.** Worst ΔE 0.06.

### Validation across stocks (`filmsim-cli report <id>`)
| Check | Result |
|---|---|
| Speed from extracted curves (ISO 2240 method) vs box speed | Velvia 50 48/50 · Velvia 100 97/100 · Provia 101/100 · Astia 92/100 · E100 96/100 · K25 21/25 · K64 58/64 · K200 187/200 |
| Dye normalisation (sheets that state it) | K64 0.996 @3200 K · E100 1.020 @5000 K (sheet: 1.000), Δxy ≤ 0.0006 |
| Negative base: Status M of published D-min spectrum vs curve D-min (two independent graphs) | agree within 0.02–0.07 for all four |
| MTF model vs published curve | 0.9–2.2% rms |
| GPU vs CPU reference | ≤ 0.15 ΔE (`filmsim-cli selftest`) |

### Accuracy pass 2: what changed, and what was checked and left alone
| Change | Evidence |
|---|---|
| **Wide-gamut input.** The scene is decoded in linear Rec.2020, and the spectral upsampler is fitted for Rec.2020 (64³ grid). Saturated colours are no longer clipped to sRGB before reaching the film. | On the sample RAWs, out-of-sRGB pixels used to lose ΔE 7.8 median / 21.8 95th percentile (sunflowers). Now 0.1 / 0.8. |
| **Learned metamerism correction.** A per-stock quadratic map from the upsampled spectrum's exposure to a real spectrum's exposure, learned from 2,325 measured reflectances: the Munsell matt set plus the UEF forest set. Neutral-preserving. | The ColorChecker is held out from training. Film output error falls: K64 3.92→1.90, Velvia 50 6.24→2.98, Provia 3.42→1.62, E100 4.79→1.88, Portra 400 5.68→2.12, Ektar 5.53→2.15 ΔE. Trained on Munsell alone, it also generalises to forest spectra (−70–80%). |
| **Per-layer MTF** for sheets that publish R/G/B curves (E100, Portra 160/400, Ektar, and Gold via Portra 400). The red-recording layer really is softer: Portra 400 reaches 50% response at 40 vs 70 c/mm. | Fits are 1.2–2.4% rms (E100 red 4.5%). |
| **Negative highlights.** The published curves stop about 6.5 stops over grey while still rising. They are now continued along their end slope for one more log unit instead of clipping at the graph edge. | Curve end slopes of 0.3–0.7 (measured). |
| *Checked, no change:* 10 nm spectral sampling. | Worst layer-exposure error vs 1 nm is 0.03 stop. |
| *Checked, no change:* reversal curve ends. | All reach their D-max/D-min plateaus within the published range. |

### Negatives: what's derived rather than published
- **Dye spectra.** Kodak's still-negative sheets publish only the combined neutral and D-min spectra. Individual cyan, magenta and yellow shapes are taken from **VISION3 250D**, shifted in wavelength (cyan +8–22 nm, yellow +6–8 nm), and fitted to each film's published neutral. The fit residual is 0.04–0.06 density on a peak of about 1.
- **Granularity.** Kodak gives *Print Grain Index*, not RMS.
  - *Relative grain:* comes from the PGI tables, at about 26 PGI per doubling of magnification (Kodak's own steps).
  - *Absolute level:* Portra 160 is anchored to VISION3 250D's published per-layer RMS. This anchor is an estimate.
- **Gold 200** has no published MTF, so Portra 400's is used.

### What the data says that you might not expect
On a 5000 K lightbox, Kodak's own curves put a metered grey card at Status A R−G = +0.19 and B−G = −0.11. A visual neutral made of these dyes would be +0.13 and −0.04. So, according to E-55, box-speed K64 renders grey slightly blue-cyan (about CC07B), more so in the shadows. The model shows this.
- Kodak states its curves are "representative, not specifications".
- Turn on **Neutralise grey card** to model a lab or scanner that corrected it.

### Still estimated (not published by Kodak)
- interimage effects
- halation strength and radius
- push response of K25/K64 (Kodak didn't recommend pushing them)
- the size of K200's push colour shift (only its direction is published)
- crystal size and count (used only for the microscope)

Each is labelled *estimate* in the app.

## Adding a film stock
Stocks are pure data (`FilmStock`); the engine never special-cases one.
- **Swift:** follow `Sources/FilmCore/Stocks/Kodachrome.swift`.
- **JSON:** run `filmsim-cli export-stock kodak.kodachrome64 My.json`, edit the file, and drop it into `~/Library/Application Support/FilmSim/Stocks/`.

Supply published log-sensitivities, dye densities and Status A curves (absolute log lux-seconds), plus MTF and granularity. For negatives, also set `process: negative`, `baseDensity` (the D-min spectrum), `layerGranularity`, `printPaper` and `publishedGreyLogH`.
