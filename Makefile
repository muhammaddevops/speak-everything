.PHONY: all app install run test cli clean

APP := build/SpeakEverything.app
INSTALL_DIR ?= /Applications

all: app

app:
	./scripts/build-app.sh

# Replaces any previous copy in $(INSTALL_DIR) and launches it.
install: app
	@pkill -x SpeakEverything 2>/dev/null && sleep 1 || true
	@if [ -d "$(INSTALL_DIR)/SpeakEverything.app" ]; then rm -r "$(INSTALL_DIR)/SpeakEverything.app"; fi
	ditto "$(APP)" "$(INSTALL_DIR)/SpeakEverything.app"
	open "$(INSTALL_DIR)/SpeakEverything.app"
	@echo "Installed to $(INSTALL_DIR)/SpeakEverything.app"

run: app
	@pkill -x SpeakEverything 2>/dev/null && sleep 1 || true
	open "$(APP)"

test:
	./scripts/fetch-whisper.sh
	swift test

cli:
	./scripts/fetch-whisper.sh
	swift build -c release --product speak-cli
	@echo "Run: $$(swift build -c release --show-bin-path)/speak-cli"

clean:
	@if [ -d .build ]; then rm -r .build; fi
	@if [ -d build ]; then rm -r build; fi
