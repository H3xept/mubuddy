# Build and TestFlight

The XcodeGen source is `ios/project.yml`. It generates the shared HIDPhone scheme with Debug runs and Release
archives. The project keeps exactly these bundle IDs:

- `com.leonardocascianelli.hidphone`
- `com.leonardocascianelli.hidphone.broadcast`
- `com.leonardocascianelli.hidphone.activity`

The repository's default team, `A25CNQ56VR`, is documented as a Personal Team. Distribution commands require an
explicit `IOS_TEAM`; they never assume this default is an appropriate TestFlight owner. The selected Apple Developer
Program team must own or have transferred access to all three IDs, and its Apple Account needs App Store Connect
access. A new unrelated team cannot simply reuse another team's registered identifiers.

## Xcode and local checks

Use the existing `/Applications/Xcode.app` installation. Finish its first launch in Xcode, including accepting the
license and installing the iOS platform/runtime. No second Xcode download is needed. The Makefile sets
`DEVELOPER_DIR` per command, so the system-wide developer directory does not have to change.

```sh
make ios-doctor
make ios-test
make ios-sim-build
make ios-build
```

`ios-doctor` prints Apple's actual Xcode, runtime, device, and signing-identity results. If signing is unavailable,
`make ios-compile` verifies the device code without producing an installable signed app. A code-signing prompt that
waits for more than 60 seconds needs the owner's response (AGENTS.md rule 11).

List available devices with:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl list devices available
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl list devices
```

Boot a listed simulator, then run `make ios-sim-install IOS_SIM=<UDID>`. For a connected, trusted, unlocked iPhone with
Developer Mode enabled, use `make ios-install IOS_DEVICE=<UDID>`. The Makefile's device UDID is a historical default;
confirm the actual attached device before installing. Create or renew automatic profiles in the Xcode app after
capability changes (`make ios-provision`, where GUI automation is available), and choose the intended team for all
three targets. This does not authorize an agent run against the phone or board gestures.

For a team other than the repository default, pass `IOS_TEAM=<TEAM_ID>` to `ios-provision`, `ios-build`, and
`ios-install` too. Project generation applies a temporary team-only overlay to `project.yml`, preserving all targets
and bundle IDs. The shared source keeps its default; regeneration does not silently discard an explicitly selected
team for those commands.

### Validation while the local Mac is unavailable

Pull requests that change the iOS sources or release tools run `.github/workflows/ios.yml` on a GitHub-hosted Mac.
The workflow runs the Swift package suite, independently verifies a real audio/ZIP backup, builds the simulator
app, compiles the device app without signing, and launches/reopens the simulator app with synthetic local data.
It retains build logs, launch screenshots, and the simulator app in the `ios-verification` artifact for seven days.
The final check fails if any required step fails; individual step failures do not prevent collecting other build evidence.

This route does not require unlocking the local Mac or accepting its local Xcode setup. It does not sign or upload
a TestFlight build. Simulator screenshots need visual inspection; synthetic data and relaunch checks do not verify
physical microphone capture, background recording, native playback, or the Files/share-sheet interactions.

The initial implementation is in draft PR https://github.com/H3xept/hiv_bot/pull/20. Check the latest iOS run and
artifact for that PR before claiming native validation. Apple signing still requires the intended paid team and
its authorized account/certificates; no repository or environment release secrets were present when this route was set up.

## Archive and distribute

Sign into the intended Apple Account in Xcode → Settings → Accounts, or use an App Store Connect API key already
authorized for that team. Select an unused build number, then:

```sh
make ios-archive IOS_TEAM=<TEAM_ID> IOS_BUILD_NUMBER=<NEW_BUILD>
make ios-export IOS_TEAM=<TEAM_ID>
make ios-upload IOS_TEAM=<TEAM_ID>
```

The default archive is `build/archives/HIDPhone.xcarchive`. An existing archive is preserved; choose a new
`IOS_ARCHIVE_PATH` for the next build. Export writes the IPA under `build/testflight/export`. Upload is a separate,
explicit command. The script verifies all three archived bundle IDs, their signing team, and the code signatures
before export or upload. `python3 tools/ios_release.py <action> --team <TEAM_ID> --dry-run` previews the operation.

API-key authentication is optional: set `ASC_KEY_PATH` to the existing `.p8` file outside this repository,
`ASC_KEY_ID`, and `ASC_ISSUER_ID`. The key's contents are never written into the project, export options, or logs.
With those variables unset, Apple's tools use the Apple Account configured in Xcode.

In App Store Connect, the app record must use the existing main bundle ID. After an upload, wait for processing,
complete any export-compliance questions using the owner's actual answers, and attach the processed build to a
TestFlight group. Internal testing requires App Store Connect users; external testing can require beta review.
An upload command completing is not evidence that Apple has processed the build or made it available to testers.

The app includes a 1024 px opaque waveform icon and required-reason manifests for its preferences and app-container
file timestamps. App Store privacy answers still need to reflect the app's actual features, including optional
automation-model requests and destinations chosen by users; these manifests do not claim cloud features are absent
from the entire automation app.

## Recorder verification

Follow `docs/notes.md` on the simulator and a phone. Verify saved audio and transcripts after terminating and
relaunching the app; verify a saved clip's duration, non-silent playback, and exported file; verify pause/resume,
minimizing and reopening the recorder, background/locked-phone capture, and interruption recovery. Microphone and
background recording need phone evidence. Storage and codec tests alone do not prove them.

NotesKit uses a generated AAC fixture in the recorder's format. Clip export preserves compatible AAC rather than
re-encoding every clip, validates the result, and publishes it atomically. On macOS, if the host's native AAC decoder
returns `fmt?`, the test independently decodes the actual file with installed FFmpeg and reports that fallback. It
does not skip audio decoding. This fallback adds no FFmpeg dependency to the iOS app, and does not verify native
iPhone playback.

`python3 tools/verify_notes_audio.py` additionally runs the production note store in independent writer and reader
processes, checks the persisted audio/transcript/markers, exports a real clip, and uses FFmpeg/ffprobe to verify both
files' codec, duration, and non-silent decoding. This is a host persistence check, not an iOS app relaunch test.
