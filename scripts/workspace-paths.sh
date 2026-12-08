#!/bin/sh
# 本地构建与发布目录规则；调用者先确定仓库根目录，不读取私人配置。
workspace_clean() {
 [ ! -L "$workspace_root/target" ] || { echo '拒绝清理符号链接 target' >&2; return 1; }
 rm -rf "$workspace_root/target"
}
workspace_init() {
 workspace_root=$1
 workspace_app=$2
 case "$workspace_root" in /*) ;; *) return 2;; esac
 [ ! -L "$workspace_root/target" ] && [ ! -L "$workspace_root/release" ] || return 1
 python3 "$workspace_root/scripts/check-artifact-budget.py" --root "$workspace_root" || return $?
 CARGO_TARGET_DIR="$workspace_root/target"
 export CARGO_TARGET_DIR
 mkdir -p "$CARGO_TARGET_DIR/tmp"
 TMPDIR="$CARGO_TARGET_DIR/tmp/"
 export TMPDIR
}

# Flutter 的固定路径只保留链接，真实缓存与构建结果在 target 内。
workspace_flutter() {
 project=$1
 relative=${project#"$workspace_root/"}
 for entry in build .dart_tool android/.gradle android/.cxx android/app/.cxx macos/Pods ios/Pods macos/Flutter/ephemeral ios/Flutter/ephemeral windows/flutter/ephemeral linux/flutter/ephemeral; do
  case "$entry" in */*) [ -d "$project/${entry%/*}" ] || continue;; esac
  destination="$workspace_root/target/flutter/$relative/$entry"
  mkdir -p "$destination"
  if [ -L "$project/$entry" ]; then
   [ "$(readlink "$project/$entry")" = "$destination" ] || { echo 'Flutter 输出链接不属于本仓库 target' >&2; return 1; }
  elif [ -e "$project/$entry" ]; then
   if [ -z "$(ls -A "$destination")" ]; then
    rmdir "$destination"
    mv "$project/$entry" "$destination"
   else
    cp -Rp "$project/$entry/." "$destination/"
    rm -rf "$project/$entry"
   fi
   ln -s "$destination" "$project/$entry"
  else
   ln -s "$destination" "$project/$entry"
  fi
 done
}

# 在target暂存完整发布；同版本增补平台时保留已发布的平台文件。
workspace_release() {
 case "$1/$2" in *[!a-zA-Z0-9._+/-]*|*..*|/*) return 2;; esac
 case "$1" in ''|.*|*/*) return 2;; esac
 case "$2" in ''|.*|*/*) return 2;; esac
 python3 "$workspace_root/scripts/check-artifact-budget.py" --root "$workspace_root" || return $?
 workspace_output="$workspace_root/release/$1/$2"
 out="$workspace_root/target/packages/$1/$2"
 [ ! -L "$out" ] && [ ! -L "$workspace_output" ] || return 1
 rm -rf "$out"
 mkdir -p "$out"
 if [ -f "$workspace_output/.complete" ]; then cp -Rp "$workspace_output/." "$out/"; fi
}

# 仅在交付物已校验后调用；失败构建不会淘汰历史版本或删除诊断缓存。
workspace_finish() {
 product=$1
 version=$2
 case "$product/$version" in *[!a-zA-Z0-9._+/-]*|*..*|/*) echo '无效发布产品或版本' >&2; return 2;; esac
 case "$product" in ''|.*|*/*) return 2;; esac
 case "$version" in ''|.*|*/*) return 2;; esac
 python3 "$workspace_root/scripts/check-artifact-budget.py" --root "$workspace_root" || return $?
 release_base="$workspace_root/release/$product"
 staged="$workspace_root/target/packages/$product/$version"
 if [ -d "$staged" ]; then
  [ ! -L "$release_base" ] && [ ! -L "$staged" ] && [ ! -L "$release_base/$version" ] || return 1
  mkdir -p "$release_base"
  previous="$workspace_root/target/previous-release/$product/$version"
  mkdir -p "$(dirname "$previous")"
  if [ -e "$release_base/$version" ]; then mv "$release_base/$version" "$previous"; fi
  if ! mv "$staged" "$release_base/$version"; then
   [ ! -e "$previous" ] || mv "$previous" "$release_base/$version"
   return 1
  fi
  rm -rf "$previous"
 fi
 out="$release_base/$version"
 [ -d "$release_base/$version" ] && [ ! -L "$release_base" ] && [ ! -L "$release_base/$version" ] || return 1
 touch "$release_base/$version/.complete"
 # 新版本完成后只保留当前版本，同时淘汰旧版和未完成的历史产物。
 for obsolete in "$release_base"/*; do
  [ -d "$obsolete" ] || continue
  [ "$obsolete" = "$out" ] || rm -rf "$obsolete"
 done
 if [ "${WORKSPACE_KEEP_TARGET:-0}" != 1 ]; then
  workspace_clean
 fi
 python3 "$workspace_root/scripts/check-artifact-budget.py" --root "$workspace_root"
}
