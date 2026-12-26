# Define common variables 
FLAVOR := family
FASTLANE := fastlane

VERSION_SCRIPT := ./scripts/version.py
ANDROID_PROJECT_FILE := android/app/build.gradle
IOS_PROJECT_FILE := ios/IOS.xcodeproj/project.pbxproj

TRANSLATE_SCRIPT := ./scripts/sync-translations.sh

ADAPTY_DIR := ~/Downloads
ADAPTY_VER := 4_0_0
 
# Default target 
.DEFAULT_GOAL := build
 
.PHONY: clean test test-local test-scripts build \
	translate \
	build-android build-android-family build-android-six \
	build-ios build-ios-family build-ios-six build-ios-six-debug \
	sign-ios-frameworks \
	version version-clean \
	publish-android promote-android rollout-android gplay-key-unpack gplay-key-clean \
	promote-ios rollout-ios publish-ios-testflight appstore-key-unpack appstore-key-clean fastlane-match \
	ci-ios-signing \
	build-android-family-debug build-android-six-debug \
	build-android-six-debug-mocked build-android-family-debug-mocked \
	build-android-family-quick build-android-six-quick \
	build-android-family-debug-quick build-android-six-debug-quick \
	gen regen android regen-android regen-ios \
	install-family install-family-debug \
	install-six install-six-debug uninstall \
	restore-account-android \
	ci-build-android-family ci-build-android-six \
	ci-build-ios-family ci-build-ios-six \
	adapty-paywalls \
	appium-explore-session \
	appium-ai-explore \
	appium-test \
	appium-test-android \

translate:
	$(TRANSLATE_SCRIPT)

clean: 
	$(MAKE) gplay-key-clean
	$(MAKE) appstore-key-clean
	$(MAKE) -C common/ clean
	$(MAKE) -C android/ clean

test:
	$(MAKE) -C common/ pub gen-android runner
	$(MAKE) -C common/ test

test-local:
	$(MAKE) -C common/ test-local

# Release-pipeline invariants that cannot be recovered from once broken:
# store codes only ever go up, and the offset is applied exactly once. Needs
# only bash, git, python3, ruby and node, so PR CI runs it off the self-hosted pool.
test-scripts:
	./scripts/test-build-number.sh
	./scripts/test-version.sh
	./scripts/test-release-state.rb
	./scripts/test-store-rollout.rb
	./scripts/test-vitals-gate.rb
	./scripts/test-release-pick.rb
	./scripts/test-device-review-publish.py
	./scripts/test-device-review-artifact.mjs

# Build everything from scratch
build:
	$(MAKE) -C common/ build
	$(MAKE) -C android/ build
	$(MAKE) build-ios

# Build all android .aab apps from scratch (release)
build-android:
	$(MAKE) -C common/ build-android
	$(MAKE) -C android/ build

# Build android family .aab from scratch (release)
build-android-family:
	$(MAKE) -C common/ build-android
	$(MAKE) -C android/ aab-family

# Build android six .aab from scratch (release)
build-android-six:
	$(MAKE) -C common/ build-android
	$(MAKE) -C android/ aab-six

# Build all ios .ipa apps from scratch (release)
build-ios:
	$(MAKE) -C common/ build-ios
	$(MAKE) sign-ios-frameworks
	$(MAKE) -C ios/ build
	./scripts/verify-ios-ipa-signatures.sh "ios/Blokada Family.ipa" "ios/Blokada 6.ipa"

# Build ios family .ipa from scratch (release)
build-ios-family:
	$(MAKE) -C common/ build-ios
	$(MAKE) sign-ios-frameworks
	$(MAKE) -C ios/ build-family
	./scripts/verify-ios-ipa-signatures.sh "ios/Blokada Family.ipa"

# Build ios six .ipa from scratch (release)
build-ios-six:
	$(MAKE) -C common/ build-ios
	$(MAKE) sign-ios-frameworks
	$(MAKE) -C ios/ build-six
	./scripts/verify-ios-ipa-signatures.sh "ios/Blokada 6.ipa"

