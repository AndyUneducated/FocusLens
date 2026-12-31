# FocusLens design

This document records what FocusLens is for, the decisions behind it, and the alternatives that
were weighed. It is written so that someone new to the project can extend it without re-deriving
the reasoning.

## Intent

After a shoot, the photographer sits down with a folder of new files (Sony ARW + HIF pairs, iPhone
HEIC and ProRAW) and has to judge each frame: is it sharp, did focus land where intended, is the
exposure within what the file can hold. The stock macOS viewer opens a window per file and shows
almost none of what that judgement needs.

FocusLens is a **single-photo inspector**: one photo on screen, its facts beside it, analysis laid
over it, and the next photo one key press away in the same window.

## Goals

1. **Open fast and browse fast.** Something on screen within a few hundred milliseconds for any
   format; a neighbouring photo instantly.
2. **Capture time first.** It is the fact the owner values most, so it is the most prominent text.
3. **Exposure at a glance.** Shutter, aperture, ISO and focal length in large type, plus the mode
   dial letter.
4. **Show where focus was, and whether it is sharp there.**
5. **Show clipped highlights and shadows, and say which are beyond recovery.**
6. **Stay extensible.** More kinds of information will be added; adding one must not require
   touching unrelated code.
7. **English by default, Simplified Chinese supported**, switchable without a restart.

## Non-goals

- Editing, rating, tagging or organising photos. FocusLens is not a library manager.
- Marking photos as keepers or rejects. The only outward action is *Copy To*.
- Distribution through the App Store. It is a personal tool: built from source, or installed
  from the un-notarized build attached to each GitHub release.

## Anti-goals

Things that would make FocusLens a failure even if every feature worked:

- **Changing a photo, or leaving anything behind in a photo folder.** No sidecars, no thumbnail
  databases, no cache folders, no changed modification dates. This is enforced by tests that
  fingerprint the photo folder before and after browsing it and before and after Copy To.
- **Losing a photo.** Move to Trash was added at the user's request (version 1.4.0) as the one
  action that moves a photo. It never deletes for good: it asks first, uses the system Trash,
  moves both files of a merged pair together or neither, and can be undone. Its tests run on
  copies in a temporary folder with a stand-in for the Trash.
- **Claiming more than the data supports.** An approximate focus area must not be drawn like an
  exact focus frame. A textureless area must not be called blurred. A file without RAW data must
  not be told which highlights are recoverable.
- **Nagging.** No warning colours by default. The hand-holding guide for the shutter speed is a
  tooltip and nothing more.

## Constraints

- macOS 15 or later, Apple silicon, built with Xcode and XcodeGen.
- No runtime dependencies to install. Third-party code is vendored and compiled with the project.
- The photos are private; nothing derived from them may enter the repository. Public screenshots
  come from synthetic photos.

## Approaches considered

| Approach | Verdict | Why |
| --- | --- | --- |
| **Native Swift, Apple frameworks, own maker-note parsing** | **Chosen** | Fastest launch and decode, system RAW support that follows new cameras, no dependencies. The cost is one provider per camera brand for vendor-specific data. |
| Native shell + bundled ExifTool for all metadata | Deferred | Best coverage of fields and brands, but adds a process launch per photo and an external program inside the app. The provider pipeline leaves a slot for it. |
| Electron / Tauri web shell | Rejected | Slow start and weak RAW decoding, both in direct conflict with goal 1. |
| Cross-platform toolkit | Rejected | Only macOS is needed; a toolkit would cost native decoding and feel. |

Two later decisions refined the chosen approach:

- **LibRaw for sensor truth.** The plan was to judge unrecoverable highlights from Apple's RAW
  engine. An experiment showed it only yields white-balanced, colour-matrixed values, in which the
  saturation level differs per channel and cannot be read off reliably. LibRaw exposes the
  undemosaiced values and the saturation level, so it is vendored (79 source files, no further
  dependencies) and used for that one purpose. ImageIO still does all display decoding.
