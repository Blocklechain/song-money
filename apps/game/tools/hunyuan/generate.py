#!/usr/bin/env python3
"""Offline Hunyuan3D -> song.money GLB generator.

Turns a single concept image into a game-ready GLB hero model using a LOCAL
Tencent Hunyuan3D install (shape via Hunyuan3D-2mini, optional texture via the
Hunyuan paint pipeline), then decimates to a mobile face budget and writes it to
apps/game/assets/models/hunyuan/<id>.glb.

LICENSE (read apps/game/THIRD_PARTY_NOTICES.md): the Output of this model is
licensed under the Tencent Hunyuan 3D 2.0 Community License, which EXCLUDES the
EU, UK, and South Korea and forbids displaying the Output there. song.money is
withdrawn from those App Store territories and additionally gates these assets at
runtime (scripts/legal/territory_gate.gd). Do not ship these meshes outside that
Territory.

This script does NOT vendor model weights — it imports hy3dgen from a local
Hunyuan3D checkout (HUNYUAN_HOME) and must be run with that project's venv
(torch + hy3dgen + trimesh). It never uploads, registers, or publishes anything.

Usage:
  HUNYUAN_HOME=/path/to/Hunyuan3D-2 \
  /path/to/Hunyuan3D-2/.venv/bin/python generate.py \
      --image concept/hero.png --id skin_nova [--texture] [--faces 8000]
"""
import argparse
import os
import sys
import time


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--image", required=True, help="concept image (png/jpg)")
    ap.add_argument("--id", required=True, help="asset id -> <id>.glb")
    ap.add_argument("--out-dir", default=None, help="override output dir")
    ap.add_argument("--faces", type=int, default=8000, help="mobile face budget")
    ap.add_argument("--steps", type=int, default=30, help="diffusion steps")
    ap.add_argument("--texture", action="store_true", help="also run the paint pass")
    ap.add_argument("--hunyuan-home",
                    default=os.environ.get("HUNYUAN_HOME", "/Users/admin/gen3d/Hunyuan3D-2"))
    args = ap.parse_args()

    if not os.path.isdir(args.hunyuan_home):
        print(f"ERROR: HUNYUAN_HOME not found: {args.hunyuan_home}", file=sys.stderr)
        return 2
    sys.path.insert(0, args.hunyuan_home)

    import numpy as np
    import torch
    from PIL import Image
    from hy3dgen.shapegen import Hunyuan3DDiTFlowMatchingPipeline

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    print(f"[gen] device={device} id={args.id} texture={args.texture}", flush=True)

    img = Image.open(args.image).convert("RGBA")
    arr = np.array(img)
    if arr[..., 3].min() == 255:  # opaque -> strip background
        import rembg
        img = rembg.remove(img.convert("RGB"), session=rembg.new_session("u2netp"))
        print("[gen] background removed (rembg u2netp)", flush=True)

    t0 = time.time()
    shape = Hunyuan3DDiTFlowMatchingPipeline.from_pretrained(
        "tencent/Hunyuan3D-2mini", subfolder="hunyuan3d-dit-v2-mini", device=device)
    mesh = shape(image=img, num_inference_steps=args.steps,
                 octree_resolution=256, mc_level=0.0, num_chunks=20000)[0]
    print(f"[gen] shape: verts={len(mesh.vertices)} faces={len(mesh.faces)} "
          f"({time.time()-t0:.0f}s)", flush=True)

    if args.texture:
        from hy3dgen.texgen import Hunyuan3DPaintPipeline
        paint = Hunyuan3DPaintPipeline.from_pretrained("tencent/Hunyuan3D-2")
        mesh = paint(mesh, image=img)
        print("[gen] texture painted", flush=True)

    # Decimate to a mobile-friendly budget (best effort; keep full mesh if the
    # decimation backend is unavailable).
    try:
        if len(mesh.faces) > args.faces:
            mesh = mesh.simplify_quadric_decimation(face_count=args.faces)
            print(f"[gen] decimated -> faces={len(mesh.faces)}", flush=True)
    except Exception as exc:  # noqa: BLE001 - optional optimisation
        print(f"[gen] WARN decimation skipped: {exc}", flush=True)

    out_dir = args.out_dir or os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "models", "hunyuan")
    os.makedirs(out_dir, exist_ok=True)
    target = os.path.join(out_dir, f"{args.id}.glb")
    mesh.export(target)
    print(f"EXPORTED {target}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
