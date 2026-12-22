# LICENCES — StarsBack

Every third-party item used by this project is listed here with its full
licence text or an authoritative link. The in-app Credits screen shows a
summary of this same ledger (`App/Licences.swift`).

---

## 1. SkySegSmall.mlpackage — MIT

Source: [twistlabs/fotometis-sky](https://huggingface.co/twistlabs/fotometis-sky)
(based on the U²-Net sky segmentation model). Bundled at
`Resources/SkySegSmall.mlpackage`.

```
MIT License

Copyright (c) 2024 fotometis-sky contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## 2. HYG Database v4.1 — CC BY-SA 4.0

Source: [astronexus/HYG-Database](https://github.com/astronexus/HYG-Database)
(`hyg/CURRENT/hygdata_v41.csv`).

Used to generate `App/StarCatalogueData.swift` (derived subset: stars with
apparent magnitude ≤ 4.5 plus all properly named stars; columns RA, Dec,
magnitude, B−V colour index, proper name, constellation).

**Attribution:** Star data derived from the HYG Database v4.1 by
Alexey Antipov, Brian Crews, Dan Newman and the Hipparcos / Yale / Gliese
catalogue authors.

**ShareAlike:** This derived dataset is licensed under
CC BY-SA 4.0 (<https://creativecommons.org/licenses/by-sa/4.0/>). If you
redistribute `StarCatalogueData.swift`, keep this attribution and license
the derivative under CC BY-SA 4.0.

Full licence text: <https://creativecommons.org/licenses/by-sa/4.0/legalcode>

Underlying catalogues (carried through HYG's attribution):

- **Hipparcos Catalogue** — European Space Agency (ESA), CC BY-SA 3.0 IGO.
- **Yale Bright Star Catalogue** (5th ed.) — public domain.
- **Gliese Catalogue of Nearby Stars** — public domain.

## 3. Constellation line patterns — public-domain facts

Simplified asterism line patterns follow the publicly known constellation
shapes recognised by the IAU. Star-to-star connectivity is factual data,
not copyrightable expression; only stars present in the bundled catalogue
are connected.

## 4. Moon & planet ephemerides — computed, not copied

`App/Ephemeris.swift` implements low-precision orbital mechanics (mean
orbital elements with secular rates, Kepler's equation, and a truncated
lunar perturbation series) from standard astronomical formulae. No
ephemeris data files are bundled.

## 5. Milky Way rendering — original

Procedural band generated along the galactic equator. No images, textures
or third-party assets.

## 6. Demo placeholder photo — original

`Resources/DemoPhoto.jpg` is original artwork generated for this project
(city skyline silhouette on a purple dusk gradient). Dedicated to the
public domain under CC0 1.0 (<https://creativecommons.org/publicdomain/zero/1.0/>).

## 7. Apple frameworks — Apple Developer SDK Agreement

SwiftUI, Core ML, Vision, AVFoundation, Core Motion, Core Location,
Core Image, Core Graphics, MetalKit, Foundation. Used under the
[Apple Developer SDK Agreement](https://developer.apple.com/support/).
SF Symbols icons are used under Apple's SF Symbols licence (app UI use).

---

### Privacy note

StarsBack is fully offline: camera frames, location and sensor data are
processed on-device only. Nothing is transmitted; no analytics; no network
access at runtime.
