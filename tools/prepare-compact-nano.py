# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["coremltools==9.0", "numpy==2.3.5"]
# ///
"""Build an optional, local Nano decoder or encoder with less masked padding.

Run with uv run --python 3.12 tools/prepare-compact-nano.py on the target Mac.
Add --encoder to prepare the 17.92 s encoder instead.
No model download, training, weight conversion or changes to FluidAudio's cache.
The input is a SHA-pinned MIL listing, not a general MIL interchange format.
Convert it back to a Core ML program so the system compiler also derives the
new model descriptions. Refuse unfamiliar exports and compiler output.
"""

import argparse
import ast
import hashlib
import json
import math
import re
import struct
import sys
import tempfile
from pathlib import Path

SOURCE = (Path.home() / "Library/Application Support/FluidAudio/Models"
          / "cohere-transcribe-2.0-nano/q8/cohere_decoder_cache_external_v3.mlmodelc")
CACHE = Path.home() / "Library/Application Support/Khuluma/models/Nano-224x256-v1.mlmodelc"
WEIGHTS = "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"
ORIGINAL = "664cb97f69c9385d15f3fec2d14dea3fb67bd0d69fed42cbcc83d88182a34d4f"
COMPACT = "104b283f14ab6020e33f3fc9a27ed1983b3e74519d0a82aae7b65308767ab9c3"
DESCRIPTOR = "8c8923e6db3c77a11569b225b5245d62db95905dc2dd9a9e28b377b722bc6748"

TENSOR = r'tensor<(\w+), (\[[^\]]*\])> (\w+)'
ENCODER_SOURCE = SOURCE.with_name("cohere_encoder.mlmodelc")
ENCODER_CACHE = CACHE.with_name("Nano-encoder-1792-v1.mlmodelc")
ENCODER_ORIGINAL = "2b6bcd7b39131ff3b87268781fdcaa14a8c13cef2fd6cb8b48500e23be20c5b8"
ENCODER_WEIGHTS = "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"
ENCODER_COMPACT = "57cff29cbc2085fa2c5be5e2f1e6919695af881b164bdc6280f59a6ae51e1cb4"
ENCODER_DESCRIPTOR = "e5eb8a808c1181150b1cb0f00217dc1a0388eff4a44c44a38fa88e418769770f"
ENCODER_COMPACT_WEIGHTS = "dc2593fa41e4c18f7948e353168cba739783884f3cbeb3caacd44e2dbfbc7837"


def verify(path, digest):
    with path.open("rb") as file:
        if hashlib.file_digest(file, "sha256").hexdigest() != digest:
            raise SystemExit(f"Unsupported or changed file {path}")


def verify_output(root, encoder):
    verify(root / "model.mil", ENCODER_COMPACT if encoder else COMPACT)
    verify(root / "coremldata.bin", ENCODER_DESCRIPTOR if encoder else DESCRIPTOR)
    verify(root / "weights/weight.bin", ENCODER_COMPACT_WEIGHTS if encoder else WEIGHTS)


def dtype(name):
    return name.upper().replace("FP", "FLOAT")


def set_type(target, kind, dims):
    from coremltools.proto import MIL_pb2

    tensor = target.tensorType
    tensor.dataType = MIL_pb2.DataType.Value(dtype(kind))
    tensor.rank = len(dims)
    for dim in dims:
        tensor.dimensions.add().constant.size = dim


def constant(target, kind, dims, raw):
    set_type(target.type, kind, dims)
    if raw.startswith("BLOBFILE"):
        target.blobFileValue.fileName = "@model_path/weights/weight.bin"
        target.blobFileValue.offset = int(re.search(r'uint64, \[\]>\((\d+)\)', raw)[1])
        return
    tensor = target.immediateValue.tensor
    if kind == "fp16":
        tensor.bytes.values = struct.pack("<e", float.fromhex(raw))
    elif kind == "fp32":
        tensor.floats.values.append(float.fromhex(raw))
    elif kind == "string":
        tensor.strings.values.append(json.loads(raw))
    elif kind == "bool":
        tensor.bools.values.extend(v == "true" for v in re.findall("true|false", raw))
    elif kind == "int8":
        tensor.bytes.values = struct.pack("<b", int(raw))
    elif kind == "int32":
        tensor.ints.values.extend(map(int, re.findall(r'-?\d+', raw)))
    else:
        raise ValueError(kind)


