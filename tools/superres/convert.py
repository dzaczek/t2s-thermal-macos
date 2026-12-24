"""Convert the three super-resolution networks to Core ML.

    uv venv --python 3.12 .venv && uv pip install --python .venv/bin/python -r requirements.txt
    .venv/bin/python convert.py [span rlfn swinir]

Every download is pinned by SHA-256. Input and output are one grey channel,
0...1, at the sensor's fixed 256x192. The networks expect RGB, so the channel
is repeated on the way in and averaged on the way out, inside the model.
"""
import hashlib
import struct
import sys
import types
import urllib.request
import zlib
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
from torch import nn

HERE = Path(__file__).resolve().parent
CACHE = HERE / '.cache'
MODELS = HERE.parents[1] / 'camera_extension/T2SCameraApp/Models'
HEIGHT, WIDTH = 192, 256

GITHUB = 'https://raw.githubusercontent.com/'
SPAN = GITHUB + 'hongyuanyu/SPAN/c77a5917759f09e66fbc7124220c5afc5ee221e5/'
RLFN = GITHUB + 'bytedance/RLFN/bccfde91bf8b2de80789ec033a029e6f2a932330/'
SWINIR = GITHUB + 'JingyunLiang/SwinIR/6545850fbf8df298df73d81f3e8cba638787c8bd/'
FILES = {
    'span_arch.py': (SPAN + 'basicsr/archs/span_arch.py',
                     '9ff5a8d5b570877a5cdb09e0ca31c9313b2a07177fb63d91d1c02d05c3118cd1'),
    'span_x2.pth': ('https://drive.usercontent.google.com/download?id=1iYUA2TzKuxI0vzmA-UXr_nB43XgPOXUg'
                    '&export=download&confirm=t', '561fd5cf419a23d4de1231ce258180f61aee4aa8caa1aaaa783769c7301847bc'),
    'block.py': (RLFN + 'model/block.py', '6f5a612bc72fd082e83e24d0de4257e34f67978327b359d93b47a3f4bb73a08e'),
    'rlfn.py': (RLFN + 'model/rlfn.py', '4f3c6cb926a9dc4e5dca6c47443a32ba6964590e0933c743d77cc08f1498e613'),
    'rlfn_x2.pth': (RLFN + 'model_zoo/rlfn_x2.pth', 'eafe5d5feeb122022453595c06d79160facdc157ae88deb02a44c50f5eba2d41'),
    'network_swinir.py': (SWINIR + 'models/network_swinir.py',
                          '9e143898679ebeebc5d2fc94ad1b89c38aa4a4d43da4e0fcba0f93e476994913'),
    'swinir_x2.pth': ('https://github.com/JingyunLiang/SwinIR/releases/download/v0.0/'
                      '002_lightweightSR_DIV2K_s64w8_SwinIR-S_x2.pth',
                      '193b229909ca89cd8b55de9c9e7fce146ae759d59dfcd78d8feb9dd1d6fa0fd7'),
}


def span_weights(stream):
    """SPAN publishes one large zip; the x2 weights are near its start."""
    while True:
        header = stream.read(30)
        if header[:4] != b'PK\3\4':
            raise ValueError('spanx2_ch48.pth not found in the SPAN archive')
        method, size, name_length, extra = struct.unpack('<8xH8xI4xHH', header)
        name = stream.read(name_length).decode()
        stream.read(extra)
        data = stream.read(size)
        if name.endswith('spanx2_ch48.pth'):
            return zlib.decompress(data, -15) if method == 8 else data


def fetch(name):
    path = CACHE / name
    url, digest = FILES[name]
    if not path.exists():
        print('downloading', name)
        CACHE.mkdir(exist_ok=True)
        with urllib.request.urlopen(url, timeout=60) as stream:
            path.write_bytes(span_weights(stream) if name == 'span_x2.pth' else stream.read())
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError(f'{path} does not match its pinned checksum')
    return path


def weights(name):
    state = torch.load(fetch(name), map_location='cpu', weights_only=True)
    for key in ('params_ema', 'params'):
        if key in state:
            return state[key]
    return state


def stub(name, **members):
    """Stand in for a training-framework import the network does not use."""
    parts = name.split('.')
    for i in range(1, len(parts) + 1):
        sys.modules.setdefault('.'.join(parts[:i]), types.ModuleType('.'.join(parts[:i])))
    for key, value in members.items():
        setattr(sys.modules[name], key, value)


def span():
    class Registry:
        def register(self):
            return lambda cls: cls
    stub('basicsr.utils.registry', ARCH_REGISTRY=Registry())
    fetch('span_arch.py')
    import span_arch
    net = span_arch.SPAN(3, 3, feature_channels=48, upscale=2)
    net.load_state_dict(weights('span_x2.pth'), strict=True)
    # Merge the training branches once instead of on every call.
    for module in net.modules():
        if isinstance(module, span_arch.Conv3XC):
            module.update_params()
            module.update_params = lambda: None
    return net, 1


