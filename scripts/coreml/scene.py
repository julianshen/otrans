"""Run in a scratch directory containing the pinned safetensors. No remote code."""
import hashlib
from pathlib import Path
import torch
import coremltools as ct
import numpy as np
from safetensors.torch import load_file
from ultralytics.nn.tasks import SegmentationModel

assert hashlib.sha256(Path("best.safetensors").read_bytes()).hexdigest() == "47a43b9d3b9db3bd6000ba0cd1b813411742bb8b562e17bf6fe33b2276c18ed4"
torch.manual_seed(35)
net = SegmentationModel("yolo11m-seg.yaml", nc=3, verbose=False)
net.load_state_dict(load_file("best.safetensors"), strict=True)
net.eval().fuse(verbose=False)
head = net.model[-1]
head.export, head.format, head.dynamic = True, "torchscript", False
x = torch.rand(1,3,1024,1024)
with torch.no_grad():
    ref = net(x)
    print([a.shape for a in ref])
    graph = torch.jit.trace(net, x, check_trace=False)
ml = ct.convert(graph, inputs=[ct.TensorType(name="page", shape=x.shape, dtype=np.float32)],
                outputs=[ct.TensorType(name=n, dtype=np.float32) for n in ["instances","masks"]],
                minimum_deployment_target=ct.target.macOS14, compute_units=ct.ComputeUnit.CPU_AND_GPU)
ml.save("Scene.mlpackage")
out = ml.predict({"page":x.numpy()})
for name, a in zip(["instances","masks"],ref):
    b = out[name]
    error = abs(b - a.numpy())
    print(name, b.shape, error.mean(), error.max())
    assert np.isfinite(b).all() and error.mean() < 0.2
