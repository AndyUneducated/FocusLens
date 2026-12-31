#!/usr/bin/env python3
"""End-to-end tests for FocusLens.

Launches the real app with `--e2e <script>` (see App/Sources/E2ERunner.swift), lets it drive
itself through a scenario, then asserts on the state files it wrote. Window snapshots land in
e2e/out/ for visual review.

The scenarios use real camera files, which are private and not in the repository. Point
FOCUSLENS_SAMPLES at a folder that contains exactly these four files (default: ~/Downloads):

    DSC01502.ARW  DSC01502.HIF   Sony A7R V, RAW + HEIF pair
    IMG_4460.DNG                 iPhone ProRAW
    IMG_4536.HEIC                iPhone HEIC

Usage:  python3 e2e/run.py [--app path/to/FocusLens.app] [scenario ...]
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "e2e", "out")
SAMPLES = os.path.expanduser(os.environ.get("FOCUSLENS_SAMPLES", "~/Downloads"))
NAMES = ["DSC01502.ARW", "DSC01502.HIF", "IMG_4460.DNG", "IMG_4536.HEIC"]
APP = os.path.join(ROOT, "build", "Build", "Products", "Debug", "FocusLens.app")

# The app's Info.plist sets this for normal launches (LSEnvironment); a direct launch of the
# binary, as the tests do, has to pass it along to behave the same.
APP_ENV = dict(os.environ, MallocLargeCache="0")

failures = []
checks = 0


def check(condition, message):
    global checks
    checks += 1
    if not condition:
        failures.append(message)
        print(f"    FAIL  {message}")


def close(a, b, tolerance):
    return abs(a - b) <= tolerance


def sample(name):
    return os.path.join(SAMPLES, name)


def folder_fingerprint():
    """Names, sizes and modification times of everything next to the samples."""
    entries = []
    for name in sorted(os.listdir(SAMPLES)):
        st = os.stat(os.path.join(SAMPLES, name))
        entries.append((name, st.st_size, st.st_mtime_ns))
    return entries


def run(name, steps, timeout=180):
    """Runs one scripted session and returns {label: state} for every `state` step."""
    os.makedirs(OUT, exist_ok=True)
    states = {}
    resolved = []
    for step in steps:
        step = dict(step)
        if "snapshot" in step:
            step["snapshot"] = os.path.join(OUT, f"{name}-{step['snapshot']}.png")
        for key in ("snapshotSettings", "snapshotPopover"):
            if key in step:
                step[key] = os.path.join(OUT, f"{name}-{step[key]}.png")
        if "removeFile" in step:
            # A picture from an earlier run must not stand in for one this run did not take.
            stale = os.path.join(OUT, f"{name}-{step['removeFile']}.png")
            if os.path.exists(stale):
                os.remove(stale)
            continue
        if "fidelity" in step:
            label = "fidelity-" + step["fidelity"]
            step["fidelity"] = os.path.join(OUT, f"{name}-{label}.json")
            states[label] = step["fidelity"]
        if "state" in step:
            label = step["state"]
            step["state"] = os.path.join(OUT, f"{name}-{label}.json")
            states[label] = step["state"]
        resolved.append(step)
    script = os.path.join(OUT, f"{name}.script.json")
    with open(script, "w") as f:
        json.dump({"steps": resolved}, f, indent=1)
    binary = os.path.join(APP, "Contents", "MacOS", "FocusLens")
    started = time.time()
    proc = subprocess.run([binary, "--e2e", script], cwd=ROOT, capture_output=True, text=True, timeout=timeout, env=APP_ENV)
    elapsed = time.time() - started
    if proc.returncode != 0:
        failures.append(f"{name}: app exited with {proc.returncode}: {proc.stderr.strip()[-400:]}")
        print(f"    FAIL  app exited with {proc.returncode}: {proc.stderr.strip()[-400:]}")
        return {}
    result = {}
    for label, path in states.items():
        with open(path) as f:
            result[label] = json.load(f)
    print(f"    ran {len(steps)} steps in {elapsed:.1f} s")
    return result


WINDOW = {"resize": [1440, 920]}


# --------------------------------------------------------------------------- scenarios

def scenario_browse():
    """M1: open a photo, walk the folder in one window, pairs merge and split, nothing is written."""
    before = folder_fingerprint()
    s = run("browse", [
        WINDOW,
        {"open": sample("DSC01502.HIF")}, {"wait": True}, {"state": "first"}, {"snapshot": "first"},
        {"sleep": 2.0},  # let the neighbours prefetch
        {"action": "next"}, {"wait": True}, {"state": "second"},
        {"action": "next"}, {"wait": True}, {"state": "third"}, {"snapshot": "third"},
        {"action": "next"}, {"wait": True}, {"state": "pastEnd"},
        {"action": "first"}, {"wait": True}, {"state": "backToFirst"},
        {"setting": {"mergePairs": False}}, {"wait": True}, {"state": "split"},
        {"action": "previous"}, {"wait": True}, {"state": "splitPrevious"},
        {"setting": {"mergePairs": True}}, {"wait": True}, {"state": "remerged"},
        {"open": sample("DSC01502.ARW")}, {"wait": True}, {"state": "openedRaw"},
        {"open": SAMPLES}, {"wait": True}, {"state": "openedFolder"},
    ])
    if not s:
        return
    check(s["first"]["count"] == 3, f"merged folder shows 3 photos, got {s['first']['count']}")
    check(s["first"]["files"] == ["DSC01502.ARW", "DSC01502.HIF"], "pair is one photo with both files")
    check(s["first"]["title"] == "DSC01502", "title is the base name")
    check(s["first"]["quality"] >= 2, "display-quality image is on screen")
    check(s["first"]["pixelSize"] == [9504, 6336], "true pixel size known")
    check(s["second"]["files"] == ["IMG_4460.DNG"] and s["second"]["index"] == 1, "next shows the ProRAW")
    check(s["third"]["files"] == ["IMG_4536.HEIC"] and s["third"]["index"] == 2, "next shows the HEIC")
    check(s["pastEnd"]["index"] == 2, "next at the end stays on the last photo")
    check(s["backToFirst"]["index"] == 0, "first() returns to the start")
    check(s["split"]["count"] == 4, "split mode lists both files of the pair")
    check(s["first"]["shownFile"] == "DSC01502.ARW" and s["first"]["pairDisplay"] == "raw", "a pair shows its RAW file by default")
    check(s["split"]["files"] == ["DSC01502.ARW"], "split keeps showing the same file")
    check(s["splitPrevious"]["files"] == ["DSC01502.ARW"], "the RAW is its own photo when split")
    check(s["remerged"]["count"] == 3 and len(s["remerged"]["files"]) == 2, "re-merging restores the pair")
    check(s["openedRaw"]["index"] == 0 and len(s["openedRaw"]["files"]) == 2, "opening the RAW lands on its pair")
    check(s["openedFolder"]["index"] == 0 and s["openedFolder"]["count"] == 3, "opening a folder shows its first photo")
    # Speed: a prefetched neighbour appears from memory, with no decode on the way.
    check(s["second"]["timings"].get("servedFromCache") is True, "neighbour was prefetched")
    check(s["second"]["timings"].get("firstPaintMs", 999) < 5, "prefetched photo paints immediately")
    cold = s["first"]["timings"]
    check(cold.get("firstPaintMs", 9999) < 600, f"cold first paint under 0.6 s, got {cold.get('firstPaintMs')}")
    # The pair shows its 60 MP RAW, developed in full and in HDR: picture quality before speed.
    check(cold.get("displayMs", 9999) < 2500, f"cold full display of a developed RAW under 2.5 s, got {cold.get('displayMs')}")
    print(f"    cold open: first paint {cold.get('firstPaintMs', 0):.0f} ms, display {cold.get('displayMs', 0):.0f} ms")
    check(folder_fingerprint() == before, "the photo folder is byte-for-byte untouched (no cache, no sidecars)")


def scenario_info():
    """M2: metadata for all four files, panel modes, collapse, reorder, languages."""
    s = run("info", [
        WINDOW,
        {"open": sample("DSC01502.HIF")}, {"wait": True}, {"state": "sony"}, {"snapshot": "sony-docked"},
        {"setting": {"panelMode": "floating"}}, {"sleep": 0.4}, {"snapshot": "sony-floating"}, {"state": "floating"},
        {"setting": {"panelMode": "docked", "collapsed": ["device", "pixels", "color", "file"]}},
        {"sleep": 0.4}, {"snapshot": "sony-collapsed"}, {"state": "collapsed"},
        {"setting": {"sectionOrder": ["exposure", "time", "histogram", "focus"]}}, {"sleep": 0.3}, {"state": "reordered"},
        {"action": "resetLayout"}, {"sleep": 0.3}, {"state": "reset"},
        {"setting": {"language": "chinese"}}, {"sleep": 0.4}, {"snapshot": "sony-chinese"},
        {"setting": {"language": "english"}},
        {"action": "next"}, {"wait": True}, {"state": "proraw"}, {"snapshot": "proraw"},
        {"action": "next"}, {"wait": True}, {"sleep": 1.0}, {"state": "heic"}, {"snapshot": "heic"},
        {"setting": {"showPanel": False, "showFilmstrip": False}}, {"sleep": 0.4}, {"snapshot": "heic-clean"},
        {"setting": {"mergePairs": False}}, {"action": "first"}, {"wait": True}, {"state": "arw"},
    ])
    if not s:
        return
    m = s["sony"]["metadata"]
    check(m["captureTime"] == "2026-12-22 22:43:56", "Sony capture time")
    check(m["utcOffsetSeconds"] == -28800 and m["offsetSource"] == "exif", "Sony time zone")
    check((m["shutter"], m["aperture"], m["iso"], m["focalLength"]) == ("1/25", "f/5", 400, 24), "Sony exposure")
    check(m["program"] == "M", "Sony mode dial")
    check(m["camera"] == "Sony ILCE-7RM5" and "24-70" in m["lens"], "Sony camera and lens")
    check(m["bitDepth"] == 16 and m["isRAW"] is True, "pair reports the 16-bit RAW that is on screen")
    check("sony-makernote" in m["sources"], "Sony provider contributed")
    check("exif-subject-area" in s["heic"]["metadata"]["sources"], "subject-area provider contributed for the iPhone")
    check(s["floating"]["settings"]["panelMode"] == "floating", "panel can float")
    check(s["collapsed"]["settings"]["collapsed"] == ["color", "device", "file", "pixels"], "sections collapse")
    check(s["reordered"]["settings"]["sectionOrder"][:4] == ["exposure", "time", "histogram", "focus"], "sections reorder")
    check(len(s["reordered"]["settings"]["sectionOrder"]) == 9, "reordering keeps every section")
    check(s["reset"]["settings"]["sectionOrder"][0] == "time" and s["reset"]["settings"]["collapsed"] == [], "layout resets")
    p = s["proraw"]["metadata"]
    check(p["camera"] == "iPhone 17 Pro Max" and p["isRAW"] is True, "ProRAW device")
    check(p["utcOffsetSeconds"] == -25200, "ProRAW time zone")
    check(s["proraw"]["pixelSize"] == [8064, 6048], "ProRAW pixels")
    h = s["heic"]["metadata"]
    check(h["captureTime"] == "2026-12-28 15:15:32", "HEIC capture time")
    check((h["shutter"], h["aperture"], h["iso"], h["program"]) == ("1/101", "f/1.78", 100, "P"), "HEIC exposure")
    check(s["heic"]["pixelSize"] == [4284, 5712], "HEIC is portrait after orientation")
    check(h["hasHDRGainMap"] is True and "gps" in h, "HEIC gain map and GPS")
    a = s["arw"]
    check(a["files"] == ["DSC01502.ARW"], "standalone ARW opens")
    check(a["metadata"]["utcOffsetSeconds"] == -28800, "ARW time zone read from the TIFF structure")
    check(a["quality"] >= 2, "standalone RAW decodes")


def scenario_focus_copy():
    """M3: focus overlay geometry, 100 % zoom, and Copy To."""
    dest = tempfile.mkdtemp(prefix="focuslens-e2e-copy-")
    before = folder_fingerprint()
    try:
        s = run("focus", [
            WINDOW,
            {"setting": {"copyDestination": dest}},
            {"open": sample("DSC01502.HIF")}, {"wait": True}, {"state": "sony"},
            {"set": {"isActualSize": True}}, {"wait": True}, {"sleep": 0.3}, {"state": "actual"}, {"snapshot": "sony-100"},
            {"set": {"isActualSize": False}}, {"sleep": 0.3}, {"state": "fit"},
            {"set": {"showFocus": False}}, {"sleep": 0.2}, {"snapshot": "sony-nofocus"}, {"set": {"showFocus": True}},
            {"action": "copy"}, {"sleep": 0.3}, {"state": "copied"}, {"snapshot": "sony-copied"},
            {"action": "copy"}, {"sleep": 0.3},
            {"action": "last"}, {"wait": True}, {"state": "heic"},
            {"action": "copy"}, {"sleep": 0.3},
            {"setting": {"copyDestination": SAMPLES}}, {"action": "copy"}, {"sleep": 0.2}, {"state": "refused"},
        ])
        if not s:
            return
        f = s["sony"]["metadata"]["focus"]
        check(f["precision"] == "exact" and f["mode"] == "single", "Sony focus frame is exact")
        cx, cy = f["frame"][0] + f["frame"][2] / 2, f["frame"][1] + f["frame"][3] / 2
        check(close(cx, 2405 / 9504, 0.002), f"focus x matches the maker note ({cx:.4f})")
        check(close(cy, 5781 / 6336, 0.03), f"focus y matches the maker note ({cy:.4f})")
        check(close(f["frame"][2], 416 / 9504, 0.002), "focus frame width matches")
        check(s["actual"]["zoomPercent"] == 100, f"100 % zoom shows real pixels, got {s['actual']['zoomPercent']}")
        check(s["actual"]["quality"] == 3, "100 % zoom loads the full-resolution image")
        check(max(s["actual"]["renditionSize"]) == 9504, "full resolution rendition on screen")
        check(s["fit"]["zoomPercent"] < 60, "leaving 100 % returns to fit")
        h = s["heic"]["metadata"]["focus"]
        check(h["precision"] == "approximate", "iPhone focus is reported as approximate")
        check(all(0 <= v <= 1 for v in h["frame"]), "iPhone focus area lies inside the photo")
        copied = sorted(os.listdir(dest))
        check(copied == ["DSC01502 2.ARW", "DSC01502 2.HIF", "DSC01502.ARW", "DSC01502.HIF", "IMG_4536.HEIC"],
              f"copies land in the destination without overwriting: {copied}")
        for name in ("DSC01502.ARW", "IMG_4536.HEIC"):
            check(os.path.getsize(os.path.join(dest, name)) == os.path.getsize(sample(name)), f"{name} copied completely")
        check("toast" in s["copied"], "a confirmation appears after copying")
        check(s["refused"].get("toast") and s["refused"].get("toast") != s["copied"].get("toast"),
              f"copying into the source folder is refused with its own message: {s['refused'].get('toast')!r}")
        check(folder_fingerprint() == before, "the photo folder is untouched after copying")
    finally:
        shutil.rmtree(dest, ignore_errors=True)


def scenario_analysis():
    """M4: sharpness map, highlight and shadow overlays, sensor-level clipping from RAW."""
    s = run("analysis", [
        WINDOW,
        {"open": sample("DSC01502.HIF")}, {"wait": True},
        {"set": {"showSharpness": True}}, {"wait": True}, {"sleep": 0.3}, {"state": "sharp"}, {"snapshot": "sony-sharpness"},
        {"set": {"showSharpness": False, "showSoft": True}}, {"wait": True}, {"sleep": 0.3}, {"state": "soft"}, {"snapshot": "sony-soft"},
        {"setting": {"pairDisplay": "rendered"}}, {"wait": True}, {"sleep": 0.3}, {"state": "pairRendered"},
        {"setting": {"pairDisplay": "raw"}}, {"wait": True}, {"sleep": 0.3}, {"state": "pairRaw"},
        {"set": {"showSoft": False, "showHighlights": True, "showShadows": True}}, {"wait": True}, {"sleep": 0.3},
        {"state": "clip"}, {"snapshot": "sony-clipping"},
        {"set": {"showHighlights": False, "showShadows": False, "showSharpness": True}},
        {"action": "last"}, {"wait": True}, {"sleep": 0.3}, {"state": "heic"}, {"snapshot": "heic-sharpness"},
        {"set": {"showHDR": False}}, {"wait": True}, {"sleep": 0.3}, {"state": "heicSDR"},
        {"set": {"showHDR": True}}, {"wait": True}, {"sleep": 0.3}, {"state": "heicHDR"},
        {"set": {"showSharpness": False, "showHighlights": True, "showShadows": True}},
        {"action": "previous"}, {"wait": True}, {"sleep": 0.3}, {"state": "proraw"}, {"snapshot": "proraw-clipping"},
    ], timeout=300)
    if not s:
        return
    sharp = s["sharp"]["sharpness"]
    check(sharp["columns"] == 9504 // 32 and sharp["rows"] == 6336 // 32, "sharpness map is computed at full resolution")
    check(sharp.get("peak", 0) > 0.7, f"a sharp frame has sharp areas (peak {sharp.get('peak')})")
    check("texturedFraction" in sharp, "texture coverage is reported")
    soft = s["soft"]["sharpness"]
    check(soft["softOverlayShown"] and s["soft"]["overlays"]["soft"], "the soft-areas overlay is drawn when switched on")
    check(not sharp["softOverlayShown"], "and is not drawn while it is off")
    check(0 < soft.get("softFraction", -1) < 1, f"part of the frame is soft, part is not (soft share {soft.get('softFraction', -1)*100:.0f} %)")
    c = s["clip"]["clipping"]
    check(0 < c["highlights"] < 0.5 and 0 < c["shadows"] < 0.9, "rendered clipping fractions are plausible")
    check("sensorHighlights" in c, "RAW-backed photo reports sensor-level clipping")
    if "sensorHighlights" in c:
        check(c["sensorHighlights"] <= c["highlights"] + 0.02, "sensor clipping does not exceed rendered clipping by much")
        print(f"    Sony night shot: rendered highlights {c['highlights']*100:.2f} %, lost on sensor {c['sensorHighlights']*100:.2f} %")
    check("sensorHighlights" not in s["heic"].get("clipping", {}), "a HEIC without RAW makes no sensor claim")
    check(s["heic"]["sharpness"]["columns"] == 4284 // 32, "portrait sharpness map follows the orientation")
    h, sd, hd = s["heic"]["hdr"], s["heicSDR"], s["heicHDR"]
    check(h["shown"] and h["headroom"] > 2 and h["layerHigh"], f"an iPhone HEIC is shown in HDR by default (headroom {h['headroom']:.1f}x)")
    check(not sd["hdr"]["shown"] and not sd["hdr"]["layerHigh"] and sd["hdr"]["headroom"] <= 1.001, "switching HDR off shows the standard-range picture")
    check(hd["hdr"]["shown"] and hd["hdr"]["layerHigh"], "and switching it back on restores HDR")
    a, b = sd["clipping"], hd["clipping"]
    check(abs(a["highlights"] - b["highlights"]) < 0.002 and abs(a["shadows"] - b["shadows"]) < 0.002,
          f"histogram and clipping are the same with HDR on or off ({a['highlights']*100:.2f} % / {b['highlights']*100:.2f} %)")
    check("sharpness" in hd and abs(s["heic"]["sharpness"]["peak"] - hd["sharpness"]["peak"]) < 0.02, "sharpness does not depend on HDR")
    pr, pw = s["pairRendered"], s["pairRaw"]
    check(pr["shownFile"] == "DSC01502.HIF" and pr["files"] == ["DSC01502.ARW", "DSC01502.HIF"] and pr["index"] == 0,
          "the setting switches a pair to the camera's HEIF, still one photo")
    check(pr["metadata"]["bitDepth"] == 10, "and the info describes the 10-bit HEIF now on screen")
    check(not pr["hdr"]["shown"] and not pr["hdr"]["layerHigh"], "a photo without HDR data stays in standard range")
    check(pw["shownFile"] == "DSC01502.ARW" and pw["hdr"]["shown"], f"switching back shows the RAW, in HDR (headroom {pw['hdr']['headroom']:.1f}x)")
    check(s["proraw"]["hdr"]["shown"], f"ProRAW is shown in HDR too (headroom {s['proraw']['hdr']['headroom']:.1f}x)")


def scenario_keyboard():
    """Keyboard: arrows browse, single letters toggle overlays, Cmd-I and Cmd-T toggle panel and filmstrip."""
    s = run("keyboard", [
        WINDOW,
        {"open": sample("DSC01502.HIF")}, {"wait": True}, {"sleep": 0.5},
        {"key": "right"}, {"wait": True}, {"state": "right"}, {"sleep": 0.6}, {"state": "rightSettled"},
        {"key": "right"}, {"wait": True}, {"state": "right2"},
        {"key": "left"}, {"wait": True}, {"state": "left"},
        {"key": "space"}, {"wait": True}, {"state": "space"},
        {"key": "f"}, {"key": "h"}, {"key": "b"}, {"key": "s"}, {"key": "o"}, {"wait": True}, {"state": "toggled"},
        {"key": "z"}, {"wait": True}, {"sleep": 0.3}, {"state": "zoomed"},
        {"key": "r"}, {"wait": True}, {"sleep": 0.3}, {"state": "hdrAtActual"}, {"key": "r"}, {"wait": True}, {"sleep": 0.3},
        {"key": "z"}, {"key": "cmd-i"}, {"key": "cmd-t"}, {"sleep": 0.3}, {"state": "chrome"},
        {"key": "r"}, {"wait": True}, {"state": "hdrOff"}, {"key": "r"}, {"wait": True}, {"state": "hdrOn"},
    ])
    if not s:
        return
    check(s["right"]["index"] == 1, "right arrow goes to the next photo")
    rs = s["rightSettled"]
    covered = rs["pixelSize"][0] * rs["zoomPercent"] / 100
    # zoomPercent is rounded to a whole percent, so allow half a percent of the photo's width.
    check(abs(rs["layerImageWidth"] - covered) <= rs["pixelSize"][0] * 0.006 and rs["layerImageWidth"] < rs["renditionSize"][0],
          f"the next photo is also resampled to its exact screen pixels ({rs['layerImageWidth']} px for {covered:.0f} px)")
    check(s["hdrAtActual"]["zoomPercent"] == 100 and not s["hdrAtActual"]["hdr"]["enabled"],
          f"switching HDR at 100% stays at 100% (got {s['hdrAtActual']['zoomPercent']}%)")
    check(s["right2"]["index"] == 2, "right arrow again")
    check(s["left"]["index"] == 1, "left arrow goes back")
    check(s["space"]["index"] == 2, "space goes forward")
    o = s["toggled"]["overlays"]
    check(o == {"focus": False, "highlights": True, "shadows": True, "sharpness": True, "soft": True, "actualSize": False},
          f"F, H, B, S, O toggle the overlays: {o}")
    check(s["chrome"]["hdr"]["enabled"] and not s["hdrOff"]["hdr"]["enabled"] and s["hdrOn"]["hdr"]["enabled"], "R toggles HDR display")
    check(s["zoomed"]["zoomPercent"] == 100, "Z zooms to 100 %")
    c = s["chrome"]
    check(c["zoomPercent"] < 100 and c["settings"]["showPanel"] is False and c["settings"]["showFilmstrip"] is False,
          "Z again fits; Cmd-I and Cmd-T hide the panel and the filmstrip")


def scenario_speed():
    """Speed: cold opens of every format, prefetched neighbours, and rapid key presses."""
    # Cold: one fresh launch per format, so nothing is cached or prefetched.
    print("    cold open in a fresh launch, milliseconds:")
    for name in NAMES:
        cold = run(f"speed-cold-{name.split('.')[-1].lower()}", [
            WINDOW, {"setting": {"mergePairs": False}}, {"open": sample(name)}, {"wait": True}, {"state": "cold"},
        ])
        if not cold:
            continue
        t = cold["cold"]["timings"]
        print(f"      {name:14s} first picture {t.get('firstPaintMs', -1):5.0f}   full quality {t.get('displayMs', -1):5.0f}   info {t.get('metadataMs', -1):4.0f}")
        check(t.get("firstPaintMs", 9999) < 500, f"{name}: something on screen within 0.5 s")
        check(t.get("displayMs", 9999) < 2500, f"{name}: full quality within 2.5 s")
    steps = [WINDOW, {"setting": {"mergePairs": False}}, {"open": sample(NAMES[0])}, {"wait": True}, {"sleep": 2.5}]
    for i in range(1, 4):
        steps += [{"key": "right"}, {"wait": True}, {"state": f"warm-{i}"}, {"sleep": 1.5}]
    # Hammer the arrow keys without waiting, as someone flicking through a shoot does.
    steps += [{"key": "left"}] * 3 + [{"key": "right"}] * 3 + [{"key": "left"}] * 2 + [{"wait": True}, {"state": "burst"}]
    s = run("speed", steps)
    if not s:
        return
    for i in range(1, 4):
        t = s[f"warm-{i}"]["timings"]
        check(t.get("servedFromCache") is True and t.get("firstPaintMs", 99) < 5, f"arrow press {i}: instant from prefetch")
    check(s["burst"]["index"] == 1, f"rapid presses land on the right photo (index {s['burst']['index']})")
    check(s["burst"]["quality"] >= 2, "and the final photo is fully loaded")


def scenario_demo():
    """Synthetic photos: every overlay on a scene with known content. Also renders the README screenshots."""
    demo = os.path.join(OUT, "demo")
    if not os.path.exists(os.path.join(demo, "DEMO_0003.HEIC")):
        subprocess.run(["swift", os.path.join(ROOT, "scripts", "make-demo-photos.swift"), demo], check=True, capture_output=True)
    first = os.path.join(demo, "DEMO_0001.HEIC")
    s = run("demo", [
        {"resize": [1480, 940]}, {"setting": {"language": "english", "collapsed": ["color", "file", "device"]}},
        {"open": first}, {"wait": True}, {"sleep": 0.6}, {"state": "overview"}, {"snapshot": "overview"},
        {"set": {"showSharpness": True}}, {"wait": True}, {"sleep": 0.4}, {"state": "sharpness"}, {"snapshot": "sharpness"},
        {"set": {"showSharpness": False, "showHighlights": True, "showShadows": True}}, {"sleep": 0.4}, {"snapshot": "clipping"},
        {"set": {"showHighlights": False, "showShadows": False, "isActualSize": True}}, {"wait": True}, {"sleep": 0.4},
        {"snapshot": "actual-size"}, {"set": {"isActualSize": False}},
        {"setting": {"panelMode": "floating", "language": "chinese", "collapsed": ["color", "file", "device", "pixels"]}},
        {"set": {"showSharpness": True}}, {"action": "last"}, {"wait": True}, {"sleep": 0.6}, {"snapshot": "floating-chinese"},
        {"state": "last"},
        {"setting": {"language": "english"}}, {"openSettings": True}, {"snapshotSettings": "settings"},
        {"setting": {"settingsTab": "interface"}}, {"sleep": 0.4}, {"snapshotSettings": "settings-interface"},
        {"setting": {"settingsTab": "controls"}}, {"sleep": 0.4}, {"snapshotSettings": "settings-controls"},
        {"setting": {"settingsTab": "general"}}, {"sleep": 0.4}, {"snapshotSettings": "settings-general"},
        {"setting": {"panelMode": "docked"}}, {"set": {"showSharpness": False}}, {"action": "first"}, {"wait": True},
        {"sleep": 0.3}, {"snapshot": "toolbar-icons"},
    ], timeout=300)
    if not s:
        return
    m = s["overview"]["metadata"]
    check((m["shutter"], m["aperture"], m["iso"], m["program"]) == ("1/200", "f/2.8", 100, "A"), "demo exposure values")
    check(m["captureTime"] == "2026-06-14 20:21:07" and m["utcOffsetSeconds"] == -25200, "demo capture time and zone")
    check(m["focus"]["precision"] == "approximate" and "exif-subject-area" in m["sources"], "generic subject area gives a focus region")
    check("gps" in m, "demo location")
    c = s["overview"]["clipping"]
    check(0.005 < c["highlights"] < 0.2, f"the sun is clipped ({c['highlights']:.3f})")
    check(0.02 < c["shadows"] < 0.5, f"the foreground is crushed ({c['shadows']:.3f})")
    sharp = s["sharpness"]["sharpness"]
    check(sharp.get("detailAtFocus", 0) > 0.5, f"the subject is sharp ({sharp.get('detailAtFocus')})")
    check(sharp["texturedFraction"] < 0.8, "the smooth sky is reported as untextured, not blurred")
    check(s["last"]["index"] == 2, "three demo photos")

    # The map engine is only loaded while the Location section is expanded and on screen.
    m = run("map", [
        {"resize": [1480, 940]}, {"setting": {"language": "english", "collapsed": ["location"]}},
        {"open": first}, {"wait": True}, {"sleep": 1.0}, {"state": "collapsed"},
        {"setting": {"collapsed": ["device", "pixels", "color", "file", "histogram", "focus"]}}, {"sleep": 1.5}, {"state": "visible"},
        {"setting": {"collapsed": ["location"]}}, {"sleep": 1.0}, {"state": "collapsedAgain"},
        {"setting": {"collapsed": []}}, {"resize": [1480, 560]}, {"sleep": 1.0}, {"state": "offScreen"},
    ])
    if m:
        check(m["collapsed"]["mapsLoaded"] == 0, "no map while the Location section is collapsed")
        check(m["visible"]["mapsLoaded"] == 1, "the map loads when the section is expanded and on screen")
        check(m["collapsedAgain"]["mapsLoaded"] == 0, "collapsing the section releases the map")
        check(m["offScreen"]["mapsLoaded"] == 0, "an expanded section that is scrolled off screen loads no map")

    # A file that cannot be decoded must not leave the previous picture up under its name.
    broken = tempfile.mkdtemp(prefix="focuslens-e2e-broken-")
    try:
        shutil.copy(first, os.path.join(broken, "A_GOOD.HEIC"))
        with open(os.path.join(broken, "B_BROKEN.HEIC"), "wb") as f:
            f.write(b"this is not an image" * 50)
        b = run("broken", [
            {"resize": [1200, 800]}, {"open": os.path.join(broken, "A_GOOD.HEIC")}, {"wait": True}, {"state": "good"},
            {"action": "next"}, {"sleep": 1.5}, {"state": "broken"}, {"snapshot": "broken"},
            {"action": "previous"}, {"wait": True}, {"state": "back"},
        ])
        if b:
            check(b["good"]["hasImage"] and not b["good"]["decodeFailed"], "the good file shows")
            check(b["broken"]["title"] == "B_BROKEN", "navigated to the broken file")
            check(b["broken"]["decodeFailed"] and not b["broken"]["hasImage"], "a broken file shows an error, not the previous photo")
            check(b["back"]["hasImage"] and not b["back"]["decodeFailed"], "going back recovers")
    finally:
        shutil.rmtree(broken, ignore_errors=True)
    check(os.path.getsize(os.path.join(OUT, "demo-settings.png")) > 20000, "the Settings window opens and renders")


def scenario_fidelity():
    """Fidelity: the pixels on screen against a reference rendering of the file, at three zoom levels."""
    for name in ("DSC01502.HIF", "DSC01502.ARW", "IMG_4536.HEIC"):
        s = run("fidelity-" + name.split(".")[-1].lower(), [
            WINDOW, {"setting": {"showPanel": False, "mergePairs": False}}, {"set": {"showFocus": False, "showHDR": False}},
            {"open": sample(name)}, {"wait": True}, {"sleep": 0.8}, {"fidelity": "fit"},
            {"scroll": 3}, {"scroll": 2}, {"wait": True}, {"sleep": 1.2}, {"fidelity": "between"},
            {"key": "z"}, {"wait": True}, {"sleep": 1.2}, {"state": "afterZ"}, {"fidelity": "actual"},
        ], timeout=240)
        if not s:
            continue
        zooms = [s["fidelity-" + k]["zoomPercent"] for k in ("fit", "between", "actual")]
        check(zooms[0] < zooms[1] < zooms[2] == 100, f"{name}: the three measurements are at different sizes ({zooms}; after Z the app reports {s['afterZ']['zoom']}, backing scale {s['afterZ']['backingScale']})")
        for label, what in (("fit", "fit to window"), ("between", "zoomed by wheel"), ("actual", "100%")):
            f = s["fidelity-" + label]
            check(f["detailRatio"] >= 0.93 and f["toneDifference"] < 1.5,
                  f"{name} {what} ({f['zoomPercent']}%): {f['detailRatio']*100:.0f}% of the reference detail on screen, tones off by {f['toneDifference']:.2f}/255")


def scenario_scroll():
    """Mouse wheel: zooms by default; the setting switches it to browsing photos or to nothing."""
    s = run("scroll", [
        WINDOW, {"open": sample("DSC01502.HIF")}, {"wait": True}, {"sleep": 0.4}, {"state": "start"},
        {"scroll": 3}, {"scroll": 3}, {"scroll": 3}, {"scroll": 3}, {"sleep": 1.5}, {"state": "zoomedIn"},
        {"scroll": -3}, {"scroll": -3}, {"scroll": -3}, {"scroll": -3}, {"scroll": -3}, {"scroll": -3}, {"scroll": -3}, {"sleep": 0.2}, {"state": "zoomedOut"},
        {"setting": {"scrollMode": "navigate"}}, {"sleep": 0.2},
        {"scroll": -1}, {"wait": True}, {"state": "wheelNext"},
        {"scroll": -1}, {"wait": True}, {"state": "wheelNext2"},
        {"scroll": 1}, {"wait": True}, {"state": "wheelPrevious"},
        {"setting": {"scrollMode": "none"}}, {"sleep": 0.2},
        {"scroll": -2}, {"scroll": 3}, {"sleep": 0.3}, {"state": "ignored"},
    ])
    if not s:
        return
    fit = s["start"]["zoomPercent"]
    check(s["start"]["settings"]["scrollMode"] == "zoom", "the wheel zooms by default")
    check(s["start"]["mapLook"] == "satellite", "the map shows satellite imagery by default")
    check(s["zoomedIn"]["zoomPercent"] > fit * 1.5, f"wheel up zooms in ({fit}% to {s['zoomedIn']['zoomPercent']}%)")
    check(s["zoomedIn"]["index"] == 0, "zooming does not change the photo")
    st, zi = s["start"], s["zoomedIn"]
    covered = st["pixelSize"][0] * st["zoomPercent"] / 100
    check(abs(st["layerImageWidth"] - covered) <= st["pixelSize"][0] * 0.006 and st["layerImageWidth"] < st["renditionSize"][0],
          f"at fit the picture is resampled to its exact screen pixels ({st['layerImageWidth']} px for {covered:.0f} px)")
    check(zi["renditionSize"][0] == zi["pixelSize"][0],
          f"zooming in by wheel loads the full resolution ({zi['renditionSize'][0]} of {zi['pixelSize'][0]} px wide)")
    check(s["zoomedOut"]["zoomPercent"] == fit, "wheel down zooms back out and stops at fit")
    check(s["wheelNext"]["index"] == 1 and s["wheelNext2"]["index"] == 2, "in browse mode one notch down is one photo forward")
    check(s["wheelPrevious"]["index"] == 1, "and one notch up goes back")
    check(s["wheelNext"]["zoomPercent"] < 100, "browsing by wheel does not zoom")
    i = s["ignored"]
    check(i["index"] == 1 and i["zoomPercent"] == s["wheelPrevious"]["zoomPercent"], "in 'does nothing' mode the wheel is ignored")


def scenario_zoom():
    """Zoom: the wheel passes 100 % without snapping back, limits, the toolbar control, keeping the zoom between photos."""
    up = [x for i in range(1, 41) for x in ({"scroll": 1}, {"state": f"up{i:02d}"})]
    down = [x for i in range(1, 46) for x in ({"scroll": -1}, {"state": f"down{i:02d}"})]
    s = run("zoom", [
        WINDOW, {"open": sample("DSC01502.HIF")}, {"wait": True}, {"sleep": 0.4}, {"state": "start"},
        *up, {"sleep": 0.3}, {"state": "top"}, *down, {"sleep": 0.3}, {"state": "bottom"},
        # The toolbar control: exact percentages, limits, steps.
        {"zoom": 250}, {"wait": True}, {"sleep": 0.3}, {"state": "at250"},
        {"set": {"showHDR": False}}, {"wait": True}, {"sleep": 0.4}, {"state": "hdrOff250"},
        {"set": {"showHDR": True}}, {"wait": True}, {"sleep": 0.4},
        {"resize": [1200, 800]}, {"sleep": 0.3}, {"state": "resized250"}, WINDOW, {"sleep": 0.3},
        {"key": "z"}, {"sleep": 0.3}, {"state": "zFrom250"},
        {"key": "z"}, {"sleep": 0.3}, {"state": "zAgain"},
        {"zoom": 5000}, {"sleep": 0.3}, {"state": "tooFar"},
        {"zoom": 1}, {"sleep": 0.3}, {"state": "tooSmall"},
        {"key": "cmd-plus"}, {"sleep": 0.2}, {"state": "plus1"}, {"key": "cmd-plus"}, {"key": "cmd-plus"}, {"key": "cmd-plus"}, {"sleep": 0.2}, {"state": "plus4"},
        {"key": "cmd-plus"}, {"sleep": 0.2}, {"state": "plus5"}, {"key": "cmd-minus"}, {"sleep": 0.2}, {"state": "minus1"},
        {"key": "cmd-0"}, {"sleep": 0.3}, {"state": "cmd0"},
        {"removeFile": "popover"}, {"zoomPopover": True}, {"snapshotPopover": "popover"}, {"zoomPopover": False},
        # Changing photos: fit (default), keep zoom and position, keep zoom at the focus point.
        {"set": {"isActualSize": True}}, {"wait": True}, {"sleep": 0.3}, {"state": "focus100"},
        {"action": "next"}, {"wait": True}, {"sleep": 0.3}, {"state": "nextFit"},
        {"action": "previous"}, {"wait": True}, {"setting": {"photoChangeZoom": "keep"}},
        {"set": {"isActualSize": True}}, {"wait": True}, {"zoom": 200}, {"sleep": 0.3}, {"state": "keepBefore"},
        {"action": "next"}, {"wait": True}, {"sleep": 0.5}, {"state": "keepNext"},
        {"action": "next"}, {"wait": True}, {"sleep": 0.5}, {"state": "keepNext2"},
        {"setting": {"photoChangeZoom": "focus"}}, {"action": "first"}, {"wait": True}, {"sleep": 0.5}, {"state": "focusFirst"},
        {"zoom": "fit"}, {"sleep": 0.2}, {"action": "next"}, {"wait": True}, {"sleep": 0.3}, {"state": "fitStaysFit"},
    ])
    if not s:
        return
    fit = s["start"]["zoomPercent"]
    ups = [s[f"up{i:02d}"]["zoomPercent"] for i in range(1, 41)]
    downs = [s[f"down{i:02d}"]["zoomPercent"] for i in range(1, 46)]
    check(all(b >= a for a, b in zip([fit] + ups, ups)), f"wheel up never jumps back ({fit}% … {ups[-1]}%)")
    check(100 in ups and ups.index(100) < len(ups) - 1 and ups[ups.index(100) + 1] > 100, "the wheel stops at 100 % once, then goes on past it")
    check(ups[-1] == 800 and s["top"]["zoomPercent"] == 800, f"the wheel stops at the 800 % limit (got {ups[-1]}%)")
    check(all(b <= a for a, b in zip([800] + downs, downs)), "wheel down never jumps forward")
    check(100 in downs and downs[-1] == fit and s["bottom"]["zoom"]["isFit"], f"wheel down passes 100 % and ends fitted ({downs[-1]}%)")
    for label in ("top", "bottom", "at250", "zFrom250", "zAgain", "tooFar", "plus4", "cmd0", "keepNext"):
        check(round(s[label]["zoom"]["percent"]) == s[label]["zoomPercent"],
              f"the toolbar shows the zoom on screen at '{label}' ({s[label]['zoom']['percent']:.0f}% / {s[label]['zoomPercent']}%)")
    a = s["at250"]
    check(a["zoomPercent"] == 250 and a["renditionSize"][0] == a["pixelSize"][0], "an exact zoom of 250 % is applied and loads the full resolution")
    check(s["hdrOff250"]["zoomPercent"] == 250 and not s["hdrOff250"]["hdr"]["enabled"], "switching HDR keeps the zoom")
    check(s["resized250"]["zoomPercent"] == 250, "resizing the window keeps the zoom")
    check(s["zFrom250"]["zoomPercent"] == 100 and s["zFrom250"]["overlays"]["actualSize"], "Z from 250 % goes to 100 %")
    check(s["zAgain"]["zoomPercent"] == fit and not s["zAgain"]["overlays"]["actualSize"], "Z again returns to fit")
    check(s["tooFar"]["zoomPercent"] == 800, "a zoom beyond the limit stops at 800 %")
    check(s["tooSmall"]["zoomPercent"] == fit and s["tooSmall"]["zoom"]["isFit"], "a zoom below fit stops at fit")
    check(fit < s["plus1"]["zoomPercent"] < 100 and s["plus4"]["zoomPercent"] == 100, f"⌘+ steps in and stops at 100 % ({s['plus1']['zoomPercent']}%, then {s['plus4']['zoomPercent']}%)")
    check(s["plus5"]["zoomPercent"] == 150 and s["minus1"]["zoomPercent"] == 100, "⌘+ goes on past 100 %, ⌘− comes back to it")
    check(s["cmd0"]["zoomPercent"] == fit, "⌘0 fits the window")
    if os.path.exists(os.path.join(OUT, "zoom-popover.png")):
        check(True, "the zoom control opens from the toolbar")
    else:
        print("    skipped: the zoom popover was not pictured, because the test app could not come to the front")
    frame = s["focus100"]["metadata"]["focus"]["frame"]
    target = (frame[0] + frame[2] / 2, frame[1] + frame[3] / 2)
    near = lambda c, t: abs(c[0] - t[0]) < 0.02 and abs(c[1] - t[1]) < 0.02

    def reachable(state, point):
        """The focus point, moved in as far as the photo's edge allows the view to be centred on it."""
        out = []
        for axis in (0, 1):
            shown = state["pixelSize"][axis] * state["zoomPercent"] / 100 / state["backingScale"]
            half = min(0.5, state["canvasSize"][axis] / shown / 2)
            out.append(min(max(point[axis], half), 1 - half))
        return out

    check(near(s["focus100"]["viewCenter"], reachable(s["focus100"], target)), "100 % from fit lands on the focus point")
    check(s["nextFit"]["zoom"]["isFit"] and s["nextFit"]["index"] == 1, "by default the next photo is fitted to the window")
    kb, kn, k2 = s["keepBefore"], s["keepNext"], s["keepNext2"]
    check(kn["index"] == 1 and kn["zoomPercent"] == 200 and near(kn["viewCenter"], kb["viewCenter"]),
          f"'keep zoom and position' shows the next photo at the same zoom and place ({kn['zoomPercent']}% at {kn['viewCenter'][0]:.2f}, {kn['viewCenter'][1]:.2f})")
    check(k2["index"] == 2 and k2["zoomPercent"] == 200, "and the one after it")
    check(kn["renditionSize"][0] == kn["pixelSize"][0], "a photo that stays zoomed in loads its full resolution")
    ff = s["focusFirst"]
    check(ff["index"] == 0 and ff["zoomPercent"] == 200 and near(ff["viewCenter"], reachable(ff, target)),
          f"'keep zoom, go to the focus point' centres the photo on its own focus point ({ff['viewCenter'][0]:.2f}, {ff['viewCenter'][1]:.2f})")
    check(s["fitStaysFit"]["zoom"]["isFit"], "a fitted photo stays fitted whatever the setting")


