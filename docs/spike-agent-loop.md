# Agent loop spike: results and verdict

The spike is section 8 of `docs/agent-loop-proposal.html`. It decides which component turns a sentence such as
"the Wi-Fi row" into a tap point on a screenshot. The runs took place on 8 and 9 December 2026. The owner stopped the
evaluation on 9 December, before the open grounders, our own frames and the phone measurements ran. This document
gives what ran, the verdict, and what the verdict does not rest on.

The candidates, with the names that the proposal uses:

| Name | How it finds the tap point |
| --- | --- |
| E2 | Vision reads the text lines off the screenshot on the device. Jev, the question-answering model of TypeSafe, gets the lines without the image and picks one. A grounder, a model that points at a place in an image, handles the targets without text. |
| E3 | A grounder that we host handles every target. Jev is not used for taps. |
| E4 | Jev gets the screenshot and answers a Box question: it returns the box of the target. Images and Box are a preview of the TypeSafe API. |
| E5 | One large hosted model does every step. It stays the planner in every option. |

## Summary

- **E4 is the strongest candidate that ran.** Jev with the screenshot put the tap point inside the target for 225 of
  238 targets (94.5 %) of the public iPhone set, in 0.37 s per request. On the portrait iPhone screenshots alone it
  hit 175 of 182 (96.2 %).
- **E2 fails its pass mark on this set.** Jev over the text lines is right for 95.7 % of the text targets, but its two
  scores cannot say which answers are right often enough: a rule that is 97 % right trusts 29 % of the targets, and
  the mark asks for 50 %.
- **Text first, Box second gains nothing.** Every threshold that sends some targets to the text path hits as often as
  Box alone or less often. The text path saves 0.10 s per request that it answers.
- **No hosted general model beat it.** The best two, Qwen3-VL 235B and Qwen4 35B, hit 95 %, the same as Jev within
  the error of the set. Each needs 2.3 to 2.6 s per request, against 0.37 s.
- **Verdict: start with E4.** Section "Verdict" gives the conditions and what the verdict does not rest on.

## Data

The set is `ssv2-ios`: the iOS part of ScreenSpot-v2, a public benchmark of screenshots with one instruction and one
box per target. It has 238 targets on 110 screenshots: 138 text targets and 100 icon targets. 82 screenshots are
portrait iPhone screenshots (182 targets); the other 28 are landscape iPad screenshots.

An answer counts as a hit when its tap point lies inside the box of the target. Each share below has its count and
its 95 % interval in brackets.

Three limits of this set:

- Its instructions describe a goal ("view more information"), and some are vague. Our loop will send a sentence that
  the planner wrote for one element.
- It is public, so a model can have seen it in training. No source says whether Jev did.
- It has no dark mode, keyboard, sheet or alert cases chosen by us. The proposal asks for 150 of our own frames for
  that reason.

## Measurement 3: pointing

| Runner | All | Text | Icon | Median s | 90th percentile s |
| --- | --- | --- | --- | --- | --- |
| Jev Box, long side 1568 px, JPEG quality 90 | 94.5 % (225/238; 91–97) | 98.6 % (136/138; 95–100) | 89.0 % (89/100; 81–94) | 0.37 | 0.50 |
| Jev Box, 1024 px, quality 60 | 94.5 % (225/238; 91–97) | 98.6 % (136/138; 95–100) | 89.0 % (89/100; 81–94) | 0.36 | 0.97 |
| Jev Box, 768 px, quality 60 | 91.6 % (218/238; 87–94) | 97.1 % (134/138; 93–99) | 84.0 % (84/100; 76–90) | 0.31 | 0.49 |
| Jev over the text lines (Vision "accurate") | 61.3 % (146/238; 55–67) | 95.7 % (132/138; 91–98) | 14.0 % (14/100; 9–22) | 0.27 | 0.33 |
| Jev over the text lines (Vision "fast") | 56.7 % (135/238; 50–63) | 92.8 % (128/138; 87–96) | 7.0 % (7/100; 3–14) | 0.27 | 0.32 |