- **Edge steepness instead of contrast or energy ratios.** The first implementation scored local
  Laplacian energy. On real photos it lit up bright signs and ignored everything else, because it
  measured contrast. The second took the ratio of detail energy at two scales. It was independent
  of contrast, but not of noise: on a portrait developed from RAW, the noise left in the bright,
  smooth, out-of-focus background read as fine detail and 97% of the frame came out sharp. The
  third and current measure is how steep the edges are for their contrast, with noise measured
  per brightness and removed (see below).

## Architecture

```mermaid
flowchart LR
    subgraph UI["App"]
        VM["ViewerModel"]
        V["Views"]
        CV["CanvasView"]
    end
    subgraph K["FocusLensKit"]
        L["Library"]
        MD["Metadata"]
        IM["Imaging"]
        AN["Analysis"]
    end
    V --> VM
    CV --> VM
    VM --> L & MD & IM & AN
```

- **FocusLensKit** holds every decision that can be tested without a window. It never imports
  SwiftUI or AppKit.
- **ViewerModel** is the single source of truth for the window. Views read it; background work
  writes to it on the main actor, guarded by a generation token so results for a photo the user
  has already left are dropped.
- **CanvasView** is an AppKit view backed by Core Animation layers: the photo, the analysis masks
  and the focus frame. Zoom and pan are layer geometry, so they cost nothing per frame.

### Metadata providers

`PhotoMetadata` is a plain value. `MetadataRegistry` runs an ordered list of providers over a
`MetadataContext` (the file's ImageIO properties and, lazily, its memory-mapped TIFF/EXIF
structure). Each provider adds or refines fields.

| Provider | Contributes | Why it exists |
| --- | --- | --- |
| `ImageIOProvider` | time, exposure, camera, pixels, colour, GPS; derives a UTC offset from the GPS clock when no offset tag is present | Works for every format macOS can open |
| `ExifOffsetProvider` | `OffsetTimeOriginal` read from the TIFF structure | ImageIO drops the tag for ARW and DNG although the camera wrote it |
| `SonyMakerNoteProvider` | exact focus frame (`FocusLocation`, `FocusFrameSize`), focus mode, AF area, tracking, stabiliser | ImageIO does not expose Sony's maker note at all |
| `SubjectAreaProvider` | approximate focus area from EXIF `SubjectArea` | What iPhones and some other cameras record |

To add information: write a provider, append it to `MetadataRegistry.standard`, and either fill an
existing field or append an `ExtraSection` (free-form rows that need no model change).

For a RAW + rendered pair the rendered file is read first and the RAW fills the gaps. Whichever
file knows the exact focus frame wins over an approximate one.

### Loading pipeline

1. Whatever is already in the memory cache goes on screen in the same run-loop turn.
2. Otherwise the embedded preview is decoded first, then a screen-size rendition replaces it.
3. Metadata, and the tonal analysis on a 1400 px copy, run alongside.
4. Once the current photo is on screen in full quality, the photos at ±1 and ±2 are decoded in
   full on a lower-priority queue. A held arrow key therefore starts no full decodes that would
   be abandoned a moment later.
5. Further out, only the small preview each camera embeds in its files is read ahead: one at a
   time, at utility priority, favouring the direction of travel. This is what gives every photo
   a picture while the arrow key is held.
6. Full resolution is decoded when the zoom shows more than the screen-size rendition holds
   (any zoom level, not only 100%), or when the sharpness map asks for it.
7. RAW sensor analysis runs on its own serial queue so it never delays a picture.

The image, preview and thumbnail caches are `NSCache` instances; metadata and sensor results are
small in-memory dictionaries. Nothing is written to disk.

### Picture fidelity

Picture quality ranks above speed. Four rules follow from measurements on the sample files:

- **RAW files are developed in full, then reduced.** Asked for a reduced size, the system RAW
  engine returns a draft: on the 60 MP ARW the 3456 px rendition held 27% less fine detail than a
  reduction of the full development (Laplacian RMS 13.99 against 19.22) and came back in 8 bits
  instead of 16. The full development is kept in the cache, so zooming in costs nothing more.