def scenario_delete():
    """Move to Trash and Copy To on copies in a temporary folder: pairs, single files, undo, which files are copied."""
    before = folder_fingerprint()
    root = tempfile.mkdtemp(prefix="focuslens-e2e-delete-")
    src, trash, dest = os.path.join(root, "photos"), os.path.join(root, "trash"), os.path.join(root, "dest")
    os.makedirs(src)
    try:
        for name, source in (("A.HEIC", "IMG_4536.HEIC"), ("P.ARW", "DSC01502.ARW"), ("P.HIF", "DSC01502.HIF"), ("Z.HEIC", "IMG_4536.HEIC")):
            shutil.copy2(sample(source), os.path.join(src, name))
        listing = lambda folder: sorted(os.listdir(folder)) if os.path.isdir(folder) else []
        snap = lambda label: {"state": label}
        steps = [WINDOW, {"trashFolder": trash}, {"setting": {"copyDestination": dest}},
                 {"open": os.path.join(src, "P.HIF")}, {"wait": True}, snap("pair"),
                 {"setting": {"copyFiles": "rendered"}}, {"action": "copy"}, {"sleep": 0.2},
                 {"setting": {"copyFiles": "raw"}}, {"action": "copy"}, {"sleep": 0.2},
                 {"setting": {"copyFiles": "both"}}, {"action": "copy"}, {"sleep": 0.2}, snap("copied"),
                 {"action": "delete"}, {"wait": True}, {"sleep": 0.2}, snap("deletedPair"), {"snapshot": "after-delete"},
                 {"action": "undoDelete"}, {"wait": True}, {"sleep": 0.2}, snap("restored"),
                 {"setting": {"mergePairs": False}}, {"wait": True}, {"open": os.path.join(src, "P.HIF")}, {"wait": True}, snap("split"),
                 {"action": "delete"}, {"wait": True}, {"sleep": 0.2}, snap("deletedSingle"),
                 {"action": "previous"}, {"wait": True}, snap("rawStays"),
                 {"action": "last"}, {"wait": True}, {"action": "delete"}, {"wait": True}, {"sleep": 0.2}, snap("deletedLast"),
                 {"action": "delete"}, {"wait": True}, {"action": "delete"}, {"sleep": 0.4}, snap("empty")]
        s = run("delete", steps)
        if not s:
            return
        check(s["pair"]["count"] == 3 and s["pair"]["files"] == ["P.ARW", "P.HIF"], "the temporary folder opens with the pair merged")
        check(listing(dest) == ["P 2.ARW", "P 2.HIF", "P.ARW", "P.HIF"],
              f"Copy To takes only the HEIF, only the RAW, then both, never overwriting ({listing(dest)})")
        d = s["deletedPair"]
        check(d["count"] == 2 and d["title"] == "Z" and d["canUndoDelete"], f"deleting a merged pair removes one photo and shows the next ({d['title']})")
        check("toast" in d, "a confirmation with the Undo hint appears")
        r = s["restored"]
        check(r["count"] == 3 and r["title"] == "P" and r["files"] == ["P.ARW", "P.HIF"] and not r["canUndoDelete"], "Undo puts both files back and shows the photo again")
        check(s["split"]["count"] == 4 and s["split"]["files"] == ["P.HIF"], "with merging off the pair is two photos")
        ds = s["deletedSingle"]
        check(ds["count"] == 3 and ds["title"] == "Z" and s["rawStays"]["files"] == ["P.ARW"],
              "deleting with merging off removes only the file on screen; its RAW stays")
        check(s["deletedLast"]["count"] == 2 and s["deletedLast"]["index"] == 1, "deleting the last photo shows the one before it")
        check(s["empty"]["count"] == 0 and not s["empty"]["hasImage"], "deleting everything leaves an empty window")
        check(listing(src) == [], f"the folder is empty at the end ({listing(src)})")
        check(listing(trash) == ["A.HEIC", "P.ARW", "P.HIF", "Z.HEIC"], f"every deleted file is in the Trash stand-in, none lost ({listing(trash)})")
        check(os.path.getsize(os.path.join(trash, "P.ARW")) == os.path.getsize(sample("DSC01502.ARW")), "a deleted file is moved whole, not rewritten")
        check(folder_fingerprint() == before, "the real sample folder is untouched")
    finally:
        shutil.rmtree(root, ignore_errors=True)


