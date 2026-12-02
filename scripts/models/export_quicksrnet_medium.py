"""Export Koma's QuickSRNet Medium 2× graphs from the pinned Qualcomm FP32 checkpoint.

Requires NumPy, flatc and MindSpore Lite's model.fbs (with its adjacent schemas).
The checkpoint's ZIP contains raw little-endian float tensors. No pickle is executed.
"""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np


CHECKPOINT_SHA256 = 'a0d176b40a649e45a176c3b53f45e0237015f4f2c17b157ef5c81e38c4442a0d'
BASENAME = 'quicksrnet-medium-2x'


def store_weights(tensor, values):
    if tuple(tensor['dims']) != values.shape:
        raise ValueError(f"Wrong dimensions for {tensor['name']}")
    tensor['data'] = list(values.astype('<f2').tobytes())


def export(checkpoint, flatc, schema, destination):
    if hashlib.sha256(checkpoint.read_bytes()).hexdigest() != CHECKPOINT_SHA256:
        raise ValueError('Expected the official phase_2_january_artifacts FP32 Medium 2x checkpoint')
    graph = json.loads(Path(__file__).with_name('quicksrnet-medium-graph.json').read_text())
    tensors = graph['allTensors']
    param = ['Input input 0 1 Input1']
    binary = bytearray()
    previous = 'Input1'
    with ZipFile(checkpoint) as archive:
        convolutions = [node for node in graph['nodes'] if node['primitive']['value_type'] == 'Conv2DFusion']
        for index, node in enumerate(convolutions):
            _, weight_index, bias_index = node['inputIndex']
            out_channels, _, _, in_channels = tensors[weight_index]['dims']
            weight = np.frombuffer(archive.read(f'archive/data/{2 * index}'), '<f4')
            weight = weight.reshape(out_channels, in_channels, 3, 3)
            bias = np.frombuffer(archive.read(f'archive/data/{2 * index + 1}'), '<f4')
            # clamp(x, 0, 1) is ReLU6(6*x)/6. Keep intermediate activations at 6×.
            weight = (weight * (6 if index == 0 else 1)).astype('<f2')
            bias = (bias * 6).astype('<f2')
            store_weights(tensors[weight_index], weight.transpose(0, 2, 3, 1))
            store_weights(tensors[bias_index], bias)
            name = node['name']
            param.append(f'Convolution {name} 1 1 {previous} {name} 0={out_channels} '
                         f'1=3 5=1 6={weight.size} 9=3 -23310=2,0,6')
            binary.extend(struct.pack('<I', 0x01306B47) + weight.tobytes() + bias.astype('<f4').tobytes())
            previous = name

    # Each channel lands on exactly one of the 2×2 sub-pixels. Divide out the 6× scale here.
    shuffle = np.zeros((12, 2, 2, 3), dtype='<f2')
    for channel in range(3):
        for y in range(2):
            for x in range(2):
                shuffle[4 * channel + 2 * y + x, y, x, channel] = 1 / 6
    lookup = {tensor['name']: tensor for tensor in tensors}
    store_weights(lookup['shuffle.weight'], shuffle)
    store_weights(lookup['shuffle.bias'], np.zeros(3, dtype='<f2'))
    param.append(f'Deconvolution shuffle 1 1 {previous} Eltwise4 0=3 1=2 3=2 4=0 5=1 6={shuffle.size}')
    binary.extend(struct.pack('<I', 0x01306B47) + shuffle.transpose(3, 0, 1, 2).tobytes() + bytes(12))
    destination.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory() as tmp:
        source = Path(tmp) / (BASENAME + '.json')
        source.write_text(json.dumps(graph))
        subprocess.run([flatc, '--no-warnings', '-b', '-o', str(destination), str(schema), str(source)], check=True)
    (destination / (BASENAME + '.param')).write_text(f'7767517\n{len(param)} {len(param)}\n' + '\n'.join(param) + '\n')
    (destination / (BASENAME + '.bin')).write_bytes(binary)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('checkpoint', type=Path)
    parser.add_argument('destination', type=Path)
    parser.add_argument('--schema', type=Path, required=True)
    parser.add_argument('--flatc', default='flatc')
    args = parser.parse_args()
    export(args.checkpoint, args.flatc, args.schema, args.destination)
