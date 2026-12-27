"""Offline export from the pinned PaddlePaddle Hugging Face snapshot."""
import hashlib
import json
import sys
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
from PIL import Image, ImageDraw, ImageFont
from transformers import AutoModelForTextRecognition

# PaddlePaddle/PP-OCRv6_small_rec_safetensors @ fe049fb103f57443fe8840c54ed06b702f3c1de5
source, output = map(Path, sys.argv[1:])
for name, expected in {
    "config.json": "8693fd8485e8543e13d0f6dde3891a3f4af9a47fc4e3a391fbed71f8015c899e",
    "model.safetensors": "f65a332afe5aa663f0b9d5706f4ae8457b5b4058a842d5c1eb22df505c27d642",
    "preprocessor_config.json": "2b24fa36f548893f26a931cf44f1a1a6b2b14ed7e2f8f8e28e6848801a8278db",
}.items():
    if hashlib.sha256((source / name).read_bytes()).hexdigest() != expected:
        raise ValueError(name)
chars = json.loads((source / "preprocessor_config.json").read_text())["character_list"]


class Recognizer(torch.nn.Module):
    def __init__(self):
        super().__init__()
        self.rec = AutoModelForTextRecognition.from_pretrained(
            source, local_files_only=True, attn_implementation="eager"
        )

    def forward(self, pixels):
        # Keep the large CTC matrix on the compute device.
        p = self.rec(pixels).last_hidden_state
        return p.argmax(-1).int(), p.amax(-1)


def decode(ids):
    return "".join(chars[k] for i, k in enumerate(ids) if k and (not i or k != ids[i-1]))


def fixture(text):
    image = Image.new("L", (960, 48), 255)
    font = ImageFont.truetype("/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc", 42)
    ImageDraw.Draw(image).text((3, 24), text, font=font, fill=0, anchor="lm")
    return np.tile(np.asarray(image, dtype=np.float32) / 127.5 - 1, (1, 3, 1, 1))


torch.set_num_threads(3)
output.mkdir(exist_ok=True)
with torch.no_grad():
    model = Recognizer().eval()
    inp = torch.zeros(1, 3, 48, 960)
    traced = torch.jit.trace(model, inp, check_trace=False)
    ml = ct.convert(
        traced, inputs=[ct.TensorType(name="pixels", shape=inp.shape)],
        outputs=[ct.TensorType(name="ids"), ct.TensorType(name="scores")],
        minimum_deployment_target=ct.target.macOS14, compute_units=ct.ComputeUnit.CPU_ONLY,
        compute_precision=ct.precision.FLOAT32
    )
    for phrase in ["明日は晴れるかな", "駅まで歩いて三十分です", "五月の風と青い空", "今日は図書館に行きました。"]:
        x = fixture(phrase)
        ids, scores = model(torch.from_numpy(x))
        ref = decode(ids.numpy()[0])
        y = ml.predict({"pixels": x})
        result = decode(y["ids"].reshape(-1))
        drift = abs(scores.numpy() - y["scores"]).max()
        print(phrase, ref, result, drift)
        if not ref or ref != result or drift > 0.01:
            raise ValueError("Core ML parity failure")
    ml.save(str(output / "PaddleSmall.mlpackage"))
    (output / "paddle.json").write_text(json.dumps(chars, ensure_ascii=False), encoding="utf-8")
