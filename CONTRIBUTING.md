# Contributing to HIDPhone

Thank you for your interest in HIDPhone.
Bug reports, bench results from other phones, and pull requests are welcome.

## Before you start

- Open an issue before a large change, so that we can agree on the approach first.
- Read [`AGENTS.md`](AGENTS.md). It lists the contracts, the verify loop and the safety rules. The rules apply to people and to coding agents alike.
- The board drives a real iPhone. Test a change that sends commands on a phone that you own, and watch it while it runs.

## Set up

You need a Mac. The firmware host tests also run on Linux.

| Part | Tools |
| --- | --- |
| Firmware | [nRF Connect SDK](https://www.nordicsemi.com/Products/Development-software/nRF-Connect-SDK) v3.4.3: `nrfutil sdk-manager install v3.4.3` |
| iOS app | Xcode with the iOS 18 SDK, [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen` |
| Python tools and CAD | [uv](https://docs.astral.sh/uv/); Blender for the renders |

`make help` lists every target.

### Sign the app with your own team

`ios/project.yml` holds the maintainer's team and bundle IDs. To install the app on your own phone:

1. Set `DEVELOPMENT_TEAM` in `ios/project.yml` to your team ID.
2. In the same file, replace `com.leonardocascianelli` with your own prefix in the three bundle IDs and the two keychain access groups.
3. Run `make ios-provision IOS_DEVICE=<UDID>` once. `xcrun devicectl list devices` prints the UDID.

Do not commit these changes in a pull request.

## Verify a change

Run the checks from the fastest to the slowest. [`AGENTS.md`](AGENTS.md) gives the full verify loop.

| Change | Checks |
| --- | --- |
| Firmware | `make test`, `make format`, then `make build build-rel`. A warning is an error. |
| iOS app or Swift package | `make ios-test`, then `make ios-sim-build` and `make ios-build` (or `make ios-compile` without signing). |
| Agent loop, prompt or control method | The checks above, then `make sim-run` on a booted simulator. [`docs/simulator.md`](docs/simulator.md) explains the rig. |
| CAD | `uv run cad/shell.py`. It exits with status 1 when a check fails. |

CI runs the firmware host tests, the format check and both firmware builds on every pull request.

## Contracts

Some files must change together. A pull request that changes one of them without the others will not be merged.

| Change | Files |
| --- | --- |
| A board command, an argument range or a reply text | `docs/protocol.md` section 1, `firmware/src/cmd.c`, `firmware/tests/host/test_cmd.c`, and `firmware/VERSION` |
| A frame API route, field or status code | `docs/protocol.md` section 2, `ios/Packages/FrameKit` and its tests |
| An agent action or a field range | `docs/protocol.md` section 3, `ActionParser`, `ActionPlanner`, `PromptText.swift` and their tests |

## Pull requests

- Keep one topic in each pull request.
- Write the commit subject as a sentence that says what the change does, such as `Retry a lost reply once before the deadline`.
- Fill in the checklist of the pull request template. Name each check that you did not run.
- A change to the HID report map or to the HID service options needs a new pairing. State the re-pair step in the description.

## Code of conduct

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md). By taking part, you agree to follow it.