- **At fit size the picture is resampled to the exact device pixels it covers**, with
  high-quality interpolation, 80 ms after the layout settles. Letting the layer reduce the
  picture (trilinear filtering blends two half-size copies) is softer.
- **The photo is placed on whole device pixels**, so at 100% one photo pixel is one screen pixel
  with no smoothing by the compositor.
- **Colour space and bit depth are carried through.** Renditions keep the file's colour space
  (sRGB for the Sony HEIF, Display P3 for iPhone files and developed RAW) and stay deeper than
  8 bits when the source is; Core Animation colour-matches them to the display.

- **HDR is shown as HDR.** With "Show HDR" on (the default), files are decoded with
  `kCGImageSourceDecodeToHDR`; a picture whose content headroom exceeds 1 (an iPhone gain map, an
  HLG or PQ file) is drawn on a layer that asks the display for extended brightness. Renditions
  of an HDR picture are always 16 bits per channel. The histogram, the clipping figures and the
  sharpness map are computed from the standard-range decode, exactly as with HDR off, so they do
  not change with the switch. Turning HDR off decodes the photo again in standard range.

These rules are guarded by the `fidelity` end-to-end scenario. It captures the window, renders
the same file as a reference (every pixel decoded, reduced with high-quality resampling to the
photo's exact place and size) and compares the two: fine detail as Laplacian RMS, tone as the
mean difference of 16 × 16 block averages. Measured on the sample files, the screen holds 95–104%
of the reference detail at fit, at a wheel-zoomed size and at 100%, with tone within 1.1 / 255.

Zooming past 100% stops there once, so a gesture cannot land at 97% or 103% by accident, and the
zoom level is shown for a moment after every zoom gesture. The zoom runs from "fits the window"
to 800%; a photo smaller than the window is shown at 100%, not enlarged.

**The canvas alone holds the zoom.** The app keeps only what the canvas last reported (for the
toolbar) and sends it numbered commands (fit, 100%, a percentage); it never pushes a zoom state
back. Versions 1.2.0 to 1.2.2 kept a second copy, a "100%" flag in the app model, in step with the
canvas through callbacks. The zoom badge made SwiftUI update the canvas in the middle of a wheel
event, while that flag still held its old value, and the stale flag overwrote the new zoom: one
notch past 100% snapped the photo back to fit, then to the focus point. The tests missed it
because none of them scrolled past 100%. The `zoom` scenario now goes notch by notch from fit to
the limit and back. The same rule is applied to the photo list: it follows the grouping settings
themselves, not a switch in the Settings window that happened to call for a regroup.

When the photo changes, the zoom either returns to fit (default), stays with the same position
(zoom and position are stored per photo pixel and per photo size, so they carry over), or stays
and moves to the new photo's focus point once its metadata arrives.

A merged RAW + rendered pair shows the RAW by default, because it holds the most detail (on the
60 MP sample, about 12% more fine detail at 100% than the camera's HEIF) and its highlight range
can be shown in HDR. Settings can switch a pair to the camera's own file for the colours as shot.
The exposure analysis is the same either way, and so is the info panel except for bit depth,
colour profile and the HDR flag, which describe the file on screen. HDR and standard-range decodes
are cached under separate keys, so a decode that finishes after the HDR switch changed cannot be
shown in the wrong mode.

Known gaps: a developed ProRAW comes back from the system in 8 bits per channel (its HDR
rendition is widened to 16 bits for resampling, but the source precision is 8), and the embedded
preview shown for the first moments is always standard range.

### Memory policy

Look-ahead must never be the reason a Mac starts swapping, so it is sized to the machine and
checked against live conditions (`MemoryPolicy`):

| Physical memory | Picture cache | Preview cache | Previews ahead / behind |
| --- | ---: | ---: | ---: |
| under 12 GB | 320 MB | 48 MB | 3 / 2 |
| under 24 GB | 512 MB | 96 MB | 5 / 2 |
| under 48 GB | 768 MB | 160 MB | 8 / 2 |
| 48 GB and more | 1024 MB | 224 MB | 10 / 3 |

Before every speculative decode the app asks how much memory the system can still hand out and how
much the process already holds; if either is past its limit the decode is skipped. When macOS
reports memory pressure, every cache is emptied (the picture on screen is kept) and look-ahead
stays off until the pressure clears. Opening a photo suspends look-ahead until that photo is fully
on screen.

Two further measures keep the resting footprint low:

- **The map exists only while it can be seen.** MapKit holds roughly 260 MB while a map view is
  alive, so the Location section creates one only while it is expanded and scrolled into view,
  and drops it otherwise.
- **Freed blocks go back to the system.** Decoding and RAW analysis allocate and free blocks of
  100 MB and more, and the system allocator keeps such blocks cached inside the process. The app
  launches with `MallocLargeCache=0` (set through `LSEnvironment` in Info.plist), which returns
  them at once. `malloc_zone_pressure_relief` was tried first and had no effect on this cache.

Steady memory with one photo open, before and after these two measures:

| Situation | Before | After |
| --- | ---: | ---: |
| 60 MP HIF + ARW pair, RAW analysed | 268 MB | 107 MB |
| 60 MP HIF alone | 201 MB | 112 MB |
| Photo with GPS, Location section off screen or collapsed | 491 MB | 209 MB |
| Photo with GPS, map on screen | 489 MB | 455 MB |

Measured on a 64 GB Apple M5 Max, Release build, 16 pairs of 60 MP HIF + ARW:

| Arrow key | Before | After |
| --- | --- | --- |
| held (30 photos/s) | 11 of 15 photos never got a picture | every photo shows a picture at once |
| tapped (7 photos/s and slower) | all instant, full quality | unchanged |

Files without an embedded preview (rare for cameras; true of the synthetic demo photos) get no
look-ahead beyond ±2, because producing a preview would mean decoding the whole photo.

## Analysis methods

### Focus frame

Sony stores the focus frame centre and size in sensor pixels. FocusLens normalises them, applies
the EXIF orientation, and clamps to the image. The frame is drawn as corner brackets. EXIF
`SubjectArea` is a region the camera metered and focused within; it is drawn as a dashed rounded
rectangle and labelled approximate.

### Sharpness

For every 32 × 32 pixel cell of the luminance (photos 6000 pixels or longer on a side are measured
at half size, where noise is a quarter as strong and real edges are still one or two pixels wide):

- `G`: the 97th percentile of the gradient magnitude (central differences), the steepest steps.
- `C`: the brightness range of the cell, 2nd to 98th percentile.
- Noise `σ`: the mean squared Laplacian of pure noise is 20σ². For each of 16 brightness bands the
  flattest tenth of the cells shows what noise alone contributes, because noise grows with light.
  It is capped at 6 levels so that a frame with no flat area cannot pass its texture off as noise.
- No verdict: if `C` is not above `max(12, 10σ)`, the cell is *unknown*.
- Steepness: `√(G² − (3.7σ)²) / C`. A crisp edge gives about 1, an edge spread over eight pixels
  about 0.25.
- Score: steepness mapped linearly from 0.25 to the best detail in the frame (95th percentile,
  bounded to 0.6–1.0, so a frame with nothing sharp cannot promote its blur to "sharp").

Checked on a real f/2.8 portrait (`DSC01505`, person in focus, hall behind and carpet in front out
of focus): the share of scored cells marked sharp went from 97% to 22% from the developed RAW and
from 77% to 19% from the camera's HEIF; the person's head and coat are marked, the hall and the
carpet are soft. At 100% the shoes and the hem of the coat really are softer than the face, and
the map says so.

The Soft Areas overlay draws the same map from the other end: textured cells scoring below 0.35
are tinted, more strongly the lower they score, and the info panel states whether the focus frame
itself is sharp (0.55 and above), slightly soft, or soft. Cells without texture are never called
soft.

Known limits: out-of-focus point lights form discs with crisp rims, which are marked sharp; a
texture of random pixels fainter than the noise cap cannot be told from noise and gets no verdict;
measuring large photos at half size makes the map less sensitive to blur of a pixel or two.

### Clipping

Rendered image: a pixel is a clipped highlight when any channel is at least 253 of 255, and a
crushed shadow when every channel is at most 2.

Sensor (Bayer RAW only): cells of 4 × 4 photosites over the camera's own crop. A cell is saturated
when a photosite reaches 99% of the maker's linear maximum; it is lost in noise when its mean
signal above black is more than 12 stops below saturation. The map is rotated to display
orientation and combined with the rendered analysis to colour each clipped area as unrecoverable or
recoverable.

The 12-stop rule is a heuristic and is described as such in the app's documentation.

## Interface decisions

Made with the owner during design review:

- One window; arrow keys browse the folder.
- Capture time on top, in the largest text.
- Exposure as four large numbers without gauges or bars; the mode dial letter beside the title.
- The panel exists once and can be docked or floating; there is no separate status strip.
- Every section collapses and can be reordered by dragging; both are remembered.
- A single *Copy To* button with the destination chosen in Settings (default: Desktop).
- RAW + rendered pairs merge by default, switchable in Settings.
- The mouse wheel zooms by default; Settings can make it browse photos or do nothing.
- No tagging or rating.

Made by the implementer, open to change:

- A collapsed section shows a one-line summary of its content.
- 100% zoom from the toolbar centres on the exact focus frame when one exists.
- The Location section is hidden for photos without GPS.
- Dark appearance throughout, as is usual for photo tools.
- `B` toggles Shadows (the `D` key did not reach menu shortcuts reliably during testing).
- Copying a pair copies both files and keeps a shared base name; a clash appends " 2", " 3", ….
- Copying into the photo's own folder is refused.

### Toolbar and Settings

The toolbar switches are icons in three groups: focus (focus point, sharp areas, soft areas),
exposure (highlights, shadows) and display (guide lines, zoom, HDR). The zoom button shows the zoom on screen
and opens a slider from fit to 800%, presets, and what the zoom does when the photo changes.
Names and keys appear on hover. Settings
is four short pages (Photos, Interface, Controls, General) instead of one long form; where the
info panel sits and whether the filmstrip shows are chosen from small drawings of the window.

Guide lines are one switch (`G`) with a small menu beside it for the kind. There are three kinds,
one at a time: rule of thirds, equal parts, diagonals. A centre cross is not a fourth kind because
it is equal parts at 2 by 2; thirds is equal parts at 3 by 3 too, but it is the one people reach
for, so it keeps its own entry. Columns and rows are set apart, 2 to 20, with minus and plus
buttons in Settings › Interface, where each kind is drawn on a small photo; choosing a kind or
changing a count shows the guides, since that is what the change is for. The lines are positions
on the photo (`GuideLines` in the kit returns them as fractions), drawn by the canvas over the
photo's rectangle at a constant hairline width and snapped to device pixels, so they sit on the
same parts of the picture at any zoom. They are screen-only and never reach a copied file.

Appearance is one choice, dark grey or black, and it covers everything around the photo: the
canvas, the docked or floating info panel, the filmstrip, the toolbar and the seams between
them, which disappear in black so the window is one surface. Only the small things that float on
the photo (zoom badge, legend, arrows) stay translucent, since an opaque block would hide
picture. The Settings window is its own window and keeps the system look.

An option has one home. HDR on/off lives in the toolbar and on `R`, so it is not repeated in the
Settings window.

## Testing strategy

- **Unit tests** cover parsing (including truncated input), orientation maths, pairing, copying,
  and each analysis on synthetic images with known properties (blur falls monotonically, contrast
  does not matter, flat is unknown, noise is not sharp).
- **Real-file tests** assert known values of four private sample files and skip when absent.
- **End-to-end tests** drive the real app through scripted sessions and assert on its state and on
  the untouched photo folder. Window snapshots are kept for visual review.

## What is left open

- Focus frames for cameras other than Sony.
- A depth-of-field estimate; it needs the focus distance, which has not been verified in the
  sample files.
- Sensor-level analysis for linear DNG.
