# Installing

## Docker image

Blokada Android apps can be built with docker using image blokadaorg/docker-apps-build-box.
As of now, iOS apps need to be built manually.

## Requirements (for manual building)
For minimum versions needed see the Dockerfile.

- python3
- flutter
- android SDK
- java17
- fastlane

- Xcode
- ruby
- bundler
- swiftlint
- go

Rough installation instructions for macos:

```
$ brew install python3
$ (android SDK can be installed with Android Studio)
$ brew install --cask temurin@17
$ brew install fastlane
$ export ANDROID_HOME=<sdk-path>

$ (install Xcode from AppStore)
$ sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
$ sudo xcodebuild -runFirstLaunch
$ brew install ruby
$ export PATH="/opt/homebrew/opt/ruby/bin:$PATH"
$ export PATH="$HOME/.gem/ruby/3.4.0/bin:$PATH"
$ gem install bundler   # for fastlane
$ brew install swiftlint go@1.22
$ export PATH="/opt/homebrew/opt/go@1.22/bin:$PATH"

$ brew tap leoafarias/fvm
$ brew install fvm
$ cd common/
$ fvm install && fvm use
$ fvm flutter config --jdk-dir <java-path>
$ fvm flutter doctor
$ make analyze   # static analysis for the Flutter module
$ make test      # flutter tests for the Flutter module

$ make regen-ios
```

Also don't forget the following:
```
$ git submodule update --init

// for iOS signing (from ios dir):
fastlane match development
...
```

iOS native dependencies use Swift Package Manager, resolved by Xcode (Firebase,
Factory, CodeScanner). The Flutter module is consumed as a local Swift package:
`make -C common build-ios` produces `common/build/ios-spm/FlutterNativeIntegration`,
which the host project depends on. Each app scheme runs
`flutter_integration.sh prebuild` as a pre-action to select Debug/Release
artifacts. If iOS deps look stale, rebuild with:
```
$ make -C common build-ios
```

To debug the embedded Flutter engine (`flutter attach`, breakpoints) set the
scheme's LLDB Init File to
`$(FLUTTER_SWIFT_PACKAGE_OUTPUT)/Scripts/flutter_lldbinit`, per
https://docs.flutter.dev/add-to-app/ios/project-setup.

Now see fastlane/README.md for more details on how to build the apps.

## Notes for the Flutter module
- The Flutter module lives at `blokada/common`.
- Pigeon Dart outputs are generated under `lib/src/platform/**/channel.pg.dart`; the old `lib/platform/**` path is removed.
- Use the Make targets above (`make analyze`, `make test`, `make build-*`) instead of calling Flutter commands directly.

## Mocked Android debug build (emulator checks)

`ACCOUNT_ID=<active test account> make build-android-six-debug-mocked` (or
`build-android-family-debug-mocked`) builds the debug AAR with the `MOCKED`, `FLAVOR`
and `ACCOUNT_ID` dart-defines, then the APK. Without `ACCOUNT_ID` it falls back to
`SIX_DEV_ACCOUNT_ID` / `FAMILY_DEV_ACCOUNT_ID` in a gitignored repo-root `.env.local`.
The app seeds that account and skips onboarding and the paywall; see `ios/SIMULATOR.md`
for the shared mocked-path behavior. Set `ANDROID_HOME` if gradle cannot find the SDK.
Run `make build-android-six-debug` afterwards to restore a normal debug AAR.

Debug AARs build arm, arm64 and x64 by default. Set `AAR_PLATFORMS` on the command
line or in `.env.local` to build only the target device's ABI: `android-arm64` for
phones and Apple Silicon emulators, `android-x64` for an emulator on an Intel machine.

## Restoring a test account in a debug build

On a fresh debug install (mocked or not), `make restore-account-android ACCOUNT_ID=<id>`
opens the app and restores that account, the same as Settings > Restore Account ID.
`APP_FLAVOR=family` targets the Family app and `ANDROID_UDID` picks a device. On the
iOS simulator, `ACCOUNT_ID=<id> make -C ios restore-account-sim` relaunches the app
installed by `run-*-mocked` with the account restored. Release builds ignore both.

## Mac Support ("Designed for iPad")

If you get provisioning profile errors when selecting Mac as target:

1. **Register Mac device** (requires OTP – must be run manually):
   ```bash
   cd ios
   fastlane run register_device name:"Mac Name" udid:"$(system_profiler SPHardwareDataType | grep 'Provisioning UDID' | awk '{print $3}')" team_id:"HQH5AFGB68"
   ```
2. **Regenerate profiles**: `make fastlane-match`
