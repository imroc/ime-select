#!/usr/bin/env bash
# 生成带「二进制下载列表」的 GitHub Release 说明（中文在前，附英文说明）。
# 兼容 macOS 自带 bash 3.2（不使用关联数组等 bash 4 特性）。
# 环境变量：REPO TAG VERSION DIST_DIR OUT

set -euo pipefail

REPO="${REPO:-imroc/ime-select}"
TAG="${TAG:-v1.0.0}"
VERSION="${VERSION:-${TAG#v}}"
DIST_DIR="${DIST_DIR:-dist}"
OUT="${OUT:-$DIST_DIR/release-notes.md}"

BASE_URL="https://github.com/${REPO}/releases/download/${TAG}"
SUMS_FILE="${DIST_DIR}/SHA256SUMS"

get_sha() {
    local fname="$1"
    awk -v f="$fname" '$2 == f { print $1 }' "$SUMS_FILE"
}

write_table() {
    local lang="$1"
    local f_uni="ime-select-${VERSION}-macos-universal.tar.gz"
    local f_arm="ime-select-${VERSION}-macos-arm64.tar.gz"
    local f_x64="ime-select-${VERSION}-macos-x86_64.tar.gz"
    local s_uni s_arm s_x64
    s_uni="$(get_sha "$f_uni")"
    s_arm="$(get_sha "$f_arm")"
    s_x64="$(get_sha "$f_x64")"

    if [ "$lang" = "zh" ]; then
        echo "| 适用平台 | 下载文件 | SHA-256 校验值 |"
        echo "| --- | --- | --- |"
        echo "| **Universal（推荐，arm64 + x86_64 通吃）** | [$f_uni]($BASE_URL/$f_uni) | \`$s_uni\` |"
        echo "| Apple Silicon（M1 / M2 / M3 / M4 等 arm64） | [$f_arm]($BASE_URL/$f_arm) | \`$s_arm\` |"
        echo "| Intel Mac（x86_64） | [$f_x64]($BASE_URL/$f_x64) | \`$s_x64\` |"
    else
        echo "| Platform | Download | SHA-256 |"
        echo "| --- | --- | --- |"
        echo "| **Universal (recommended, arm64 + x86_64)** | [$f_uni]($BASE_URL/$f_uni) | \`$s_uni\` |"
        echo "| Apple Silicon (M1 / M2 / M3 / M4, arm64) | [$f_arm]($BASE_URL/$f_arm) | \`$s_arm\` |"
        echo "| Intel Mac (x86_64) | [$f_x64]($BASE_URL/$f_x64) | \`$s_x64\` |"
    fi
}

mkdir -p "$(dirname "$OUT")"
cat > "$OUT" <<EOF
ime-select \`$TAG\` — macOS 输入法切换命令行工具（TSM 直达焦点 App，不弹窗、不抢焦点）。

## 二进制下载（macOS）

按芯片选择下载包（不确定就选 **universal**）：

$(write_table zh)

附：[SHA256SUMS 校验文件]($BASE_URL/SHA256SUMS)（下载后可用 \`shasum -a 256 -c SHA256SUMS\` 验证）。

### 快速安装

\`\`\`sh
tar -xzf ime-select-${VERSION}-macos-universal.tar.gz
# 方式一：安装到系统目录（第二行是可选的 im-select.nvim 包装脚本）
sudo install -m 755 ime-select ime-select-nvim /usr/local/bin/
# 方式二：安装到用户目录免 sudo（确保 ~/.local/bin 在你的 PATH 里）
mkdir -p ~/.local/bin && install -m 755 ime-select ime-select-nvim ~/.local/bin/
\`\`\`

> 从网页/GitHub 下载的二进制带有 macOS 隔离属性（\`com.apple.quarantine\`）且为 ad-hoc 签名（未做 Apple 公证）。若首次运行被 Gatekeeper 拦截，执行 \`xattr -dr com.apple.quarantine /path/to/ime-select\` 或到「系统设置 → 隐私与安全性」点击「仍要打开」。自己执行 \`make install\` 本地编译的版本没有隔离属性问题。

完整使用说明见 [README.md](https://github.com/${REPO}/blob/main/README.md)｜[English README](https://github.com/${REPO}/blob/main/README.en.md)。

---

## Binary Downloads (English)

$(write_table en)

Checksums file: [SHA256SUMS]($BASE_URL/SHA256SUMS) (\`shasum -a 256 -c SHA256SUMS\`).

### Quick Install

\`\`\`sh
tar -xzf ime-select-${VERSION}-macos-universal.tar.gz
sudo install -m 755 ime-select /usr/local/bin/ime-select
\`\`\`

Note: Downloaded binaries carry macOS quarantine and are ad-hoc signed (not notarized). If Gatekeeper blocks first launch, run \`xattr -dr com.apple.quarantine <path>\` or allow it in System Settings → Privacy & Security.
EOF

echo "已写入发布说明: $OUT"
