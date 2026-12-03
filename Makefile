.DEFAULT_GOAL := help
.PHONY: help version core core-macos core-android macos-bin macos macos-app run-macos \
        android android-debug android-release install-android release clean

GO ?= /usr/local/go/bin/go
GOPATH_BIN := $(shell $(GO) env GOPATH)/bin
GOMOBILE ?= $(shell command -v gomobile 2>/dev/null || echo "$(GOPATH_BIN)/gomobile")
APP_NAME := TODO
VERSION ?= 0.4.6
BUILD_NUM ?= $(shell echo $(VERSION) | awk -F. '{printf "%d", $$1*100 + $$2*10 + $$3}')

MAC_LIB_DIR := macos/Lib
ANDROID_LIBS_DIR := android/app/libs
GRADLE := $(shell if [ -x android/gradlew ]; then echo "./gradlew"; else echo "gradle"; fi)

# Prefer an SDK that does not require Xcode-only SwiftUIMacros plugin when using CommandLineTools
MAC_SDK := $(shell \
	for p in \
		/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
		/Library/Developer/CommandLineTools/SDKs/MacOSX15.sdk \
		/Library/Developer/CommandLineTools/SDKs/MacOSX14.4.sdk; do \
		if [ -d "$$p" ]; then echo "$$p"; exit 0; fi; \
	done; \
	xcrun --show-sdk-path)

help: ## 显示所有可用命令与说明
	@printf "\n\033[1m$(APP_NAME) 构建与发版命令\033[0m\n\n"
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z0-9_-]+:.*## / {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@printf "\n示例：\n  make version\n  make macos-app\n  make android-release\n  make release v=0.2.0\n\n"