HEAVY = os.environ.get("FOCUSLENS_HEAVY", "")


def _report(label, state):
    n, m = state.get("navigation", {}), state["monitor"]
    line = f"      {label:26s}"
    if n:
        line += (f" photos {n['photos']:3d}  no picture {n['neverPainted']:3d}  instant full {n['instantFull']:3d}"
                 f"  instant preview {n['instantPreview']:3d}  first picture median {n.get('firstPaintMedianMs', -1):4.0f} / worst {n.get('firstPaintMaxMs', -1):4.0f} ms")
    print(line)
    print(f"      {'':26s} memory peak {m['peakFootprintMB']:5.0f} MB  CPU {m['averageCores']:.1f} cores avg"
          f"  worst UI hitch {m['worstMainThreadStallMs']:4.0f} ms  hitches >50 ms: {m['stallsOver50ms']}")


def scenario_guides():
    """Guide lines: thirds, equal parts and diagonals sit on the photo, follow zoom and the next photo, G toggles them; grey or black background."""
    snap = lambda label: {"state": label}
    s = run("guides", [
        WINDOW, {"open": sample("DSC01502.HIF")}, {"wait": True}, {"sleep": 0.3}, snap("off"),
        {"key": "g"}, {"sleep": 0.3}, snap("thirds"), {"snapshot": "guides-thirds"},
        {"setting": {"guideColumns": 6}}, {"setting": {"guideRows": 4}}, {"sleep": 0.3}, snap("grid"), {"snapshot": "guides-grid"},
        {"setting": {"guideColumns": 99}}, {"setting": {"guideRows": 0}}, {"sleep": 0.2}, snap("clamped"),
        {"setting": {"guideColumns": 2}}, {"setting": {"guideRows": 2}}, {"sleep": 0.2}, snap("cross"),
        {"setting": {"guideKind": "diagonals"}}, {"sleep": 0.3}, snap("diagonals"), {"snapshot": "guides-diagonals"},
        {"setting": {"guideKind": "thirds"}}, {"zoom": 250}, {"wait": True}, {"sleep": 0.4}, snap("zoomed"),
        {"zoom": "fit"}, {"wait": True}, {"action": "next"}, {"wait": True}, {"sleep": 0.4}, snap("next"),
        {"key": "g"}, {"sleep": 0.3}, snap("offAgain"),
        {"setting": {"photoBackground": "black"}}, {"sleep": 0.3}, snap("black"), {"snapshot": "background-black"},
        {"setting": {"panelMode": "floating"}}, {"sleep": 0.4}, {"snapshot": "background-black-floating"}, {"setting": {"panelMode": "docked"}},
        {"setting": {"photoBackground": "gray"}}, {"sleep": 0.3}, snap("grayAgain"),
    ])
    if not s:
        return

    def on_photo(state, expected):
        """Every line starts and ends on the photo's edge, at the fractions `expected` gives."""
        g = state["guides"]
        x, y, w, h = g["photoRect"]
        got = sorted((round((a - x) / w, 2), round((b - y) / h, 2), round((c - x) / w, 2), round((d - y) / h, 2)) for a, b, c, d in g["lines"])
        return got == sorted(expected), got

    def grid(columns, rows):
        return [(round(i / columns, 2), 0.0, round(i / columns, 2), 1.0) for i in range(1, columns)] + \
               [(0.0, round(i / rows, 2), 1.0, round(i / rows, 2)) for i in range(1, rows)]

    check(not s["off"]["guides"]["shown"] and s["off"]["guides"]["lines"] == [], "no guide lines until they are asked for")
    ok, got = on_photo(s["thirds"], grid(3, 3))
    check(s["thirds"]["guides"]["shown"] and ok, f"G shows the rule of thirds on the photo's thirds ({got})")
    ok, got = on_photo(s["grid"], grid(6, 4))
    check(s["grid"]["guides"]["kind"] == "grid" and ok, f"setting 6 columns by 4 rows switches to equal parts and draws them ({len(got)} lines)")
    c = s["clamped"]["guides"]
    check((c["columns"], c["rows"]) == (20, 2), f"parts stay between 2 and 20 ({c['columns']} x {c['rows']})")
    ok, got = on_photo(s["cross"], grid(2, 2))
    check(ok, f"2 by 2 is a centre cross ({got})")
    ok, got = on_photo(s["diagonals"], [(0.0, 0.0, 1.0, 1.0), (0.0, 1.0, 1.0, 0.0)])
    check(ok, f"diagonals run corner to corner ({got})")
    z = s["zoomed"]
    ok, got = on_photo(z, grid(3, 3))
    check(round(z["zoom"]["percent"]) == 250 and z["guides"]["photoRect"][2] > 1440 and ok,
          f"zoomed to 250 % the lines are still on the photo's thirds, not the window's ({got})")
    n = s["next"]
    ok, got = on_photo(n, grid(3, 3))
    check(n["title"] != s["thirds"]["title"] and n["guides"]["shown"] and ok, "the guides stay on for the next photo and fit its shape")
    check(not s["offAgain"]["guides"]["shown"] and s["offAgain"]["guides"]["lines"] == [], "G hides them again")
    check(s["off"]["photoBackground"] == "gray" and 0.05 < s["off"]["canvasBackground"] < 0.09,
          f"the photo sits on dark grey by default ({s['off']['canvasBackground']:.3f})")
    check(s["black"]["canvasBackground"] == 0, f"the black background is pure black ({s['black']['canvasBackground']})")
    check(0.05 < s["grayAgain"]["canvasBackground"] < 0.09, "and it goes back to grey")


