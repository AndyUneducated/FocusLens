<div align="center">

<img src="docs/images/icon.png" width="160" alt="FocusLens icon">

# FocusLens

**See what your camera actually captured.**<br>
A fast, read-only photo inspector for macOS: where the focus landed, what is truly sharp,
which highlights are gone for good, and every setting behind the shot.

[**Download for macOS**](https://github.com/AndyUneducated/FocusLens/releases/latest) · [Keyboard](#keyboard) · [How it works](#how-the-analysis-works) · [Design notes](docs/DESIGN.md)

![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-Observation-0A84FF?logo=swift&logoColor=white)
![AppKit](https://img.shields.io/badge/AppKit-Core%20Animation%20canvas-555555?logo=apple&logoColor=white)
![ImageIO](https://img.shields.io/badge/ImageIO-HEIC%20%C2%B7%20HEIF%20%C2%B7%20RAW-555555?logo=apple&logoColor=white)
![LibRaw](https://img.shields.io/badge/LibRaw-0.22-8E44AD)
![MapKit](https://img.shields.io/badge/MapKit-location-34C759?logo=apple&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple&logoColor=white)
![Xcode](https://img.shields.io/badge/Xcode-27-1575F9?logo=xcode&logoColor=white)
![XcodeGen](https://img.shields.io/badge/XcodeGen-project.yml-F5A623)
![Languages](https://img.shields.io/badge/UI-English%20%C2%B7%20%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-0A84FF)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![Tests](https://github.com/AndyUneducated/FocusLens/actions/workflows/ci.yml/badge.svg)](https://github.com/AndyUneducated/FocusLens/actions/workflows/ci.yml)

<img src="docs/images/hero.png" width="900" alt="A portrait in FocusLens with the Sharp Areas overlay: the face and hair are marked, the blurred street behind is not">

<sub>Sharp Areas on an 85&nbsp;mm f/2 portrait: the face and hair are in focus, the street behind is not. Photo: <a href="#photo-credits">Nellacphoto, CC&nbsp;BY&nbsp;4.0</a>.</sub>

</div>

---

## Thirty seconds with a photo

<div align="center">
<img src="docs/images/tour.gif" width="760" alt="The same portrait plain, with Sharp Areas, with Soft Areas, with clipped highlights, then at 100%">
</div>

One key each: **S** shows what is sharp, **O** what is soft, **H** what is blown out, **Z** jumps to real pixels.
Preview opens one file per window and hides most of this. FocusLens is built for the hour after a
shoot, when you sit down with a folder and decide which frames are keepers.

## What it answers

### Did I nail the focus?

<table>
<tr>
<td width="50%"><img src="docs/images/soft.png" alt="Soft Areas overlay on a portrait"><br><sub><b>Soft Areas (O).</b> Everything out of focus is tinted; the face stays clear. The panel says whether the focus point itself is sharp.</sub></td>
<td width="50%"><img src="docs/images/focus.png" alt="The focus frame drawn on a photo"><br><sub><b>Focus Point (F).</b> The frame the camera recorded: exact on Sony bodies, an approximate area on iPhones. Here a Sony RAW + HEIF pair, with what the sensor really lost listed under the histogram.</sub></td>
</tr>
</table>

- **Sharp Areas** marks crisp edges only. A blurred background stays unmarked however noisy the file is, and smooth areas such as sky are reported as *unknown*, never as blurred.
- **Soft Areas** is the opposite view, with a verdict on the focus point: sharp, slightly soft or soft.
- The sharpness is measured on full-resolution pixels, not on a preview.

### Can I still save the highlights?

<img src="docs/images/clipping.png" alt="Clipped highlights and crushed shadows painted over a mountain sunset">

- **Highlights (H)** and **Shadows (B)** paint what is clipped, with the share of the frame in the histogram panel.
- With a RAW file beside the picture, FocusLens also reads the sensor data and separates *clipped in this file but recoverable from RAW* from *lost on the sensor*.
- HDR photos (iPhone HEIC and ProRAW, HLG and PQ files) are shown in HDR on displays that can; **R** compares against standard range.

### Is it sharp at the pixel level?

<img src="docs/images/actual-size.png" alt="The portrait at 100 percent: eyes and skin texture">

- **Z** or a double-click goes to 100%, one photo pixel on one screen pixel, and lands on the focus point when the camera recorded one.
- Zoom runs from "fits the window" to 800% by wheel, pinch, slider or presets. The next photo can keep the same zoom and place, which makes comparing a burst quick.
- Colour space and bit depth are carried through to the screen, RAW is developed in full, and a test compares the pixels the window really shows against a reference rendering of the file.

### How is it composed?

<img src="docs/images/guides.png" alt="Rule-of-thirds guide lines over a waterfall and mountain">

- **G** toggles guide lines: rule of thirds, equal parts with your own columns and rows (2 × 2 is a centre cross), or diagonals.
- The lines belong to the photo, so they stay on the same parts of the picture at any zoom.

### How was it shot?

Capture time is the largest text in the panel, with weekday and UTC offset. Below it: shutter,
aperture, ISO and focal length in large type with the mode dial letter, then focus, histogram,
camera and lens, pixels, colour and bit depth, files, and a map when the photo has GPS. Every
section collapses to a one-line summary and can be dragged into the order you prefer.

### Which ones do I keep?

- Walk a folder in one window with `←` `→`; neighbours are decoded ahead, so an arrow press paints from memory.
- A RAW + HEIF/JPEG pair (`DSC01502.ARW` + `DSC01502.HIF`) is one photo, showing the RAW or the camera's own file; your choice.
- **Copy To** (`⇧⌘C`) puts keepers in a folder you choose and never overwrites. **Move to Trash** (`⌘⌫`) asks first and `⌘Z` puts the photo back.

## Make it yours

<table>
<tr>
<td width="58%"><img src="docs/images/floating-chinese.png" alt="Black look with a floating panel in Chinese over an aurora photo"><br><sub><b>Black look, floating panel, 简体中文.</b> Nothing but the photo gives off light. The language switches live.</sub></td>
<td width="42%"><img src="docs/images/settings.png" alt="The Interface page of Settings"><br><sub><b>Settings › Interface.</b> Panel position, appearance, guide lines and filmstrip, chosen from small drawings.</sub></td>
</tr>
</table>

- Dark grey or pure black around the photo, with the panel, filmstrip and toolbar to match
- Info panel docked, floating or hidden; filmstrip on or off
- The mouse wheel zooms, browses or does nothing
- English and 简体中文

## Safe by construction

- FocusLens never changes the contents of a photo, never renames one, and writes nothing next to
  your photos: no sidecars, no thumbnails, no cache folder. All caches live in memory.
- **Copy To** is the only action that writes files, and only new files in the folder you choose.
  For a RAW + HEIF pair, Settings chooses both files, only the HEIF / JPEG, or only the RAW.
- **Move to Trash** is the only action that moves a photo, and only when you ask: both files of a
  merged pair (or the one file when pairs are not merged) go to the system Trash. Nothing is ever
  deleted for good.

## Download

Get `FocusLens-1.7.0.zip` from the [latest release](https://github.com/AndyUneducated/FocusLens/releases/latest),
unzip it and move FocusLens to Applications. It needs macOS 15 or later on an Apple silicon Mac.

The app is not notarized by Apple, so macOS blocks the first launch. Open it once, then go to
System Settings › Privacy & Security and choose **Open Anyway**; or [build it yourself](#build-and-run).

## Keyboard

| Key | Action | Key | Action |
| --- | --- | --- | --- |
| `←` `→` `↑` `↓` | Previous / next photo | `Space` | Next photo |
| `Home` `End` | First / last photo | `Z` | 100% / fit |
| `F` | Focus Point | `S` | Sharp Areas |
| `O` | Soft Areas | `H` | Highlights |
| `B` | Shadows | `R` | HDR on / off |
| `⌘I` | Info panel | `⌘T` | Filmstrip |
| `⇧⌘C` | Copy To | `⇧⌘R` | Show in Finder |
| `⌘O` | Open… | `⌘,` | Settings |
| `⌘+` `⌘−` | Zoom in / out | `⌘0` | Fit the window |
| `⌘⌫` | Move to Trash | `⌘Z` | Put the last deleted photo back |
| `G` | Guide lines on / off | | |

The mouse wheel zooms around the pointer by default. Settings can change it to move to the previous
or next photo, or to do nothing. Pinch and `⌘`-scroll always zoom, double-click toggles 100% at the
pointer, and drag pans. The zoom runs from "fits the window" to 800% and stops once at 100% on the
way past. The zoom button in the toolbar shows the current zoom and opens a slider, presets and
the choice of what happens when you change photos: fit the window, keep the zoom and position, or
keep the zoom and go to each photo's focus point.

## Design

<img src="docs/design/window-anatomy.svg" alt="Window anatomy">

The full design rationale, including what was considered and rejected, is in
[docs/DESIGN.md](docs/DESIGN.md).

## Architecture

FocusLens is two layers. **FocusLensKit** is a Swift package with no UI: metadata, decoding,
analysis and file copying, all unit-tested from the command line. The **app** is a thin SwiftUI and
AppKit shell around one observable model.

```mermaid
flowchart TB
    subgraph App["FocusLens.app  (SwiftUI + AppKit)"]
        direction TB
        Views["ViewerView · InfoPanel · Filmstrip · Settings"]
        Canvas["CanvasView<br/>Core Animation layers:<br/>photo, masks, focus frame"]
        Model["ViewerModel  @Observable<br/>current photo, overlays, timings"]
        E2E["E2ERunner<br/>scripted sessions"]
        Views --> Model
        Canvas --> Model
        E2E --> Model
    end

    subgraph Kit["FocusLensKit  (Swift package, no UI)"]
        direction TB
        Library["Library<br/>PhotoLibrary · PhotoItem · CopyService"]
        Metadata["Metadata<br/>MetadataRegistry + providers"]
        Imaging["Imaging<br/>ImageLoader · ImageCache"]
        Analysis["Analysis<br/>Histogram · Clipping · Sharpness · Sensor"]
    end

    subgraph System["System and vendored"]
        ImageIO["ImageIO / Core Graphics"]
        LibRaw["LibRaw 0.22 (vendored C++)"]
        MapKit["MapKit"]
    end

    Model --> Library
    Model --> Metadata
    Model --> Imaging
    Model --> Analysis
    Metadata --> ImageIO
    Imaging --> ImageIO
    Analysis --> LibRaw
    Views --> MapKit
```

### Pluggable metadata

Every fact in the panel comes from a `MetadataProvider`. Providers run in order and each refines
the same `PhotoMetadata` value, so supporting another camera brand, or wiring in an external tool
such as ExifTool, means adding one provider.

```mermaid
flowchart LR
    File[("photo file<br/>memory-mapped")] --> Ctx["MetadataContext<br/>ImageIO properties<br/>+ TIFF/EXIF structure"]
    Ctx --> P1["ImageIOProvider<br/>time, exposure, camera,<br/>pixels, GPS"]
    P1 --> P2["ExifOffsetProvider<br/>time zone tags ImageIO<br/>drops for RAW"]
    P2 --> P3["SonyMakerNoteProvider<br/>exact focus frame,<br/>AF mode, stabiliser"]
    P3 --> P4["SubjectAreaProvider<br/>approximate focus area<br/>(iPhone and others)"]
    P4 --> Next["your provider here"]:::future
    Next --> Out["PhotoMetadata"]
    classDef future stroke-dasharray: 5 5
```

```swift
public protocol MetadataProvider: Sendable {
    var id: String { get }
    func canHandle(_ context: MetadataContext) -> Bool
    func contribute(to metadata: inout PhotoMetadata, context: MetadataContext)
}
```

### What happens when you press →

Speed comes from never making the screen wait for the best version of anything.

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant M as ViewerModel (main)
    participant Q as Decode queue
    participant C as ImageCache (memory)
    participant P as Prefetch queue

    User->>M: press →
    M->>C: display image cached?
    alt prefetched (the usual case)
        C-->>M: image
        M-->>User: painted in the same frame
    else cold
        M->>Q: embedded preview
        Q-->>M: preview (≈ 60–310 ms)
        M-->>User: first picture
        M->>Q: screen-size decode
        Q-->>M: full quality (≈ 0.2–1.3 s)
    end
    par
        M->>Q: metadata providers
        Q-->>M: PhotoMetadata
    and
        M->>Q: histogram + clipping on a 1400 px copy
        Q-->>M: results
    and
        M->>P: decode photos ±1 and ±2
        P->>C: store
    end
    Note over M,Q: Every result carries a generation token.<br/>If the user has moved on, it is dropped.
```

Image quality only ever moves forward:

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Preview: embedded preview
    [*] --> Display: already in memory
    Preview --> Display: screen-size decode
    Display --> Full: any zoom past the screen-size picture, Sharp or Soft Areas
    Full --> [*]: next photo
    Display --> [*]: next photo
```

## How the analysis works

### Sharpness

A contrast measure cannot tell a sharp dim fabric from a blurred bright sign, so FocusLens does
not use one. For every cell it compares the steepest brightness steps with the cell's own contrast:
a crisp edge crosses its whole contrast within a pixel or two, a blurred one spreads it over many.
Sensor noise, which is as fine as real detail, is measured per brightness and taken out, large
photos are measured at half size, and a cell whose contrast does not stand clear of its noise gets
no verdict. That is what keeps a smooth, noisy, out-of-focus background from reading as sharp.

<img src="docs/design/sharpness-method.svg" alt="Sharpness method and calibration">

Read the two numbers in the Focus section together:

| Sharpest areas | Sharpness at focus | What it means |
| --- | --- | --- |
| high | high | Focus landed where the camera says, and the shot is sharp |
| high | low | Something is sharp, but not the focus frame: front or back focus, or the subject moved |
| low | low | Nothing in the frame is sharp: camera shake, subject motion or a missed focus |
| any | *no texture to judge* | The focus frame sits on a smooth area; look at the overlay around it |

### Clipping

<img src="docs/design/clipping-tiers.svg" alt="Two tiers of clipping">

For a RAW file FocusLens reads the undemosaiced sensor values with LibRaw. A highlight counts as
unrecoverable when a photosite reached saturation; a shadow counts as lost when its signal is more
than 12 stops below saturation. The second rule is a heuristic, not a law: shadows fade into noise
gradually, and 12 stops is where a modern full-frame sensor has no usable signal left.

Apple ProRAW is a merged, already demosaiced image, so there is no single sensor exposure to judge
and FocusLens makes no sensor-level claim for it.

### Limits worth knowing

- iPhones record a subject *area*, not a focus point. It is drawn dashed and labelled approximate.
- Exact focus frames are decoded for Sony. Other brands need their own provider.
- The hand-holding guide on the shutter value (1 ÷ focal length) is a rule of thumb. It appears
  only as a tooltip, never as a warning colour.

## Speed

Measured on an Apple M5 Max with the Release build, each format in a fresh launch (nothing cached):

| File | First picture | Full quality | Information |
| --- | ---: | ---: | ---: |
| Sony ARW, 60 MP RAW | 125 ms | 1274 ms | 117 ms |
| Sony HIF, 60 MP 10-bit HEIF | 67 ms | 268 ms | 4 ms |
| iPhone ProRAW DNG, 48 MP, HDR | 310 ms | 554 ms | 134 ms |
| iPhone HEIC, 24 MP, HDR | 62 ms | 217 ms | 63 ms |

Picture quality comes before speed. A RAW file is developed in full and then reduced, because the
system's reduced-size RAW decode is a visibly softer draft; that is why a RAW takes about a second
to reach full quality while its embedded preview is already on screen.

Moving to a neighbouring photo is served from the prefetch cache and paints in the same frame.
`python3 e2e/run.py speed` reproduces these numbers.

## Build and run

Requirements: macOS 15 or later, Xcode 16 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`). There is nothing else to install; LibRaw is compiled from the vendored
source.

```bash
git clone https://github.com/AndyUneducated/FocusLens.git
cd FocusLens
scripts/build.sh Release
open build/Build/Products/Release/FocusLens.app
```

To use FocusLens for a file type by default, select a photo in Finder, press `⌘I`, choose FocusLens
under *Open with* and click *Change All…*.

## Testing

```bash
swift test --package-path Kit        # unit tests for the kit
scripts/build.sh && python3 e2e/run.py   # end-to-end scenarios against the real app
```

The end-to-end harness launches the real app with `--e2e <script.json>`. The app drives itself
through the steps, writes window snapshots and a JSON description of its state, and the harness
asserts on both. Scenarios:

| Scenario | What it proves |
| --- | --- |
| `demo` | Every overlay on synthetic photos with known content; needs no private files |
| `browse` | Same-window browsing, pair merge and split, prefetch, and that the folder is byte-for-byte untouched |
| `info` | Metadata for four real files, panel modes, collapse, reorder, both languages |
| `focus` | Focus frame geometry against the maker note, 100% zoom, Copy To without overwriting |
| `analysis` | Sharpness map at full resolution, sensor-level clipping from RAW |
| `keyboard` | Real key events through the menu shortcuts |
| `scroll` | Real wheel events in each of the three mouse-wheel modes |
| `delete` | Move to Trash and Undo on copies in a temporary folder (pairs and single files), and which files Copy To takes |
| `guides` | Guide lines: thirds, equal parts and diagonals land on the photo's own fractions, stay there at 250% and on the next photo, parts stay within 2–20 |
| `readme` | Opt-in: retakes this page's screenshots and animation from the credited photos, kept in a folder outside the repository (`FOCUSLENS_README_SAMPLES`) |
| `zoom` | The wheel notch by notch from fit through 100% to the 800% limit and back, the toolbar zoom control, keeping the zoom between photos |
| `fidelity` | The pixels the window really shows against a reference rendering of the file, at fit, at a wheel-zoomed size and at 100% |
| `speed` | Cold-open timings per format, instant prefetched neighbours, rapid key presses |
| `scale` | Launch time; with a prepared `e2e/out/big` folder of 1500 photos and `FOCUSLENS_HEAVY` pointing at a folder of 60 MP pairs, also a large folder, a held arrow key, memory, UI hitches and low-memory behaviour (opt-in: `python3 e2e/run.py scale`, after `demo` has run once) |

All scenarios but `demo` use real camera files that are private and not in this repository. Point
`FOCUSLENS_SAMPLES` at a folder holding the four files named in `e2e/run.py`; they skip otherwise.

## Project layout

```
App/                 SwiftUI + AppKit application
  Sources/           ViewerModel, views, canvas, localisation, E2E runner
Kit/                 FocusLensKit Swift package
  Sources/FocusLensKit/
    Metadata/        TIFF/EXIF walker, provider pipeline, vendor providers
    Library/         folder listing, RAW + rendered pairing, copy service
    Imaging/         ImageIO decoding, in-memory cache
    Analysis/        histogram, clipping, sharpness, sensor analysis
  Sources/CLibRaw/   vendored LibRaw 0.22.0 behind a small C wrapper
  Tests/             unit tests and real-file tests
e2e/                 end-to-end harness
scripts/             build, icon and demo-photo generators
docs/                design document, figures, screenshots
project.yml          XcodeGen project definition
```

## Photo credits

The screenshots show other people's photographs, used under their licences. The photos themselves
are not in this repository; `e2e/run.py readme` retakes the screenshots from local copies.

| Shown in | Photo | Author | Licence |
| --- | --- | --- | --- |
| Hero, tour, 100%, Soft Areas | [AR700201-Edit](https://commons.wikimedia.org/wiki/File:AR700201-Edit.jpg), [AR700211-Edit](https://commons.wikimedia.org/wiki/File:AR700211-Edit.jpg) | Nellacphoto | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| Highlights and Shadows | [Dolomite Mountains, Italy](https://commons.wikimedia.org/wiki/File:Dolomite_Mountains,_Italy_%28Unsplash_fuT-m1yzUG4%29.jpg) | Ales Krivec | CC0 |
| Guide lines | [Iceland](https://commons.wikimedia.org/wiki/File:Iceland_%28Unsplash_8yqk7jWIacs%29.jpg) | Paul Morris | CC0 |
| Black look | [Reflecting the sky](https://commons.wikimedia.org/wiki/File:Reflecting_the_sky_%28Unsplash%29.jpg) | Jonatan Pie | CC0 |

The screenshots of the CC BY photos are adaptations (the app's window and overlays are drawn
around and over them) and are shared under the same licence. The focus-frame picture is the
author's own photo. The scenes the automated tests use are generated by
`scripts/make-demo-photos.swift`.

## License

FocusLens is released under the [MIT License](LICENSE).

### Third-party code

[LibRaw](https://www.libraw.org) 0.22.0 is vendored unmodified in `Kit/Sources/CLibRaw/LibRaw` and
is dual-licensed under LGPL 2.1 and CDDL 1.0; its licence files are kept alongside the source.
