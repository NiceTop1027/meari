DERIVED := build/DerivedData
APP := $(DERIVED)/Build/Products/Debug/Meari.app
XCODEBUILD := xcodebuild -project Meari.xcodeproj -scheme Meari -derivedDataPath $(DERIVED)

.PHONY: build run sample demo test icon release clean

build:
	$(XCODEBUILD) -configuration Debug build -quiet

# 메뉴바 앱 실행 (이미 떠 있으면 바꿔 띄운다)
run: build
	-pkill -x Meari && sleep 1
	open $(APP)

# 시안 E 예시 내용으로 라이브러리를 띄운다 (Debug 전용, 실제 기록 아님)
sample: build
	-pkill -x Meari && sleep 1
	open $(APP) --args -MeariSampleData YES -MeariOpenLibrary YES

# 스크린샷용 예시 화면 (Debug 전용, 실제 녹음·기록 아님): 라이브러리 + 녹음 중 패널 + 자막 창
demo: build
	-pkill -x Meari && sleep 1
	mkdir -p build/demo-data
	open $(APP) --args -MeariSampleData YES -MeariOpenLibrary YES -MeariDemoLive YES -MeariDataRoot $(CURDIR)/build/demo-data/Sessions

test:
	swift test --package-path Packages/MeariKit

# Design/AppIcon/AppIcon.svg → App/Assets.xcassets/AppIcon.appiconset
icon:
	Design/AppIcon/make-appiconset.sh

# 배포용 zip: make release → build/release/Meari-<버전>.zip (+ .sha256), 버전은 MARKETING_VERSION
# 올리기: gh release create v<버전> build/release/Meari-<버전>.zip build/release/Meari-<버전>.zip.sha256
# 릴리즈 빌드는 .noindex 폴더에 만든다 → Spotlight에 앱 사본이 하나 더 뜨지 않는다
RELEASE_DERIVED := build/release.noindex/DerivedData
RELEASE_APP := $(RELEASE_DERIVED)/Build/Products/Release/Meari.app
release:
	xcodebuild -project Meari.xcodeproj -scheme Meari -derivedDataPath $(RELEASE_DERIVED) -configuration Release build -quiet
	mkdir -p build/release
	@V=$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $(RELEASE_APP)/Contents/Info.plist); \
	ditto -c -k --sequesterRsrc --keepParent $(RELEASE_APP) build/release/Meari-$$V.zip; \
	shasum -a 256 build/release/Meari-$$V.zip | awk '{print $$1}' > build/release/Meari-$$V.zip.sha256; \
	echo "build/release/Meari-$$V.zip  $$(cat build/release/Meari-$$V.zip.sha256)"

clean:
	rm -rf build
