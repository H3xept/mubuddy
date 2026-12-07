# One entry point for people, agents, and CI. `make help` lists the targets.

# The nRF Connect SDK version that the firmware is built and tested with.
NCS_VERSION ?= v3.4.3
# Where `nrfutil sdk-manager install $(NCS_VERSION)` puts the SDK on macOS.
NCS_DIR     ?= /opt/nordic/ncs/$(NCS_VERSION)
BOARD       := promicro_nrf52840/nrf52840/uf2
BUILD       ?= build

# West finds the SDK workspace through ZEPHYR_BASE: this repository is not inside it.
export ZEPHYR_BASE := $(NCS_DIR)/zephyr

# Runs a command inside the SDK toolchain. CI sets TOOLCHAIN= because its container is the toolchain.
TOOLCHAIN ?= nrfutil sdk-manager toolchain launch --ncs-version $(NCS_VERSION) --
WEST_BUILD = $(TOOLCHAIN) west build -b $(BOARD) --no-sysbuild

C_FILES := $(wildcard firmware/src/*.[ch] firmware/tests/host/*.[ch] firmware/tests/host/stubs/zephyr/*.h firmware/tests/host/stubs/zephyr/sys/*.h)

.PHONY: help check test build build-rel format format-check flash clean

help: ## List the targets
	@awk -F':.*## ' '/^[a-z-]+:.*## /{printf "  %-13s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

check: test format-check build build-rel ## Everything CI runs

test: ## Host tests of the command parser, the key tables, and the gestures (seconds, no SDK)
	$(MAKE) -C firmware/tests/host BUILD=$(abspath $(BUILD))/host

build: ## Firmware with the absolute pointer: build/abs/zephyr/zephyr.uf2
	$(WEST_BUILD) -d $(BUILD)/abs firmware

build-rel: ## Firmware with the relative pointer: build/rel/zephyr/zephyr.uf2
	$(WEST_BUILD) -d $(BUILD)/rel firmware -- -DCONFIG_APP_POINTER_RELATIVE=y

format: ## Format the C sources in place
	$(TOOLCHAIN) clang-format -i $(C_FILES)

format-check: ## Fail when a C source is not formatted
	$(TOOLCHAIN) clang-format --dry-run --Werror $(C_FILES)

flash: build ## Flash build/abs onto the connected board (macOS)
	uv run tools/flash.py $(BUILD)/abs/zephyr/zephyr.uf2

clean: ## Delete the build output
	rm -rf $(BUILD)
