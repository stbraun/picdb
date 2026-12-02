"""Converts InsightFace's MobileFaceNet (w600k_mbf.onnx) to a Core ML .mlpackage.

Run by scripts/fetch_face_model.sh in a throwaway venv (Python 3.12, torch 2.2.2, onnx2torch, coremltools 8.1,
onnxruntime). The input ONNX file is SHA-256 pinned by the caller. Conversion output isn't byte-reproducible,
so instead this script verifies it numerically against onnxruntime and fails if they disagree.

Model: InsightFace "buffalo_s" recognition model (MobileFaceNet, trained on WebFace600K).
Licence: InsightFace models are for non-commercial research use only,
https://github.com/deepinsight/insightface#license

Usage: convert_face_model.py <w600k_mbf.onnx> <output.mlpackage>
"""
import sys

import coremltools as ct
import numpy as np
import onnx
import onnxruntime as ort
import torch
from onnx2torch import convert

SIDE = 112


def main(onnx_path: str, out_path: str) -> None:
    torch_model = convert(onnx.load(onnx_path)).eval()
    example = torch.rand(1, 3, SIDE, SIDE) * 2 - 1
    traced = torch.jit.trace(torch_model, example)

    # InsightFace preprocessing: RGB, (pixel - 127.5) / 127.5, baked into the image input.
    mlmodel = ct.convert(
        traced,
        convert_to="mlprogram",
        inputs=[ct.ImageType(name="face", shape=(1, 3, SIDE, SIDE), scale=1 / 127.5,
                             bias=[-1.0, -1.0, -1.0], color_layout=ct.colorlayout.RGB)],
        outputs=[ct.TensorType(name="embedding")],
        compute_precision=ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.macOS14,
    )
    mlmodel.short_description = "InsightFace MobileFaceNet (w600k_mbf) face embedding, 112x112 aligned RGB face -> 512 floats"
    mlmodel.license = "InsightFace: non-commercial research use only"
    mlmodel.author = "InsightFace (deepinsight); converted for PicDB"
    verify(onnx_path, mlmodel)  # exits on mismatch, before anything is written
    mlmodel.save(out_path)


def verify(onnx_path: str, mlmodel) -> None:
    """Compares Core ML against onnxruntime on random 'images'; both must agree closely."""
    from PIL import Image

    session = ort.InferenceSession(onnx_path, providers=["CPUExecutionProvider"])
    input_name = session.get_inputs()[0].name
    rng = np.random.default_rng(0)
    worst = 1.0
    for _ in range(5):
        pixels = rng.integers(0, 256, size=(SIDE, SIDE, 3), dtype=np.uint8)
        reference = session.run(None, {input_name: ((pixels.astype(np.float32) - 127.5) / 127.5).transpose(2, 0, 1)[None]})[0][0]
        coreml = mlmodel.predict({"face": Image.fromarray(pixels, "RGB")})["embedding"].reshape(-1)
        cosine = float(np.dot(reference, coreml) / (np.linalg.norm(reference) * np.linalg.norm(coreml)))
        worst = min(worst, cosine)
    print(f"verification: worst cosine(Core ML, onnxruntime) = {worst:.6f}")
    if worst < 0.999:
        sys.exit("error: converted model disagrees with the ONNX reference")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
