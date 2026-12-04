PAK_NAME := $(shell jq -r .name pak.json)
PAK_TYPE := $(shell jq -r .type pak.json)
PAK_FOLDER := $(shell echo $(PAK_TYPE) | cut -c1)$(shell echo $(PAK_TYPE) | tr '[:upper:]' '[:lower:]' | cut -c2-)s

PUSH_SDCARD_PATH ?= /mnt/SDCARD
PUSH_PLATFORM ?= tg5040

ARCHITECTURES := arm arm64
PLATFORMS := h700 my355 tg5040 tg5050

JQ_VERSION := 1.7.1
MINUI_LIST_VERSION := 0.15.4
MINUI_PRESENTER_VERSION := 0.13.4
MINUI_KEYBOARD_VERSION := 0.11.0

# the date of a Mozilla CA bundle listed on https://curl.se/docs/caextract.html
CA_BUNDLE_VERSION := 2026-12-03
CA_BUNDLE_SHA256 := e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12

clean:
	rm -f bin/*/artwork-matcher || true
	rm -f bin/*/jq || true
	rm -f bin/*/jq.LICENSE || true
	rm -f bin/*/minui-list || true
	rm -f bin/*/minui-presenter || true
	rm -f bin/*/minui-keyboard || true
	rm -f certs/cacert.pem || true

build: $(foreach platform,$(PLATFORMS),bin/$(platform)/minui-list bin/$(platform)/minui-presenter bin/$(platform)/minui-keyboard) $(foreach arch,$(ARCHITECTURES),bin/$(arch)/artwork-matcher bin/$(arch)/jq) certs/cacert.pem

bin/h700/minui-list:
	mkdir -p bin/h700
	curl -f -o bin/h700/minui-list -sSL https://github.com/josegonzalez/minui-list/releases/download/$(MINUI_LIST_VERSION)/minui-list-h700-nextui
	chmod +x bin/h700/minui-list

bin/h700/minui-presenter:
	mkdir -p bin/h700
	curl -f -o bin/h700/minui-presenter -sSL https://github.com/josegonzalez/minui-presenter/releases/download/$(MINUI_PRESENTER_VERSION)/minui-presenter-h700-nextui
	chmod +x bin/h700/minui-presenter

bin/h700/minui-keyboard:
	mkdir -p bin/h700
	curl -f -o bin/h700/minui-keyboard -sSL https://github.com/josegonzalez/minui-keyboard/releases/download/$(MINUI_KEYBOARD_VERSION)/minui-keyboard-h700-nextui
	chmod +x bin/h700/minui-keyboard

bin/tg5050/minui-list:
	mkdir -p bin/tg5050
	curl -f -o bin/tg5050/minui-list -sSL https://github.com/josegonzalez/minui-list/releases/download/$(MINUI_LIST_VERSION)/minui-list-tg5050-nextui
	chmod +x bin/tg5050/minui-list

bin/tg5050/minui-presenter:
	mkdir -p bin/tg5050
	curl -f -o bin/tg5050/minui-presenter -sSL https://github.com/josegonzalez/minui-presenter/releases/download/$(MINUI_PRESENTER_VERSION)/minui-presenter-tg5050-nextui
	chmod +x bin/tg5050/minui-presenter

bin/tg5050/minui-keyboard:
	mkdir -p bin/tg5050
	curl -f -o bin/tg5050/minui-keyboard -sSL https://github.com/josegonzalez/minui-keyboard/releases/download/$(MINUI_KEYBOARD_VERSION)/minui-keyboard-tg5050-nextui
	chmod +x bin/tg5050/minui-keyboard

GO_FILES := go.mod $(shell find cmd internal -name '*.go')

bin/arm/artwork-matcher: $(GO_FILES)
	CGO_ENABLED=0 GOOS=linux GOARCH=arm GOARM=7 go build -trimpath -ldflags "-s -w" -o $@ ./cmd/artwork-matcher

bin/arm64/artwork-matcher: $(GO_FILES)
	CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags "-s -w" -o $@ ./cmd/artwork-matcher

bin/arm/jq:
	mkdir -p bin/arm
	curl -f -o bin/arm/jq.LICENSE -sSL https://raw.githubusercontent.com/jqlang/jq/refs/tags/jq-$(JQ_VERSION)/COPYING
	curl -f -o bin/arm/jq -sSL https://github.com/jqlang/jq/releases/download/jq-$(JQ_VERSION)/jq-linux-armhf

bin/arm64/jq:
	mkdir -p bin/arm64
	curl -f -o bin/arm64/jq.LICENSE -sSL https://raw.githubusercontent.com/jqlang/jq/refs/tags/jq-$(JQ_VERSION)/COPYING
	curl -f -o bin/arm64/jq -sSL https://github.com/jqlang/jq/releases/download/jq-$(JQ_VERSION)/jq-linux-arm64

bin/%/minui-list:
	mkdir -p bin/$*
	curl -f -o bin/$*/minui-list -sSL https://github.com/josegonzalez/minui-list/releases/download/$(MINUI_LIST_VERSION)/minui-list-$*
	chmod +x bin/$*/minui-list

bin/%/minui-presenter:
	mkdir -p bin/$*
	curl -f -o bin/$*/minui-presenter -sSL https://github.com/josegonzalez/minui-presenter/releases/download/$(MINUI_PRESENTER_VERSION)/minui-presenter-$*
	chmod +x bin/$*/minui-presenter

bin/%/minui-keyboard:
	mkdir -p bin/$*
	curl -f -o bin/$*/minui-keyboard -sSL https://github.com/josegonzalez/minui-keyboard/releases/download/$(MINUI_KEYBOARD_VERSION)/minui-keyboard-$*
	chmod +x bin/$*/minui-keyboard

certs/cacert.pem:
	mkdir -p certs
	curl -f -o certs/cacert.pem.tmp -sSL https://curl.se/ca/cacert-$(CA_BUNDLE_VERSION).pem
	echo "$(CA_BUNDLE_SHA256)  certs/cacert.pem.tmp" | shasum -a 256 -c -
	mv certs/cacert.pem.tmp certs/cacert.pem

lint:
	go vet ./...
	shellcheck --severity=warning launch.sh tests/helpers/bin/*

test:
	go test ./...
	bats tests

release: build
	mkdir -p dist
	git archive --format=zip --output "dist/$(PAK_NAME).pak.zip" HEAD
	while IFS= read -r file; do zip -r "dist/$(PAK_NAME).pak.zip" "$$file"; done < .gitarchiveinclude
	$(MAKE) bump-version
	zip -r "dist/$(PAK_NAME).pak.zip" pak.json
	ls -lah dist

bump-version:
	jq '.version = "$(RELEASE_VERSION)"' pak.json > pak.json.tmp
	mv pak.json.tmp pak.json

push: release
	rm -rf "dist/$(PAK_NAME).pak"
	cd dist && unzip "$(PAK_NAME).pak.zip" -d "$(PAK_NAME).pak"
	adb push "dist/$(PAK_NAME).pak/." "$(PUSH_SDCARD_PATH)/$(PAK_FOLDER)/$(PUSH_PLATFORM)/$(PAK_NAME).pak"