def compact_spec(lines, encoder, *, preserve_shapes=False):
    from coremltools.proto import FeatureTypes_pb2, Model_pb2

    # Three stride-two stages precede the 438-row audio axis. The decoder
    # only sees that last axis. All 256 self-attention slots stay intact.
    sizes = {3500: 1792, 1750: 896, 875: 448, 438: 224} if encoder else {438: 224}
    if preserve_shapes:
        sizes = {}
    tables = {}

    def shape(dims):
        return [sizes.get(x, x) for x in ast.literal_eval(dims)]

    spec = Model_pb2.Model(specificationVersion=8)
    spec.mlProgram.version = 1
    function = spec.mlProgram.functions["main"]
    function.opset = "CoreML7"
    block = function.block_specializations[function.opset]
    types = {}
    inputs = []
    for kind, dims, name in re.findall(TENSOR, lines[3]):
        types[name] = kind, shape(dims)
        inputs.append(name)
        set_type(function.inputs.add(name=name).type, *types[name])
    outputs = lines[-2].split("-> (")[1].split(")")[0].split(", ")
    block.outputs.extend(outputs)

    for line in lines[4:-2]:
        # The encoder also has multi-output splits and quantized constants
        # with several attributes. Keep the uint64 offset inside its blob.
        left, rhs = line.strip().split(" = ", 1)
        call, attrs = rhs.removesuffix("];").split(")[", 1)
        op, params = call.split("(", 1)
        node = block.operations.add(type=op)
        for kind, dims, name in re.findall(TENSOR, left):
            types[name] = kind, shape(dims)
            set_type(node.outputs.add(name=name).type, *types[name])
        for item in re.split(r", (?=\w+ = tensor<(?!uint64))", attrs):
            key, value = item.split(" = ", 1)
            kind, dims, raw = re.fullmatch(r"tensor<(\w+), (\[[\d, ]*\])>\((.*)\)", value).groups()
            if encoder and not preserve_shapes and key == "val" and name == "var_92":
                raw = str(list(range(sizes[3500])))
            elif kind == "int32" and raw.startswith("[") and (encoder or raw == "[1, 438, 8, 128]"):
                raw = str(shape(raw))
            target = node.attributes[key]
            constant(target, kind, shape(dims), raw)
            if raw.startswith("BLOBFILE") and shape(dims) != ast.literal_eval(dims):
                stride = {"fp16": 2, "int8": 1}[kind]
                tables[target.blobFileValue.offset] = (
                    stride * math.prod(ast.literal_eval(dims)), stride * math.prod(shape(dims)))
        if params:
            for param in re.split(r', (?=\w+ = )', params):
                key, values = param.split(" = ")
                for value in values.strip("()").split(", "):
                    node.inputs[key].arguments.add(name=value)

    for names, fields in [(inputs, spec.description.input), (outputs, spec.description.output)]:
        for name in names:
            kind, dims = types[name]
            array = fields.add(name=name).type.multiArrayType
            array.dataType = FeatureTypes_pb2.ArrayFeatureType.ArrayDataType.Value(dtype(kind))
            array.shape.extend(dims)
    return spec, tables


def shorten_tables(package, original, tables):
    # Four time indices and the sine/cosine tables are contiguous in time.
    # Shorten only their byte counts in the package copy. The payloads,
    # offsets and all learned parameters remain byte-for-byte identical.
    path = package / "Data/com.apple.CoreML/weights/weight.bin"
    if path.samefile(original) or len(tables) != 6:
        raise ValueError("Unexpected encoder weight layout")
    with path.open("r+b") as file:
        for offset, (old, new) in tables.items():
            file.seek(offset + 8)
            if struct.unpack("<Q", file.read(8))[0] != old or not 0 < new < old:
                raise ValueError("Unexpected encoder table length")
            file.seek(offset + 8)
            file.write(struct.pack("<Q", new))


def main():
    import coremltools as ct

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--encoder", action="store_true", help="Prepare the short encoder instead")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    encoder = args.encoder
    source = ENCODER_SOURCE if encoder else SOURCE
    output = (args.output or (ENCODER_CACHE if encoder else CACHE)).absolute()
    if encoder and not (output.parent / CACHE.name).is_dir():
        print(f"The short encoder also requires {CACHE.name} in the daemon's models folder.", file=sys.stderr)
    graph = source / "model.mil"
    weights = source / "weights/weight.bin"
    verify(graph, ENCODER_ORIGINAL if encoder else ORIGINAL)
    verify(weights, ENCODER_WEIGHTS if encoder else WEIGHTS)
    if not output.exists():
        output.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
            package = Path(tmp) / "Compact.mlpackage"
            compiled = Path(tmp) / "Compact.mlmodelc"
            spec, tables = compact_spec(graph.read_text().splitlines(), encoder)
            ct.models.utils.save_spec(spec, str(package), weights_dir=str(weights.parent))
            if encoder:
                shorten_tables(package, weights, tables)
            ct.models.utils.compile_model(str(package), str(compiled))
            verify_output(compiled, encoder)
            compiled.rename(output)
    verify_output(output, encoder)
    print(f"Verified compact Nano {'encoder' if encoder else 'decoder'} at {output}")


if __name__ == "__main__":
    main()
