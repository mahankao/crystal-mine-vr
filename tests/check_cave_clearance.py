"""Validate the exported production paths against the imported GLB triangles.

Run export_geometry.gd first. Checks actual port openings, route continuity
through rock surfaces, and space for the cart's sides at seat height.
Requires numpy, used only by this development check, never by the game.
"""
import json
import struct
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
raw = (ROOT / "assets/gataki_cave/cave_modules.glb").read_bytes()
length = struct.unpack_from("<I", raw, 12)[0]
gltf = json.loads(raw[20:20 + length])
binary = raw[28 + length:]


def accessor(index):
    a = gltf["accessors"][index]
    view = gltf["bufferViews"][a["bufferView"]]
    count = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[a["type"]]
    fmt = {5126: "f", 5123: "H", 5125: "I"}[a["componentType"]]
    size = struct.calcsize(fmt) * count
    offset = view.get("byteOffset", 0) + a.get("byteOffset", 0)
    return np.array([struct.unpack_from("<" + fmt * count, binary,
                     offset + i * view.get("byteStride", size)) for i in range(a["count"])])


def triangles(node):
    result = []
    for p in gltf["meshes"][node["mesh"]]["primitives"]:
        vertices = accessor(p["attributes"]["POSITION"])
        result.append(vertices[accessor(p["indices"]).reshape(-1, 3)])
    return np.concatenate(result)


def intersections(starts, ends, tri):
    # Moller-Trumbore, double-sided, parameter t in the segment [0, 1].
    directions = ends - starts
    e1 = tri[:, 1] - tri[:, 0]
    e2 = tri[:, 2] - tri[:, 0]
    h = np.cross(directions[:, None, :], e2[None, :, :])
    det = np.einsum("tj,stj->st", e1, h)
    valid = np.abs(det) > 1e-9
    inv = np.zeros_like(det)
    inv[valid] = 1 / det[valid]
    s = starts[:, None, :] - tri[None, :, 0, :]
    u = inv * np.einsum("stj,stj->st", s, h)
    q = np.cross(s, e1[None, :, :])
    v = inv * np.einsum("sj,stj->st", directions, q)
    t = inv * np.einsum("tj,stj->st", e2, q)
    return (valid & (u >= -1e-6) & (v >= -1e-6) &
            (u + v <= 1 + 1e-6) & (t > 1e-5) & (t < 1 - 1e-5)).any(axis=1)


models = {n["name"]: triangles(n) for n in gltf["nodes"]}
expected = {"Cave.002": [True, False, True, False],
            "Cave.003": [True, True, True, True],
            "Cave.005": [True, True, True, False],
            "Cave.008": [True, True, False, False],
            "Cave.041": [True, False, False, False]}
directions = np.array([[1, 0, 0], [0, 0, 1], [-1, 0, 0], [0, 0, -1]])
for name, want in expected.items():
    observed = (~intersections(np.zeros((4, 3)), directions * 2, models[name])).tolist()
    assert observed == want, (name, "Blocked or unexpected port", observed, want)

geometry = json.loads((ROOT / ".godot/mine_geometry.json").read_text())
starts, ends = [], []
for route in geometry["routes"]:
    path = np.array(route)
    # Center and cart sides: detects an incorrectly rotated module, a route
    # through a closed wall, or a corner too narrow for the seated cart.
    for offset, height in [(0, 1.63), (-0.9, 0.85), (0.9, 0.85)]:
        tangent = np.diff(path, axis=0)
        right = np.stack([-tangent[:, 2], tangent[:, 1], tangent[:, 0]], axis=1)
        right /= np.linalg.norm(right, axis=1)[:, None]
        shift = right * offset + np.array([0, height, 0])
        starts.extend(path[:-1] + shift)
        ends.extend(path[1:] + shift)
starts, ends = np.array(starts), np.array(ends)
collisions = []
for cell in geometry["cells"]:
    center = np.array([cell["x"] * 6, 3, cell["z"] * 6])
    mask = (np.maximum(starts, ends) > center - 3.5).all(axis=1) & (np.minimum(starts, ends) < center + 3.5).all(axis=1)
    angle = cell["rotation"]
    c, s = np.cos(angle), np.sin(angle)
    rotation = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
    local_a = ((starts[mask] - center) @ rotation) * 0.5
    local_b = ((ends[mask] - center) @ rotation) * 0.5
    hits = intersections(local_a, local_b, models[cell["mesh"]])
    if hits.any():
        collisions.append((cell, starts[mask][hits].round(2).tolist()[:3]))
assert not collisions, f"Routes collide with cave walls: {collisions[:6]}"
print(f"PASS: 5 measured module port sets; {len(starts):,} seat/cart clearance segments across {len(geometry['cells'])} modules")
