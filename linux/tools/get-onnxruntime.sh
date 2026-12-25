#!/bin/bash
# Downloads Microsoft's own build of ONNX Runtime (MIT licence, processor only), which runs the text reader's models,
# and checks it against the sum GitHub gives for the file. Its header, library and licences go into vendor/onnxruntime.
set -euo pipefail
version=1.32.0
sum=bb169b7e374731730d2ae406fb39de7be4b315f413a9132efe896261c31bb503
name=onnxruntime-linux-x64-$version
cd "$(dirname "$0")/.."; mkdir -p vendor; cd vendor
[ -f "$name.tgz" ] || curl -sfL -o "$name.tgz" "https://github.com/microsoft/onnxruntime/releases/download/v$version/$name.tgz"
echo "$sum  $name.tgz" | sha256sum -c -
rm -rf onnxruntime.new; mkdir onnxruntime.new
tar -xzf "$name.tgz" -C onnxruntime.new --strip-components=1 --no-same-owner
rm -rf onnxruntime; mv onnxruntime.new onnxruntime
echo "vendor/onnxruntime: $(cat onnxruntime/VERSION_NUMBER)"
