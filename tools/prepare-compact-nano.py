# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["coremltools==9.0", "numpy==2.3.5"]
# ///
"""Build an optional, local Nano decoder with less masked padding.

Run with uv run --python 3.12 tools/prepare-compact-nano.py on the target Mac.
No model download, training, weight conversion or changes to FluidAudio's cache.
The input is one SHA-pinned MIL listing, not a general MIL interchange format.
Convert it back to a Core ML program so the system compiler also derives the
new model descriptions. Refuse unfamiliar exports and compiler output.
"""

import argparse
import ast
import hashlib
import json
import re
import struct
import tempfile
from pathlib import Path

import coremltools as ct
from coremltools.proto import FeatureTypes_pb2, MIL_pb2, Model_pb2

SOURCE = (Path.home() / "Library/Application Support/FluidAudio/Models"
          / "cohere-transcribe-2.0-nano/q8/cohere_decoder_cache_external_v3.mlmodelc")
CACHE = Path.home() / "Library/Application Support/Khuluma/models/Nano-224x256-v1.mlmodelc"
WEIGHTS = "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"
ORIGINAL = "664cb97f69c9385d15f3fec2d14dea3fb67bd0d69fed42cbcc83d88182a34d4f"
COMPACT = "104b283f14ab6020e33f3fc9a27ed1983b3e74519d0a82aae7b65308767ab9c3"
DESCRIPTOR = "8c8923e6db3c77a11569b225b5245d62db95905dc2dd9a9e28b377b722bc6748"

TENSOR = r'tensor<(\w+), (\[[^\]]*\])> (\w+)'
OPERATION = re.compile(
    TENSOR + r' = (\w+)\((.*)\)\[name = tensor<string, \[\]>\("([^"]+)"\)'
    r'(?:, val = tensor<\w+, \[.*?\]>\((.*)\))?\];'
)


def verify(path, digest):
    with path.open("rb") as file:
        if hashlib.file_digest(file, "sha256").hexdigest() != digest:
            raise SystemExit(f"Unsupported or changed file {path}")


def verify_output(root):
    verify(root / "model.mil", COMPACT)
    verify(root / "coremldata.bin", DESCRIPTOR)
    verify(root / "weights/weight.bin", WEIGHTS)


def shape(dims):
    # Only the audio axis changes. Keep all 256 self-attention slots.
    return [224 if x == 438 else x for x in ast.literal_eval(dims)]


def dtype(name):
    return name.upper().replace("FP", "FLOAT")


def set_type(target, kind, dims):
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
    elif kind == "int32":
        tensor.ints.values.extend(map(int, re.findall(r'-?\d+', raw)))
    else:
        raise ValueError(kind)


def compact_spec(lines):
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
        kind, dims, name, op, params, label, val = OPERATION.fullmatch(line.strip()).groups()
        types[name] = kind, shape(dims)
        node = block.operations.add(type=op)
        set_type(node.outputs.add(name=name).type, *types[name])
        constant(node.attributes["name"], "string", [], json.dumps(label))
        if val is not None:
            if val == "[1, 438, 8, 128]":
                val = "[1, 224, 8, 128]"
            constant(node.attributes["val"], *types[name], val)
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
    return spec


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=CACHE)
    output = parser.parse_args().output.absolute()
    graph = SOURCE / "model.mil"
    verify(graph, ORIGINAL)
    verify(SOURCE / "weights/weight.bin", WEIGHTS)
    if not output.exists():
        output.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
            package = str(Path(tmp) / "Compact.mlpackage")
            compiled = Path(tmp) / "Compact.mlmodelc"
            spec = compact_spec(graph.read_text().splitlines())
            ct.models.utils.save_spec(spec, package, weights_dir=str(SOURCE / "weights"))
            ct.models.utils.compile_model(package, str(compiled))
            verify_output(compiled)
            compiled.rename(output)
    verify_output(output)
    print(f"Verified compact Nano decoder at {output}")


if __name__ == "__main__":
    main()