def rlfn():
    fetch('block.py')
    fetch('rlfn.py')
    import block
    stub('model', block=block)
    import rlfn as source
    net = source.RLFN(upscale=2)
    net.load_state_dict(weights('rlfn_x2.pth'), strict=True)
    return net, 255


def swinir():
    stub('timm.models.layers', DropPath=nn.Identity, to_2tuple=lambda x: x if isinstance(x, tuple) else (x, x),
         trunc_normal_=nn.init.trunc_normal_)
    fetch('network_swinir.py')
    import network_swinir as source

    # Core ML tensors have at most five dimensions; these two use six. With a
    # batch of one the batch dimension can simply be left out.
    def partition(x, size):
        _, h, w, c = x.shape
        x = x.reshape(h // size, size, w // size, size, c).permute(0, 2, 1, 3, 4)
        return x.reshape(-1, size, size, c)

    def reverse(windows, size, h, w):
        x = windows.reshape(h // size, w // size, size, size, -1).permute(0, 2, 1, 3, 4)
        return x.reshape(1, h, w, -1)

    probe = torch.rand(1, HEIGHT, WIDTH, 6)
    assert torch.equal(partition(probe, 8), source.window_partition(probe, 8))
    assert torch.equal(reverse(partition(probe, 8), 8, HEIGHT, WIDTH), probe)
    source.window_partition, source.window_reverse = partition, reverse
    net = source.SwinIR(upscale=2, img_size=(HEIGHT, WIDTH), window_size=8, img_range=1., depths=[6] * 4,
                        embed_dim=60, num_heads=[6] * 4, mlp_ratio=2, drop_path_rate=0.,
                        upsampler='pixelshuffledirect')
    # Attention masks depend only on the image size, which differs from training.
    state = {k: v for k, v in weights('swinir_x2.pth').items() if not k.endswith('attn_mask')}
    missing, unexpected = net.load_state_dict(state, strict=False)
    assert not unexpected and all(k.endswith('attn_mask') for k in missing), (missing, unexpected)
    return net, 1


class Grey(nn.Module):
    def __init__(self, net, level):
        super().__init__()
        self.net, self.level = net, level

    def forward(self, grey):
        out = self.net(grey.repeat(1, 3, 1, 1) * self.level)
        return (out.mean(1, keepdim=True) / self.level).clamp(0, 1)


NETWORKS = {'span': span, 'rlfn': rlfn, 'swinir': swinir}
# SPAN works on values up to 255 and multiplies them, which overflows 16 bits
# at strong edges and shows as black and white specks.
PRECISION = {'span': ct.precision.FLOAT32, 'rlfn': ct.precision.FLOAT16, 'swinir': ct.precision.FLOAT16}


def torch_model(name):
    if str(CACHE) not in sys.path:
        sys.path.insert(0, str(CACHE))
    net, level = NETWORKS[name]()
    return Grey(net, level).eval()


def main():
    MODELS.mkdir(exist_ok=True)
    y, x = np.mgrid[0:HEIGHT, 0:WIDTH]
    # Half smooth, half black and white edges with noise: the latter drive the
    # networks' inner values highest, where low precision breaks first.
    smooth = .5 + .3 * np.sin(x / 9) * np.cos(y / 7)
    hard = (np.hypot(x - 128, y - 96) < 70) + np.random.default_rng(0).normal(0, .02, x.shape)
    probe = torch.from_numpy(np.clip(np.where(y < 96, smooth, hard), 0, 1).astype(np.float32))[None, None]
    for name in sys.argv[1:] or NETWORKS:
        model = torch_model(name)
        with torch.no_grad():
            expected = model(probe).numpy()
            traced = torch.jit.trace(model, probe)
        converted = ct.convert(
            traced, convert_to='mlprogram', minimum_deployment_target=ct.target.macOS14,
            compute_precision=PRECISION[name], compute_units=ct.ComputeUnit.CPU_AND_GPU,
            inputs=[ct.TensorType('grey', probe.shape, dtype=np.float32)],
            outputs=[ct.TensorType('upscaled', dtype=np.float32)])
        path = MODELS / f'{name}.mlpackage'
        converted.save(str(path))
        actual = converted.predict({'grey': probe.numpy()})['upscaled']
        error = np.abs(actual - expected) * 255
        print(f'{name}: {sum(p.numel() for p in model.parameters()) / 1e6:.2f}M parameters, output {actual.shape}, '
              f'Core ML against PyTorch mean {error.mean():.3f}, max {error.max():.3f} grey levels')
        if error.mean() > 1 or error.max() > 5:
            sys.exit(f'{name}: conversion changed the result')


if __name__ == '__main__':
    main()
