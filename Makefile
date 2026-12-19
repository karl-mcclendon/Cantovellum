CONFIG ?= debug
export CLANG_MODULE_CACHE_PATH = $(CURDIR)/.build/ModuleCache
export SWIFTPM_MODULECACHE_OVERRIDE = $(CLANG_MODULE_CACHE_PATH)
FLAGS = --build-system swiftbuild --cache-path .build/cache --config-path .build/config --security-path .build/security --manifest-cache local
BIN = "$$(swift build $(FLAGS) -c $(CONFIG) --show-bin-path)"

.PHONY: build debug release test smoke check ci package run source-archive set-version signed-archive notarize notarized-zip draft-preview publish-preview

build:
	swift build $(FLAGS) -c $(CONFIG)

debug: CONFIG = debug
release: CONFIG = release
debug release: build

test:
	swift test $(FLAGS) -c $(CONFIG)

smoke: build
	./scripts/cli-smoke.zsh $(BIN)/canto

check: test smoke
	./scripts/package-smoke.zsh $(BIN)

ci:
	./scripts/check-public-source.zsh
	./scripts/release-links-smoke.zsh
	$(MAKE) check CONFIG=debug
	$(MAKE) smoke CONFIG=release
	./scripts/package-smoke.zsh "$$(swift build $(FLAGS) -c release --show-bin-path)" --unsigned
	$(MAKE) source-archive

package: CONFIG = release
package: build
	./scripts/package.zsh $(BIN) "$(CONFIG)"

run: package
	open dist/Cantovellum.app

source-archive:
	./scripts/source-archive.zsh
	./scripts/source-archive-smoke.zsh

set-version:
	./scripts/set-version.zsh

signed-archive notarize notarized-zip draft-preview publish-preview:
	./scripts/distribute.zsh $@