The same runners on the 82 portrait iPhone screenshots:

| Runner | All | Text | Icon |
| --- | --- | --- | --- |
| Jev Box, 1568 px, quality 90 | 96.2 % (175/182; 92–98) | 98.3 % (113/115; 94–100) | 92.5 % (62/67; 84–97) |
| Jev Box, 1024 px, quality 60 | 96.2 % (175/182; 92–98) | 98.3 % (113/115; 94–100) | 92.5 % (62/67; 84–97) |
| Jev Box, 768 px, quality 60 | 95.6 % (174/182; 92–98) | 98.3 % (113/115; 94–100) | 91.0 % (61/67; 82–96) |
| Jev over the text lines (Vision "accurate") | 65.9 % (120/182; 59–72) | 94.8 % (109/115; 89–98) | 16.4 % (11/67; 9–27) |

Against the pass mark of 95 % on text and 90 % on icons:

- Jev Box passes on text.
- Jev Box is undecided on icons. It scores 89.0 % on all screenshots and 92.5 % on the portrait ones, and both
  intervals hold the mark. 100 icon targets cannot settle a difference of one point.
- The image can shrink to 1024 px at quality 60 with the same hits. The median upload falls from 111 kB to 33 kB, and
  the request costs 1624 input tokens. At 768 px the hits fall by 7 of 238.

The 13 misses of Jev Box at 1568 px: 11 icon targets and 2 text targets. 5 misses lie more than 10 % of the long side
from the box, so Jev chose another element. 3 lie within 0.3 %, so the box was right and its centre fell just outside.
Several of the far misses have instructions that fit more than one element ("view more information", "view the menu").

### Which Box answers can the loop trust?

A Box answer has a `confidence`. The request also asks a Noul question, a question with a probability from 0 to 1 as
its answer: "is the element visible in the screenshot?" The answer is called `visible`.

| Trust the answer when `confidence` ≥ | Trusted | Right among the trusted |
| --- | --- | --- |
| 0.0 | 100.0 % (238/238) | 94.5 % (225/238; 91–97) |
| 0.5 | 91.2 % (217/238; 87–94) | 96.8 % (210/217; 93–98) |
| 0.6 | 84.9 % (202/238; 80–89) | 97.5 % (197/202; 94–99) |
| 0.8 | 48.3 % (115/238; 42–55) | 97.4 % (112/115; 93–99) |
| 0.9 | 17.6 % (42/238; 13–23) | 100.0 % (42/42; 92–100) |

`confidence` ranks a right answer above a wrong one in 77 % of the pairs, and `visible` in 88 %. Both thresholds were
chosen on the answers that they are scored on, so a new set will score lower.

### Does Jev say when the target is not on the screen?

A Box question always returns a box. To test the refusal, each screenshot got the instruction of another screenshot,
from another app when the set names the app. Some borrowed instructions fit the screenshot by chance ("go back"), so
the true refusal rate is higher than the table shows by an unknown amount.

| Accept when `visible` ≥ | Present targets accepted | Absent targets refused |
| --- | --- | --- |
| 0.5 | 97.9 % (233/238; 95–99) | 88.2 % (210/238; 84–92) |
| 0.7 | 95.0 % (226/238; 91–97) | 94.1 % (224/238; 90–96) |
| 0.8 | 91.2 % (217/238; 87–94) | 95.8 % (228/238; 92–98) |
| 0.9 | 83.2 % (198/238; 78–87) | 97.5 % (232/238; 95–99) |

At 0.7 the loop would tap a wrong place for about 6 of 100 absent targets and would stop needlessly for 5 of 100
present ones. That is too many wrong taps for the loop to rely on `visible` alone. The planner's check after each tap
has to catch them.

## Measurements 1 and 2: Jev over the text lines

