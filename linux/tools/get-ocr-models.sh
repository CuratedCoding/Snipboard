#!/bin/bash
# Downloads the text reader's models (PP-OCRv6 small, PaddleOCR, Apache 2.0) into vendor/ppocr and checks them against
# the sums of the files SnipBoard was tested with. The character list comes from the reader's own settings file.
set -euo pipefail
cd "$(dirname "$0")/.."; mkdir -p vendor/ppocr; cd vendor/ppocr
base=https://huggingface.co/PaddlePaddle
for m in det rec; do
  [ -f "PP-OCRv6_small_$m.onnx" ] || curl -sfL -o "PP-OCRv6_small_$m.onnx" "$base/PP-OCRv6_small_${m}_onnx/resolve/main/inference.onnx"
done
[ -f rec.yml ] || curl -sfL -o rec.yml "$base/PP-OCRv6_small_rec_onnx/resolve/main/inference.yml"
sha256sum -c - <<'SUMS'
d73e0058b7a8086bbd57f3d10b8bcd4ff95363f67e06e2762b5e814fe9c9410e  PP-OCRv6_small_det.onnx
5435fd747c9e0efe15a96d0b378d5bd157e9492ed8fd80edf08f30d02fa24634  PP-OCRv6_small_rec.onnx
SUMS
[ -f characters.txt ] || python3 -c 'import yaml; print("\n".join(map(str, yaml.safe_load(open("rec.yml"))["PostProcess"]["character_dict"])))' > characters.txt
[ "$(wc -l < characters.txt)" = 18708 ] && echo "characters.txt: 18708 characters"