# Code-sign the unsigned Flutter plugin xcframeworks before the host archive
# embeds them, so commonly-used SDKs (sqflite, path_provider, ...) ship with a
# signature and App Store Connect accepts the upload (avoids ITMS-91065).
# Release-only: debug/simulator builds sign via the dev identity on copy.
sign-ios-frameworks:
	./scripts/sign-ios-frameworks.sh

# Build ios six .ipa from scratch (debug)
build-ios-six-debug:
	$(MAKE) -C common/ build-ios
	$(MAKE) -C ios/ build-six-debug


# Run WebdriverIO Appium tests against a connected iOS device
appium-test:
	@set -euo pipefail; \
	cd automation/appium/wdio && \
	npm ci >/dev/null && \
	rm -rf ../output/junit && mkdir -p ../output/junit && \
	eval "$$(IOS_AUTO_SELECT_FIRST=1 node scripts/setup-session.mjs)"; \
	export IOS_AUTO_SELECT_FIRST=1; \
	$(MAKE) -C ../../../ios "$$APPIUM_APP_INSTALL_TARGET" IOS_UDID="$$IOS_UDID" IOS_DEVICE_NAME="$$IOS_DEVICE_NAME"; \
	echo "appium-test: waking device $$IOS_UDID ($$APP_BUNDLE_ID) before smoke" >&2; \
	if xcrun devicectl device process launch --terminate-existing --device "$$IOS_UDID" "$$APP_BUNDLE_ID" -- -onboarding:safari 1 -rate:metadata:2025 '"{\"lastSeenRateScreen\":\"2025-01-01T00:00:00.000\"}"' >/dev/null 2>&1; then \
		echo "appium-test: device wake OK" >&2; \
	else \
		echo "appium-test: device wake FAILED (continuing; WDA will activate)" >&2; \
	fi; \
	node scripts/run-wdio.mjs

# Run the Android smoke subset against an emulator (UiAutomator2). Build the APK
# first with `make build-android-six-debug`. Reinstalls the app from scratch, the
# way CI runs it. Needs BLOKADA_ACTIVE_ACCOUNT_ID / BLOKADA_INACTIVE_ACCOUNT_ID.
# Usage: make appium-test-android [ANDROID_UDID=emulator-5554] [APPIUM_PORT=4724] [APP_INSTALL=0]
ANDROID_SMOKE_APK ?= $(CURDIR)/android/app/build/outputs/apk/six/debug/app-six-debug.apk
appium-test-android:
	@set -eu; \
	cd automation/appium/wdio && \
	npm ci >/dev/null && \
	rm -rf ../output/junit && mkdir -p ../output/junit && \
	ANDROID_UDID="$${ANDROID_UDID:-$$(adb devices | awk '/^emulator-[0-9]+[[:space:]]+device$$/ {print $$1; exit}')}"; \
	if [ -z "$$ANDROID_UDID" ]; then echo "appium-test-android: no emulator found; set ANDROID_UDID" >&2; exit 1; fi; \
	export ANDROID_UDID; \
	export APP_BUNDLE_ID="$${APP_BUNDLE_ID:-org.blokada.sex}"; \
	export APPIUM_PORT="$${APPIUM_PORT:-4724}"; \
	if [ "$${APP_INSTALL:-1}" != "0" ]; then \
		if adb -s "$$ANDROID_UDID" shell pm list packages "$$APP_BUNDLE_ID" | grep -qx "package:$$APP_BUNDLE_ID"; then \
			adb -s "$$ANDROID_UDID" uninstall "$$APP_BUNDLE_ID" >/dev/null; \
		fi; \
		adb -s "$$ANDROID_UDID" install "$(ANDROID_SMOKE_APK)"; \
	fi; \
	node scripts/run-wdio-android.mjs

