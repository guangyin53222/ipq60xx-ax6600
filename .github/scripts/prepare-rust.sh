#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPORT_DIR="${GITHUB_WORKSPACE:-$PWD}/build-reports"
mkdir -p "$REPORT_DIR"
REPORT_FILE="$REPORT_DIR/rust-toolchain.txt"
: > "$REPORT_FILE"

log() { printf '%s\n' "$*" | tee -a "$REPORT_FILE"; }

# 放弃预置：保持源码树原样，交给 OpenWrt 自己的 Rust 策略处理，绝不让 CI 因此失败
skip() {
	log "⚠️  $*"
	log "rust: skipped, 保持源码树原样"
	exit 0
}

# ---------------------------------------------------------------------------
# Rust 在不同版本的源码里位置不一样，两种布局都要认：
#   新版（openwrt / immortalwrt master）：include/rust-values.mk + tools/rust/Makefile
#        上游已经有 RUST_TOOLCHAIN_PREBUILT / _HOST / _BUILD 三个开关，默认就是
#        下载预编译 rustc，无需再替换 bootstrap，乱改反而会和上游机制打架。
#   旧版：feeds/packages/lang/rust/{rust-values.mk,Makefile}
#        默认源码编译 rustc（一小时以上），用 runner 自带的 Rust 顶掉才划算。
# ---------------------------------------------------------------------------
if [ -f "$PWD/include/rust-values.mk" ] && [ -f "$PWD/tools/rust/Makefile" ]; then
	RUST_LAYOUT=new
elif [ -f "$PWD/feeds/packages/lang/rust/rust-values.mk" ] && [ -f "$PWD/feeds/packages/lang/rust/Makefile" ]; then
	RUST_LAYOUT=legacy
else
	skip "源码树里找不到 Rust 包（既没有 include/rust-values.mk + tools/rust，也没有 feeds/packages/lang/rust），本次编译用不到 Rust"
fi
log "Rust layout: $RUST_LAYOUT"

if [ "$RUST_LAYOUT" = "new" ]; then
	RUST_VERSION_LINE=$(grep -m 1 '^RUST_VERSION:=' "$PWD/include/rust-values.mk" || true)
	log "${RUST_VERSION_LINE:-RUST_VERSION: 未知}"
	RUST_MODE=$(grep -E '^CONFIG_USE_RUST_(BUILD|PREBUILT|HOST)=y' .config 2>/dev/null | head -1 || true)
	log "${RUST_MODE:-CONFIG_USE_RUST_TOOLCHAIN 未启用（本次编译不涉及 Rust）}"
	skip "新版源码自带预编译 Rust 机制，不做 bootstrap 替换"
fi

# ---------------------------- 旧版：源码编译 Rust ----------------------------
RUST_VALUES="$PWD/feeds/packages/lang/rust/rust-values.mk"
RUST_MAKEFILE="$PWD/feeds/packages/lang/rust/Makefile"
PROBE_LOG="$REPORT_DIR/rust-probe.log"

# 向 feed 要目标三元组，和 OpenWrt 内部映射保持一致
RUST_TARGET=$(make --no-print-directory -s -f - \
	TOPDIR="$PWD" RUST_VALUES_FILE="$RUST_VALUES" ci-rust-target 2>"$PROBE_LOG" <<'MAKE' || true
include $(TOPDIR)/rules.mk
-include $(TOPDIR)/.config
-include $(RUST_VALUES_FILE)
.PHONY: ci-rust-target
ci-rust-target:
	@printf '%s\n' '$(RUSTC_TARGET_ARCH)'
MAKE
)
RUST_TARGET=$(printf '%s' "${RUST_TARGET:-}" | tr -d '[:space:]')
[ -n "$RUST_TARGET" ] || skip "无法从 rust-values.mk 解析出目标三元组（详见 build-reports/rust-probe.log）"
log "Rust target: $RUST_TARGET"

RUSTUP_BIN=$(command -v rustup || true)
if [ -z "$RUSTUP_BIN" ]; then
	for candidate in "$HOME/.cargo/bin/rustup" /usr/bin/rustup; do
		if [ -x "$candidate" ]; then RUSTUP_BIN=$candidate; break; fi
	done
fi
[ -n "$RUSTUP_BIN" ] || skip "runner 上找不到 rustup"
PATH="$(dirname "$RUSTUP_BIN"):$PATH"
export PATH

RUST_TOOLCHAIN=$(rustup show active-toolchain | awk '{print $1}')
log "Rust toolchain: $RUST_TOOLCHAIN"

if ! rustup target add --toolchain "$RUST_TOOLCHAIN" "$RUST_TARGET" >>"$REPORT_FILE" 2>&1; then
	skip "无法为 $RUST_TARGET 安装 Rust 标准库"
fi

RUST_ROOT=$(rustup run "$RUST_TOOLCHAIN" rustc --print sysroot 2>/dev/null || true)
[ -n "$RUST_ROOT" ] || skip "无法获取 runner Rust 的 sysroot"
[ -d "$RUST_ROOT/lib/rustlib/$RUST_TARGET/lib" ] || skip "runner Rust 的 sysroot 里没有 $RUST_TARGET 的标准库"
for tool in cargo rustc rustdoc; do
	[ -x "$RUST_ROOT/bin/$tool" ] || skip "runner Rust 缺少 $tool"
done

ANCHOR_LINE='$(eval $(call HostBuild))'
grep -Fxq "$ANCHOR_LINE" "$RUST_MAKEFILE" || skip "rust Makefile 里找不到 $ANCHOR_LINE，结构已变，保持原样"

PREBUILT_MK="$PWD/feeds/packages/lang/rust/ci-prebuilt.mk"
{
	printf 'CI_RUST_ROOT:=%s\n' "$RUST_ROOT"
	cat "$SCRIPT_DIR/rust-prebuilt.mk"
} > "$PREBUILT_MK"

# 用绝对路径 include：相对路径取决于 make 的工作目录，容易静默失效
python3 - "$RUST_MAKEFILE" "$PREBUILT_MK" "$ANCHOR_LINE" <<'PY' || skip "无法把 ci-prebuilt.mk 插入 rust Makefile"
import sys

makefile, include_path, anchor = sys.argv[1], sys.argv[2], sys.argv[3]
with open(makefile, encoding='utf-8') as handle:
    lines = [line.rstrip('\n') for line in handle]

lines = [line for line in lines if 'ci-prebuilt.mk' not in line]
try:
    index = lines.index(anchor)
except ValueError:
    sys.exit(3)

lines.insert(index, 'include ' + include_path)
with open(makefile, 'w', encoding='utf-8', newline='\n') as handle:
    handle.write('\n'.join(lines) + '\n')
PY

grep -Fq "include $PREBUILT_MK" "$RUST_MAKEFILE" || skip "ci-prebuilt.mk 的 include 未能写入，保持原样"

"$RUST_ROOT/bin/rustc" --version | tee -a "$REPORT_FILE"
log "Using runner Rust $RUST_TOOLCHAIN for $RUST_TARGET"
sha256sum "$RUST_MAKEFILE" >> "$REPORT_FILE"
