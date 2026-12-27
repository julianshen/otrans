"""Developer-only exporter for the pinned OTrans model sources. No network."""
from pathlib import Path
import os
import sys
import shutil
import numpy as np
import coremltools as ct
import torch
import torch.nn.functional as F
from torch import nn

source = Path(os.environ["OTRANS_SOURCE"])
out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
torch.set_num_threads(4)
torch.manual_seed(1)
torch.set_grad_enabled(False)


def export(name, module, inputs, outputs, half=False):
    values = tuple(inputs.values())
    graph = torch.jit.trace(module.eval(), values, check_trace=False)
    spec = ct.convert(
        graph, convert_to="mlprogram", minimum_deployment_target=ct.target.macOS14,
        compute_precision=ct.precision.FLOAT16 if half else ct.precision.FLOAT32,
        inputs=[ct.TensorType(name=k, shape=tuple(x.shape), dtype=x.numpy().dtype)
                for k, x in inputs.items()],
        outputs=[ct.TensorType(name=k, dtype=np.float32) for k in outputs],
        skip_model_load=True)
    spec.save(str(out / (name + ".mlpackage")))
    print("Exported", name, flush=True)


class Detector(nn.Module):
    """Rebuild the fixed-size ONNX ops used by the pinned Comic Text Detector."""
    def __init__(self):
        super().__init__()
        import onnx
        graph = onnx.load(source / "detector.onnx").graph
        self.weights = {v.name: torch.from_numpy(onnx.numpy_helper.to_array(v).copy())
                        for v in graph.initializer}
        self.ops = []
        for n in graph.node:
            args = {a.name: onnx.helper.get_attribute_value(a) for a in n.attribute}
            self.ops.append((n.op_type, n.output[0], list(n.input), args))

    def forward(self, images):
        data = dict(self.weights, images=images)
        for op, dest, keys, a in self.ops:
            x, *w = [data[k] for k in keys]
            if op in ("Conv", "ConvTranspose"):
                fn = F.conv2d if op == "Conv" else F.conv_transpose2d
                assert a["pads"][:2] == a["pads"][2:]
                y = fn(x, *w, stride=a["strides"], padding=a["pads"][:2],
                       dilation=a["dilations"], groups=a["group"])
            elif op == "BatchNormalization":
                y = F.batch_norm(x, w[2], w[3], w[0], w[1], eps=a["epsilon"])
            elif op in ("AveragePool", "MaxPool"):
                fn = F.avg_pool2d if op == "AveragePool" else F.max_pool2d
                y = fn(x, a["kernel_shape"], a["strides"], a["pads"][:2])
            elif op == "Resize":
                assert w[-1].tolist() == [1, 1, 2, 2]
                y = F.interpolate(x, scale_factor=2., mode="nearest")
            elif op == "Relu": y = F.relu(x)
            elif op == "LeakyRelu": y = F.leaky_relu(x, a["alpha"])
            elif op == "Sigmoid": y = x.sigmoid()
            elif op == "Concat": y = torch.cat([x] + w, dim=a["axis"])
            elif op == "Reshape": y = x.reshape(w[0].tolist())
            elif op == "Transpose": y = x.permute(a["perm"])
            elif op == "Slice":
                start, end, axis, step = [v.item() for v in w]
                assert axis == 4 and step == 1
                y = x[..., start:min(7, end)]
            elif op == "Mul": y = x * w[0]
            elif op == "Add": y = x + w[0]
            elif op == "Sub": y = x - w[0]
            elif op == "Pow": y = x ** w[0].item()
            else: raise ValueError(op)
            data[dest] = y
        return data["blk"], data["det"][:, :1]


if "detector" in sys.argv:
    import onnxruntime as ort
    module = Detector()
    demo = torch.rand(1, 3, 1024, 1024)
    session = ort.InferenceSession(str(source / "detector.onnx"), providers=["CPUExecutionProvider"])
    ref = session.run(["blk", "det"], {"images": demo.numpy()})
    for actual, expected in zip(module(demo), [ref[0], ref[1][:,:1]]):
        np.testing.assert_allclose(actual.numpy(), expected, rtol=.001, atol=.005)
    del session
    export("Detector", module, {"images": demo}, ["blocks", "lines"], half="fp32" not in sys.argv)


if "ocr" in sys.argv:
    from ocr import Encoder, Step
    from transformers import VisionEncoderDecoderModel
    model = VisionEncoderDecoderModel.from_pretrained(source / "model", local_files_only=True).eval()
    state = model.state_dict()
    encoder, step = Encoder(state), Step(state)
    pixels = torch.rand(1, 3, 224, 224) * 2 - 1
    memory = encoder(pixels)
    history = torch.zeros(4, 4, 127, 768)
    mask = torch.full((1, 1, 1, 128), -10000.)
    ids = torch.tensor([[2, 2, 146, 805], [2, 2, 1278, 256], [2, 2, 555, 202], [2, 2, 111, 150]])
    ref = model(pixel_values=pixels.expand(4,-1,-1,-1), decoder_input_ids=ids).logits
    for i in range(ids.shape[1]):
        mask[..., i] = 0
        sample = dict(tokens=ids[:,i:i+1].contiguous().int(), position=torch.tensor([[i]], dtype=torch.int32),
                      memory=memory, history=history, mask=mask)
        logits, kv = step(**sample)
        print("step", i, (logits-ref[:,i]).abs().max().item())
        torch.testing.assert_close(logits, ref[:,i], rtol=.001, atol=.001)
        history[:,:,i] = kv
    export("Step", step, sample, ["logits", "fresh"])
    export("Encoder", encoder, {"pixels": pixels}, ["memory"], half="fp32" not in sys.argv)
    shutil.copyfile(source / "model/vocab.txt", out / "vocab.txt")
