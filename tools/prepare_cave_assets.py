"""Extract only used meshes and dependencies from the locally downloaded pack."""
import copy
import json
import struct
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAMES = {"Cave.002", "Cave.003", "Cave.005", "Cave.008", "Cave.041", "Wood", "Bark"}


def prepare():
    destination = ROOT / "assets/gataki_cave"
    destination.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(ROOT / ".playwright-mcp/The-Cave.zip") as archive:
        raw = archive.read("The Cave/glTF/TheCave.glb")
        (destination / "LICENSE.txt").write_bytes(archive.read("The Cave/LICENSE.txt"))
    length = struct.unpack_from("<I", raw, 12)[0]
    source = json.loads(raw[20:20 + length])
    binary = raw[28 + length:]
    doc = copy.deepcopy(source)
    nodes = [n for n in doc["nodes"] if n.get("name") in NAMES]
    assert len(nodes) == len(NAMES)
    mesh_indices = sorted({n["mesh"] for n in nodes})
    meshes = [doc["meshes"][i] for i in mesh_indices]
    for node in nodes:
        node["mesh"] = mesh_indices.index(node["mesh"])
        node.pop("translation", None)
        node.pop("children", None)
    materials = sorted({p["material"] for m in meshes for p in m["primitives"]})
    accessors = sorted({idx for m in meshes for p in m["primitives"] for idx in [p["indices"], *p["attributes"].values()]})
    for mesh in meshes:
        for p in mesh["primitives"]:
            p["material"] = materials.index(p["material"])
            p["indices"] = accessors.index(p["indices"])
            p["attributes"] = {k: accessors.index(v) for k, v in p["attributes"].items()}
    doc["materials"] = [doc["materials"][i] for i in materials]
    texture_info = []

    def collect(obj):
        if isinstance(obj, dict):
            for key, value in obj.items():
                if key.endswith("Texture") and isinstance(value, dict) and "index" in value:
                    texture_info.append(value)
                else:
                    collect(value)
        elif isinstance(obj, list):
            for value in obj:
                collect(value)

    collect(doc["materials"])
    textures = sorted({t["index"] for t in texture_info})
    for info in texture_info:
        info["index"] = textures.index(info["index"])
    doc["textures"] = [doc["textures"][i] for i in textures]
    images = sorted({t["source"] for t in doc["textures"]})
    for texture in doc["textures"]:
        texture["source"] = images.index(texture["source"])
    doc["images"] = [doc["images"][i] for i in images]
    doc["accessors"] = [doc["accessors"][i] for i in accessors]
    views = sorted({a["bufferView"] for a in doc["accessors"]} | {i["bufferView"] for i in doc["images"]})
    for item in [*doc["accessors"], *doc["images"]]:
        item["bufferView"] = views.index(item["bufferView"])
    new_binary = bytearray()
    new_views = []
    for index in views:
        view = copy.deepcopy(source["bufferViews"][index])
        offset = view.get("byteOffset", 0)
        while len(new_binary) % 4:
            new_binary.append(0)
        view["byteOffset"] = len(new_binary)
        view["buffer"] = 0
        new_binary.extend(binary[offset:offset + view["byteLength"]])
        new_views.append(view)
    doc.update(nodes=nodes, meshes=meshes, scenes=[{"nodes": list(range(len(nodes)))}], scene=0,
               bufferViews=new_views, buffers=[{"byteLength": len(new_binary)}])
    doc.pop("animations", None)
    doc.pop("skins", None)
    content = json.dumps(doc, separators=(",", ":")).encode()
    content += b" " * (-len(content) % 4)
    new_binary.extend(b"\0" * (-len(new_binary) % 4))
    output = struct.pack("<III", 0x46546C67, 2, 28 + len(content) + len(new_binary))
    output += struct.pack("<II", len(content), 0x4E4F534A) + content
    output += struct.pack("<II", len(new_binary), 0x004E4942) + new_binary
    (destination / "cave_modules.glb").write_bytes(output)
    print(f"Prepared {len(nodes)} models, {len(doc['materials'])} materials, {len(doc['images'])} embedded maps, {len(output):,} bytes")


if __name__ == "__main__":
    prepare()
