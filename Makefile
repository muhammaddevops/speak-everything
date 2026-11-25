.PHONY: all app install run test test-security test-app test-speech test-all cli fixtures clean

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

# None of the test targets use the microphone, the keyboard tap, your clipboard or any
# permission, and none of them rebuild or launch your copy of the app.

# Layers 1 and 2: unit, property and component tests (seconds).
test:
	./scripts/build-whisper.sh
	swift test

# Layer 0: no-prompt symbol check, app audit (on a separate build in build/audit), secret scan.
test-security:
	./scripts/check-no-prompt-symbols.sh
	APP_PATH=build/audit/SpeakEverything.app ./scripts/build-app.sh >/dev/null
	./scripts/audit-app.sh build/audit/SpeakEverything.app
	@if command -v gitleaks >/dev/null; then gitleaks git --no-banner --redact .; else echo "! gitleaks not installed (brew install gitleaks); CI runs it"; fi
	@if command -v shellcheck >/dev/null; then shellcheck scripts/*.sh; else echo "! shellcheck not installed (brew install shellcheck); CI runs it"; fi

# Layer 3: launch tests in the test host with a real model (about a minute).
test-app:
	./scripts/test-app.sh

# Layer 4: accuracy and speed of every installed model against the saved baselines.
test-speech:
	./scripts/speech-eval.sh

# Everything, with a short summary. Each layer's output goes to build/<target>.log.
test-all:
	@mkdir -p build; for t in test test-security test-app test-speech; do \
	  if $(MAKE) --no-print-directory $$t >build/$$t.log 2>&1; then echo "✓ $$t"; else echo "✗ $$t (see build/$$t.log)"; failed=1; fi; \
	done; exit $${failed:-0}

cli:
	./scripts/build-whisper.sh
	swift build -c release --product speak-cli
	@echo "Run: $$(swift build -c release --show-bin-path)/speak-cli"

fixtures:
	./scripts/make-fixtures.sh

clean:
	@if [ -d .build ]; then rm -r .build; fi
	@if [ -d build ]; then rm -r build; fi
