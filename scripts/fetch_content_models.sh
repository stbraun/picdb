#!/bin/sh
# Install the models for the filter by content on this Mac
# (make content-models). PicDB itself never downloads anything.
#
#   fetch_content_models.sh            download, compile and install
#   fetch_content_models.sh DIRECTORY  copy compiled models, e.g. ImageSearch's
#                                      .../ImageSearchCore/Resources/Models
#
# Models: MobileCLIP-S0 image and text encoders (Apple),
#   https://huggingface.co/apple/coreml-mobileclip
#   License: Apple Sample Code License (apple-ascl), see that page.
# Tokenizer files: OpenAI CLIP ViT-B/32 (MIT),
#   https://huggingface.co/openai/clip-vit-base-patch32
# They are not part of the repository or of PicDB.app. Needs Xcode.
set -eu

target="$HOME/Library/Application Support/PicDB/Models"
image=MobileCLIP-S0-Image
text=MobileCLIP-S0-Text
mkdir -p "$target"

if [ "$#" -gt 0 ]; then
    for item in "$image.mlmodelc" "$text.mlmodelc" CLIP-Tokenizer; do
        [ -d "$1/$item" ] || { echo "error: not found: $1/$item" >&2; exit 1; }
    done
    for item in "$image.mlmodelc" "$text.mlmodelc" CLIP-Tokenizer; do
        if [ -e "$target/$item" ]; then
            echo "Already installed: $target/$item"
        else
            cp -R "$1/$item" "$target/$item"
            echo "Installed $target/$item"
        fi
    done
    exit 0
fi

work=$(mktemp -d)
echo "Working in $work"

download() { # url file sha256
    mkdir -p "$(dirname "$2")"
    echo "Downloading ${1##*/}"
    curl -fL --retry 3 --progress-bar -o "$2" "$1"
    echo "$3  $2" | shasum -a 256 -c - >/dev/null || {
        echo "error: checksum mismatch for $2" >&2; exit 1; }
}

model() { # remote-name installed-name manifest-sha model-sha weights-sha
    if [ -e "$target/$2.mlmodelc" ]; then
        echo "Already installed: $target/$2.mlmodelc"
        return 0
    fi
    base="https://huggingface.co/apple/coreml-mobileclip/resolve/3e0a7bfb9fe83da8a3efaa3fd8f7df24214bb947/$1.mlpackage"
    package="$work/$2.mlpackage"
    download "$base/Manifest.json" "$package/Manifest.json" "$3"
    download "$base/Data/com.apple.CoreML/model.mlmodel" "$package/Data/com.apple.CoreML/model.mlmodel" "$4"
    download "$base/Data/com.apple.CoreML/weights/weight.bin" "$package/Data/com.apple.CoreML/weights/weight.bin" "$5"
    xcrun coremlcompiler compile "$package" "$work/compiled" >/dev/null
    cp -R "$work/compiled/$2.mlmodelc" "$target/$2.mlmodelc"
    echo "Installed $target/$2.mlmodelc"
}

model mobileclip_s0_image "$image" \
    fe07dde983dae92c1799132816ce55f9ff8487f2681b530abf7222025aa27fa4 \
    2c1afa132c41c6535817cc67894bd7484bc2cbd084ed5e2f12b24f611af17591 \
    87d8f63997bbd2f38ba7defeaaa2c571928bdece56aa9629542198b3ce906ed6
model mobileclip_s0_text "$text" \
    a7cb0864a627468a953afd107262097ad74a0fcf82e49df7e00b9c86385bb7db \
    81eba836ff4dbc8ae021d70006288b533ba7eed3c2973d245b0d5ea047305bfd \
    34723e51445b2630106e94e1fdbebed80e7676b404fb839f4eb9bec97bdcad68

if [ -e "$target/CLIP-Tokenizer" ]; then
    echo "Already installed: $target/CLIP-Tokenizer"
else
    base="https://huggingface.co/openai/clip-vit-base-patch32/resolve/3d74acf9a28c67741b2f4f2ea7635f0aaf6f0268"
    download "$base/vocab.json" "$work/CLIP-Tokenizer/vocab.json" \
        5047b556ce86ccaf6aa22b3ffccfc52d391ea4accdab9c2f2407da5b742d4363
    download "$base/merges.txt" "$work/CLIP-Tokenizer/merges.txt" \
        f526393189112391ce6f9795d4695f704121ce452c3aad1f5335cc41337eba85
    cp -R "$work/CLIP-Tokenizer" "$target/CLIP-Tokenizer"
    echo "Installed $target/CLIP-Tokenizer"
fi
