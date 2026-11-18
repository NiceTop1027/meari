DERIVED := build/DerivedData
APP := $(DERIVED)/Build/Products/Debug/Meari.app
XCODEBUILD := xcodebuild -project Meari.xcodeproj -scheme Meari -derivedDataPath $(DERIVED)

.PHONY: build run sample test icon clean

build:
	$(XCODEBUILD) -configuration Debug build -quiet

# 메뉴바 앱 실행 (이미 떠 있으면 바꿔 띄운다)
run: build
	-pkill -x Meari
	open $(APP)

# 시안 E 예시 내용으로 라이브러리를 띄운다 (Debug 전용, 실제 기록 아님)
sample: build
	-pkill -x Meari
	open $(APP) --args -MeariSampleData YES -MeariOpenLibrary YES

test:
	swift test --package-path Packages/MeariKit

# Design/AppIcon/AppIcon.svg → App/Assets.xcassets/AppIcon.appiconset
icon:
	Design/AppIcon/make-appiconset.sh

clean:
	rm -rf build
