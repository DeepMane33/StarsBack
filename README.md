# StarsBack 🌌

**Point your phone at the sky — get the night sky back.**

StarsBack is an iPhone app for the Swift Kid Student Challenge: a live camera
view where on-device Core ML finds the *sky* (not the buildings, not you),
and a real, astronomically-accurate night sky is composited in its place —
stars placed by GPS time and orientation, the Moon with its real phase,
planets computed live, and a soft Milky Way along the galactic equator.

Everything runs **fully offline**. Nothing leaves the device.

---

## What's inside

| Feature | How it works |
|---|---|
| Sky replacement | `SkySegSmall.mlpackage` (MIT) via Vision → per-frame mask → `CIBlendWithMask` |
| Real star field | 1,100+ stars from the HYG database (mag ≤ 4.5 + named), magnitude-faithful sizes & glow |
| Orientation | Core Motion attitude → alt/az/roll → pinhole projection into camera pixels |
| Moon & planets | Low-precision orbital mechanics computed live (no files, no network) |
| Moon phase | Real terminator geometry drawn every frame |
| Moonlight | Bright Moon lifts the sky background → faint stars fade out |
| Milky Way | Procedural band along the real galactic equator |
| Light pollution slider | City glow → pristine dark, affects sky colour *and* the faint-star limit |
| Moon-drag calibration | Drag the drawn Moon to teach the app your yaw/pitch offset |
| Missions | 5-step guided experience (~3 minutes) with badges and astronomy facts |
| Demo mode | Full engine over a still photo with drag-to-look — works with no camera (Simulator!) |

## Project layout

```
StarsBack/
├── Package.swift              # app playground manifest (makes it buildable)
├── App/                        # all Swift sources
│   ├── StarsBackApp.swift        # @main entry
│   ├── PermissionPrimerView.swift # explains permissions before prompts
│   ├── Theme.swift             # dark-purple glass design system
│   ├── ContentView.swift       # UI: chrome, missions, sheets, celebration
│   ├── AppModel.swift          # state: modes, location, gestures, wiring
│   ├── CameraFeed.swift        # AVFoundation capture (720p, drop-late-frames)
│   ├── SkySegmenter.swift      # Vision + Core ML masking (drop-if-busy, smoothing)
│   ├── Pipeline.swift          # compositing: camera × mask × sky
│   ├── RenderView.swift        # MTKView display + touch routing
│   ├── SkyRenderer.swift       # stars, Moon, Milky Way, planets, markers
│   ├── Astronomy.swift         # sidereal time, alt/az, projection maths
│   ├── Ephemeris.swift         # Sun/Moon/planet positions
│   ├── Orientation.swift       # Core Motion pointing + manual demo pointing
│   ├── StarCatalogue.swift     # name lookup + constellation patterns
│   ├── StarCatalogueData.swift # GENERATED from HYG (CC BY-SA 4.0)
│   ├── Missions.swift          # mission engine, badges, tips
│   └── Licences.swift          # in-app credits ledger
├── Resources/
│   ├── SkySegSmall.mlpackage   # MIT sky segmentation model
│   └── DemoPhoto.jpg           # placeholder art for demo mode
├── LICENCES.md                 # full third-party licence texts
└── README.md
```

## Building the `.swiftpm` (on your Mac)

The repo **is** the app playground package (`Package.swift` at the root,
sources in `App/`, assets in `Resources/`).

1. Open the folder in **Swift Playgrounds 4.6+** (or Xcode 26) — it opens
   as an app playground named **StarsBack**.
2. Select your **iPhone** as the run destination and **Run**.
   (Camera needs a real device; Simulator/indoor → tap **DEMO**.)
3. **File → Export As… → App Playground** → zip → upload.

### Capabilities & permission text

The three capabilities and their purpose strings are **declared in
`Package.swift`** (the `capabilities:` array), so Swift Playgrounds /
Xcode generate the Info.plist keys automatically — nothing to add by
hand:

| Capability | Purpose string (in `Package.swift`) |
|---|---|
| **Camera** | `StarsBack uses the camera to find the sky in your view so only the sky gets replaced.` |
| **Core Location When in Use** | `StarsBack uses your location once to place the stars and Moon exactly where they are in your sky.` |
| **Core Motion** | `StarsBack uses motion sensors to know which direction you are pointing.` |

The in-app primer screen (`PermissionPrimerView`) explains all three in
kid language *before* any system alert appears; prompts only fire after
**Allow & start**.

### TEST POINT #1 — build & permissions (do this first on the Mac)

1. Open the folder → confirm Swift Playgrounds/Xcode shows the StarsBack
   app target and compiles with **no errors**.
