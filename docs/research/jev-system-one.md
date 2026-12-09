# Jev / "System One" as the fast chooser for HIDPhone: research notes

Researched 2026-12-08. Scope: TypeSafe's Jev, the Jev-Mobile paper and its critique, open Jev mobile agents, independent measurements, screenshot-parser candidate lists, and alternatives in the same role. Per the owner's steer, the main path is Jev on TEXT ONLY (an element list produced by a screen parser). Jev's image input and Box questions are a secondary option, and only measured numbers are recorded for them.

## 1. Summary (what matters for HIDPhone)

1. **Jev reads text and makes typed choices. It cannot see the screen in production.** Image input and Box questions exist (Jev 1.13/1.14), but TypeSafe labels them "Dreamer-ready", not production ([images](https://docs.typesafe.ai/images.md), [box](https://docs.typesafe.ai/primitives/box.md)). It generates no text and no coordinates. It is a hosted API only: one set of weights for every account, no fine-tuning or LoRA, no self-hosting ([models](https://docs.typesafe.ai/models.md)).
2. **For our pixel-only iOS loop, the screen parser decides the quality, not Jev.** Only one system feeds Jev candidates parsed from a screenshot: Coati, which uses a Gemini 3.8 Flash "vision parse". On 14 device screens that parse found 51.7% of elements and placed 26.4% of taps inside the element (63.7% and 32.0% after OCR repair) ([Coati, arXiv 2611.02644, Table 7](https://arxiv.org/abs/2611.02644)). Every other Jev mobile agent reads an accessibility tree, which iOS does not give us.
3. **Measured on its own, Jev as a GUI executor costs task success.** On AndroidWorld, swapping an LLM selector for jev-1.13 cut success for T3A from 57.47% to 44.25% and for FastAgent from 50.00% to 31.90%, while cutting decision time about 4× ([arXiv 2610.13092](https://arxiv.org/abs/2610.13092), Oct 2026). Jev-Mobile v1 reported 0.79 against 0.84 for a step-wise VLM ([2609.30186v1](https://arxiv.org/abs/2609.30186v1)). Its v2 dropped Jev for the "GPT-6 Luna Decisions API" ([v2](https://arxiv.org/abs/2609.30186v2)).
4. **The candidate list matters more than the chooser.** In ScopeAct (v2 of the same paper), replacing the capability-aware candidate builder with "every visible node, tap/long-press/swipe each" dropped extended success from 96.3% to 58.0%. Removing the planner-supplied coordinate options dropped it to 93.4% (official budget 81.0% → 74.1%) ([v2, Table 3](https://arxiv.org/abs/2609.30186v2)).
5. **Option order biases Jev**: it "leans toward the option that comes first" ([jaggedness](https://docs.typesafe.ai/model-jaggedness.md)). A Choice takes at most 255 options ([API](https://docs.typesafe.ai/api/system-one.md)). No source measures Jev's accuracy as a function of candidate count. **Not found.**
6. **Text-only latency.** TypeSafe says "most calls complete in about 100 ms" ([how-to-build](https://docs.typesafe.ai/concepts/how-to-build-with-system-one.md)). Third parties measured 0.3–0.4 s per pre-warmed request ([droidjev speed.md](https://github.com/mkruglikov/droidjev/blob/master/docs/speed.md)), a 232 ms median ([QApilot](https://qapilot-ai.hashnode.dev/we-tested-typesafe-ai-s-jev-on-screen-classification-20x-faster-153x-cheaper-and-noticeably-less-accurate)) and 364 ms from India ([Laya card](https://huggingface.co/convaiinnovations/laya)). Price is $0.042 per million input tokens; output is free.
7. **Image path, measured.** A Jev 1.14 Box on ScreenSpot-v2 scored 92.76% on mobile text targets and 82.94% on mobile icons, and 90.7% on 1170×2532 (iPhone-size) screenshots. Median latency was 0.89 s per call at about 3.5k input tokens ($0.00015) ([jev-click-bench](https://github.com/arthurkatcher/jev-click-bench), Oct 2026). Mobile misses are wrong picks, not near misses, so zoom does not help. A Box always returns a box and never says "not there".
8. **An end-to-end Jev agent without a planner is weak.** Jev 1.14 + Mercury 2.5 on AndroidWorld (seed 30, n=116, one run) solved 39/116 text-only and 41/116 with a screenshot added ([fclab RESULTS.md](https://github.com/fclab-skku/jev-using-mobile-androidworld/blob/main/docs/RESULTS.md)). DONE is not proof: every repo adds independent verification.
9. **Self-hostable alternatives that we could fine-tune now exist.** GUI-JEV (Qwen3.5-35B-A3B, single forward pass) scores 97.72 on ScreenSpot-v2 and 79.95 on ScreenSpot-Pro at 0.417 s ([2611.35786](https://arxiv.org/abs/2611.35786)). AgentDecision-4B, distilled from Jev, beat Jev on shifted tasks, 91.5% vs 82.0% ([2610.21412](https://arxiv.org/abs/2610.21412)). Open Jev-like models: [Laya](https://huggingface.co/convaiinnovations/laya) (Apache-2.0) and [Jev-Omni](https://huggingface.co/akhilaaa3/Jev-Omni) (Apache-2.0, Gemma-4-12B, accepts images).
10. **What Jev cannot do that we need:** see pixels reliably (production), output a tap point except through the preview Box, report "the target is not on this screen" on a Box, generate text to type, learn from our data, run on our GPUs, or verify DONE. Calibration is vendor-claimed. One independent test found it informative but not proof: average confidence 0.84 when right against 0.54 when wrong ([QApilot](https://qapilot-ai.hashnode.dev/we-tested-typesafe-ai-s-jev-on-screen-classification-20x-faster-153x-cheaper-and-noticeably-less-accurate)).

## 2. Comparison table

| Option (role) | Input | Mobile grounding / task numbers (source, date) | Latency per call (source) | Cost | Weights / licence / tuning | iOS in training data |
|---|---|---|---|---|---|---|
| **Jev 1.14 text Choice** (chooser over a parsed list) | text/JSON state, ≤255 options | AW success with jev-1.13 as executor: T3A 44.25% vs 57.47% LLM ([2610.13092](https://arxiv.org/abs/2610.13092), Oct 2026). fclab text-only 33.6% (39/116) ([RESULTS](https://github.com/fclab-skku/jev-using-mobile-androidworld/blob/main/docs/RESULTS.md), 2026-10-29) | vendor "about 100 ms"; measured 0.3–0.4 s (droidjev), 232 ms median (QApilot) | $0.042/M input, output free ([models](https://docs.typesafe.ai/models.md)) | hosted only; no fine-tuning; same weights for all ([models](https://docs.typesafe.ai/models.md)) | not found |
| **Jev 1.14 Box** (pixel grounding, preview) | PNG/JPEG 280–1568 px per side | ScreenSpot-v2 mobile text 92.76, mobile icon 82.94, iOS source 88.7, 1170×2532 shots 90.7 ([jev-click-bench REPORT](https://github.com/arthurkatcher/jev-click-bench/blob/main/REPORT.md), Oct 2026); ScreenSpot-Pro 18.66 (one call) | median 0.89 s, p90 1.91 s (via OpenRouter, long-context mode) | ≈3.5k tokens, $0.00015 per call | as above; "Dreamer-ready" | not found |
| **Jev + vision parse (Coati)** | Gemini 3.8 Flash parse → text list → Jev | parser: elements found 51.7→63.7%, tap hit 26.4→32.0% (14 screens, 28 parses) ([Coati Table 7](https://arxiv.org/abs/2611.02644)); 27/27 tasks verified on device bench | parse call 30 s timeout; task time 57.3→40.6 s mean ([jev-executor.md](https://github.com/coati-os/coati-agent/blob/main/docs/jev-executor.md)) | not found | Coati repo licence: not checked | n/a (Android) |
| **GPT-6 Luna Decisions API** (ScopeAct selector) | text + screenshot ≤220 px | ScopeAct 96.3% ext / 81.0% official AW, 3 seeds, 348 inst. ([2609.30186v2](https://arxiv.org/abs/2609.30186v2), Nov 2026) | 98 s per task total | $0.104 per task | hosted | not found |
| **Qwen3.5-9B + structured decoding** (same selector role) | text | ScopeAct with it 89.9% / 57.8%, 18.6 vs 12.7 actions ([v2](https://arxiv.org/abs/2609.30186v2)) | not found | self-hosted | open | not found |
| **GUI-JEV** (single-pass pointer + typed heads) | screenshot | ScreenSpot-v2 97.72 (overall; mobile split not found), ScreenSpot-Pro 79.95 ([2611.35786](https://arxiv.org/abs/2611.35786), 26 Nov 2026) | 0.417 s (SSv2), 1.65 s/step (OSWorld-JEV) | self-host | 35B-A3B; repo [XD111ds/GUI-JEV-REPO](https://github.com/XD111ds/GUI-JEV-REPO) has a vLLM plugin; model weights link and licence not found | trained on OS-Atlas mobile subsets; iOS not stated |
| **Qwen3.8-27B** (general VLM) | screenshot | ScreenSpot-v2 96.23, Pro 74.89 (GUI-JEV Table 1) | 1.94 s (SSv2) | self-host | open | not found |
| **MAI-Gym 9B** | screenshot | ScreenSpot-v2 89.47, Pro 31.12 (GUI-JEV Table 1) | 0.58 s | self-host | not checked | not found |
| **GUI-JEPA** (decoder-free scorer over a11y candidates) | screenshot + a11y candidates | AndroidControl IDD Low 84.1 / High 61.0 vs 91.0 / 70.9 for a 7B SFT model ([2610.36877](https://arxiv.org/abs/2610.36877)) | 51.5–74.3 ms vs 206.7 ms (H20) | self-host | 0.50B; code on GitHub | not found |
| **AgentDecision-4B** (Jev-distilled Qwen3-4B) | text | 91.5% vs 82.0% (Jev) on shifted tool tasks ([2610.21412](https://arxiv.org/abs/2610.21412)) | "up to 2.5× faster" | self-host | "will be released" | n/a |
| **Laya** (open Jev-like encoder) | text (v0.5 claims images) | JEVal acc 26.30%, ECE 0.2485 vs Jev 78.38%, 0.0532 ([2610.03935](https://arxiv.org/abs/2610.03935)) | ~33 ms (vendor card) | self-host | Apache-2.0, 421M | n/a |
| **Jev-Omni** (open, multimodal) | text, image, audio, video | no GUI benchmark; DecisionBench 87.57% ([card](https://huggingface.co/akhilaaa3/Jev-Omni)) | 26 ms per image on warm H200 (card) | self-host | Apache-2.0, Gemma-4-12B, ~50 GB FP32 | not found |

## 3. Notes per item

### 3.1 TypeSafe Jev: API, limits, price (vendor docs, read 2026-12)

- **Endpoint**: `POST https://api.typesafe.ai/v1/systemone`, with its own schema (`model`, `state`, `questions`, optional `assets`). It is not an OpenAI-compatible chat API ([API](https://docs.typesafe.ai/api/system-one.md)). SDKs exist for Python and JS ([sdk](https://docs.typesafe.ai/sdk.md)). OpenRouter also serves it as `typesafe/jev-1.14` at `POST /api/alpha/decisions` (secondary source: [jev-click-bench REPORT](https://github.com/arthurkatcher/jev-click-bench/blob/main/REPORT.md)). A "JEV protocol" compatible base URL can point at other providers or self-hosted look-alikes ([cnhuye/mobile-jev-ultrafast](https://github.com/cnhuye/mobile-jev-ultrafast); [KonghaYao/laya-jev](https://github.com/KonghaYao/laya-jev) mimics the request and response format for local Laya weights).
- **Primitives**:
  - **Choice** returns one option from a `criteria` map, plus `probabilities` over all options and a `confidence`. Options can be strings, objects or arrays ([choice](https://docs.typesafe.ai/primitives/choice.md)). It accepts at most 255 options; 256 are rejected ([API schema maxProperties 255](https://docs.typesafe.ai/api/system-one.md); [infinite-cardinality cookbook](https://docs.typesafe.ai/cookbooks/infinite_cardinality_choice.md)).
  - **Noul** is yes/no. **Score** is an ordered rubric. **Box** is a bounding box as fractions of the image; it needs 1.14 and the images header ([box](https://docs.typesafe.ai/primitives/box.md)).
  - A companion Noul is recommended over a "none of the above" option ([companion-noul](https://docs.typesafe.ai/patterns/companion-noul.md)).
  - Questions over one state are evaluated in parallel, with no limit on the number of questions ([models](https://docs.typesafe.ai/models.md)).
- **Confidence**: `confidence = (p_max − 1/n)/(1 − 1/n)` ([confidence](https://docs.typesafe.ai/confidence.md)). The model is trained with "RLCD" for calibration ([ML primer](https://docs.typesafe.ai/introduction/machine-learning-primer.md)); that is a vendor claim. The docs show routing patterns: below a threshold, escalate to an LLM ([confidence-routing](https://docs.typesafe.ai/patterns/confidence-routing.md)).
- **Hierarchical classification**: the cookbook runs a beam search (K=3) down a label tree and ranks paths by the geometric mean of the Choice probabilities ([hierarchical](https://docs.typesafe.ai/cookbooks/hierarchical_classification.md)). This is the documented way past 255 options. Inference: the same pattern would work for "region → element" when a screen has more than 255 candidates.
- **Inputs**: text, JSON, arrays, and PNG/JPEG images "anywhere in the request". Images and Box are "Dreamer-ready ... aren't yet up to our standards to call ready for production" ([images](https://docs.typesafe.ai/images.md)).
  - Image limits: 280–1568 px per side, 78,400–2,458,624 px total, 16 MiB per file. Images outside the limits are rejected, never resized.
  - Request body: 32 MiB.
  - Image tokens are billed as input tokens. The docs promise guidance on estimating them "soon".
- **Context**: 64k tokens per request and 32k per question. A long-context header raises this to 262k, but Jev "gets slower and may become less accurate as a request gets longer" ([models](https://docs.typesafe.ai/models.md)).
- **Models**: `jev-1.14.0` (released 2026-10-14) and `jev-1.13.0`; aliases `jev-latest` and `jev-preview`. Pin a version if you tune thresholds ([models](https://docs.typesafe.ai/models.md)).
- **Price**: $42 per billion ($0.042 per million) input tokens; output tokens are free ([models](https://docs.typesafe.ai/models.md)).
- **Latency (vendor)**: "Most calls complete in about 100 ms" ([how-to-build](https://docs.typesafe.ai/concepts/how-to-build-with-system-one.md)). The consistency cookbook reports a 103 ms mean for Jev 1.14 against 2.8–18 s for LLMs ([consistency](https://docs.typesafe.ai/cookbooks/consistency_choice_cookbook.md)). Third parties quote the launch blog as saying 70–500 ms ([Callstack](https://www.callstack.com/blog/exploring-jev-for-mobile-qa-with-agent-device)).
- **Customisation**: "Jev is not fine-tuned or LoRA-adapted with customer data ... the same weights serve every account." You customise through `state`, `instructions` and `criteria` only. Weights: none. Self-hosting: none ([models](https://docs.typesafe.ai/models.md)).
- **Rate limits** are set per organisation in tokens/s and requests/s and return 429 or 529; higher limits come on custom or enterprise plans. No numbers are published ([models](https://docs.typesafe.ai/models.md), [errors](https://docs.typesafe.ai/api/errors.md)).
- **Data**: TypeSafe does not train on customer requests. Zero data retention is for enterprise customers only ([legal](https://docs.typesafe.ai/legal.md)).
- **Known weak spots ("jaggedness")** ([jaggedness](https://docs.typesafe.ai/model-jaggedness.md)):
  - literal reading of instructions;
  - counting, numbers, and comparing dates and times;
  - indirection;
  - large state full of irrelevant detail ("accuracy falls as the state grows");
  - adversarial content;
  - option order ("leans toward the option that comes first");
  - no text generation.

### 3.2 Jev-Mobile paper (arXiv 2609.30186) and the Blolabel critique

**v1 (24 Sep 2026), "Jev-Mobile: Jev as an Executor for Mobile GUI Agents"** ([v1](https://arxiv.org/abs/2609.30186v1)):
- **Planner**: a VLM (Qwen3.8-Max) emits `delegate`, `finish` or `blocked`, plus a local goal and the exact text to type.
- **What Jev sees**: TEXT ONLY. Its state holds the tree, the local goal, the history of actions within the delegation, and descriptions of the candidates.
- **The question**: one Choice over candidate IDs plus DONE and BLOCKED.
- **Candidates** come from the raw accessibility tree: click, long-press, scroll and focus per element, plus Back, Home, Enter and Open app. Input is ASCII only. There is no coordinate fallback.
- **Table 1** compares step-wise VLM / SeeAct-V (UI-TARS-1.5-7B grounder) / Jev-Mobile:

  | Metric | Step-wise VLM | SeeAct-V | Jev-Mobile |
  |---|---|---|---|
  | Success rate | 0.84 | 0.78 | 0.79 |
  | Mean total time per success (s) | 197.21 | 162.63 | 132.67 |
  | Executor time per success (s) | 94.30 | 12.37 | 5.16 |
  | Executor cost, summed ($) | 0.694774 | 0.030579 | 0.013091 |
  | Cost per success ($) | 0.273694 | 0.193207 | 0.072744 |

- v1 never states the instance count and gives no coverage or hand-off numbers.

**v2 (20 Nov 2026), retitled "ScopeAct"** ([v2](https://arxiv.org/abs/2609.30186v2)):
- Jev is replaced by the "GPT-6 Luna Decisions API" (which also gets a screenshot of at most 220 px). The planner is GPT-6.1 Sol.
- **Setup and headline**: 3 seeds, 348 instances. 96.3% extended / 81.0% official success, $0.104, 98 s, 5.3 VLM calls and 18.0 selector requests per task. A delegation is limited to 12 actions.
- **Ablations (extended / official success)**:

  | Variant | Extended | Official | Note |
  |---|---|---|---|
  | Full ScopeAct | 96.3 | 81.0 | |
  | w/o delegation | 79.9 | 72.4 | |
  | w/o candidate builder | 58.0 | 46.6 | every visible node described only "by its own attributes and bounding box", each given tap/long-press/swipes |
  | w/o rescue | 60.3 | 58.0 | |
  | w/o review | 74.4 | 64.7 | |
  | w/o text binding | 77.6 | 49.7 | 34.7 actions |
  | w/o coordinate options | 93.4 | 74.1 | |
  | Luna → Sol selector | 96.8 | 84.8 | selector cost 22×, time 4.3× |
  | Luna → Qwen3.5-9B, structured decoding | 89.9 | 57.8 | 18.6 vs 12.7 actions |
  | w/o reasoning agent | 16.7 | — | |

- Fig. 1: 82.6% of operations can be built from the accessibility tree, 11.1% need text, 6.3% are widget-free.

**Failure modes of Jev as executor**, from an independent study ([2610.13092](https://arxiv.org/abs/2610.13092), 9 Oct 2026, jev-1.13.0 text-only vs gpt-5.6-luna):

| Failure | Share |
|---|---|
| failed recovery | 29.1% |
| ineffective search | 24.7% |
| target identification | 16.7% |
| output mismatch | 15.9% |
| prerequisites | 10.8% |
| premature completion | 5.6% |

- Example of premature completion: DONE while a WiFi switch still read "Off".
- Decision time fell from 4.13–8.13 s to 1.04–1.75 s, and cost per decision fell 66–78%. Tokens per decision rose 53–135%. Cost per delivered success for T3A rose 7.7%.

**Blolabel critique** ([blog, 27 Sep 2026](https://blolabel.ai/blog/jev-mobile-savings-measured-on-different-tasks/)), each objection checked against v1's own tables:

| Objection | Holds? | Check against v1 |
|---|---|---|
| Cost per success mixes up summed and per-success figures | Holds | 0.273694 × 97 = 26.55 vs a summed 0.694774, a 38.2× gap |
| Jev's share of total cost is tiny | Holds | about 0.2% |
| Success differences are not significant | Holds | Fisher p = 0.499 / 0.394; McNemar 0.0625 / 0.031 |
| Mean times are computed over different success subsets | Holds | |
| The time saved sits outside the executor | Holds | outside-executor time 127.51 vs 102.91 s |
| Promised coverage counts are absent | Holds | |

v2 answers the statistics objections (3 seeds, McNemar, per-task results including failures) but no longer uses Jev.

### 3.3 Open implementations: how the candidate list is described in text

This is the owner's priority (1). None of them sends pixel coordinates to Jev in the candidate text. The "Size" column gives the number of candidates per question.

| Repo | Candidate source | Candidate text shape (quoted from code) | Size / order | Typing | Scroll | Not-in-list / DONE verification | Numbers |
|---|---|---|---|---|---|---|---|
| [droidrun/mobile-jev](https://github.com/droidrun/mobile-jev) (MIT) | Mobilerun a11y tree | `describeAction`: `Tap ${labels.join(' / ')}.`, or `Focus text input: ${hint\|label\|text}`; scroll is ``Scroll ${dir} to reveal content further ${dir} in this scrollable region. Gesture: {json}``; elements are indexed `[n] label` with `checked`/`selected` flags ([actions.mjs](https://github.com/droidrun/mobile-jev/blob/main/scripts/mobile-agent/actions.mjs), [policy.mjs](https://github.com/droidrun/mobile-jev/blob/main/scripts/mobile-agent/policy.mjs)) | one request: an operation Choice plus speculative target Choices; apps capped at 200; `recentActions` last 8 | TYPE_TEXT value is a Choice over n-gram spans of the goal (≤8 words), or `--text` | swipe candidates per scrollable | RULES string: "DONE requires visible evidence for all requirements"; the README says DONE is not proof; text is checked after typing ([blog](https://mobilerun.ai/blog/posts/give-jev-access-to-mobile)) | demo: dark theme 8.685 s, 3 actions, 5 Jev calls ([DEMO.md](https://github.com/droidrun/mobile-jev/blob/main/docs/DEMO.md)) |
| [mkruglikov/droidjev](https://github.com/mkruglikov/droidjev) (MIT) | resident a11y instrumentation | row `[idx] flags "label" hint="…"` where flags ∈ `click+longclick+scroll+edit+check=on/off+range+date+selected+focused`; unlabelled rows get class short name and `id=`; containers add `holds [i,j,k]`; checkboxes borrow the nearest label to their left ([elements.go](https://github.com/mkruglikov/droidjev/blob/master/elements.go)) | `maxRows = 80`, interactive first, in visual order; options `click_<idx>`… then back/home/wait/done/blocked | only goal-quoted values or `--text`; ASCII only | `scroll` flag plus `find` loop | a separate `goal_met` Noul-like Choice; vision fallback on "blind" screens (Box, confidence ≥0.6, snapped to the nearest row within 24 px) | ~1.2 s per step, TypeSafe request 0.3–0.4 s ([speed.md](https://github.com/mkruglikov/droidjev/blob/master/docs/speed.md)); no accuracy numbers |
| [coati-os/coati-agent](https://github.com/coati-os/coati-agent) | a11y tree, **or a vision parse of the screenshot**, or both merged | `"${op} ${type} '${text.take(50)}' [state]: purpose [recovery] [row: ctx]"`, plus memory notes `[tried …]`/`[leads …]` ([JevCandidates.kt](https://github.com/coati-os/coati-agent/blob/main/app/src/main/java/bot/coati/jev/JevCandidates.kt)); screen state is JSON elements `{id,type,text≤60,does≤40,state}` | `MAX_OPTIONS = 255`; above that, keep the first 251 and the last 4; dead-end candidates moved to the end | a `text` Choice over provided values | region candidates state the directions they can scroll and whether content is unseen | an `outcome` Choice (SUCCESS / NO_CHANGE / DRIFTED) compares the previous and current screen; `UNCERTAIN_BELOW = 0.5` escalates to Reasoning; pre-commit gate before Submit-type taps | see 3.5 |
| [fclab-skku/jev-using-mobile-androidworld](https://github.com/fclab-skku/jev-using-mobile-androidworld) | a11y tree; hybrid adds the screenshot as an image asset | element options carry labels only (hybrid) or element list + screen text (text-only) | tap/long-press options above 255 trimmed, visible first | text from Mercury 2.5 (LLM) | — | loop rule stops after 3 repeats | 35.3% vs 33.6% AW; 2.33 vs 2.29 s per step; 6.94M vs 6.12M Jev tokens ([RESULTS](https://github.com/fclab-skku/jev-using-mobile-androidworld/blob/main/docs/RESULTS.md)) |
| [cnhuye/mobile-jev-ultrafast](https://github.com/cnhuye/mobile-jev-ultrafast) (MIT) | AutoX `get_ui_tree`; **ML Kit OCR fallback** when the tree is sparse (<3 actions, <32 chars of text): click candidates `ocrN` at the centres of text boxes | label ≤44 chars + `ops=` | operation + target + `task_complete` heads | value from an auxiliary OpenAI-compatible LLM | — | `task_complete` head | no accuracy numbers found |
| [callstackincubator/jevil](https://github.com/callstackincubator/jevil) (agent-device; iOS **simulator** via XCUITest) | agent-device snapshot (a11y) | `Press ${role} "label" at @eN.`, `Fill ${role} "label" with "text".`, `Focus …` ([actions.mjs](https://github.com/callstackincubator/jevil/blob/main/src/actions.mjs)) | throws above 255; **verdict and system options listed FIRST** (qa_pass, qa_fail, incomplete, need_input, wait, back, scroll ×4) | fill actions pre-bind the text | four scroll options | pass/fail/incomplete verdicts | one run of 14 s, $0.0023 ([blog](https://www.callstack.com/blog/exploring-jev-for-mobile-qa-with-agent-device), 2026-09-17) |
| [jev-mobile on PyPI](https://pypi.org/project/jev-mobile/) 0.1.0 | UI hierarchy (ADB/HDC) | "bounded choices"; static text is context only | revisioned snapshots reject stale IDs | **no text**: hands off to a human | swipe | confidence thresholds, hand-off | none |
| [xinwang-nwpu/jev-mobile](https://github.com/xinwang-nwpu/jev-mobile) (MIT) | A11Y tree; vision LLM takeover on failure | screenshot overlays a grid and A11Y index boxes for the vision fallback | — | text LLM | — | a vision agent re-checks after DONE | none |
| [Xopher00/jevdevice](https://github.com/Xopher00/jevdevice) (MIT) | device state enumeration | typed Choices via `typesymbolic` | — | — | — | safety gate; calibration loop that only tightens unless a human signs off | dev set: 10 runs, 4 ok (README sample) |

**Observations for the text-only path:**
- **Common pattern**: one Choice for the operation, plus speculative target Choices in the same request (droidrun, jev-ultrafast). Each answer comes with a confidence gate: 0.5 in Coati, 0.6 for Box in droidjev.
- **What a candidate says**: a verb with role/type, the label (truncated at 44–60 chars), and its state (checked, selected, focused, disabled). Some add purpose or row context, or container membership (`holds […]`).
- **What none of them send**: position or bounds in the text.
- **How many**: droidjev caps at 80, apps at 200, the API at 255. Jev-Omni says quality is "best supported at ≤20 options" for its own model ([card](https://huggingface.co/akhilaaa3/Jev-Omni)). Jev accuracy by candidate count: **not found** in any source.
- **Order**: most list elements in visual order (droidjev, Coati) and put system actions (back/home/wait/done/blocked) after the elements. jevil puts verdicts first, which is risky given the documented first-option bias. No source measures the size of the order bias for Jev on UI lists: **not found**.

### 3.4 Independent measurements of Jev

**Text-only:**

| Source | Setup | Result |
|---|---|---|
| [QApilot, hashnode](https://qapilot-ai.hashnode.dev/we-tested-typesafe-ai-s-jev-on-screen-classification-20x-faster-153x-cheaper-and-noticeably-less-accurate) (Sep–Oct 2026, blog; numbers nobody else publishes) | 371 screens classified into 11 labels; Jev got a text description of each screen from Bonsai-27B, GPT-5.1 got the image | agreement 59.8% vs 93% (87.3% excluding "others"); median 232 ms vs 4,781 ms; $0.014 vs $2.14; "others" F1 0.3, "form" F1 0.59; confidence 0.84 when right vs 0.54 when wrong |
| JEVal ([2610.03935](https://arxiv.org/abs/2610.03935), Oct 2026) | 11,257 instances | Jev ACC 78.38%, ECE 0.0532, Brier 0.287; GPT-6-Luna 80.93% / 0.1159; SII-Decision-27B 79.24% / 0.0149. On τ-bench Retail, Jev+LLM passed 73.9% vs 86.1% for tool calling, with lower P50 time |
| AndroidWorld executor study ([2610.13092](https://arxiv.org/abs/2610.13092)) | see 3.2 | |
| Laya authors ([HF card](https://huggingface.co/convaiinnovations/laya), Nov 2026; competitor-run) | | Jev 1.14 364 ms per request from India; banking77 79.4% as shipped (ECE 0.078), 85.7% with examples |
| [fclab RESULTS](https://github.com/fclab-skku/jev-using-mobile-androidworld/blob/main/docs/RESULTS.md) | full agent | 2.29 s per step text-only (whole step, not just Jev) |

**Image / Box (owner's priority 2: measured only):**
- **Box accuracy on UI screenshots** ([jev-click-bench](https://github.com/arthurkatcher/jev-click-bench), Arthur Katcher, Oct 2026; `typesafe/jev-1.14-20261014` via OpenRouter, official ScreenSpot scoring):

  | Slice | Accuracy (%) |
  |---|---|
  | ScreenSpot-v2, all (n=1,272) | 83.33–84.36 |
  | Mobile text (n=290) | 92.76 |
  | Mobile icon (n=211) | 82.94 |
  | Source mobile-iOS (n=238) | 88.7 |
  | 1170×2532 screenshots (n=182, sent at 0.62×) | 90.7 |
  | ScreenSpot-Pro, one call | 18.66 |
  | ScreenSpot-Pro, + 2× zoom | 42.76 |
  | ScreenSpot-Pro, + 4× zoom | 60.15 |

  - Accuracy by target size climbs to about 60 px and is flat above it.
  - Mobile misses sit a median 95 px away (text) and 228 px away (icons), meaning a wrong element was picked. On desktop and web the misses are 10–19 px.
  - 2× zoom on mobile: text 93.1→93.8, icon 84.4→82.5. Crops cut off the row label.
- **Determinism**: an identical box comes back 30% of the time; the click point moves a median 4.8 px. A Box "always returns a box" (no not-found).
- **Image size limits**: 280–1568 px per side (vendor; see 3.1). A 1170×2532 screenshot must be downscaled to about 724×1568. Inference: 0.62× matches the 1568 cap.
- **Image token cost**: measured "about 423 + 0.00253 × sent pixels" tokens, mean 3,573 input tokens per case, 20 output tokens, $0.00015 per call ([REPORT §4](https://github.com/arthurkatcher/jev-click-bench/blob/main/REPORT.md)). Inference: for 724×1568 ≈ 1.135 MP that is ≈3.3k tokens ≈ $0.00014. Vendor estimate: **not found** ("soon").
- **Latency with an image vs without**:
  - Box: median 0.89 s, p90 1.91 s, p99 4.69 s (OpenRouter, which forces long-context mode for images).
  - Text-only: 0.3–0.4 s (droidjev, direct API) and 232 ms (QApilot).
  - Same harness, whole agent step: 2.33 s with the screenshot vs 2.29 s without (fclab).
  - A same-endpoint A/B of the Jev call alone, image vs no image: **not found**.
- **Other Box anecdotes**, excluded as non-measurements: [truestandard](https://truestandard.ai/blog/jev-images-tested) (single trial), [rohitghumare](https://rohitghumare.com/blog/typesafe-870m-can-jev-see/) (photos, not UI).

### 3.5 Jev with candidates from a SCREENSHOT PARSER (the iOS case)

- **Coati** ([arXiv 2611.02644](https://arxiv.org/abs/2611.02644); [docs/jev-executor.md](https://github.com/coati-os/coati-agent/blob/main/docs/jev-executor.md)) is the only one found. It is used when the tree cannot name the controls (Flutter, canvas, WebView).
  - **The parser** is a Fast model (Gemini 3.8 Flash) called once per screenshot with a positional-array JSON schema ([VisionScreenParser.kt](https://github.com/coati-os/coati-agent/blob/main/app/src/main/java/bot/coati/perception/VisionScreenParser.kt)):

    ```
    {"app":..,"page":..,"summary":"<=20 words","kb":false,"overlay":null,
     "regions":[["R1","role","V|H|VH|-",x1,y1,x2,y2]],
     "els":[["E1","R1","type","visible text verbatim","what it does (<=8 words, for icons name the glyph)","OPS","state",x1,y1,x2,y2]]}
    ```

    Coordinates are normalised 0–1000. `type` ∈ icon|button|text_btn|tab|input|item|card|image|avatar|switch|checkbox|text. `state` ∈ selected|unselected|on|off|focused|disabled|-. The prompt says "List EVERY tappable element … Do not invent elements." Output is about 1–2k tokens, with a 30 s timeout per attempt. An unchanged frame reuses the previous parse.
  - **OCR repair**: PP-OCRv5 mobile runs on the device GPU (NCNN/Vulkan) in 40–85 ms per screen. It only appends text and snaps positions; a parse that agrees with OCR on fewer than 30% of its texts is redone.
  - **Parse accuracy** (14 device screens, 28 parses, paper Table 7):

    | Metric | Vision parse | + OCR repair |
    |---|---|---|
    | elements found | 51.7% | 63.7% |
    | exact text | 49.2% | 57.6% |
    | tap hit | 26.4% | 32.0% |

    The authors conclude "Tap-hit remains the weakest metric … Coati prefers tree bounds wherever the tree is usable".
  - **Jev's role**: Jev (jev-1.13.0) then chooses over the parsed elements in TEXT. It taps at the parser's box.
  - **End-to-end**: on a 9-task phone benchmark (3 runs each), routed vs classic was 27/27 vs 26/27 completed, with mean task time 137.5 → 105.2 s (paper, OnePlus, Android 16). The repo's RK3576 board bench gives 57.3 → 40.6 s, both 27/27. Results are not broken out for parse-only screens, apart from "each canvas step needs a vision parse".
- **cnhuye/mobile-jev-ultrafast**: OCR text boxes become click candidates (`ocrN`). It reports no accuracy.
- **droidjev / fclab hybrid / xinwang**: they send the screenshot itself to Jev or to a VLM, not a parsed list.
- **Inference**: no one has measured Jev's text choice accuracy over a parsed list against a ground-truth target. In Coati the parser misses about half the elements and three quarters of the tap points, which caps any chooser.

### 3.6 Alternatives in the chooser role

- **Small LLM with structured decoding**: Qwen3.5-9B in the ScopeAct selector slot scored 89.9% / 57.8% against Luna's 96.3% / 81.0%. It ended more runs with BREAK (0.85 vs 0.02) and took more actions (18.6 vs 12.7) ([v2](https://arxiv.org/abs/2609.30186v2)). There is no direct Jev vs Qwen comparison in the same harness: **not found**.
- **Distilled open decision models**: AgentDecision-4B (Qwen3-4B, SFT then RL on harness states, with Jev's probabilities as soft labels α=0.3) scored 91.5% vs 82.0% for Jev on shifted tool tasks. It made agents "81.1–89.0% cheaper and up to 2.5 times faster" ([2610.21412](https://arxiv.org/abs/2610.21412)). The domain is tool calling, not GUIs.
- **Open Jev-like models on JEVal** ([2610.03935](https://arxiv.org/abs/2610.03935), Table): SII-Decision-27B 79.24% (ECE 0.0149), Intern-Decision-4B 70.74% (0.0152), Kev-27b 77.17%, Laya 26.30%. These are text decisions, not GUIs.
- **Screenshot-native single-pass choosers (set-of-marks is unnecessary)**: GUI-JEV predicts the operation and the tap point in one pass over the screenshot, with a pointer over patches plus an 8×8 offset head. It scores 97.72 on ScreenSpot-v2 at 0.417 s, against 96.23 at 1.94 s for Qwen3.8-27B. The 8×8 refinement adds 3.22 points on SSv2 and 39.41 on SSv2-Pro over taking the patch centre ([2611.35786](https://arxiv.org/abs/2611.35786), Table 1 and ablation). It is desktop-trained (OSWorld). The mobile split is **not found**, and so are its weights and licence.
- **Decoder-free scorer over candidates**: GUI-JEPA (0.5B) reaches 86–92% of a fine-tuned 7B's AndroidControl accuracy at 51.5–74 ms per step, against 207 ms on an H20 ([2610.36877](https://arxiv.org/abs/2610.36877)). Its candidates come from a11y nodes.
- **Set-of-mark prompting with a small VLM vs Jev**: a head-to-head is **not found**.
- **Parsers**: OmniParser V2 is a detector plus captioner ([HF card](https://huggingface.co/microsoft/OmniParser-v2.0)). A mobile iOS recall figure for it was not verified from a primary source: **not found**.

## 4. Open questions and a 1-day spike

Open questions:
1. How accurate is Jev text-Choice over a list produced from an iOS screenshot, end to end (parser recall × chooser accuracy)? **Not found anywhere.**
2. How does accuracy change with candidate count (20 / 50 / 100 / 255) and with order (visual order vs shuffled vs system actions first)? **Not found.**
3. Does Jev's confidence separate right from wrong on our lists, so it can gate escalation to the planner?
4. What does a Jev call take from the iPhone itself (Wi-Fi/LTE, direct API vs OpenRouter), text vs image, in the same session?
5. Can a self-hosted grounder give tap points directly with higher accuracy? GUI-JEV, Qwen3.8-27B or a fine-tuned small VLM would also say "not on screen", which Box cannot.

Spike (1 day, one iPhone, about 60 screenshots from 10 stock and third-party apps, each hand-labelled with 1–3 instructions and target boxes):
- **A. Parser**: run a VLM parse using Coati's schema. Measure element recall, exact text, tap-hit inside the target box, and latency per parse.
- **B. Jev text Choice** over A's list (and over the hand-labelled list as an upper bound). Measure:
  - top-1 accuracy;
  - accuracy at 20 / 50 / 100 / all candidates, adding distractors;
  - each list in visual order and shuffled ×3, recording answer consistency and the first-option rate;
  - confidence vs correctness (AUROC);
  - p50 and p90 latency from the phone.
- **C. Jev Box** on the same images, sent at 724×1568. Measure hit rate, latency, tokens, how often it boxes the wrong row, and its behaviour when the target is absent.
- **D. One self-hosted grounder** on our GPU: tap-hit, p50 latency, and VRAM.
- **Decision rule**: use the text path only if (A tap-hit × B accuracy) beats C and D. Otherwise pixels-native grounding with Jev as a gate/verifier, or a self-hosted grounder, wins.

## 5. Sources

- TypeSafe docs: [primitives](https://docs.typesafe.ai/primitives) · [choice](https://docs.typesafe.ai/primitives/choice.md) · [box](https://docs.typesafe.ai/primitives/box.md) · [images](https://docs.typesafe.ai/images.md) · [models](https://docs.typesafe.ai/models.md) · [API](https://docs.typesafe.ai/api/system-one.md) · [errors](https://docs.typesafe.ai/api/errors.md) · [confidence](https://docs.typesafe.ai/confidence.md) · [jaggedness](https://docs.typesafe.ai/model-jaggedness.md) · [how-to-build](https://docs.typesafe.ai/concepts/how-to-build-with-system-one.md) · [hierarchical](https://docs.typesafe.ai/cookbooks/hierarchical_classification.md) · [infinite cardinality](https://docs.typesafe.ai/cookbooks/infinite_cardinality_choice.md) · [consistency](https://docs.typesafe.ai/cookbooks/consistency_choice_cookbook.md) · [companion Noul](https://docs.typesafe.ai/patterns/companion-noul.md) · [legal](https://docs.typesafe.ai/legal.md)
- Papers:
  - [Jev-Mobile v1, 2609.30186v1](https://arxiv.org/abs/2609.30186v1) · [ScopeAct v2](https://arxiv.org/abs/2609.30186v2)
  - [Jev as AW executor, 2610.13092](https://arxiv.org/abs/2610.13092) · [JEVal, 2610.03935](https://arxiv.org/abs/2610.03935) · [JevAgentHarness, 2610.21412](https://arxiv.org/abs/2610.21412)
  - [Coati, 2611.02644](https://arxiv.org/abs/2611.02644) · [GUI-JEV, 2611.35786](https://arxiv.org/abs/2611.35786) · [GUI-JEPA, 2610.36877](https://arxiv.org/abs/2610.36877)
- Critique: [Blolabel](https://blolabel.ai/blog/jev-mobile-savings-measured-on-different-tasks/)
- Repos: [droidrun/mobile-jev](https://github.com/droidrun/mobile-jev) · [cnhuye/mobile-jev-ultrafast](https://github.com/cnhuye/mobile-jev-ultrafast) · [fclab-skku/jev-using-mobile-androidworld](https://github.com/fclab-skku/jev-using-mobile-androidworld) · [coati-os/coati-agent](https://github.com/coati-os/coati-agent) · [mkruglikov/droidjev](https://github.com/mkruglikov/droidjev) · [Xopher00/jevdevice](https://github.com/Xopher00/jevdevice) · [PyPI jev-mobile](https://pypi.org/project/jev-mobile/) · [xinwang-nwpu/jev-mobile](https://github.com/xinwang-nwpu/jev-mobile) · [callstackincubator/jevil](https://github.com/callstackincubator/jevil) · [browser-use/jev-ultrafast](https://github.com/browser-use/jev-ultrafast) · [arthurkatcher/jev-click-bench](https://github.com/arthurkatcher/jev-click-bench) · [XD111ds/GUI-JEV-REPO](https://github.com/XD111ds/GUI-JEV-REPO)
- Blogs (used to find primary sources, or for measured numbers nobody else publishes): [Mobilerun](https://mobilerun.ai/blog/posts/give-jev-access-to-mobile) · [Callstack](https://www.callstack.com/blog/exploring-jev-for-mobile-qa-with-agent-device) · [QApilot](https://qapilot-ai.hashnode.dev/we-tested-typesafe-ai-s-jev-on-screen-classification-20x-faster-153x-cheaper-and-noticeably-less-accurate) · [Katcher write-up](https://arthurkatcher.com/blog/benchmarking-jevs-box-tool)
- Model cards: [Laya](https://huggingface.co/convaiinnovations/laya) · [Jev-Omni](https://huggingface.co/akhilaaa3/Jev-Omni) · [OmniParser v2](https://huggingface.co/microsoft/OmniParser-v2.0)
