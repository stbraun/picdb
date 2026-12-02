#!/bin/sh
# Install the face recognition model on this Mac (make face-model). PicDB
# itself never downloads anything and sends no data anywhere.
#
#   fetch_face_model.sh                    download, convert and install
#   fetch_face_model.sh MODEL.mlmodelc     install a compiled copy, e.g. ImageSearch's
#
# Model: InsightFace MobileFaceNet (w600k_mbf, from the "buffalo_s" pack),
#   https://github.com/deepinsight/insightface/releases/tag/v0.7
# License: non-commercial research use only,
#   https://github.com/deepinsight/insightface#license
# Because of that license the model is not part of the repository or of
# PicDB.app. Converting needs Python 3.12 (brew install python@3.12) and
# about 1 GB in a temporary folder.
set -eu

name=InsightFace-MBF
root=$(cd "$(dirname "$0")/.." && pwd)
target="$HOME/Library/Application Support/PicDB/Models/$name.mlmodelc"

if [ -e "$target" ]; then
    echo "Already installed: $target"
    echo "(move it to the Trash first to install it again)"
    exit 0
fi

install_model() { # compiled model
    mkdir -p "$(dirname "$target")"
    cp -R "$1" "$target"
    echo "Installed $target"
}

checksum() { # file sha256
    echo "$2  $1" | shasum -a 256 -c - >/dev/null || {
        echo "error: checksum mismatch for $1" >&2; exit 1; }
}

if [ "$#" -gt 0 ]; then
    [ -f "$1/model.mil" ] || { echo "error: not a compiled model: $1" >&2; exit 1; }
    install_model "$1"
    exit 0
fi

python=$(command -v python3.12) || {
    echo "error: Python 3.12 is needed (brew install python@3.12)" >&2; exit 1; }
work=$(mktemp -d)
echo "Working in $work"
zip="$work/buffalo_s.zip"
echo "Downloading InsightFace buffalo_s.zip (128 MB)"
curl -fL --retry 3 --progress-bar -o "$zip" \
    "https://github.com/deepinsight/insightface/releases/download/v0.7/buffalo_s.zip"
checksum "$zip" d85a87f503f691807cd8bb97128bdf7a0660326cd9cd02657127fa978bab8b5e
unzip -o -q "$zip" w600k_mbf.onnx -d "$work"
checksum "$work/w600k_mbf.onnx" 9cc6e4a75f0e2bf0b1aed94578f144d15175f357bdc05e815e5c4a02b319eb4f

echo "Creating the conversion environment (about 1 GB)"
"$python" -m venv "$work/venv"
"$work/venv/bin/pip" install -q -r "$root/scripts/requirements-convert.txt"
"$work/venv/bin/python" "$root/scripts/convert_face_model.py" \
    "$work/w600k_mbf.onnx" "$work/$name.mlpackage"
xcrun coremlcompiler compile "$work/$name.mlpackage" "$work/compiled" >/dev/null
install_model "$work/compiled/$name.mlmodelc"
