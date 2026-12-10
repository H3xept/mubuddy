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

# Xcode's toolchain: `xcode-select` may point at the Command Line Tools, which lack the iOS SDK and Swift Testing.
XCODE      := DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
# The iPhone that `ios-provision` builds for and `ios-install` installs on (a UDID from `xcrun devicectl list devices`).
IOS_DEVICE ?= 00008140-001925A036D0801C
IOS_APP    := $(BUILD)/ios/Build/Products/Debug-iphoneos/HIDPhone.app
# The booted simulator that `ios-sim-install` puts the app on (a UDID or a name from `xcrun simctl list devices`).
IOS_SIM    ?= iPhone 17e
IOS_SIM_APP := $(BUILD)/ios-sim/Build/Products/Debug-iphonesimulator/HIDPhone.app
# The simulator that `sim-serve` makes look like the phone hardware and `sim-run` drives (docs/simulator.md): not the
# one the app runs on. A UDID from `xcrun simctl list devices booted`; no default, as a UDID exists on one Mac only.
SIM_PHONE  ?=
# The goal of `sim-run`. The recipe reads it from the environment, so any text reaches simphone as it is, `'` included.
export GOAL
# The control method of `sim-run`, e.g. `model`; empty: the app's default. `simphone` lists the methods.
METHOD     ?=
# The directory `sim-run` writes its run log into (run.json, steps.jsonl, one screenshot per step); empty: no log.
LOG        ?=
# The first line of `sim-serve` and `sim-run`: they stop with a hint when SIM_PHONE is not set.
NEED_SIM_PHONE = @test -n '$(SIM_PHONE)' || { echo 'Set SIM_PHONE=<UDID>, a booted simulator: xcrun simctl list devices booted' >&2; exit 2; }

