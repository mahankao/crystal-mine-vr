# Credits

## Stone Golem

"Stone Golem" by vinish.dev (https://vinish.dev/free-3d-models/), CC BY 4.0.

- Model page: https://vinish.dev/free-3d-models/monsters
- Original GLB: https://vinish-models.pages.dev/monsters/stone-golem.glb
- License: https://creativecommons.org/licenses/by/4.0/
- Retrieved: 2026-11-24.

This exact credit, author and license are embedded in the original GLB's
`asset.copyright` and `asset.extras` fields. A metadata extract is preserved in
`assets/monsters/stone_golem/source_metadata.json`. The downloaded GLB is unmodified.

Game integration changes: uniform scene scale 1.22304 (approximately 2.85 m tall),
visual ground offset +0.01434 m to compensate the original skeleton root's
-0.01172255 m offset, animation looping configuration and blending, and an
independent capsule sensor. The model retains its source +Z forward orientation.
Original Rock, Fur (moss), Glow_Core and Crystal materials, textures, cyan emissive
core, emissive crystals and clearcoat are preserved without material overrides.
No substitute geometry or generated model is used.

Source clips: Idle (3 s), Walk (1.7 s), Run (0.95 s), Attack (1.5 s),
Roar (2.6 s), Die (2.2 s). Animation remains in place; game code controls travel.

## Guardian audio

`guardian_step.wav`, `guardian_roar.wav`, and `guardian_tension.wav` are original
procedurally synthesized sounds created for this project by the included
`tools/generate_guardian_audio.py`, using deterministic noise and oscillators.
They contain no third-party samples. The eight-second tension bed is periodic
and can be looped. Audio may be used and modified with this project.
