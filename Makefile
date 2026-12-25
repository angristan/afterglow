APP := .build/Afterglow.app
SIGN_IDENTITY ?= Apple Development

.PHONY: app test benchmark
app:
	swift build -c release --product Afterglow
	mkdir -p "$(APP)/Contents/MacOS"
	cp Info.plist "$(APP)/Contents/"
	cp "$$(swift build -c release --show-bin-path)/Afterglow" "$(APP)/Contents/MacOS/Afterglow.new"
	mv "$(APP)/Contents/MacOS/Afterglow.new" "$(APP)/Contents/MacOS/Afterglow"
	codesign --force --timestamp=none --sign "$(SIGN_IDENTITY)" "$(APP)"
	codesign --verify --strict "$(APP)"

test:
	swift test

benchmark:
	mkdir -p .build
	swiftc -O Sources/AfterglowCore/Colors.swift Benchmarks/main.swift -o .build/benchmark
	.build/benchmark