Vision in "accurate" mode returned a median of 21 lines per screenshot. A line "holds" a target when the centre of the
line lies inside the box of the target.

- The lines hold 137 of the 138 text targets and 23 of the 100 icon targets.
- When a line holds the target, Jev picks it for 146 of 160 (91.2 %; 86–95).
- The order of the options has no visible effect: 143 and 148 hits of 238 with two shuffled orders, 146 in reading order.

Jev returns the `confidence` of its choice. A Noul question in the same request asks whether the target is one of the
lines at all; its answer is called `listed`.

| Trust the answer when both ≥ | Trusted | Right among the trusted |
| --- | --- | --- |
| 0.5 | 67.6 % (161/238; 61–73) | 85.1 % (137/161; 79–90) |
| 0.8 | 47.9 % (114/238; 42–54) | 93.0 % (106/114; 87–96) |
| 0.9 | 39.5 % (94/238; 33–46) | 95.7 % (90/94; 90–98) |
| 0.95 | 23.5 % (56/238; 19–29) | 98.2 % (55/56; 91–100) |

Mark 1 asks for 97 % right among the trusted answers, with half of the targets trusted. The widest rule on the grid
that reaches 97 % is `listed` ≥ 0.95 alone. It trusts 70 of 238 (29.4 %). **Mark 1 fails on coverage, and mark 2 fails
with it.** Even a perfect rule could trust at most 61 %, because Jev is right for 146 of 238.

The cause is the score and not the text: Jev often gives a right answer a `listed` of 0.6 to 0.9, and the wrong
answers reach the same values. With the instruction of another screenshot, `listed` ≥ 0.8 still accepted 7 of 238.

### Text first, Box for the rest

The stored answers give the result of a loop that takes the text answer when both scores reach t, and the Box answer
otherwise.

| t | Answered from text | Hit, all | Hit, icon |
| --- | --- | --- | --- |
| 0.8 | 47.9 % (114/238) | 91.6 % (218/238; 87–94) | 82.0 % (82/100; 73–88) |
| 0.9 | 39.5 % (94/238) | 92.9 % (221/238; 89–95) | 85.0 % (85/100; 77–91) |
| 0.95 | 23.5 % (56/238) | 94.1 % (224/238; 90–96) | 88.0 % (88/100; 80–93) |
| Box only | 0 | 94.5 % (225/238; 91–97) | 89.0 % (89/100; 81–94) |

The text path loses hits on icon targets. At t = 0.8 it trusted 8 wrong answers, all for icon targets, and Box was
right for 7 of them. In each, the target is a switch or a button and Jev chose the label beside it: "turn on data
roaming" gave the line "Data Roaming", with `listed` 0.91. The text path saves 0.10 s on each request that it
answers, and a request that falls through to Box pays for both unless the loop sends both at once.

## Measurement 4: time per request

All times are from the Mac, which reached the internet through the iPhone's hotspot. One connection per worker stayed
open. **No request ran from the phone**, so mark 4 is not answered.

| Request | Median s | 90th percentile s |
| --- | --- | --- |
| Jev over the text lines | 0.27 | 0.33 |
| Jev Box, 1568 px | 0.37 | 0.50 |
| Jev Box, 1024 px, quality 60 | 0.36 | 0.97 |
| Jev Box, 768 px, quality 60 | 0.31 | 0.49 |

The marks are a median of 0.4 s for Jev over text and 0.5 s for a grounder. Both Jev requests are under their mark
from the Mac. The 90th percentile of the 1024 px run is 0.97 s, and 3 requests of that run failed on the network
before a second run answered them. The hotspot was the only link, so it is the likely cause; that is an inference.

## Measurement 5: screen text

On the Mac, Vision took a median of 105 ms per screenshot in "accurate" mode (90th percentile 139 ms) and 40 ms in
"fast" mode. "Fast" mode lost 3 text targets and 9 icon targets that "accurate" mode held.

