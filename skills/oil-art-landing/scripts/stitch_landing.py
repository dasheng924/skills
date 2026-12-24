#!/usr/bin/env python3
"""Prepare compact JPEG references and vertically stitch modular landing page screens."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

try:
    from PIL import Image
except ImportError:  # pragma: no cover
    Image = None

MAX_REF_BYTES = 2 * 1024 * 1024


def require_pillow() -> None:
    if Image is None:
        print(
            "Pillow is required for image processing. Install it with: python3 -m pip install pillow",
            file=sys.stderr,
        )
        sys.exit(2)


def prepare_ref(input_path: Path, output_path: Path, max_bytes: int) -> None:
    require_pillow()
    if max_bytes <= 0:
        print("--max-bytes must be positive.", file=sys.stderr)
        sys.exit(2)
    if not input_path.is_file():
        print(f"Input image not found: {input_path}", file=sys.stderr)
        sys.exit(1)

    output_path.parent.mkdir(parents=True, exist_ok=True)
    with Image.open(input_path) as img:
        rgb = img.convert("RGB")
        for quality in (92, 86, 80, 72, 64):
            rgb.save(output_path, format="JPEG", quality=quality, optimize=True)
            size = output_path.stat().st_size
            if size <= max_bytes:
                print(f"Saved reference: {output_path} ({rgb.width}x{rgb.height}, {size} bytes, q={quality})")
                return

        for scale in (0.85, 0.75, 0.65, 0.55, 0.45):
            resized = rgb.resize(
                (max(1, int(rgb.width * scale)), max(1, int(rgb.height * scale))),
                Image.Resampling.LANCZOS,
            )
            resized.save(output_path, format="JPEG", quality=75, optimize=True)
            size = output_path.stat().st_size
            if size <= max_bytes:
                print(
                    f"Saved resized reference: {output_path} "
                    f"({resized.width}x{resized.height}, {size} bytes)"
                )
                return

    print(f"Could not compress {input_path} below {max_bytes} bytes.", file=sys.stderr)
    sys.exit(1)


def stitch_images(inputs: list[Path], output_path: Path, trim_inner_seam: int) -> None:
    require_pillow()
    if trim_inner_seam < 0:
        print("--trim-inner-seam must be non-negative.", file=sys.stderr)
        sys.exit(2)
    if len(inputs) < 2:
        print("Provide at least two screen images to stitch.", file=sys.stderr)
        sys.exit(2)

    missing = [str(p) for p in inputs if not p.is_file()]
    if missing:
        print(f"Missing input files: {', '.join(missing)}", file=sys.stderr)
        sys.exit(1)

    loaded: list[Image.Image] = []
    try:
        base_width = None
        for idx, path in enumerate(inputs):
            with Image.open(path) as raw:
                img = raw.convert("RGB")
            if base_width is None:
                base_width = img.width
            elif img.width != base_width:
                new_height = max(1, round(img.height * (base_width / img.width)))
                img = img.resize((base_width, new_height), Image.Resampling.LANCZOS)

            if trim_inner_seam > 0:
                top = trim_inner_seam if idx > 0 else 0
                bottom = img.height - trim_inner_seam if idx < len(inputs) - 1 else img.height
                if bottom > top:
                    img = img.crop((0, top, img.width, bottom))
            loaded.append(img)

        total_height = sum(im.height for im in loaded)
        with Image.new("RGB", (base_width, total_height)) as canvas:
            offset_y = 0
            for im in loaded:
                canvas.paste(im, (0, offset_y))
                offset_y += im.height

            output_path.parent.mkdir(parents=True, exist_ok=True)
            canvas.save(output_path)
            print(f"Stitched {len(loaded)} screens -> {output_path} ({canvas.width}x{canvas.height})")
    finally:
        for im in loaded:
            im.close()


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Prepare <2MiB reference JPEG and stitch modular 1536x1024 landing page screens."
    )
    sub = parser.add_subparsers(dest="command", required=True)

    ref_cmd = sub.add_parser("prepare-ref", help="Convert hero PNG into a compact JPEG for --ref.")
    ref_cmd.add_argument("input", type=Path, help="Source hero image path.")
    ref_cmd.add_argument("--out", required=True, type=Path, help="Output JPEG path.")
    ref_cmd.add_argument(
        "--max-bytes",
        type=int,
        default=MAX_REF_BYTES - 100_000,
        help="Maximum output byte size (default ~1.9 MiB).",
    )

    stitch_cmd = sub.add_parser("stitch", help="Vertically stitch ordered module screens into one PNG.")
    stitch_cmd.add_argument("inputs", nargs="+", type=Path, help="Ordered screen image paths.")
    stitch_cmd.add_argument("--out", required=True, type=Path, help="Output stitched image path.")
    stitch_cmd.add_argument(
        "--trim-inner-seam",
        type=int,
        default=0,
        help="Optional pixels to trim from touching inner seams between adjacent screens.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.command == "prepare-ref":
        prepare_ref(args.input, args.out, args.max_bytes)
    else:
        stitch_images(args.inputs, args.out, args.trim_inner_seam)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