# Run the AI-driven exploratory pass against an already installed/onboarded app.
# Intended CI usage: run this immediately after make appium-test with APP_INSTALL=0.
appium-ai-explore:
	@set -euo pipefail; \
	cd automation/appium/wdio && \
	npm ci >/dev/null && \
	export IOS_AUTO_SELECT_FIRST="$${IOS_AUTO_SELECT_FIRST:-1}"; \
	eval "$$(node scripts/setup-session.mjs)"; \
	if [ "$(or $(APP_INSTALL),0)" != "0" ]; then \
		$(MAKE) -C ../../../ios "$$APPIUM_APP_INSTALL_TARGET" IOS_UDID="$$IOS_UDID" IOS_DEVICE_NAME="$$IOS_DEVICE_NAME"; \
	fi; \
	node scripts/ai-explore.mjs

# Start a long-lived machine-oriented Appium explorer session against a connected iOS device.
# Usage: make appium-explore-session [IOS_DEVICE_NAME="device name"] [APP_FLAVOR="six|family"] [APP_INSTALL=0]
appium-explore-session:
	@set -euo pipefail; \
	cd automation/appium/wdio && \
	npm ci >/dev/null && \
	export IOS_AUTO_SELECT_FIRST="$${IOS_AUTO_SELECT_FIRST:-1}"; \
	eval "$$(node scripts/setup-session.mjs)"; \
	if [ "$${APP_INSTALL:-1}" != "0" ]; then \
		$(MAKE) -C ../../../ios "$$APPIUM_APP_INSTALL_TARGET" IOS_UDID="$$IOS_UDID" IOS_DEVICE_NAME="$$IOS_DEVICE_NAME"; \
	fi; \
	if [ -n "$${SHOW_XCODE_LOG:-}" ]; then \
		export SHOW_XCODE_LOG="$${SHOW_XCODE_LOG}"; \
	fi; \
	node scripts/explore.mjs --jsonl


# Offset that keeps our store codes above legacy Blokada 5 builds. Defined here
# rather than in version.py so promote-android can compute the same store code
# from a raw build number without duplicating the constant.
VERSION_CODE_OFFSET := 669000000

# Set version in proper files for all apps (use NAME and CODE params, or env vars)
version:
	@VERSION_NAME_ARG=$(if $(NAME),$(NAME),$(BLOKADA_VERSION_NAME)); \
	VERSION_CODE_ARG=$(if $(CODE),$(CODE),$(BLOKADA_VERSION_CODE)); \
	if [ -z "$$VERSION_CODE_ARG" ]; then \
	    echo "Error: version needs CODE= or BLOKADA_VERSION_CODE (raw build number)"; \
	    exit 1; \
	fi; \
	STORE_CODE=$$(( $(VERSION_CODE_OFFSET) + VERSION_CODE_ARG )); \
	$(VERSION_SCRIPT) --android-file $(ANDROID_PROJECT_FILE) \
		--xcodeproj-file $(IOS_PROJECT_FILE) \
		--version-name $$VERSION_NAME_ARG \
		--version-code $$STORE_CODE

# Restore files changed with version numbers
version-clean:
	git restore $(ANDROID_PROJECT_FILE)
	git restore $(IOS_PROJECT_FILE)


# Tracks that a release promotes an existing build to. "alpha" is closed
# testing and "beta" is open testing -- Play's default track ids, which we
# never renamed. Unlike internal, both require review. "production" is appended
# only when PUBLIC_RELEASE=true.
GPLAY_PROMOTE_TRACKS ?= alpha beta

# The tracks a given run actually writes. Assigned once so the error message
# and the loop below can never disagree about what the run would touch.
GPLAY_TRACKS = $(GPLAY_PROMOTE_TRACKS) $(if $(filter true,$(PUBLIC_RELEASE)),production)

# Fraction of users a Blokada 6 production release starts at. Raising it is a
# manual Play Console action -- Play has no time-based ramp, so there is no
# Android equivalent of the iOS 7-day phased release and a staged rollout
# percentage is the closest thing.
#
# Family does not use this: it is the smaller app, and releasing it is exactly
# how we take a whole live step, so it goes out at 100%. supply only forces a
# staged rollout when the value is strictly between 0 and 1
# (supply/lib/supply/uploader.rb#update_track); passing no --rollout at all
# leaves release_status at its "completed" default, which is that full release.
GPLAY_SIX_PRODUCTION_ROLLOUT ?= 0.01

