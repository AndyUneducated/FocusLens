# Vendored LibRaw

Source: https://github.com/LibRaw/LibRaw, tag `0.22.0`, unmodified.

Only `src/`, `internal/` and `libraw/` are included; samples, build files and optional
integrations (RawSpeed, DNG SDK, JPEG, LCMS) are left out. FocusLens uses LibRaw solely to read
undemosaiced sensor values for exposure analysis.

LibRaw is dual-licensed under LGPL 2.1 and CDDL 1.0; see `LICENSE.LGPL`, `LICENSE.CDDL` and
`COPYRIGHT` in this folder.