2. If the package complains about `Resources/` paths, the fallback is to
   move `Resources/` inside `App/` and update the two `.copy(...)` lines
   in `Package.swift` (tell me — I'll do it).
3. Run on iPhone → primer appears → tap **Allow & start** →
   - camera alert shows **our** Camera purpose string,
   - location alert shows **our** Location purpose string,
   - motion access needs no alert (Core Motion is silent) — stars should
     still track as you tilt the phone,
   - no alert crashes the app (a missing-key crash would mean the
     manifest capabilities didn't generate — send me the error).
4. Tap **Explore in demo mode** instead → no alerts at all, demo runs.

### TEST POINT #2 — model compile + sky shows through the mask

1. **First launch is the slow one**: the `.mlpackage` is compiled to a
   `.mlmodelc` in the background (see `SkySegmenter.compileOnce`). The
   app must still render immediately using the **fallback horizon
   mask** — stars in the top ~44% of the frame, real camera below. If it
   stalls instead, the compile ran on the main thread — tell me.
2. **Second launch**: no re-compile (cached file) — model-ready within
   a second. `modelError` in the debug state stays empty.
3. **Sky shows through**: point at open sky → the star field replaces
   the sky within a frame or two; point at a building → the building
   stays untouched (camera image). If the *ground* gets the stars
   instead, the model mask is inverted — flip it in
   `SkySegmenter.maskImage(from:)` (invert `v` → `1 − v`) and re-test.
4. **Fallback polarity** (works without the model): with the model
   missing, the demo photo must show stars over the sky area only —
   skyline silhouette stays black and star-free. If stars land on the
   buildings, `Pipeline.horizonMask` colours are swapped again.

Simulator / no camera? Just tap **DEMO** — the full sky engine runs over
the bundled photo with drag-to-look.

### TEST POINT #3 — sky alignment, Moon grab, aspect-fill (steps 4–8)

1. **Positions are real**: at night, point at the **real Moon** — the
   drawn Moon should be within a few degrees of it (drag it onto the
   real one once; see #3 below). Planets land where a sky app says they
   are. Maths validated against JPL Horizons — see table below.
2. **No mirror**: rotate the phone to the right (turn east) → the star
   field must slide **left**, and a star you moved off-centre comes back
   when you turn back. If the sky mirrors left/right, the Core Motion
   y-axis sign regressed (see `Orientation.handle` — y is **West**).
3. **Moon-only calibration**: in live mode, drags **not** starting on
   the drawn Moon do nothing to the sky. Grab the Moon → it sticks under
   your finger 1:1 while the whole sky moves with it. If a random swipe
   across the screen tilts the sky, `AppModel.moonGrab` is bypassed.
4. **Aspect-fill**: stars must be perfectly **round** (no ovals) and
   the horizon level — the frame fills the screen without stretching,
   cropping the sides if needed. Taps on the Moon reticle must still
   land exactly (tap hit-testing shares the same fit maths in
   `AppModel.viewToBuffer`).
5. **Mask edges**: building edges against the star field look smooth
   (feathered), not jagged staircase blocks, and don't flicker badly.

#### Reference test — Ephemeris vs JPL Horizons

The fixed formulas were ported line-by-line to a test harness and
compared with JPL Horizons (astrometric geocentric RA/Dec) at
2000-01-01 12:00 UTC — an epoch where equinox-of-date ≈ J2000, so no
precession correction is needed:

| Body | error after fix | error before fix | tolerance |
|---|---|---|---|
| Sun | **0.003°** | 1.5° | ≤ 0.05° ✅ |
| Moon | **0.020°** | 17.8° | ≤ 0.3° ✅ |
| Mercury | **0.008°** | 151.0° | ≤ 0.15° ✅ |
| Venus | **0.005°** | 105.8° | ≤ 0.15° ✅ |
| Mars | **0.005°** | 71.3° | ≤ 0.15° ✅ |
| Jupiter | **0.091°** | 20.7° | ≤ 0.15° ✅ |
| Saturn | **0.206°** | 10.0° | ≤ 0.25° ✅ |

All 7 bodies pass. Saturn's simplified elements are the weakest set
(0.2° ≈ still a dot on screen). Honest scope: this test ran in a JS
port of the same formulas — the Swift build itself still needs
TEST POINT #1 on the Mac.

## Testing checklist (when you get the Mac)

- [ ] First launch: camera permission prompt appears; deny → demo fallback card
- [ ] Stars appear over the sky, **not** over buildings/trees
- [ ] Mask edge doesn't flicker badly (feather + temporal smoothing on)
- [ ] Grab the drawn Moon and drag → sky aligns; other live drags do nothing
- [ ] Stars are round, not ovals (aspect-fill, no stretch)
- [ ] Tap the reticle'd Moon → mission completes
- [ ] Slider to the right → more stars, Milky Way fades in
- [ ] Full Moon night → faint stars visibly dimmer
- [ ] DEMO mode works in Simulator with drag-to-look
- [ ] Credits screen lists every licence; `LICENCES.md` matches

### Known test points (from the build notes)

- **Swift language mode**: if Xcode reports Swift 6 strict-concurrency
  errors (non-Sendable captures), set the playground's Swift version to
  **Swift 5** (Build Settings → Swift Language Version). The code targets
  Swift 5 semantics.
- **Mask polarity**: if the *ground* gets replaced instead of the sky,
  invert the mask in `SkySegmenter` (`1 − value`).
- **Vision scaling**: `.scaleFill` + exact inverse stretch — if stars sit
  slightly off, check `SkySegmenter.scale(_:to:)`.
- **Portrait buffers**: rotation is fixed once in `CameraFeed`; if the view
  appears rotated on device, fix it there only.

## Licences

See [LICENCES.md](LICENCES.md) — model MIT, star data CC BY-SA 4.0
(attributed), everything else original or Apple SDK. Fully offline, no
analytics, no network calls.