version: ## 检查项目各端版本号与一致性
	@ANDROID_VER=$$(sed -n 's/.*versionName = .*"\([0-9][^"]*\)".*/\1/p' android/app/build.gradle.kts | head -n 1); \
	ANDROID_CODE=$$(sed -n 's/.*versionCode = .*?: \([0-9]*\).*/\1/p' android/app/build.gradle.kts | head -n 1); \
	MAC_APP_VER=$$(if [ -f build/$(APP_NAME).app/Contents/Info.plist ]; then /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" build/$(APP_NAME).app/Contents/Info.plist 2>/dev/null; else echo "未构建"; fi); \
	GIT_TAG=$$(git describe --tags --abbrev=0 2>/dev/null || echo "无"); \
	GIT_SHA=$$(git rev-parse --short HEAD 2>/dev/null || echo "unknown"); \
	printf "\n\033[1m$(APP_NAME) 版本检查\033[0m\n"; \
	printf "  %-24s %s (build %s)\n" "Makefile:" "$(VERSION)" "$(BUILD_NUM)"; \
	printf "  %-24s %s (code %s)\n" "Android (gradle 默认):" "$${ANDROID_VER:-未知}" "$${ANDROID_CODE:-?}"; \
	printf "  %-24s %s\n" "macOS App (Info.plist):" "$$MAC_APP_VER"; \
	printf "  %-24s %s (%s)\n\n" "Git Tag / Commit:" "$$GIT_TAG" "$$GIT_SHA"

core: core-macos core-android ## 同时编译 macOS 静态库与 Android AAR

core-macos: ## 编译 Go Core 为 macOS 静态库 (arm64)
	mkdir -p $(MAC_LIB_DIR)
	cd core && $(GO) mod tidy && CGO_ENABLED=1 CGO_CFLAGS="-mmacosx-version-min=14.0" $(GO) build -buildmode=c-archive -o ../$(MAC_LIB_DIR)/libnavigator_core.a ./bridge/cgo

core-android: ## 编译 Go Core 为 Android AAR (arm64-v8a)
	mkdir -p $(ANDROID_LIBS_DIR)
	cd core && $(GO) get golang.org/x/mobile/bind && $(GO) mod tidy && PATH="$(GOPATH_BIN):$$PATH" "$(GOMOBILE)" bind -target=android/arm64 -androidapi=28 -o ../$(ANDROID_LIBS_DIR)/navigator-core.aar ./bridge/mobile

macos-bin: ## 仅重新编译 SwiftUI 二进制（复用已有 libnavigator_core.a）
	mkdir -p build/bin
	swiftc -O -parse-as-library \
		-sdk "$(MAC_SDK)" \
		-target arm64-apple-macosx14.0 \
		-I macos/Sources/CNavigatorCore \
		macos/Sources/Navigator/*.swift \
		-L $(MAC_LIB_DIR) -lnavigator_core \
		-framework CoreFoundation -framework Security -framework UserNotifications -framework AppKit -framework SwiftUI \
		-lresolv \
		-o build/bin/$(APP_NAME)

icons: ## 从源图生成 macOS .icns 与 Android mipmap 图标（默认根目录 icon.png，可用 ICON= 指定）
	scripts/make-icons.sh "$(ICON)"

macos: core-macos macos-bin ## 编译 Go Core + macOS SwiftUI 二进制

macos-app: macos ## 打包 macOS build/TODO.app（含 AppIcon.icns 与 ad-hoc 签名）
	mkdir -p build/$(APP_NAME).app/Contents/MacOS build/$(APP_NAME).app/Contents/Resources
	cp build/bin/$(APP_NAME) build/$(APP_NAME).app/Contents/MacOS/$(APP_NAME)
	if [ -f macos/Resources/AppIcon.icns ]; then cp macos/Resources/AppIcon.icns build/$(APP_NAME).app/Contents/Resources/AppIcon.icns; fi
	printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict>\n<key>CFBundleExecutable</key><string>$(APP_NAME)</string>\n<key>CFBundleIdentifier</key><string>com.lele.todo</string>\n<key>CFBundleName</key><string>TODO</string>\n<key>CFBundleDisplayName</key><string>TODO</string>\n<key>CFBundleIconFile</key><string>AppIcon</string>\n<key>CFBundlePackageType</key><string>APPL</string>\n<key>CFBundleShortVersionString</key><string>$(VERSION)</string>\n<key>CFBundleVersion</key><string>$(BUILD_NUM)</string>\n<key>LSMinimumSystemVersion</key><string>14.0</string>\n<key>NSHighResolutionCapable</key><true/>\n<key>NSLocalNetworkUsageDescription</key><string>TODO 需要访问局域网，用于在 Mac 与 Android 设备之间同步任务。</string>\n</dict></plist>\n' > build/$(APP_NAME).app/Contents/Info.plist
	codesign --force --deep --sign - build/$(APP_NAME).app
	@echo "Built build/$(APP_NAME).app"

run-macos: macos-app ## 编译并启动 macOS Navigator.app
	open build/$(APP_NAME).app

android-debug: core-android ## 编译 Android Debug APK（可直接 adb 安装调试）
	cd android && $(GRADLE) assembleDebug -PappVersionName=$(VERSION) -PappVersionCode=$(BUILD_NUM)
	@echo "Built android/app/build/outputs/apk/debug/app-debug.apk"

android-release: core-android ## 编译 Android Release APK
	cd android && $(GRADLE) assembleRelease -PappVersionName=$(VERSION) -PappVersionCode=$(BUILD_NUM)
	@echo "Built android/app/build/outputs/apk/release/app-release.apk"

android: android-release ## 编译 Android Release APK（android-release 别名）

install-android: android-release ## 编译并通过 adb 安装 Release APK 到已连接手机
	adb install -r android/app/build/outputs/apk/release/app-release.apk

release: ## 打包双端发版产物并自动打 Tag 上传 GitHub Release（用法：make release v=0.2.0）
	@if [ -z "$(v)" ]; then echo "Usage: make release v=0.2.0"; exit 1; fi
	@command -v gh >/dev/null 2>&1 || { echo "Error: 未安装 gh CLI，请先执行 brew install gh && gh auth login"; exit 1; }
	$(MAKE) macos-app VERSION=$(v)
	$(MAKE) android-release VERSION=$(v)
	mkdir -p build/release
	rm -rf build/dmg-staging
	mkdir -p build/dmg-staging
	cp -R build/$(APP_NAME).app build/dmg-staging/
	ln -s /Applications build/dmg-staging/Applications
	hdiutil create -volname "$(APP_NAME)" -srcfolder build/dmg-staging -ov -format UDZO build/release/$(APP_NAME)-$(v)-macos-arm64.dmg
	rm -rf build/dmg-staging
	cp android/app/build/outputs/apk/release/app-release.apk build/release/$(APP_NAME)-$(v)-android-arm64.apk
	@echo ""
	@echo "Release 产物已就绪：build/release/"
	@ls -lh build/release/
	@echo ""
	@echo "正在生成更新日志、推送 Tag v$(v) 并上传至 GitHub Release..."
	@PREV_TAG=$$(git tag --sort=-v:refname | grep -v "^v$(v)$$" | head -n 1); \
	NOTES_FILE="build/release/notes-v$(v).md"; \
	if [ -n "$$PREV_TAG" ]; then \
		LOG=$$(git log "$$PREV_TAG..HEAD" --no-merges --pretty=format:"- %s (\`%h\`)"); \
	else \
		LOG=$$(git log -n 20 --no-merges --pretty=format:"- %s (\`%h\`)"); \
	fi; \
	if [ -z "$$LOG" ]; then \
		LOG=$$(git log -n 1 --pretty=format:"- %s (\`%h\`)"); \
	fi; \
	{ \
		echo "## 更新日志"; \
		echo ""; \
		if [ -n "$$PREV_TAG" ]; then echo "变更范围：\`$$PREV_TAG\` → \`v$(v)\`"; echo ""; fi; \
		printf "%s\n" "$$LOG"; \
	} > "$$NOTES_FILE"; \
	if ! git rev-parse "v$(v)" >/dev/null 2>&1; then git tag "v$(v)"; fi; \
	git push origin "v$(v)"; \
	if gh release view "v$(v)" >/dev/null 2>&1; then \
		gh release edit "v$(v)" --title "$(APP_NAME) v$(v)" --notes-file "$$NOTES_FILE"; \
		gh release upload "v$(v)" \
			"build/release/$(APP_NAME)-$(v)-macos-arm64.dmg" \
			"build/release/$(APP_NAME)-$(v)-android-arm64.apk" \
			--clobber; \
	else \
		gh release create "v$(v)" \
			"build/release/$(APP_NAME)-$(v)-macos-arm64.dmg" \
			"build/release/$(APP_NAME)-$(v)-android-arm64.apk" \
			--title "$(APP_NAME) v$(v)" \
			--notes-file "$$NOTES_FILE"; \
	fi
	@echo "✓ GitHub Release $(APP_NAME) v$(v) 发布完成"

clean: ## 清理所有编译产物与缓存
	rm -rf build $(MAC_LIB_DIR) macos/.build android/app/build
