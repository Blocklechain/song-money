#!/usr/bin/env python3
"""Concept-art generator for the Hunyuan3D image->3D pipeline.

Makes a clean, single-subject, plain-background concept image with Stable
Diffusion XL (local, MPS) that is well suited as input to generate.py (image->3D).
No server required — uses the diffusers SDXL weights already cached in the HF hub.

Usage (run with the gen3d venv that has diffusers + torch):
  /Users/admin/gen3d/.venv/bin/python concept.py \
      --prompt "a friendly round glowing music mascot" --id skin_orb [--turbo] [--seed 7]

Output: tools/hunyuan/concept/<id>.png  (feed to generate.py --image ...)
"""
import argparse
import os

# A style wrapper that steers SDXL toward a single, centred, background-free
# subject — the shape most reliable for image->3D.
# Kept short so prompt + style stays within CLIP's 77-token window.
STYLE = (", single centered object, plain light grey background, "
         "studio lighting, three-quarter view, high detail game asset")
NEGATIVE = ("multiple objects, cropped, busy background, floor shadow, "
            "text, watermark, people, blurry, low quality")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--prompt", required=True)
    ap.add_argument("--id", required=True)
    ap.add_argument("--out-dir", default=None)
    ap.add_argument("--steps", type=int, default=0, help="0 = auto (30 base / 4 turbo)")
    ap.add_argument("--guidance", type=float, default=-1.0, help="<0 = auto")
    ap.add_argument("--size", type=int, default=1024)
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--turbo", action="store_true", help="SDXL-Turbo (fast, lower detail)")
    args = ap.parse_args()

    import torch
    from diffusers import StableDiffusionXLPipeline, AutoencoderKL

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    dtype = torch.float16 if device == "mps" else torch.float32

    if args.turbo:
        pipe = StableDiffusionXLPipeline.from_pretrained(
            "stabilityai/sdxl-turbo", torch_dtype=dtype, variant="fp16")
        steps = args.steps or 4
        guidance = args.guidance if args.guidance >= 0 else 0.0
    else:
        vae = AutoencoderKL.from_pretrained("madebyollin/sdxl-vae-fp16-fix", torch_dtype=dtype)
        pipe = StableDiffusionXLPipeline.from_pretrained(
            "stabilityai/stable-diffusion-xl-base-1.0", vae=vae,
            torch_dtype=dtype, variant="fp16")
        steps = args.steps or 30
        guidance = args.guidance if args.guidance >= 0 else 7.0

    pipe = pipe.to(device)
    pipe.enable_attention_slicing()
    print(f"[concept] device={device} turbo={args.turbo} steps={steps} id={args.id}", flush=True)

    gen = torch.Generator(device="cpu").manual_seed(args.seed)
    image = pipe(
        prompt=args.prompt + STYLE,
        negative_prompt=NEGATIVE,
        num_inference_steps=steps,
        guidance_scale=guidance,
        height=args.size, width=args.size,
        generator=gen,
    ).images[0]

    out_dir = args.out_dir or os.path.join(os.path.dirname(os.path.abspath(__file__)), "concept")
    os.makedirs(out_dir, exist_ok=True)
    target = os.path.join(out_dir, f"{args.id}.png")
    image.save(target)
    print(f"SAVED {target}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