C_FILES := $(wildcard firmware/src/*.[ch] firmware/tests/host/*.[ch] firmware/tests/host/stubs/zephyr/*.h firmware/tests/host/stubs/zephyr/sys/*.h)

.PHONY: help check test build build-rel build-touch format format-check flash flash-touch clean ios-generate ios-provision ios-build ios-compile ios-install ios-test ios-sim-build ios-sim-install sim-serve sim-run

help: ## List the targets
	@awk -F':.*## ' '/^[a-z-]+:.*## /{printf "  %-14s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

check: test format-check build build-rel build-touch ## Everything CI runs

test: ## Host tests of the command parser, the key tables, and the gestures (seconds, no SDK)
	$(MAKE) -C firmware/tests/host BUILD=$(abspath $(BUILD))/host

build: ## Firmware with the absolute pointer: build/abs/zephyr/zephyr.uf2
	$(WEST_BUILD) -d $(BUILD)/abs firmware

build-rel: ## Firmware with the relative pointer: build/rel/zephyr/zephyr.uf2
	$(WEST_BUILD) -d $(BUILD)/rel firmware -- -DCONFIG_APP_POINTER_RELATIVE=y

build-touch: ## Firmware with the touch screen, for Android: build/touch/zephyr/zephyr.uf2
	$(WEST_BUILD) -d $(BUILD)/touch firmware -- -DCONFIG_APP_POINTER_TOUCH=y

format: ## Format the C sources in place
	$(TOOLCHAIN) clang-format -i $(C_FILES)

format-check: ## Fail when a C source is not formatted
	$(TOOLCHAIN) clang-format --dry-run --Werror $(C_FILES)

flash: build ## Flash build/abs onto the connected board (macOS)
	uv run tools/flash.py $(BUILD)/abs/zephyr/zephyr.uf2

flash-touch: build-touch ## Flash build/touch onto the connected board (macOS)
	uv run tools/flash.py $(BUILD)/touch/zephyr/zephyr.uf2

ios-test: ## Tests of the Swift packages under ios/Packages and of the simulator rig (seconds, on the Mac)
	cd ios/Packages/FrameKit && $(XCODE) swift test
	cd ios/Packages/AgentKit && $(XCODE) swift test
	cd ios/Packages/BoardKit && $(XCODE) swift test
	cd ios/Sim && $(XCODE) swift test

ios-generate: ## Write ios/HIDPhone.xcodeproj from ios/project.yml
	cd ios && xcodegen generate

ios-provision: ios-generate ## Build once in the Xcode app, which creates or renews the provisioning profiles
	osascript tools/xcode_gui_build.applescript $(abspath ios/HIDPhone.xcodeproj) $(IOS_DEVICE)

ios-build: ios-generate ## Build and sign the app and its broadcast extension for the iPhone
	$(XCODE) xcodebuild -project ios/HIDPhone.xcodeproj -scheme HIDPhone -destination generic/platform=iOS \
		-derivedDataPath $(BUILD)/ios -allowProvisioningUpdates build

ios-compile: ios-generate ## Compile the app and the extension for the iPhone without signing: no CodeSign step, nothing to install
	$(XCODE) xcodebuild -project ios/HIDPhone.xcodeproj -scheme HIDPhone -destination generic/platform=iOS \
		-derivedDataPath $(BUILD)/ios-nosign CODE_SIGNING_ALLOWED=NO build

ios-install: ios-build ## Install the app on the iPhone and launch it
	$(XCODE) xcrun devicectl device install app --device $(IOS_DEVICE) $(IOS_APP)
	$(XCODE) xcrun devicectl device process launch --device $(IOS_DEVICE) --terminate-existing com.leonardocascianelli.hidphone

ios-sim-build: ios-generate ## Build the app for the iOS simulator, which also compiles the simulator-only code
	$(XCODE) xcodebuild -project ios/HIDPhone.xcodeproj -scheme HIDPhone -destination 'generic/platform=iOS Simulator' \
		-derivedDataPath $(BUILD)/ios-sim build

ios-sim-install: ios-sim-build ## Install the app on the booted simulator IOS_SIM and launch it
	$(XCODE) xcrun simctl install '$(IOS_SIM)' $(IOS_SIM_APP)
	$(XCODE) xcrun simctl launch --terminate-running-process '$(IOS_SIM)' com.leonardocascianelli.hidphone

sim-serve: ## Run the simulator rig on SIM_PHONE: frames on :8765, board on :8766 (docs/simulator.md)
	$(NEED_SIM_PHONE)
	cd ios/Sim && $(XCODE) swift run simphone serve --udid '$(SIM_PHONE)' --app-sim '$(IOS_SIM)'

sim-run: ## Run the agent loop on SIM_PHONE without the app: make sim-run SIM_PHONE=<UDID> GOAL="..." [METHOD=model] [LOG=dir]
	$(NEED_SIM_PHONE)
	cd ios/Sim && $(XCODE) swift run simphone run "$$GOAL" --udid '$(SIM_PHONE)' $(if $(METHOD),--method '$(METHOD)') $(if $(LOG),--log '$(abspath $(LOG))')

clean: ## Delete the build output
	rm -rf $(BUILD)

## Android

# The Android emulator or phone that the Android targets use (a serial from `adb devices`).
ANDROID_SERIAL ?= emulator-5554
# The step limit of `android-run`; empty: the app's.
STEPS          ?=
ANDROID_GRADLE := cd android && ./gradlew --console=plain
# The rig's start script, which `installDist` writes; it passes stdin, stdout and the exit status through.
RIG            := android/rig/build/install/rig/bin/rig

.PHONY: android-test android-build android-install android-rig android-serve android-run

android-test: ## Tests of the Android libraries, the rig, and the app's unit tests (seconds, on the Mac)
	$(ANDROID_GRADLE) :boardkit:test :framekit:test :agentkit:test :rig:test :app:testDebugUnitTest

android-build: ## Build the Android app (debug): android/app/build/outputs/apk/debug/app-debug.apk
	$(ANDROID_GRADLE) :app:assembleDebug

android-install: ## Install the Android app (debug) on ANDROID_SERIAL and launch it
	cd android && ANDROID_SERIAL='$(ANDROID_SERIAL)' ./gradlew --console=plain :app:installDebug
	adb -s '$(ANDROID_SERIAL)' shell am start -n com.leonardocascianelli.hidphone/.MainActivity

android-rig:
	$(ANDROID_GRADLE) -q :rig:installDist

android-serve: android-rig ## The emulated board for the app on ANDROID_SERIAL: TCP 127.0.0.1:8766, reached through adb reverse
	$(RIG) serve --serial '$(ANDROID_SERIAL)'

android-run: android-rig ## A run of the app on ANDROID_SERIAL: make android-run GOAL="..." [METHOD=model] [LOG=dir] [STEPS=N]
	@test -n "$$GOAL" || { echo 'Set GOAL="...", the goal of the run' >&2; exit 2; }
	$(RIG) run --goal "$$GOAL" --serial '$(ANDROID_SERIAL)' $(if $(METHOD),--method '$(METHOD)') $(if $(LOG),--log "$$LOG") $(if $(STEPS),--step-limit '$(STEPS)')