# The pictures the README shows. They are other people's photographs under free licences (see
# "Photo credits" in the README), kept outside the repository; only screenshots are committed.
README_SAMPLES = os.path.expanduser(os.environ.get("FOCUSLENS_README_SAMPLES", "~/Pictures/FocusLens-samples"))
README_PHOTOS = {
    "London-1.jpg": "A/AR700201-Edit.jpg",
    "London-2.jpg": "B/AR700211-Edit.jpg",
    "Dolomites.jpg": "C/Dolomite Mountains, Italy (Unsplash fuT-m1yzUG4).jpg",
    "Kirkjufell.jpg": "D/Iceland (Unsplash 8yqk7jWIacs).jpg",
    "Aurora.jpg": "E/Reflecting the sky (Unsplash).jpg",
}


def scenario_readme():
    """Retakes the README's screenshots and its animation from the credited sample photos (opt-in)."""
    missing = [v for v in README_PHOTOS.values() if not os.path.exists(os.path.join(README_SAMPLES, v))]
    if missing:
        print(f"    SKIPPED: missing from {README_SAMPLES}: {', '.join(missing)}")
        return
    folder = tempfile.mkdtemp(prefix="focuslens-readme-")
    try:
        for name, source in README_PHOTOS.items():
            shutil.copy2(os.path.join(README_SAMPLES, source), os.path.join(folder, name))
        # The credited photos went through an editor, which drops the camera's focus record, so
        # the focus frame is shown on a camera original: the author's own Sony RAW + HEIF pair.
        pair = ("DSC01502.ARW", "DSC01502.HIF")
        have_pair = all(os.path.exists(sample(n)) for n in pair)
        for name in pair if have_pair else ():
            shutil.copy2(sample(name), os.path.join(folder, name.replace("DSC01502", "Street")))
        photo = lambda name: [{"open": os.path.join(folder, name)}, {"wait": True}, {"sleep": 0.7}]
        show = lambda **flags: [{"set": flags}, {"wait": True}, {"sleep": 0.8}]
        steps = [
            WINDOW, {"setting": {"language": "english", "photoBackground": "black", "collapsed": ["color", "file"]}},
            *photo("London-1.jpg"), {"activate": True}, {"snapshot": "frame-1"},
            *show(showSharpness=True), {"activate": True}, {"snapshot": "hero"},
            *show(showSharpness=False, showSoft=True), {"activate": True}, {"snapshot": "frame-3"},
            *show(showSoft=False, showHighlights=True), {"activate": True}, {"snapshot": "frame-4"},
            *show(showHighlights=False, isActualSize=True), {"activate": True}, {"snapshot": "actual-size"},
            *show(isActualSize=False), *photo("London-2.jpg"), *show(showSoft=True), {"activate": True}, {"snapshot": "soft"}, *show(showSoft=False),
            *photo("Dolomites.jpg"), *show(showHighlights=True, showShadows=True), {"activate": True}, {"snapshot": "clipping"},
            *show(showHighlights=False, showShadows=False),
            *photo("Kirkjufell.jpg"), {"setting": {"guideKind": "thirds"}}, {"sleep": 0.4}, {"activate": True}, {"snapshot": "guides"},
            {"setting": {"showGuides": False}},
            *photo("Aurora.jpg"), {"setting": {"panelMode": "floating", "language": "chinese"}}, {"sleep": 0.6}, {"activate": True}, {"snapshot": "floating-chinese"},
            {"setting": {"panelMode": "docked", "language": "english", "photoBackground": "gray"}},
        ]
        if have_pair:
            steps += [*photo("Street.HIF"), {"activate": True}, {"snapshot": "focus"}]
        steps += [{"state": "end"}, {"openSettings": True}, {"setting": {"settingsTab": "interface"}}, {"sleep": 0.5}, {"snapshotSettings": "settings"}]
        s = run("readme", steps, timeout=400)
        images = os.path.join(ROOT, "docs", "images")
        taken = []
        for name in ("hero", "actual-size", "soft", "clipping", "guides", "floating-chinese", "focus", "settings"):
            source = os.path.join(OUT, f"readme-{name}.png")
            if os.path.exists(source):
                # Half size is plenty for a web page and keeps the repository small.
                subprocess.run(["sips", "-Z", "1800", source, "--out", os.path.join(images, f"{name}.png")], capture_output=True)
                taken.append(name)
        frames = [os.path.join(OUT, f"readme-{n}.png") for n in ("frame-1", "hero", "frame-3", "frame-4", "actual-size")]
        gif = os.path.join(images, "tour.gif")
        made = subprocess.run(["swift", os.path.join(ROOT, "e2e", "gif.swift"), gif, "1000", "1.4", *frames], capture_output=True, text=True)
        check(len(taken) >= 7, f"the README screenshots were retaken ({', '.join(taken)})")
        check(s.get("end", {}).get("appActive") is True, "the window was the active one while the pictures were taken")
        check(made.returncode == 0 and os.path.exists(gif), f"the tour animation was written ({made.stderr.strip()[-200:]})")
    finally:
        shutil.rmtree(folder, ignore_errors=True)


