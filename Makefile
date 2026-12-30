# ime-select Makefile
# 常用命令：
#   make              编译原生架构二进制到 build/ime-select
#   make install      安装到 $(PREFIX)/bin（默认 /usr/local/bin，可用 PREFIX=$HOME/.local 免 sudo）
#   make test         只读冒烟测试（绝不切换当前输入法）
#   make release      生成 Release 打包产物（arm64 / x86_64 / universal + SHA256SUMS）及带下载列表的 release-notes.md
#   make publish      在本地 release 产物基础上，用 gh CLI 发布到 GitHub Release
#   推送 tag v*       触发 GitHub Actions 自动编译、打包并发布带二进制下载列表的 Release

PREFIX      ?= /usr/local
DESTDIR     ?=
BIN_DIR     ?= $(PREFIX)/bin
REPO        ?= imroc/ime-select
VERSION     ?= $(shell v=$$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//'); echo "$${v:-1.0.0}")
TAG         ?= v$(VERSION)
TARGET      ?=
ARCH        ?=
FORCE       ?= 0

SWIFTC      ?= /usr/bin/swiftc
SWIFT_FLAGS ?= -O
SHA256_CMD  := $(shell command -v shasum >/dev/null 2>&1 && echo "shasum -a 256" || echo "sha256sum")

BUILD_DIR   := build
DIST_DIR    := dist
BIN         := $(BUILD_DIR)/ime-select
SRC_GEN     := $(BUILD_DIR)/ime-select.swift
# swiftc 交叉编译参数是 -target <arch>-apple-macosx<版本>（不是 clang 的 -arch）
target_flag = $(if $(filter arm64,$(1)),-target arm64-apple-macosx11.0,$(if $(filter x86_64,$(1)),-target x86_64-apple-macosx10.15,$(error 不支持的 ARCH=$(1)，仅支持 arm64 或 x86_64)))
ARCH_FLAG   := $(if $(ARCH),$(call target_flag,$(ARCH)),)
TARGET_FLAG := $(if $(TARGET),--target $(TARGET),)

BIN_ARM64   := $(BUILD_DIR)/ime-select-arm64
BIN_X64     := $(BUILD_DIR)/ime-select-x86_64
BIN_UNI     := $(BUILD_DIR)/ime-select-universal

PKG_ARM64   := $(DIST_DIR)/ime-select-$(VERSION)-macos-arm64.tar.gz
PKG_X64     := $(DIST_DIR)/ime-select-$(VERSION)-macos-x86_64.tar.gz
PKG_UNI     := $(DIST_DIR)/ime-select-$(VERSION)-macos-universal.tar.gz
PACKAGES    := $(PKG_UNI) $(PKG_ARM64) $(PKG_X64)
CHECKSUMS   := $(DIST_DIR)/SHA256SUMS
NOTES       := $(DIST_DIR)/release-notes.md

.PHONY: all build install uninstall test dist release-notes release publish clean help

all: build

build: $(BIN) ## 编译原生架构二进制（默认输出到 build/ime-select；可指定 ARCH=arm64 或 x86_64）

# 用 .dir 标记文件做目录创建目标，避免目录名 build/dist 与同名 .PHONY 目标冲突
$(BUILD_DIR)/.dir:
	@mkdir -p $(BUILD_DIR)
	@touch $@

$(DIST_DIR)/.dir:
	@mkdir -p $(DIST_DIR)
	@touch $@

# 生成替换好版本号的编译源；内容未变时保留原 mtime 以避免无意义重编
$(SRC_GEN): ime-select.swift | $(BUILD_DIR)/.dir
	@sed 's/^private let imeSelectVersion = ".*"/private let imeSelectVersion = "$(VERSION)"/' "$<" > "$@.tmp"
	@if [ -f "$@" ] && cmp -s "$@.tmp" "$@"; then rm -f "$@.tmp"; else mv "$@.tmp" "$@"; fi

$(BIN): $(SRC_GEN)
	$(SWIFTC) $(SWIFT_FLAGS) $(ARCH_FLAG) "$<" -o "$@"

$(BIN_ARM64): $(SRC_GEN)
	$(SWIFTC) $(SWIFT_FLAGS) -target arm64-apple-macosx11.0 "$<" -o "$@"
	@codesign --force --sign - --timestamp=none "$@" 2>/dev/null || true

$(BIN_X64): $(SRC_GEN)
	@$(SWIFTC) $(SWIFT_FLAGS) -target x86_64-apple-macosx10.15 "$<" -o "$@" || { \
		echo "错误：交叉编译 x86_64 失败。仅装精简 Command Line Tools 的 Apple Silicon Mac 不含 x86_64 Swift 运行库；" >&2; \
		echo "请安装完整 Xcode 并执行 sudo xcode-select -s /Applications/Xcode.app/Contents/Developer，或直接推送 v* tag 交给 GitHub Actions 构建。" >&2; \
		exit 1; \
	}
	@codesign --force --sign - --timestamp=none "$@" 2>/dev/null || true

$(BIN_UNI): $(BIN_ARM64) $(BIN_X64)
	lipo -create "$(BIN_ARM64)" "$(BIN_X64)" -output "$@"
	@codesign --force --sign - --timestamp=none "$@" 2>/dev/null || true
	@lipo -info "$@" | grep -q "arm64" && lipo -info "$@" | grep -q "x86_64"

install: build ## 编译并安装到 PREFIX 下的 bin 目录（默认 /usr/local/bin；免 sudo 可用 make install PREFIX=$HOME/.local）
	@mkdir -p "$(DESTDIR)$(BIN_DIR)"
	install -m 755 "$(BIN)" "$(DESTDIR)$(BIN_DIR)/ime-select"
	install -m 755 scripts/ime-select-nvim "$(DESTDIR)$(BIN_DIR)/ime-select-nvim"
	@echo "已安装: $(DESTDIR)$(BIN_DIR)/ime-select（含 im-select.nvim 包装脚本 ime-select-nvim）"
	@"$(DESTDIR)$(BIN_DIR)/ime-select" --check

uninstall: ## 从 $(DESTDIR)$(BIN_DIR) 卸载 ime-select 与 ime-select-nvim
	@rm -f "$(DESTDIR)$(BIN_DIR)/ime-select" "$(DESTDIR)$(BIN_DIR)/ime-select-nvim"
	@echo "已卸载: $(DESTDIR)$(BIN_DIR)/ime-select、$(DESTDIR)$(BIN_DIR)/ime-select-nvim"

test: build ## 只读冒烟测试（--help / --version / --check / --list / 错误退出码，绝不切换输入法）
	@echo "运行只读测试（不会切换当前输入法）..."
	@"$(BIN)" --help >/dev/null
	@"$(BIN)" --version | grep -q "^ime-select $(VERSION)$$"
	@"$(BIN)" --check | grep -q "^ime-select $(VERSION) current=com\."
	@"$(BIN)" --list | grep -q "com\."
	@if "$(BIN)" nonexistent.invalid.inputsource >/dev/null 2>&1; then \
		echo "FAIL: 不存在的输入源应返回非零退出码" >&2; exit 1; \
	fi
	@echo "PASS: 全部只读测试通过"

# 打包规则：tar 包内包含 ime-select 二进制、im-select.nvim 包装脚本与 LICENSE
define package_rule
$(1): $(2) scripts/ime-select-nvim LICENSE | $(DIST_DIR)/.dir
	@rm -rf $(DIST_DIR)/.stage-$(3)
	@mkdir -p $(DIST_DIR)/.stage-$(3)
	install -m 755 $(2) $(DIST_DIR)/.stage-$(3)/ime-select
	install -m 755 scripts/ime-select-nvim $(DIST_DIR)/.stage-$(3)/ime-select-nvim
	cp LICENSE $(DIST_DIR)/.stage-$(3)/LICENSE
	tar -czf "$(1)" -C $(DIST_DIR)/.stage-$(3) ime-select ime-select-nvim LICENSE
	@rm -rf $(DIST_DIR)/.stage-$(3)
endef

$(eval $(call package_rule,$(PKG_ARM64),$(BIN_ARM64),arm64))
$(eval $(call package_rule,$(PKG_X64),$(BIN_X64),x86_64))
$(eval $(call package_rule,$(PKG_UNI),$(BIN_UNI),universal))

$(CHECKSUMS): $(PACKAGES)
	@cd "$(DIST_DIR)" && $(SHA256_CMD) $(notdir $(PKG_UNI)) $(notdir $(PKG_ARM64)) $(notdir $(PKG_X64)) > SHA256SUMS
	@cd "$(DIST_DIR)" && $(SHA256_CMD) -c SHA256SUMS >/dev/null
	@echo "SHA256SUMS 校验通过"

dist: $(CHECKSUMS) ## 构建 arm64 / x86_64 / universal 三种架构 tar 包并生成 SHA256SUMS
	@ls -lh $(PACKAGES) $(CHECKSUMS)

release-notes: dist ## 根据打包产物与 SHA256SUMS 生成带二进制下载列表的发布说明
	@REPO="$(REPO)" TAG="$(TAG)" VERSION="$(VERSION)" DIST_DIR="$(DIST_DIR)" OUT="$(NOTES)" bash scripts/release-notes.sh
	@echo "发布说明已生成: $(NOTES)"

release: release-notes ## 本地生成完整 Release 产物（三种架构压缩包 + SHA256SUMS）与带下载列表的 release-notes.md（不联网）
	@echo "本地 Release 产物已就绪（目录 $(DIST_DIR)/）："
	@cat "$(CHECKSUMS)"

publish: release ## 本地生成 release 产物并通过 gh CLI 发布到 GitHub（已存在同名 release 时默认报错，FORCE=1 覆盖资产与说明）
	@command -v gh >/dev/null 2>&1 || { echo "错误：未找到 gh CLI（https://cli.github.com）" >&2; exit 1; }
	@if gh release view "$(TAG)" --repo "$(REPO)" >/dev/null 2>&1; then \
		if [ "$(FORCE)" != "1" ]; then \
			echo "错误：$(REPO) 的 release $(TAG) 已存在。如需覆盖资产与说明请加 FORCE=1" >&2; exit 1; \
		fi; \
		echo "覆盖更新已有 release $(TAG)..."; \
		gh release upload "$(TAG)" $(PACKAGES) "$(CHECKSUMS)" --repo "$(REPO)" --clobber && \
		gh release edit "$(TAG)" --repo "$(REPO)" --title "ime-select $(TAG)" --notes-file "$(NOTES)"; \
	else \
		echo "创建新 release $(TAG)..."; \
		gh release create "$(TAG)" $(PACKAGES) "$(CHECKSUMS)" --repo "$(REPO)" --title "ime-select $(TAG)" --notes-file "$(NOTES)" $(TARGET_FLAG); \
	fi

clean: ## 清理构建与打包目录
	rm -rf "$(BUILD_DIR)" "$(DIST_DIR)"

help: ## 显示本帮助
	@echo "ime-select Makefile（版本 $(VERSION)）"
	@echo ""
	@echo "目标:"
	@awk -F':.*?## ' '/^[a-zA-Z0-9_-]+:.*?## / { printf "  make %-15s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@echo ""
	@echo "常用变量:"
	@echo '  PREFIX=/usr/local     安装前缀（如 PREFIX=$$HOME/.local 免 sudo 安装到 ~/.local/bin）'
	@echo '  ARCH=arm64|x86_64     指定 make build 编译的架构（默认本机原生架构；切换 ARCH 前请先 make clean）'
	@echo '  VERSION=1.0.0         版本号（默认取最新 git tag 去掉 v，无 tag 时为 1.0.0）'
	@echo '  REPO=imroc/ime-select make release-notes / publish 生成下载链接用的仓库'
	@echo '  TAG=v1.0.0            发布用的 tag（默认 v<VERSION>）；TARGET=<branch> 可指定新建 tag 的目标分支'