Mark 5 asks for the time on the phone and for a run while another app is in front. Neither ran: both need the phone.

## Hosted general models

These models are candidates for the planner. The question here is whether one of them can also point, so that the
loop needs no second model. Each got the screenshot and the instruction through OpenRouter and answered with one
point. The shares count the targets that got an answer.

| Model | Answered | All | Text | Icon | Median s | 90th percentile s |
| --- | --- | --- | --- | --- | --- | --- |
| Jev Box, 1024 px (for comparison) | 238 | 94.5 % (225/238) | 98.6 % (136/138) | 89.0 % (89/100) | 0.36 | 0.97 |
| Qwen3-VL 235B | 238 | 95.0 % (226/238) | 98.6 % (136/138) | 90.0 % (90/100) | 2.62 | 5.84 |
| Qwen4 35B | 234 | 94.9 % (222/234) | 97.1 % (132/136) | 91.8 % (90/98) | 2.29 | 3.86 |
| GLM 5.4 | 233 | 93.1 % (217/233) | 98.5 % (132/134) | 85.9 % (85/99) | 2.37 | 4.58 |
| Qwen2.5-VL 72B | 238 | 92.0 % (219/238) | 99.3 % (137/138) | 82.0 % (82/100) | 1.73 | 2.78 |
| Kimi K3.1 Pro | 238 | 85.7 % (204/238) | 85.5 % (118/138) | 86.0 % (86/100) | 2.66 | 4.95 |

- The runs of Qwen4 35B and GLM 5.4 stopped 4 and 5 targets before the end, when the owner stopped the evaluation.
- No vendor document gives the coordinate format of Qwen4, GLM 5.4 and Kimi K3.1 Pro. A trial on 20 targets chose it,
  and those 20 are all on landscape iPad screenshots. A wrong format on portrait screenshots would lower a score, so
  the score of Kimi K3.1 Pro can be too low. Nobody checked.
- Grok 4.7 hit 59 of 113 before the stop. Its coordinate format is unsolved, so the number says nothing about the
  model. Its answers are in `data/ssv2-ios/stopped/`.
- Gemini, Claude and GPT did not run. The Mac's only link was the iPhone's hotspot, whose internet exit is in Hong
  Kong, and OpenRouter answers 403 "This model is not available in your region" for them.
- Qwen4 Max, Qwen3.8 Flash and MiniMax M4 did not run. A guardrail of the owner's OpenRouter account excludes their
  only provider.

The times are from the Mac through the hotspot, as for Jev. A general model needs 6 to 7 times as long as Jev for
the same hits.

## Verdict

**Start the loop with E4: Jev with the screenshot finds the tap point.** A large hosted model stays the planner (E5).

The rule of the proposal: E2 when marks 1, 2 and 5 pass. E3 when they fail and mark 3 passes for an open grounder.
E4 when no open grounder passes and Jev Box does.

| Mark | Result on `ssv2-ios` |
| --- | --- |
| 1 and 2, Jev over text | Fail: 29 % trusted at 97 % right, against 50 %. |
| 3, Jev Box | Text passes with 98.6 %. Icons reach 89.0 % against 90 %; the interval of 81 to 94 holds the mark. |
| 3, open grounders | Not run. |
| 3, hosted general models | The best reach the hits of Jev Box at 6 to 7 times the time. |
| 4, time from the phone | Not run. From the Mac both Jev requests are under their mark. |
| 5, screen text on the phone | Not run. |
| 6, parsers | Not run. |
| 7, ten tasks end to end | Not run. |

The reasons for E4:

- **E2 is out.** Jev over the text lines cannot say which of its answers are right, and it taps the label beside a
  switch. The loop needs no text recognition for taps, so mark 5 no longer decides anything for them.
- **E4 costs the least to build.** It is one HTTPS request from the app, with no machine to host. E3 needs a GPU
  machine that the phone can reach.
- **E4 is as good as the best model that ran**, in a seventh of the time.

