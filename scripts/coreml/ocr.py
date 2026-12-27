"""Fixed-shape ViT and cached, four-beam BERT decoder for manga-ocr-base."""
import torch
from torch import nn
import torch.nn.functional as F


class Weights(nn.Module):
    def __init__(self, state):
        super().__init__()
        self.state = state

    def params(self, key):
        return self.state[key + ".weight"], self.state[key + ".bias"]

    def norm(self, x, key):
        return F.layer_norm(x, (768,), *self.params(key), eps=1e-12)

    def linear(self, x, key):
        return F.linear(x, *self.params(key))

    def mlp(self, x, prefix):
        return self.linear(F.gelu(self.linear(x, prefix + "intermediate.dense")),
                           prefix + "output.dense")

    @staticmethod
    def attention(q, k, v, mask=0.):
        def heads(x):
            return x.reshape(x.size(0), x.size(1), 12, 64).transpose(1, 2)
        scores = heads(q) @ heads(k).transpose(2, 3) * .125
        result = (scores + mask).softmax(-1) @ heads(v)
        return result.transpose(1, 2).reshape(q.size(0), q.size(1), 768)


class Encoder(Weights):
    def forward(self, pixels):
        x = F.conv2d(pixels, *self.params("encoder.embeddings.patch_embeddings.projection"), stride=16)
        x = torch.cat((self.state["encoder.embeddings.cls_token"], x.flatten(2).transpose(1, 2)), 1)
        x = x + self.state["encoder.embeddings.position_embeddings"]
        for i in range(12):
            layer = f"encoder.encoder.layer.{i}."
            z = self.norm(x, layer + "layernorm_before")
            q, k, v = [self.linear(z, layer + "attention.attention." + t)
                       for t in ("query", "key", "value")]
            x = x + self.linear(self.attention(q, k, v), layer + "attention.output.dense")
            x = x + self.mlp(self.norm(x, layer + "layernorm_after"), layer)
        x = self.norm(x, "encoder.layernorm")
        # Each glyph attends to the same image. Project it just once per crop.
        return torch.cat([self.linear(x, f"decoder.bert.encoder.layer.{i}.crossattention.self.{t}")
                          for i in range(2) for t in ("key", "value")], 0)


class Step(Weights):
    def forward(self, tokens, position, memory, history, mask):
        def embed(index, table):
            return F.embedding(index, self.state[f"decoder.bert.embeddings.{table}_embeddings.weight"])
        x = embed(tokens, "word") + self.state["decoder.bert.embeddings.token_type_embeddings.weight"][0]
        x = self.norm(x + embed(position, "position"), "decoder.bert.embeddings.LayerNorm")
        fresh = []
        for i in range(2):
            layer = f"decoder.bert.encoder.layer.{i}."
            for cross in (False, True):
                p = layer + ("crossattention." if cross else "attention.")
                q = self.linear(x, p + "self.query")
                if cross:
                    k, v = [memory[j:j+1] for j in (2*i, 2*i+1)]
                    a = self.attention(q, k, v)
                else:
                    k, v = [self.linear(x, p + "self." + t) for t in ("key", "value")]
                    fresh.extend((k, v))
                    a = self.attention(q, torch.cat((k, history[2*i]), 1),
                                       torch.cat((v, history[2*i+1]), 1), mask)
                x = self.norm(x + self.linear(a, p + "output.dense"), p + "output.LayerNorm")
            x = self.norm(x + self.mlp(x, layer), layer + "output.LayerNorm")
        x = self.linear(x, "decoder.cls.predictions.transform.dense")
        x = self.norm(F.gelu(x), "decoder.cls.predictions.transform.LayerNorm")
        return self.linear(x, "decoder.cls.predictions.decoder").squeeze(1), torch.cat(fresh, 1).transpose(0, 1)