# Upload the AAB to the Google Play internal track (use FLAVOR param).
#
# This is the continuous path, run on every merge to main. Internal only, and
# no store listing: alpha/beta require review, and listing changes are reviewed
# too, so neither belongs on a per-merge upload. All four skip flags are
# explicit because --metadata_path defaults to ./metadata, whose children are
# android-six/ios-family/etc and would be read as locale codes.
publish-android:
	$(MAKE) gplay-key-unpack
	@AAB=$(if $(filter family,$(FLAVOR)),familyRelease/app-family-release.aab,sixRelease/app-six-release.aab); \
	PKG=$(if $(filter family,$(FLAVOR)),org.blokada.family,org.blokada.sex); \
	$(FASTLANE) supply --aab android/app/build/outputs/bundle/$$AAB \
	--package_name "$$PKG" \
	--json_key blokada-gplay.json \
	--metadata_path metadata/android-$(FLAVOR) \
	--track internal \
	--skip_upload_metadata true \
	--skip_upload_changelogs true \
	--skip_upload_images true \
	--skip_upload_screenshots true
	$(MAKE) gplay-key-clean

# Release an already-uploaded build to the review-gated tracks (use FLAVOR and
# BLOKADA_VERSION_CODE, the raw build number).
#
# A version code can only be *uploaded* once, so this references the existing
# code rather than re-uploading. It deliberately does NOT copy from internal
# with --track_promote_to: supply's promote_track reads the source track's
# release list, and every continuous upload replaces it wholesale
# (supply/lib/supply/uploader.rb#update_track assigns `track.releases =
# [track_release]`, and Play drops releases omitted from edits.tracks.update).
# One merge later, build N is no longer on internal, and promoting it fails
# with "Track 'internal' doesn't have any releases" -- at 2-3 merges a day
# that is the normal soak-then-release case, not an edge case.
#
# Writing the target track directly needs no source-track membership. With
# both uploads skipped, uploader.rb#perform_upload starts with an empty
# apk_version_codes, then `apk_version_codes.concat(version_codes_to_retain)`
# makes it [STORE_CODE]; that takes the non-empty branch, so it calls
# update_track on --track (the target) and perform_upload_meta([STORE_CODE],
# target), which attaches changelogs exactly as the promote path did.
#
# This only holds for fastlane < 2.237.0. From that release (fastlane#30073)
# perform_upload decides the branch *before* appending version_codes_to_retain,
# so a run with no new binary never reaches update_track and fails in
# perform_upload_meta with "Could not find release for version code". Newer
# supply has no CLI path that writes an existing code to a track without
# reading it from a source track, so promote.yml pins the fastlane this target
# runs under; moving past the pin means replacing these supply calls.
#
# Metadata and changelogs are NOT skipped here: the internal release
# deliberately carries no notes, so release notes have to be attached at this
# point.
#
# production is written only when PUBLIC_RELEASE=true, and only six starts at a
# fraction of users -- see GPLAY_SIX_PRODUCTION_ROLLOUT above.
#
# Replacing a release that is already in review needs nothing extra: update_track
# assigns track.releases = [track_release] and Play drops releases omitted from
# edits.tracks.update, so writing a track supersedes whatever sat on it.
promote-android:
	$(MAKE) gplay-key-unpack
	@if [ -z "$(BLOKADA_VERSION_CODE)" ]; then \
	    echo "Error: BLOKADA_VERSION_CODE is not set. It is required to release to: $(GPLAY_TRACKS)"; \
	    exit 1; \
	fi
	@PKG=$(if $(filter family,$(FLAVOR)),org.blokada.family,org.blokada.sex); \
	STORE_CODE=$$(( $(VERSION_CODE_OFFSET) + $(BLOKADA_VERSION_CODE) )); \
	./scripts/verify-play-version-code.rb \
	    --json-key blokada-gplay.json \
	    --package-name "$$PKG" \
	    --version-code $$STORE_CODE \
	    $(if $(filter true,$(PUBLIC_RELEASE)),--check-production-rollout) || exit 1; \
	for track in $(GPLAY_TRACKS); do \
	    ROLLOUT=""; \
	    if [ "$$track" = "production" ] && [ "$(FLAVOR)" != "family" ]; then \
	        ROLLOUT="--rollout $(GPLAY_SIX_PRODUCTION_ROLLOUT)"; \
	    fi; \
	    echo "==> Releasing store code $$STORE_CODE to '$$track' $${ROLLOUT:+at $(GPLAY_SIX_PRODUCTION_ROLLOUT) rollout }and submitting for review"; \
	    $(FASTLANE) supply \
	        --package_name "$$PKG" \
	        --json_key blokada-gplay.json \
	        --track $$track \
	        $$ROLLOUT \
	        --version_codes_to_retain $$STORE_CODE \
	        --metadata_path metadata/android-$(FLAVOR) \
	        --skip_upload_aab true \
	        --skip_upload_apk true \
	        --skip_upload_images true \
	        --skip_upload_screenshots true \
	        --rescue_changes_not_sent_for_review false || exit 1; \
	done
	$(MAKE) gplay-key-clean

