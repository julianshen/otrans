"""Offline RT-DETR-v2 export. Validate detections, not the order of top-k queries."""
import hashlib
import sys
from pathlib import Path
import coremltools as ct
import numpy as np
from PIL import Image, ImageDraw, ImageFont
import torch
from transformers import RTDetrV2ForObjectDetection

source, dest = map(Path, sys.argv[1:])
for name, digest in {
    "config.json": "b6d707933e12e9593a7025604be1c95add70a6db371fdd1532e8854e2256e072",
    "model.safetensors": "037930a861e67870eb345be01b28cc70d7e2b7956528e48ee0ebdb0c093df80d",
    "preprocessor_config.json": "7e9e2245806aa3ef068a5321f5eebee3116fa4cec560173231954ffaca930eca",
}.items():
    if hashlib.sha256((source / name).read_bytes()).hexdigest() != digest:
        raise ValueError(name)


class Detector(torch.nn.Module):
    def __init__(self):
        super().__init__()
        self.net = RTDetrV2ForObjectDetection.from_pretrained(
            source, local_files_only=True, use_safetensors=True, attn_implementation="eager",
            anchor_image_size=[640, 640])

    def forward(self, page):
        out = self.net(pixel_values=page)
        return out.logits.sigmoid(), out.pred_boxes


def fixture(offset):
    image = Image.new("L", (640, 640), 170)
    draw = ImageDraw.Draw(image)
    font = ImageFont.truetype("/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc", 24)
    for x, y, cols in [(455, 10, ["明日は", "晴れるかな"]), (140, 240, ["駅前で", "待ってるよ"])]:
        x += offset
        draw.ellipse((x-73, y, x+73, y+234), fill=255, outline=0, width=3)
        for j, line in enumerate(cols):
            for k, c in enumerate(line):
                draw.text((x+6-j*32, y+43+k*27), c, font=font, fill=0)
    draw.text((300, 570), "もうすぐ春です", font=font, fill=0)
    return np.tile(np.asarray(image, np.float32) / 255, (1, 3, 1, 1))


def validate(model, ml):
    for offset in [0, 37]:
        pixels = fixture(offset)
        scores, boxes = (v.numpy()[0] for v in model(torch.from_numpy(pixels)))
        result = ml.predict({"page": pixels})
        other, coords = result["scores"][0], result["boxes"][0]
        if other.shape != (300, 3) or coords.shape != (300, 4) or not all(
                np.isfinite(a).all() for a in [other, coords]):
            raise ValueError("Invalid output tensors")
        for a, b, c, d in [(scores, boxes, other, coords), (other, coords, scores, boxes)]:
            hits = np.argwhere(a > 0.5)
            if not {0, 1}.issubset(set(hits[:, 1])):
                raise ValueError("Fixture missing bubbles or text")
            for i, label in hits:
                j = np.argmin(np.abs(d-b[i]).max(1) + np.abs(c[:, label]-a[i, label]))
                delta = abs(c[j, label]-a[i, label])
                drift = np.max(np.abs(d[j]-b[i])) * 640
                print(offset, label, a[i, label], delta, drift)
                if delta > 0.02 or drift > 2:
                    raise ValueError("Core ML parity failure")


torch.set_num_threads(4)
torch.set_grad_enabled(False)
model = Detector().eval()
x = torch.from_numpy(fixture(0))
traced = torch.jit.trace(model, x, check_trace=False)
ml = ct.convert(
    traced, inputs=[ct.TensorType(name="page", shape=x.shape)],
    outputs=[ct.TensorType(name=k, dtype=np.float32) for k in ("scores", "boxes")],
    minimum_deployment_target=ct.target.macOS14, compute_precision=ct.precision.FLOAT32,
    compute_units=ct.ComputeUnit.CPU_AND_GPU)
validate(model, ml)
ml.save(str(dest / "Ogkalu.mlpackage"))