The rule asked for one more comparison: E3 wins when an open grounder passes mark 3. No open grounder ran, so this
verdict skips that step. The authors of MAI-UI-8B publish 95.2 % on ScreenSpot-v2, and the authors of GUI-Owl-1.5-8B
publish 97.4 % on text and 90.5 % on icons for its mobile part. Those values are in the range of Jev Box, so a
grounder would have to win on time, on cost or on privacy, and not on hits.

How the loop uses E4, from the measurements above:

1. Send the screenshot with a long side of 1024 px at JPEG quality 60: the same hits as full size, with a third of
   the upload.
2. Ask the Box question and the Noul question `visible` in one request.
3. Tap only when `visible` is 0.7 or more. Below that, give the step back to the planner.
4. Check the screen after every tap. About 5 of 100 taps land on a wrong element, and `visible` lets through about
   6 of 100 targets that are not on the screen.

What the verdict does not rest on:

- **Our own frames.** Every number is from one public set, which a model can have seen in training. The first runs
  on the phone are the real test: log each Box answer with its screenshot, so that the log becomes our set.
- **Time from the phone.** Mark 4 did not run. The Mac measured 0.36 s through the phone's mobile link.
- **The preview status.** TypeSafe states that the request format, the answers and the limits of images and Box can
  change between releases. Keep the tap-point step behind one function, so that a grounder can replace it. Qwen4
  35B is the first candidate for that: it hit 94.9 %. Its name follows the pattern of Qwen's open-weight models;
  that is an inference, and nobody checked its licence or its speed on our hardware.
- **Privacy.** Each request sends a screenshot of the phone to TypeSafe. E2 would have sent only its text.

## Not run, and why

- **The open grounders MAI-UI-8B and GUI-Owl-1.5-8B.** Their files are about 25 GB. The Mac was online only through
  the iPhone's hotspot, on mobile data, and the owner stopped the evaluation before a download.
- **Gemini, Claude and GPT as pointers.** Section "Hosted general models" gives the reason. `point_hosted.py` holds
  their request formats from the vendors' documents, untested.
- **Our own frames.** The capture needs the broadcast running, "Serve on LAN" on, the access token, and an unlocked
  phone for about an hour. The tools are `capture.py`, `propose.py` and `label.py`.
- **Measurements 4 and 5 on the phone**, and **measurement 7**, which sends board commands and needs the owner's
  go-ahead under rule 1 of `AGENTS.md`.
- **Measurement 6**, the parsers. It sizes a later stage and decides nothing here.

## Run it again

Every script is in `tools/spike/` and runs with `uv run`. The data is in `tools/spike/data/`, which git ignores.
The Jev runners read the TypeSafe key from `TYPESAFE_API_KEY`, or from the file that the `jevgrep` tool stores.

```sh
uv run tools/spike/fetch_screenspot.py                      # writes data/ssv2-ios: 238 targets, 110 images
swiftc -O tools/spike/ocr.swift -o /tmp/spike-ocr
/tmp/spike-ocr accurate tools/spike/data/ssv2-ios/images > tools/spike/data/ssv2-ios/ocr/accurate.jsonl
/tmp/spike-ocr fast     tools/spike/data/ssv2-ios/images > tools/spike/data/ssv2-ios/ocr/fast.jsonl

uv run tools/spike/jev_text.py --set ssv2-ios               # also: --level fast, --shuffle 1, --absent
uv run tools/spike/jev_box.py  --set ssv2-ios               # also: --max-side 1024 --quality 60, --absent
uv run tools/spike/point_hosted.py --set ssv2-ios --model google/gemini-3.8-flash

uv run tools/spike/score.py --set ssv2-ios                  # every table above; --phone = portrait screenshots only
```

A runner appends one line per target to `data/<set>/pred/<runner>.jsonl` and skips the targets that have an answer,
so a second run continues the first. `score.py` reads every file in that folder.