# Raise, halt or resume the staged rollout on Play production (use FLAVOR,
# ROLLOUT_ACTION=raise|halt|resume, and ROLLOUT_FRACTION for raise, where 1
# completes the rollout). Never uploads or promotes a build.
rollout-android:
	$(MAKE) gplay-key-unpack
	@PKG=$(if $(filter family,$(FLAVOR)),org.blokada.family,org.blokada.sex); \
	./scripts/play-rollout.rb \
	    --json-key blokada-gplay.json \
	    --package-name "$$PKG" \
	    --action "$(ROLLOUT_ACTION)" \
	    $(if $(ROLLOUT_FRACTION),--fraction "$(ROLLOUT_FRACTION)")
	$(MAKE) gplay-key-clean

# Unpack Google Play api key for publishing (use env var)
gplay-key-unpack:
	@if [ -z "$$BLOKADA_GPLAY_KEY_BASE64" ]; then \
	    echo "Error: BLOKADA_GPLAY_KEY_BASE64 is not set. Please export it before running this command."; \
	    exit 1; \
	fi
	@echo "$$BLOKADA_GPLAY_KEY_BASE64" | base64 --decode > blokada-gplay.json

# Decide the day's Blokada 6 Play ramp action (rollout-tick.yml). Reads only;
# writes android=advance|halt|none and alert=true|false to TICK_OUTPUT and the
# report to TICK_REPORT.
rollout-tick:
	$(MAKE) gplay-key-unpack
	./scripts/rollout-tick.rb --json-key blokada-gplay.json --output "$(TICK_OUTPUT)" --report "$(TICK_REPORT)"; \
	status=$$?; $(MAKE) gplay-key-clean; exit $$status

# Clean up after unpacking Google Play key
gplay-key-clean:
	rm -rf blokada-gplay.json

