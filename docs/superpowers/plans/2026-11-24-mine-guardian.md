# Mine Guardian implementation plan

User specification: exact vinish.dev Stone Golem; awaken on the sixth mined
crystal; continuous pursuit on existing rails; smooth capture; three memory
questions from actual collection order, five coloured choices, 30 seconds;
success grants immunity rune, mistake/timeout attacks and fades to defeat.
Preserve labyrinth/cart code, desktop controls and original model appearance.

- [x] Import/inspect exact GLB, keep materials and measured animations, create StoneGolem.tscn, spatial audio and CREDITS.
- [x] Test rail graph navigation, recorded collection history and quiz outcomes before implementation.
- [x] Add independent RailNavigator and GuardianEncounter; follow existing sampled routes with CharacterBody3D and cave mesh collisions.
- [x] Add controller-independent spatial trial choices; desktop keys/mouse and OpenXR ray/grab delivery share answer validation.
- [x] Integrate through small hooks in main.gd; retain existing acceleration, routes and mining.
- [x] Configure optional OpenXR rig and desktop fallback, document Android/Quest export and physical headset validation limits.
- [x] Run existing and new engine tests, model-animation checks, actual cave clearance and rendered encounter QA; independent final review.

Evidence: original gameplay tests (62 directed trips), guardian memory/navigation,
65 m physical pursuit/capture/trial/rune/mistake/timeout/escape, viewer-heading
regression, XR ray/grab/release tests and all six asset animations pass on
Godot4.7.2. 7,830 existing cart/seat triangle checks also pass. Four native
encounter screenshots and desktop performance JSON saved in artifacts/.
Independent review's viewer-heading issue fixed and regression tested; final
review has no confirmed critical/important issues. Quest hardware and Android
APK deployment remain explicitly unverified; see docs/QUEST_TESTING.md.

Implementation choices: 30 seconds for all three questions, no permanent
loss of collected crystals (otherwise nine-crystal exit becomes impossible).
Default pursuer speed below cart cruise speed; expose speed, spawn gap and
capture distance. Warmup/approach never rotate tracked camera. Use existing
cave meshes for static collision rather than replacing labyrinth geometry.
No GitHub publication requested for this change; leave it locally reviewable.
