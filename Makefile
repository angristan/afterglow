APP := .build/Afterglow.app
SIGN_IDENTITY ?= Apple Development

.PHONY: app test benchmark
app: .build/Afterglow.icns
	swift build -c release --product Afterglow
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp .build/Afterglow.icns "$(APP)/Contents/Resources/"
	cp Info.plist "$(APP)/Contents/"
	cp "$$(swift build -c release --show-bin-path)/Afterglow" "$(APP)/Contents/MacOS/Afterglow.new"
	mv "$(APP)/Contents/MacOS/Afterglow.new" "$(APP)/Contents/MacOS/Afterglow"
	bash Scripts/intents.sh "$(APP)"
	codesign --force --timestamp=none --sign "$(SIGN_IDENTITY)" "$(APP)"
	codesign --verify --strict "$(APP)"

.build/Afterglow.icns: Artwork/Afterglow.png
	mkdir -p .build/Afterglow.iconset
	@set -e; for size in 16 32 128 256 512; do \
		path=".build/Afterglow.iconset/icon_$${size}x$${size}"; \
		sips -Z $$size "$<" --out "$$path.png" >/dev/null; \
		sips -Z $$((size * 2)) "$<" --out "$$path@2x.png" >/dev/null; \
	done
	iconutil -c icns .build/Afterglow.iconset -o "$@"

test:
	swift test

benchmark:
	mkdir -p .build
	swiftc -O Sources/AfterglowCore/Colors.swift Benchmarks/main.swift -o .build/benchmark
	.build/benchmark