# Attach an already-uploaded build to an App Store version and submit it for
# review (use FLAVOR, BLOKADA_VERSION_CODE as the raw build number,
# BLOKADA_VERSION_NAME, PUBLIC_RELEASE=true|false and
# PHASED_RELEASE=true|false). Never builds or uploads a binary.
#
# Every run submits: promoting is submitting. What PUBLIC_RELEASE decides is
# what happens after Apple approves -- family releases itself, or waits for a
# human like six always does.
#
# The two flags default in opposite directions on purpose, so that an unset
# variable is the cautious answer for each. PUBLIC_RELEASE needs an explicit
# "true": family does not publish itself. PHASED_RELEASE needs an explicit
# "false": six's 7-day ramp is the safe default and turning it off is the
# deliberate hotfix choice.
#
# PHASED_RELEASE governs six only -- family always releases to all users at
# once. It has to be decided here rather than in App Store Connect because the
# console greys the setting out once Apple approves the build.
promote-ios:
	$(MAKE) appstore-key-unpack
	@if [ -z "$(BLOKADA_VERSION_CODE)" ] || [ -z "$(BLOKADA_VERSION_NAME)" ]; then \
	    echo "Error: promote-ios needs BLOKADA_VERSION_CODE and BLOKADA_VERSION_NAME"; \
	    exit 1; \
	fi
	@LANE=$(if $(filter family,$(FLAVOR)),publish_ios_family,publish_ios_six); \
	STORE_CODE=$$(( $(VERSION_CODE_OFFSET) + $(BLOKADA_VERSION_CODE) )); \
	cd ios/ && $(FASTLANE) $$LANE \
	    build_number:$$STORE_CODE \
	    version_name:$(BLOKADA_VERSION_NAME) \
	    public_release:$(if $(filter true,$(PUBLIC_RELEASE)),true,false) \
	    phased_release:$(if $(filter false,$(PHASED_RELEASE)),false,true)
	$(MAKE) appstore-key-clean

# Pause or resume the live version's phased release, or release the approved
# version (use FLAVOR and ROLLOUT_ACTION=pause|resume|release).
rollout-ios:
	$(MAKE) appstore-key-unpack
	@BUNDLE=$(if $(filter family,$(FLAVOR)),net.blocka.app.family,net.blocka.app); \
	cd ios/ && $(FASTLANE) store_rollout bundle_id:$$BUNDLE action:$(ROLLOUT_ACTION)
	$(MAKE) appstore-key-clean

# Upload an already-built IPA to TestFlight (use FLAVOR param). Continuous
# path; creates no App Store version and submits nothing.
publish-ios-testflight:
	$(MAKE) appstore-key-unpack
	@LANE=$(if $(filter family,$(FLAVOR)),upload_testflight_family,upload_testflight_six); \
	cd ios/ && $(FASTLANE) $$LANE
	$(MAKE) appstore-key-clean

# Unpack AppStore api key for publishing (use env var)
appstore-key-unpack:
	@if [ -z "$$BLOKADA_APPSTORE_KEY_BASE64" ]; then \
	    echo "Error: BLOKADA_APPSTORE_KEY_BASE64 is not set. Please export it before running this command."; \
	    exit 1; \
	fi
	@echo "$$BLOKADA_APPSTORE_KEY_BASE64" | base64 --decode > ios/blokada-appstore.json

# Clean up after unpacking AppStore key
appstore-key-clean:
	rm -rf ios/blokada-appstore.json

fastlane-match:
	cd ios/ && $(FASTLANE) match development --force_for_new_devices --include_mac_in_profiles true
	cd ios/ && $(FASTLANE) match appstore --readonly

# CI: install App Store signing into a throwaway keychain on a hosted runner
# (use env vars MATCH_PASSWORD and MATCH_GIT_PRIVATE_KEY)
ci-ios-signing:
	cd ios/ && $(FASTLANE) ci_signing


# Build android family .apk from scratch (debug)
build-android-family-debug: regen-android
	$(MAKE) -C android/ apk-family-debug

# Build android six .apk from scratch (debug)
build-android-six-debug: regen-android
	$(MAKE) -C android/ apk-six-debug

# Debug .apk with the Flutter mocked path (see BUILDING.md)
build-android-six-debug-mocked:
	$(MAKE) -C common/ pub gen-android runner lib-debug-mocked MOCKED_FLAVOR=six
	$(MAKE) -C android/ apk-six-debug

build-android-family-debug-mocked:
	$(MAKE) -C common/ pub gen-android runner lib-debug-mocked MOCKED_FLAVOR=family
	$(MAKE) -C android/ apk-family-debug

# Quick rebuild android family .apk (assumes flutter is built)
build-android-family-debug-quick:
	@echo "Warning: use quick rebuild targets only if you haven't modified sixcommon"
	$(MAKE) -C android/ apk-family-debug

