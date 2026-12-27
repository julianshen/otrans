"""Export MAGI detection and speech links only, from pinned local byte ranges."""
import hashlib
import json
from pathlib import Path
import numpy as np
import torch
import coremltools as ct
from transformers.models.conditional_detr.modeling_conditional_detr import (
    ConditionalDetrConfig, ConditionalDetrModel, ConditionalDetrMLPPredictionHead as Head
)

def weights():
    for line in Path(__file__).with_suffix(".sha").read_text().splitlines():
        digest, filename = line.split()
        assert hashlib.sha256(Path(filename).read_bytes()).hexdigest() == digest
    h = Path("header").read_bytes()
    n = int.from_bytes(h[:8], "little")
    state = {}
    index = json.loads(h[8:8+n])
    for file in Path.cwd().glob("[0-9]*-[0-9]*"):
        begin, end = map(int, file.name.split("-"))
        block = bytearray(file.read_bytes())
        for name, spec in index.items():
            if name == "__metadata__":
                continue
            i, j = [v + n + 8 for v in spec["data_offsets"]]
            if begin <= i < j <= end+1:
                assert spec["dtype"] == "F32"
                state[name] = torch.frombuffer(block, dtype=torch.float32, count=(j-i)//4,
                                               offset=i-begin).view(spec["shape"])
    return state

class Link(torch.nn.Module):
    def __init__(self):
        super().__init__()
        c = ConditionalDetrConfig(**json.loads(Path("config.json").read_text())["detection_model_config"])
        c.use_pretrained_backbone = False
        self.detection_transformer = ConditionalDetrModel(c)
        self.bbox_predictor = Head(256,256,4,3)
        self.class_labels_classifier = torch.nn.Linear(256,3)
        self.is_this_text_a_dialogue = Head(256,256,1,3)
        self.text_character_matching_head = Head(768,256,1,3)

    def forward(self, page):
        det = self.detection_transformer(page, return_dict=True)
        tokens = det.last_hidden_state[0]
        obj = tokens[:300]
        center = det.reference_points[:300,0].clamp(1e-5, 1-1e-5)
        delta = self.bbox_predictor(obj)
        xy = (delta[:,:2] + torch.log(center/(1-center))).sigmoid()
        cls = self.class_labels_classifier(obj).sigmoid()
        confidence = self.is_this_text_a_dialogue(obj).sigmoid()
        rows = torch.cat([xy, delta[:,2:].sigmoid(), cls, confidence],1)
        # Bound the matching head without changing any selected pair's logit.
        a = cls[:,1].topk(32).indices
        b = cls[:,0].topk(32).indices
        pairs = torch.cat([obj[a][:,None,:].expand(32,32,256),
                           obj[b][None,:,:].expand(32,32,256),
                           tokens[301].reshape(1,1,256).expand(32,32,256)],2)
        scores = self.text_character_matching_head(pairs).sigmoid()
        return rows[a], rows[b], scores[:,:,0]

torch.manual_seed(35)
model = Link().eval()
model.load_state_dict(weights(), strict=True)
x = torch.randn(1,3,800,800)
with torch.no_grad():
    ref = model(x)
    print([a.shape for a in ref])
    graph = torch.jit.trace(model, x, check_trace=False)
names = ["words","people","links"]
ml = ct.convert(graph, inputs=[ct.TensorType(name="page", shape=x.shape, dtype=np.float32)],
                outputs=[ct.TensorType(name=n, dtype=np.float32) for n in names],
                minimum_deployment_target=ct.target.macOS14, compute_units=ct.ComputeUnit.CPU_AND_GPU,
                compute_precision=ct.precision.FLOAT32)
ml.save("Link.mlpackage")
out = ml.predict({"page":x.numpy()})
for name, a in zip(names,ref):
    b = out[name]
    error = abs(b - a.numpy())
    print(name, b.shape, error.mean(), error.max())
    assert np.isfinite(b).all() and error.mean() < 0.01
