FilmSim

A Mac app for developing RAW photos as if they were shot on film.

It doesn't use LUTs or presets. Each film stock is built from the manufacturer's
own data sheets (characteristic curves, spectral sensitivities, dye spectra, grain
and sharpness figures). The image goes through a model of the film, and then of
the print or slide projection.

Stocks included:

Slide: Kodachrome 25/64/200, Velvia 50/100, Provia 100F, Astia 100F,
Ektachrome E100/E100VS/E100G

Colour negative: Portra 160/400/800, Ektar 100, Gold 200, UltraMax 400,
Pro 400H, Superia 400, VISION3 50D/250D/200T/500T (plus 50D and 500T without
rem-jet)

Black and white: Tri-X, T-Max 100/400, Double-X, Acros 100, HP5 Plus, FP4 Plus,
Pan F Plus, Delta 100/400/3200

Installing

Download the latest zip from the Releases page, unzip it and move FilmSim.app
into Applications. The app isn't signed with an Apple developer ID, so the
first time you open it macOS will block it. Right-click the app and choose
Open, or run:

    xattr -dr com.apple.quarantine /Applications/FilmSim.app

After that it checks for updates by itself (or use FilmSim > Check for
Updates).

Making a release

Push a version tag and GitHub Actions does the rest (builds the app, makes
the release, updates appcast.xml):

    git tag v0.2
    git push origin v0.2

The workflow needs the Sparkle private key saved as a repository secret
called SPARKLE_PRIVATE_KEY.

Building it

You need macOS 14 or later and the Xcode command line tools.

    ./scripts/build-app.sh
    open build/FilmSim.app

That builds the app and a command line tool (build/filmsim-cli). You can also
open Package.swift in Xcode.

Using it

Open or drag in a RAW file, pick a stock from the strip along the bottom, and
adjust things in the panel on the right. Cmd+E exports.

Notes

How the model works, where the data came from and what is still estimated is
written up in docs/notes.md. The scripts used to pull the data out of the PDF
data sheets are in scripts/data.