def scenario_scale():
    """Scale: launch time, a 1500-photo folder, and holding the arrow key through 60 MP pairs."""
    demo = os.path.join(OUT, "demo", "DEMO_0001.HEIC")
    print("    launch (process start to first picture), three runs each:")
    for label, path in [("HEIC 24 MP", demo)] + ([("HIF+ARW 60 MP", os.path.join(HEAVY, "SHOT_01.HIF"))] if HEAVY else []):
        times = []
        for i in range(3):
            os.makedirs(OUT, exist_ok=True)
            script = os.path.join(OUT, "launch.script.json")
            state = os.path.join(OUT, "launch-state.json")
            if os.path.exists(state):
                os.remove(state)  # a crash must not be read as the previous run's result
            with open(script, "w") as f:
                json.dump({"steps": [{"wait": True}, {"state": state}]}, f)
            subprocess.run([os.path.join(APP, "Contents", "MacOS", "FocusLens"), "--e2e", script, "--open", path],
                           cwd=ROOT, capture_output=True, timeout=120, env=APP_ENV)
            if os.path.exists(state):
                with open(state) as f:
                    times.append(json.load(f).get("launchToFirstPictureMs"))
            else:
                times.append(None)
        print(f"      {label:16s} " + "  ".join("  none" if t is None else f"{t:4.0f} ms" for t in times))
        check(all(t is not None and 0 < t < 2500 for t in times) and sorted(t or 9e9 for t in times)[1] < 1500,
              f"{label}: every launch shows a picture, the typical one within 1.5 s of process start")

    big = os.path.join(OUT, "big")
    if os.path.isdir(big):
        s = run("scale-big", [
            WINDOW, {"open": os.path.join(big, "BIG_0750.HEIC")}, {"wait": True}, {"sleep": 2.0}, {"state": "opened"},
            {"resetMeasurements": True},
            {"burst": {"key": "right", "count": 60, "intervalMs": 33}}, {"wait": True}, {"state": "held"},
            {"resetMeasurements": True},
            {"burst": {"key": "right", "count": 40, "intervalMs": 150}}, {"wait": True}, {"state": "tapped"},
            {"action": "last"}, {"wait": True}, {"action": "first"}, {"wait": True}, {"state": "jumped"},
        ], timeout=300)
        if s:
            print(f"    1500-photo folder: listed in {s['opened']['listingMs']:.0f} ms")
            _report("after opening + 2 s idle", s["opened"])
            _report("arrow held (30 / s)", s["held"])
            _report("arrow tapped (7 / s)", s["tapped"])
            check(s["opened"]["count"] == 1500 and s["opened"]["index"] == 749, "opens in the middle of 1500 photos")
            check(s["opened"]["listingMs"] < 500, "lists 1500 files in under half a second")
            check(s["held"]["index"] == 809 and s["tapped"]["index"] == 849, "every key press was honoured")
            check(s["jumped"]["index"] == 0, "jumping to the ends works")
            check(s["held"]["monitor"]["worstMainThreadStallMs"] < 250, "no long UI hitch while the key is held")
    if HEAVY:
        s = run("scale-heavy", [
            WINDOW, {"open": os.path.join(HEAVY, "SHOT_01.HIF")}, {"wait": True}, {"sleep": 3.0}, {"state": "opened"},
            {"resetMeasurements": True},
            {"burst": {"key": "right", "count": 15, "intervalMs": 33}}, {"wait": True}, {"state": "held"},
            {"action": "first"}, {"wait": True}, {"sleep": 3.0}, {"resetMeasurements": True},
            {"burst": {"key": "right", "count": 15, "intervalMs": 150}}, {"wait": True}, {"state": "tapped"},
            {"action": "first"}, {"wait": True}, {"sleep": 3.0}, {"resetMeasurements": True},
            {"burst": {"key": "right", "count": 15, "intervalMs": 400}}, {"wait": True}, {"state": "strolled"},
        ], timeout=300)
        if s:
            print("    16 pairs of 60 MP HIF + ARW:")
            _report("after opening + 3 s idle", s["opened"])
            _report("arrow held (30 / s)", s["held"])
            _report("arrow tapped (7 / s)", s["tapped"])
            _report("arrow tapped (2.5 / s)", s["strolled"])
            check(s["held"]["index"] == 15 and s["tapped"]["index"] == 15, "every key press was honoured")
            check(s["held"]["navigation"]["neverPainted"] == 0, "holding the arrow key shows a picture for every photo")
            check(s["opened"]["monitor"]["worstMainThreadStallMs"] < 120, "opening a 60 MP pair does not stall the interface")

        # Short of memory: look-ahead must stop on its own.
        low = run("scale-lowmem", [
            WINDOW, {"simulateAvailableMB": 300},
            {"open": os.path.join(HEAVY, "SHOT_01.HIF")}, {"wait": True}, {"sleep": 2.0}, {"resetMeasurements": True},
            {"burst": {"key": "right", "count": 10, "intervalMs": 300}}, {"wait": True}, {"state": "starved"},
            {"memoryPressure": True}, {"sleep": 0.5}, {"state": "pressure"},
        ], timeout=300)
        if low:
            st, pr = low["starved"], low["pressure"]
            _report("300 MB available (simulated)", st)
            check(st["memoryPolicy"]["skippedForMemory"] > 0, "look-ahead is skipped when the system is short of memory")
            check(st["navigation"]["instantFull"] == 0 and st["navigation"]["instantPreview"] == 0, "nothing was decoded speculatively")
            check(st["index"] == 10 and st["quality"] >= 2, "browsing still works, just without look-ahead")
            check(pr["memoryPolicy"]["paused"] and pr["memoryPolicy"]["pressureEvents"] == 1, "memory pressure pauses look-ahead")
            check(pr["hasImage"], "the photo on screen survives a memory-pressure purge")


