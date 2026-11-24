# Modular Mine Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Build a longer, textured modular mine with loops, dead ends and a separate exit.

**Architecture:** An authored cell graph is compressed to decision stations. Shared sampled paths drive rails and cart motion. A builder chooses a correctly rotated Gataki mesh for each cell's ports.

**Tech Stack:** Godot 4.7, GDScript, GLB, Python for asset inspection.

**Spec:** ../specs/2026-11-10-modular-mine-design.md

## Global Constraints

- Preserve keyboard controls and 9-crystal goal; exit is separate from entrance.
- Fixed layout, 6 m tiles, reversible routes, actual downloaded textured models.
- Keep source assets local under their included license.
- No XR implementation or Quest performance claim.

## Review Focus

- An early exit must not win or trap the player.
- Every dead end must permit return and every deposit must be reachable.
- Rail paths must match cart paths in both directions.
- Module ports must match corridor connections; no wall across a route.
- Asset import and game startup must be checked in the real engine.

## Task 1: Layout and route tests

Files: scripts/mine_layout.gd, tests/test_mine.gd.
Interface: MineLayout.build() -> Dictionary with cells, points, edges, routes, ore, entrance, exit.

- [x] Write and run failing behavioral tests for long connected network, >=10 junctions, >=6 dead ends, loops and reachable separate exit.
- [x] Implement fixed polylines, station compression and rounded, distance-sampled routes.
- [x] Verify routes start/end at stations and reverse correctly; run engine tests.

## Task 2: Asset installation and assembly

Files: assets/gataki_cave/, scripts/mine_builder.gd, tools/prepare_cave_assets.py.
Interface: MineBuilder.build(layout: Dictionary) -> Node3D.

- [x] Import selected GLB meshes and shared embedded textures, retaining license and attribution.
- [x] Assemble floor-bearing straight, corner, T, cross and cap tiles at scale 2 with matched ports.
- [x] Build matching rails, textured timber supports, landmarks, lamps and exit portal.
- [x] Check port orientation and camera clearance against actual triangles.

## Task 3: Gameplay integration and validation

Files: scripts/main.gd, README_RU.md, tests/test_mine.gd.

- [x] Replace old geometry generation with layout and builder; preserve cart/pickaxe/crystals.
- [x] Test entrance vs exit victory, insufficient crystals at exit, depleted deposit and return from dead end.
- [x] Show useful direction labels, visited stations, journey distance and goal in Russian.
- [x] Run headless tests, render representative views and launch through Funplay MCP.
- [x] Update README and record evidence. No git commits: workspace has no git repository; original files backed up in .backups/before_modular_mine.

## Evidence

- Layout tests: 167 cells, 28 stops, 17 forks, 4 independent loops,
  11 capped ends including entrance/exit, 1012 m unique track, 27 crystals.
- Gameplay tests: early exit, non-winning entrance, depleted ore,
  all 62 directed trips, direction labels and exit victory pass.
- Triangle check: five port configurations and 7,830 seat/cart-side segments pass.
- Native OpenGL renders: entrance, junction, crystal deposit and exit saved.
- Funplay MCP: main script validation OK; reloaded main scene has 566 editor
  nodes; main scene starts and reports playing.
- Independent review found no critical/important defects; its coverage and
  README suggestions were implemented.
- Import-only second editor briefly emitted Funplay port-probe errors due to
  the already-running editor; gameplay tests and native rendering emit no errors.