# Quick rebuild android six .apk (assumes flutter is built)
build-android-six-debug-quick:
	@echo "Warning: use quick rebuild targets only if you haven't modified sixcommon"
	$(MAKE) -C android/ apk-six-debug

# Quick rebuild android family .apk (assumes flutter is built)
build-android-family-quick:
	@echo "Warning: use quick rebuild targets only if you haven't modified sixcommon"
	$(MAKE) -C android/ apk-family

# Quick rebuild android six .apk (assumes flutter is built)
build-android-six-quick:
	@echo "Warning: use quick rebuild targets only if you haven't modified sixcommon"
	$(MAKE) -C android/ apk-six


# Prepare flutter gen files
gen:
	$(MAKE) -C common/ gen

# Clean everything and rebuild flutter gen files
regen:
	$(MAKE) clean
	$(MAKE) -C common/ pub gen

# Rebuild flutter android common lib - no dependencies (debug)
android:
	$(MAKE) -C common/ lib-debug

# Clean everything and rebuild flutter android common lib (debug)
regen-android:
	$(MAKE) -C common/ pub gen-android runner lib-debug

# Clean everything and rebuild flutter ios dependencies
regen-ios:
	$(MAKE) -C common/ build-ios


# Install android family .apk (release)
install-family:
	$(MAKE) -C android/ install-family

# Install android family .apk (debug)
install-family-debug:
	$(MAKE) -C android/ install-family-debug

# Install android six .apk (release)
install-six:
	$(MAKE) -C android/ install-six

# Install android six .apk (debug)
install-six-debug:
	$(MAKE) -C android/ install-six-debug

# Uninstall all Android apps
uninstall: 
	$(MAKE) -C android/ uninstall

# Restore ACCOUNT_ID into the installed debug app and open it, instead of typing
# it into Settings > Restore Account ID. Release builds ignore the extra.
# Usage: make restore-account-android ACCOUNT_ID=<id> [APP_FLAVOR=six|family] [ANDROID_UDID=emulator-5554]
restore-account-android:
	@set -eu; \
	if [ -z "$${ACCOUNT_ID:-}" ]; then echo "restore-account-android: set ACCOUNT_ID" >&2; exit 1; fi; \
	case "$${APP_FLAVOR:-six}" in \
		six) PKG=org.blokada.sex ;; \
		family) PKG=org.blokada.family ;; \
		*) echo "restore-account-android: APP_FLAVOR must be six or family" >&2; exit 1 ;; \
	esac; \
	adb $${ANDROID_UDID:+-s "$$ANDROID_UDID"} shell am start -n "$$PKG/ui.MainActivity" --es restore_account_id "$$ACCOUNT_ID"


# CI: build android family app from scratch
ci-build-android-family:
	$(MAKE) version
	$(MAKE) build-android-family

# CI: build android six app from scratch
ci-build-android-six:
	$(MAKE) version
	$(MAKE) build-android-six

# CI: build ios family app from scratch
ci-build-ios-family:
	$(MAKE) version
	$(MAKE) build-ios-family

# CI: build ios six app from scratch
ci-build-ios-six:
	$(MAKE) version
	$(MAKE) build-ios-six

# Put Adapty fallback paywalls in the right places. uses DIR
# Both Adapty apps export the same file names: download one app's fallbacks, run its target, then the other.
adapty-paywalls:
	cp $(ADAPTY_DIR)/android_$(ADAPTY_VER)_fallback.json common/assets/fallbacks/android.json
	cp $(ADAPTY_DIR)/ios_$(ADAPTY_VER)_fallback.json common/assets/fallbacks/ios.json
	cp $(ADAPTY_DIR)/android_$(ADAPTY_VER)_fallback.json android/app/src/main/assets/fallbacks/android.json

adapty-paywalls-family:
	cp $(ADAPTY_DIR)/android_$(ADAPTY_VER)_fallback.json common/assets/fallbacks/family_android.json
	cp $(ADAPTY_DIR)/ios_$(ADAPTY_VER)_fallback.json common/assets/fallbacks/family_ios.json
