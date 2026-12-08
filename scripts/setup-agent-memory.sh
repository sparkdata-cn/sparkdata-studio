#!/bin/sh
# 可选脚本：仅当使用 `cargo build --features vector-memory` 启用本地 ONNX 向量检索时需运行；
# 默认发行版采用内嵌 SQLite FTS5 轻量记忆（无需下载任何外部模型文件）。
set -eu
umask 077
cd "$(dirname "$0")/.."
manifest=resources/agent-embedding-model.json
model_dir=${APP_EMBEDDING_MODEL_DIR:-${SPARKDATA_STUDIO_HOME:-$HOME/.sparkdata-studio}/models/bge-small-zh-v1.5}
mkdir -p "$model_dir"
repo=$(jq -r '.repository' "$manifest"); revision=$(jq -r '.revision' "$manifest")
jq -r '.files[]|[.name,.remote,.sha256]|@tsv' "$manifest" | while IFS="$(printf '\t')" read -r name remote digest;do
 path="$model_dir/$name"
 if [ -f "$path" ] && [ "$(shasum -a 256 "$path" | cut -d ' ' -f 1)" = "$digest" ];then continue;fi
 printf '准备本机记忆模型：%s\n' "$name"
 curl -fL --proto '=https' --max-time 600 "https://huggingface.co/$repo/resolve/$revision/$remote" -o "$path.download"
 test "$(shasum -a 256 "$path.download" | cut -d ' ' -f 1)" = "$digest" || { printf '模型文件校验失败\n' >&2;exit 1; }
 mv "$path.download" "$path"
done
printf '%s\n' '本机中文记忆模型已准备好，运行时不需要下载或联网向量化。'
# 使用官方PyPI发行包中的原生库；不安装或运行Python包。
if [ -n "${APP_ORT_DYLIB:-}" ];then test -f "$APP_ORT_DYLIB";exit 0;fi
if [ "$(uname -s)-$(uname -m)" != Darwin-arm64 ];then
 printf '%s\n' '当前自动准备支持Apple Silicon macOS 14+；其他系统请通过APP_ORT_DYLIB提供ONNX Runtime 1.24.2原生库。' >&2
 exit 1
fi
runtime_dir="${SPARKDATA_STUDIO_HOME:-$HOME/.sparkdata-studio}/toolchains/onnxruntime"
runtime_lib="$runtime_dir/libonnxruntime.1.24.2.dylib"
expected=0f235b39934a9c8279acfa9f206c3865276bf7db95b146f4867c6a239b9d6ded
if [ -f "$runtime_lib" ] && [ "$(shasum -a 256 "$runtime_lib"|cut -d ' ' -f 1)" = "$expected" ];then exit 0;fi
mkdir -p "$runtime_dir"
curl -fL --proto '=https' --max-time 300 'https://files.pythonhosted.org/packages/9c/98/8f5b9ae63f7f6dd5fb2d192454b915ec966a421fdd0effeeef5be7f7221f/onnxruntime-1.24.2-cp313-cp313-macosx_14_0_arm64.whl' -o "$runtime_dir/runtime.whl"
test "$(shasum -a 256 "$runtime_dir/runtime.whl"|cut -d ' ' -f 1)" = 038ebcd8363c3835ea83eed66129e1d11d8219438892dfb7dc7656c4d4dfa1f9
unzip -j -o "$runtime_dir/runtime.whl" 'onnxruntime/capi/libonnxruntime.1.24.2.dylib' -d "$runtime_dir"
test "$(shasum -a 256 "$runtime_lib"|cut -d ' ' -f 1)" = "$expected"
