#!/usr/bin/env bash

# 卸载 FreeAlwaysNode：删除安装目录（含 Xray、密钥和链接文件）。
#
# 卸载前请先去 alwaysdata 面板把站点类型改回原来的类型（或删除站点），
# 否则站点会因为找不到 start.sh 而启动失败。
#
# 基于 zhacha222/alwaysdata-xray 的 uninstall.sh 改版。

set -euo pipefail

INSTALL_DIR="${ADX_DIR:-$HOME/xray}"

read -r -p "确认删除 $INSTALL_DIR ？输入 yes 继续: " ans

[ "$ans" = "yes" ] || { echo "已取消"; exit 0; }

rm -rf "$INSTALL_DIR"

echo "已删除 $INSTALL_DIR。别忘了在面板里把站点类型改回去。"
