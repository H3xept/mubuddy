# Security policy

HIDPhone drives a real iPhone. A flaw in it can type text, open apps or press buttons on a person's phone.
Please report such a flaw in private, so that a fix can ship before the details are public.

## Report a vulnerability

1. Open the [Security tab](https://github.com/H3xept/mubuddy/security) of the repository and choose **Report a vulnerability**.
2. If that form is not available, send an email to [leo@li.finance](mailto:leo@li.finance) with `HIDPhone security` in the subject.

Include the component, the steps that reproduce the flaw, and what an attacker gains.
Expect a first answer within 7 days.

## In scope

| Component | Examples |
| --- | --- |
| Board firmware (`firmware/`) | A command that bypasses the pairing window, a crash from a malformed command line, a gesture that leaves a button pressed. |
| Bluetooth link (`ios/Packages/BoardKit`, `docs/protocol.md` section 1) | A device that is not the paired board can send commands to the phone. |
| Frame API (`ios/Packages/FrameKit`, `docs/protocol.md` section 2) | A request without the access token gets a frame, or the token leaks. |
| Agent loop (`ios/Packages/AgentKit`) | An action after Stop, an API key in a log, a run record or an error text. |

## Out of scope

- Attacks that need the iPhone already unlocked in the attacker's hands.
- The behaviour of a model endpoint that you configure. The agent acts on what the model answers: watch the first runs.

## Supported versions

Only the `main` branch receives fixes.
