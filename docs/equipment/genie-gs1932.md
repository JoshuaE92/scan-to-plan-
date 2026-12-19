# Genie GS-1932 (electric slab scissor lift): sources and dimensions

**Used in the app as:** `genie-gs1932` (Equipment.swift catalog, EquipmentModels.swift model). Checked Dec 18, 2026.

## Sources
| Source | Status |
|---|---|
| Genie GS-1932 product specifications 2024, AS 1418.10, revision 08/24 ([PDF](https://www.genielift.com/docs/default-source/product-specifications/slab-scissor-lifts-(ansi)-or-electric-and-bi-energy-lifts-(ce)/en-au/2024/next-generation/gs-1932-product-specifications-2024.pdf)) | **Authoritative source used** |
| 2026 spec PDF and product page linked in the feature request (genielift.com/docs/.../gs-1932-product-specifications.pdf, genielift.com/en/aerial-lift/gs-1932) | HTTP 404 on Dec 18, 2026 |
| CAD / STEP / BIM / 3D downloads | None found (the official pages that loaded offer none) |

## Verified (Genie 2024 sheet)
| Dimension | Value |
|---|---:|
| Length, stowed (with or without integrated ladder) | 1.88 m |
| Length, stowed, deck extended | 2.79 m |
| Width | 0.81 m |
| Machine height, stowed (fixed guardrails) | 2.00 m |
| Platform height stowed / max | 0.89 m / 5.64 m |
| Working height max | 7.64 m |
| Platform length outside / extended | 1.88 m / 2.79 m |
| Slide-out extension deck | 0.91 m |
| Platform width outside | 0.78 m |
| Guardrail height / toeboard | 1.10 m / 0.15 m |
| Wheelbase | 1.55 m |
| Ground clearance center (guards retracted / deployed) | 0.10 m / 0.02 m |
| Tires (solid non-marking) | 31 × 11 cm |
| Turning radius inside / outside | 0 / 1.80 m |
| Weight (standard) | 1,540 kg |

Cross-check: stowed platform 0.89 m + guardrail 1.10 m = 1.99 m ≈ machine height 2.00 m. The model uses this.

## Estimated (not published; used only to shape the model)
| Dimension | Value | How |
|---|---:|---|
| Chassis top height | 0.55 m | side view on the sheet |
| Chassis length | 1.80 m | side view |
| Scissor stages | 4 | counted in the raised drawing |
| Scissor arm length | 1.50 m | must fold under the 1.88 m platform |

## Disagreement with the feature request
The request lists 1.83 m length, 0.82 m width, 1.80 m (rails lowered) / 2.16 m (rails raised) height, 2.55 m extended, 0.76 m platform width, 1.32 m wheelbase, 0.08 m clearance. Genie's current sheet says 1.88 / 0.81 / 2.00 (fixed rails) / 2.79 / 0.78 / 1.55 / 0.10. These look like an **older GS-1932 with fold-down rails**. The app uses the current manufacturer sheet, as the request asks ("use the manufacturer specification sheet as the authoritative source"). If you need the older model, it should be a separate catalog entry, not mixed.

## Model limitations
- Simple shapes sized to the published envelope; parts are approximated. Not manufacturer CAD.
- Configurations: Stowed, Deck extended, Raised (max) only; no in-between heights.
- Not modeled: ladder, controls box, battery tray, pothole guards, gate.

## Asset origin and license
Procedural model generated in code by this app (no third-party 3D files). Genie and GS are trademarks of Terex Corporation; used here only to name the real product the model represents.
