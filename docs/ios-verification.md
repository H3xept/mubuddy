# iOS verification — 10 December 2026

The implementation and release commands are prepared. Native iOS build, installation, microphone/background
recording, and TestFlight distribution have **not** been verified.

## Current Apple blockers

- Xcode 27.2, build 27B52, is installed at `/Applications/Xcode.app`; the existing download completed. No duplicate
  download was started.
- Xcode's tools return exit 69: “You have not agreed to the Xcode license agreements.” The owner must finish Xcode's
  first launch, including the license and initial platform components. `make ios-test`, `make ios-sim-build`,
  `make ios-build`, and `make ios-compile` were each attempted after installation and all stopped at this gate.
- Simulator runtime and connected-device availability cannot yet be established through Apple's tools because of
  that gate. No simulator or phone app launch, recording, playback, or app relaunch has been claimed as verified.
- The intended paid Apple Developer team is not yet identified. The source default `A25CNQ56VR` is documented as a
  Personal Team. `security find-identity -v -p codesigning` reports zero identities visible to this session, and no
  provisioning profiles are visible in the standard user folders. This does not establish whether an Apple Account
  elsewhere has a membership or certificates; the selected account/team needs to be made available in Xcode.
- Native computer control now inventories apps, but Xcode, Finder, and System Settings window interactions fail
  with `cgWindowNotFound` on repeated attempts. The console session is confirmed locked, and noninteractive sudo
  requires a password. The owner is away. No license acceptance, account sign-in, simulator launch, or phone
  installation was completed through local UI.

To continue without local desktop access, draft PR https://github.com/H3xept/hiv_bot/pull/20 adds a GitHub-hosted
macOS validation workflow. It collects native build logs and simulator launch/relaunch screenshots. The first
workflow is https://github.com/H3xept/hiv_bot/actions/workflows/ios.yml; its results still need inspection. No Apple release
credentials were present in repository or environment secrets, so signing and TestFlight remain separate blockers.

## Checks completed

These package runs used the already installed Command Line Tools, with its Swift Testing macro plugin supplied
explicitly. They supplement the repository's required full-Xcode checks; they do not replace them.

| Check | Result |
| --- | --- |
| `make test` | All eight host test executables pass, with address/undefined-behavior sanitizers. |
| NotesKit | 16 tests pass, including 8 new archive/restore/deletion tests. Latest log: `build/setup/notes-portability-tests.log`. |
| BoardKit | 53 tests pass. |
| Simulator rig | 19 tests pass. |
| FrameKit | 96 tests run; `anObserverHearsAPostedSignal` fails. Darwin notification registration in this session returns status 8. |
| AgentKit | 248 tests run, with four issues: one run-archive/file-coordination error (`NSOSStatus -10813`), one Vision warm-up failure, and two real-frame Vision cases. |
| `tools/verify_notes_audio.py` | Pass: Python's ZIP reader validates a production backup; independent writer/reader processes export and restore it with audio, transcript, markers, and clip metadata intact. Original AAC bytes are unchanged; restored original and 0.75-second clip decode to non-silent PCM. Log: `build/setup/notes-portability-probe.log`. |
| New Notes screens, including Your data | Type-check with warnings treated as errors against the installed iOS 18 Mac Catalyst compatibility SDK. This is not a native iOS build or a visual check. Log: `build/setup/notes-data-ui-catalyst.log`. |
| Webhook smoke check | Success response works; a 307 redirect does not receive a second request or forward the selected note. |
| Project generation | Shared Debug/Release scheme generated; explicit team overlay tested and default restored. Exactly the existing three bundle IDs are preserved. |
| Release commands | Python syntax, input validation, and archive/export/upload dry-run plans checked. No archive has been signed or uploaded. |
| Icon and property lists | Icon is 1024×1024 and opaque; generated property lists and privacy manifests validate. |
| `git diff --check` | Pass. |

The required full-Xcode `make ios-test`, `make ios-sim-build`, `make ios-build`, and unsigned `make ios-compile`
were retried after the portability work. All four still fail at Apple's license gate, before compiling iOS code.
Logs are `build/setup/current-ios-*.log`. No full-suite pass, signed build, installation, or TestFlight upload is claimed.

## Data access implementation

Notes now offers complete active-library and selected-note ZIP export, structured JSON sharing, restoration that
keeps existing notes, and recoverable/permanent deletion. Raw M4A files, original date precision, transcript segments,
markers, and clip relationships round-trip without a model or our backend. Imported conflicts get new IDs and
their imported source links are remapped together. Checksums, paths, duplicate entries, sizes, and metadata are
checked before staged notes are published. `docs/notes.md` documents the format, bounds, exclusions and UI paths.

## Audio export correction

The prior export path re-encoded every selection using the Apple M4A preset. This session's AAC encoder returns
AVFoundation error `-11800`, underlying `fmt?`. Exporting an actual AAC recording with passthrough succeeds with
the requested duration, so compatible clips now preserve their encoded audio. Results are validated and published
through a temporary file without overwriting either the source or an existing destination.

The real codec fixture now matches the recorder: mono AAC/M4A at 44.1 kHz. Storage and export tests read real files,
check timing and content, and protect existing destinations. This session's native AAC **decoder** also returns
`fmt?` (`1718449215`); on macOS the test reports that error and uses installed FFmpeg to independently decode the
actual bitstream. No test is skipped. This proves valid, non-silent saved/exported audio, not native iPhone playback.

## Remaining native verification

After first launch is complete, rerun the required `make ios-test`, simulator build, signed device build, and phone
check from AGENTS.md. Verify the visible recording state/waveform/timer, pause/resume/stop, minimizing and reopening
the recorder, locked/background capture, an interruption, marked moments and written-note checkpoints, on-device
transcription, actual app termination/relaunch, playable/exportable clips, and manual outbound connections.
Verify Files backup/restore, populated-library conflicts, structured sharing, Recently Deleted, and permanent-delete
confirmation too. The new screens have no simulator/device visual or interaction evidence yet.

Use `docs/ios-release.md` for explicit team selection, provisioning, archive/export/upload, and App Store Connect
processing. The owner must identify a paid team with access to all three existing IDs before distribution proceeds.
