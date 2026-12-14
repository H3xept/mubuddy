## What this changes

<!-- What the change does and why. Link the issue: "Closes #123". -->

## Checks

<!-- Tick each check that you ran. For each one that you did not run, say why. AGENTS.md gives the verify loop. -->

- [ ] `make test` (firmware host tests)
- [ ] `make format-check`, `make build build-rel` (firmware)
- [ ] `make ios-test` (Swift packages and the simulator rig)
- [ ] `make ios-sim-build` and `make ios-build` or `make ios-compile` (iOS app)
- [ ] `make sim-run` with a goal that the change affects (agent loop, prompt, control method)
- [ ] `uv run cad/shell.py` (TESSERA card)
- [ ] A run on a real iPhone

## Contracts

- [ ] This change touches no contract in `docs/protocol.md`, or it updates the document, the code and the tests together.
- [ ] This change needs no new pairing, or the description states the re-pair step.