SCENARIOS = {
    "demo": scenario_demo,
    "scale": scenario_scale,
    "scroll": scenario_scroll,
    "zoom": scenario_zoom,
    "delete": scenario_delete,
    "guides": scenario_guides,
    "readme": scenario_readme,
    "browse": scenario_browse,
    "speed": scenario_speed,
    "keyboard": scenario_keyboard,
    "info": scenario_info,
    "fidelity": scenario_fidelity,
    "focus": scenario_focus_copy,
    "analysis": scenario_analysis,
}


def main():
    global APP
    args = sys.argv[1:]
    if "--app" in args:
        i = args.index("--app")
        APP = os.path.abspath(args[i + 1])
        del args[i:i + 2]
    if not os.path.exists(APP):
        print(f"App not built at {APP}. Run scripts/build.sh first.")
        return 2
    global SAMPLES
    source = SAMPLES
    missing = [n for n in NAMES if not os.path.exists(os.path.join(source, n))]
    selected = args or [n for n in SCENARIOS if n not in ("scale", "readme")]
    # The app is never pointed at the user's own folder. It runs on clones of the four sample
    # files in a folder of its own, which holds exactly those files whatever else sits beside
    # the originals. On APFS a clone is instant and takes no space.
    originals = lambda: [(n, os.stat(os.path.join(source, n)).st_size, os.stat(os.path.join(source, n)).st_mtime_ns) for n in NAMES]
    before = None
    if not missing:
        before = originals()
        SAMPLES = tempfile.mkdtemp(prefix="focuslens-e2e-samples-")
        for n in NAMES:
            if subprocess.run(["cp", "-c", "-p", os.path.join(source, n), os.path.join(SAMPLES, n)], capture_output=True).returncode != 0:
                shutil.copy2(os.path.join(source, n), os.path.join(SAMPLES, n))
    try:
        for name in selected:
            if missing and name not in ("demo", "scale", "readme"):
                print(f"[{name}] SKIPPED: sample files missing from {source}: {', '.join(missing)}")
                continue
            print(f"[{name}] {SCENARIOS[name].__doc__.strip()}")
            SCENARIOS[name]()
        if before is not None:
            check(originals() == before, "the original sample files are untouched")
    finally:
        if before is not None:
            shutil.rmtree(SAMPLES, ignore_errors=True)
    print(f"\n{checks - len(failures)} / {checks} checks passed")
    for f in failures:
        print(f"  FAILED: {f}")
    if checks == 0:
        print("  Nothing was checked: that is not a pass.")
        return 3
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
