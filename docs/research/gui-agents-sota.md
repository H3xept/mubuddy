# Pixel-only GUI agents: state of the art for HIDPhone (as of 2026-12-08)

Scope: models and systems that act on a phone screen from screenshots alone, with a focus on what fits HIDPhone: one iPhone, ReplayKit JPEGs at about 1170x2532, a Bluetooth HID board, a model endpoint you can configure, and a goal of low time per step and few wrong taps. Every number names its source and date. Lines marked "Inference:" are my own conclusions. "Not found" means I looked and found nothing.

## 1. Summary (what matters for us)

1. **On iOS, pixel-only agents are much weaker than on Android.** iOSWorld (CMU, 2026-06, simulator, 133 tasks): the best agent reaches 51.9% when it also reads the XML tree, but frontier models score only 20–29% from pixels alone. About 70% of Claude Opus 4.6's vision-only failures come from the home screen and app switching ([iOSWorld][iosworld-site], [paper][iosworld]). Apple's own RL paper reports that frontier models score lower on iOS than on Android and blames the scarcity of iOS data ([2610.39264][apple]). AndroidWorld is saturated: 100% entries, and the sheet was archived in 2026-11 ([AW sheet][aw]).
2. **Cheapest accuracy win: give the planner a deterministic `open_app`.** In iOSWorld, a `launch_app` action fixes the home-screen failure mode ([iOSWorld][iosworld-site]). Gemini's mobile computer use has a built-in `open_app`/`list_apps` ([Gemini CU][gemini-cu]). Inference: on our side, `open_app(name)` = cmd+space, type the name, enter. It uses HID only and needs no model call.
3. **Grounding on mobile screens is close to solved; on dense or professional screens it is not.** ScreenSpot-v2 mobile is saturated: the top 10 score 94.6–97.2% ([SSv2 board][ssv2]). On ScreenSpot-Pro, open single models reach 73–77% and zoom or cascade systems reach 82–86% ([SS-Pro board][sspro]). MMBench-GUI L2 has an iOS split: MAI-UI-8B scores 97.1 (basic) and 90.0 (advanced) ([MAI-UI][maiui]).
4. **Best open-weight grounder for us: MAI-UI-8B** (Apache-2.0). It is the only top open grounder with a published iOS-split score at the top (above), plus SSv2 95.2, SS-Pro 65.8 (70.9 with zoom), and AndroidWorld 70.7 ([MAI-UI][maiui], [Qwen-UI-Agent T8][qwenui]). Runner-up: **GUI-Owl-1.5-8B** (MIT; SSv2 mobile text 97.4, icon 90.5; SS-Pro 71.1) and its fine-tune Indeed-UI-8B (SS-Pro 73.4, 81.0 with zoom) ([GUI-Owl-1.5][guiowl], [SS-Pro board][sspro]). The strongest grounder overall, Qwen-UI-Agent-27B (SS-Pro 76.6), has no released weights ([2607.28227][qwenui]).
5. **Best hosted model for pixel-only iPhone: Gemini through Gemini Computer Use.** It is the only hosted computer-use API with a mobile environment, mobile actions, and custom-function support ([Gemini CU][gemini-cu]). Gemini-3.1-Pro has the best iOSWorld score reported in the Apple paper, 39.5, against 19.5 for Qwen3.8-27B, and 60.8 on AndroidWorld ([2610.39264][apple]). For speed and cost the candidates are the Flash models: Midscene with Gemini-3.5-Flash reaches 93.1% on AndroidWorld from screenshots alone ([AW sheet][aw]), and Gemini 3.8 Flash costs $0.75 in / $3.75 out per MTok until 2026-12-31 ([Gemini pricing][gemini-price]).
6. **Systems beat single models.** On MobileWorld, ColorGUI (planner/verifier plus a 27B operator) leads at 83.76 (2026-11-13), above the end-to-end Qwen-UI-Agent at 82.1. Most AndroidWorld 95–100% entries are multi-model harnesses ([MobileWorld][mobileworld], [AW sheet][aw]).
7. **Typed "System 1" decisions already exist without decoding.** GUI-Decisions reads action, x and y as next-token distributions at fixed slots: 65 ms per step (2B) against 323 ms for normal decoding, and 190 ms (31B) against 472–546 ms ([GUI-Decisions-2B][gd2], [-31B][gd31]). GUI-JEPA scores candidate actions 2.8–4.0x faster than a 7B VLM ([2610.36877][jepa]). This is close to the "Jev" idea.
8. **Removing model calls saves the most time.** Trace and skill reuse cuts about 80% of tokens with at least 1.5–2x speedups, and 70–80% of actions are reused on real devices ([2610.31712][rrr]). Next come inference tricks of 2.4–3.5x (speculative decoding, cross-step reuse), multi-action outputs (up to 51% fewer calls), and prefix caching (30%) (§3).
9. **iOS data is scarce, but transfer evidence exists.** A grounder trained on Android scores 66.7 on iPhone, against 84.1 when trained on iPhone ([Ferret-UI 2 T4][ferret2]). Android fine-tuning still helps iOS grounding (+4.96 pts) ([TransBench][transbench]). Apple built an internal 3B iOS grounder that scores above 90% on held-out data ([2610.39264][apple]). Inference: plan to fine-tune a grounder on our own iPhone screenshots.
10. **Every real-iPhone HID project uses a *relative* mouse through AssistiveTouch** and closes the loop by finding the cursor in the frame: 1–3 s per tap for Ghosthand, and 89 ms with local computer vision for Tapveo ([Ghosthand][ghosthand], [Tapveo][tapveo], [Espressif][espressif]). If our board really places the pointer at absolute x,y, it removes that loop. Verify it in the spike.

## 2. Comparison table

Benchmark keys: SSv2-M = ScreenSpot-v2 mobile (text/icon, or the average when only one value is given); SS-Pro = ScreenSpot-Pro (single pass, then "z" with zoom); AW = AndroidWorld success rate; AC-H = AndroidControl-High; MW = MobileWorld GUI-only. "n/f" = not found in the sources opened. Dates are the source dates listed in §5.

| Model / system | Kind | Size | Licence / weights | SSv2-M | SS-Pro | AW | AC-H | Other mobile / iOS | Latency evidence | iOS in train / eval |
|---|---|---|---|---|---|---|---|---|---|---|
| Qwen-UI-Agent-27B [qwenui] | e2e agent | 27B (also 4B, 35B-A3B) | **no weights found** | SSv2 overall 97.5 | 76.6 / z81.5 | n/f | n/f | MW 82.1; MMGUI-L2 92.6; MW-Real 92.2 | ~40% of outputs are batched actions | n/f |
| UI-Venus-2-27B / 9B [venus2] | e2e | 27B / 9B | 9B released, **licence pending** | n/f | 74.1 / 73.0 | 84.0 / 80.2 | n/f | MW 76.1 / 65.8 | n/f | n/f |
| Holo3.1-35B-A3B / 9B / 4B [holo31] | e2e + grounding | 35B-A3B MoE, 9B, 4B, 0.8B | Apache-2.0 | n/f | n/f (3.1 base); Duvo LoRA 72.9 | 79.3 / 71 / 71 | n/f | mobile env new in 3.1 | NVFP4 568 tok/s on DGX Spark; step 6.8 s → 3.3 s | n/f |
| MAI-UI-8B / 32B / 2B [maiui] | e2e + grounding | 8B / 32B / 2B (235B-A22B unreleased) | 2B and 8B Apache-2.0 | SSv2 95.2 (8B), 96.5 (32B) | 65.7 / z71.9 (8B); 67.9 (32B) | 70.7 / 73.3 / 49.1 | 69.1 / 75.5 / 67.3 | **MMGUI-L2 iOS** 97.1/90.0 (8B), 97.1/92.4 (32B); MW 27.5 / 36.2 | device-cloud: −42.7% cloud calls | iOS eval yes (MMBench-GUI) |
| GUI-Owl-1.5-8B / 32B / 4B / 2B [guiowl] | e2e + grounding | 2–32B | MIT | 97.4/90.5 (8B), 97.1/92.6 (32B), 95.1/93.1 (4B) | 71.1 / z77.8 (8B) [qwenui] | 69.0–71.6 (8B), 69.4 (32B), 67.9 (2B) | n/f | MW 43.9 (32B) | vLLM, max 3.07 MP | n/f |
| Indeed-UI-32B / 8B [indeed] | grounder (from GUI-Owl-1.5) | 32B / 8B | 32B Apache-2.0; 8B on ModelScope | SSv2 95.8 (32B) | 73.3 / z82.7; 73.4 / z81.0 | n/f | n/f | – | zoom = extra call | n/f |
| KV-Ground-8B [sspro] | grounder | 8B | **CC-BY-NC-SA** | n/f | z80.5 | – | – | – | – | n/f |
| Manina-4B-HD-1.0 [manina] | grounder, single-pass head | 4B (Qwen3.5-4B) | **research only, no commercial use** | **96.81** (99.31 text / 93.36 icon) | n/f | – | – | **iOSWorld vision-only 26.3%** with a GPT-4o planner | ~300 ms warm (ZeroGPU), ~650 ms stock transformers; hosted "Lite" 84 ms locate on A100 | iOS eval yes |
| GUI-Decisions-2B / 31B [gd2][gd31] | typed slot-reading policy | 2B (GUI-Owl-1.5) / 31B (Gemma-4) | MIT / Apache-2.0 | SSv2 all 77.0 (2B), 86.9 (31B) | n/f | – | – | AGUVIS step acc 0.626 / 0.650 | **65 ms** (2B), **190 ms** (31B bf16), 146–152 ms (NVFP4) on 1 RTX PRO 6000 | n/f |
| Holo2-8B / 4B / 30B-A3B [sspro][ssv2] | grounder / agent | 4–235B | open (HF) | 94.6 (8B), 95.3 (4B), 96.4 (30B) | 58.9 (8B); agentic 71.4 | n/f | n/f | – | – | n/f |
| UI-TARS-2 [uitars2] | e2e | n/f | n/f | n/f | n/f | 73.3 | n/f | – | – | n/f |
| UI-TARS-1.5 / -7B [sspro][guiowl] | e2e | 7B open | Apache-2.0 (7B) | 96.9/89.1 (UI-TARS-7B) | 61.6 (1.5), 35.7 (7B) | n/f | n/f | MMGUI iOS 88.5/69.4 (1.5-7B) [maiui] | HF transformers bf16, 5 screenshots, H200: >15 s/step [guikv] | n/f |
| GTA1-32B / 7B [sspro][guiowl] | grounder | 32B / 7B | open (HF) | 98.6/89.1 / 99.0/88.6 | 63.6 / 55.5 | – | – | MMGUI iOS 96.2/88.2 (32B) | – | n/f |
| Jedi-7B [guiowl] | grounder | 7B | n/f | 96.9/87.2 | n/f | – | – | – | – | n/f |
| Ferret-UI Lite [ferretlite] | e2e, on-device | 3B | n/f | SSv2 overall 91.6 | 53.3 | 28.0 | n/f | – | designed for on-device | Apple; n/f |
| AutoGLM-Phone-9B [aw] | e2e (a11y + screenshot) | 9B | MIT | n/f | n/f | 80.2 (uses a11y) | n/f | – | – | n/f |
| OS-Atlas-7B / UGround-V1-7B / ShowUI-2B / Aria-UI [ssv2][sspro] | older grounders | 2–7B | open | 85.4 / 74.9 / 85.0 / n/f | 18.9 / 31.1 / 7.7 / 11.3 | – | – | MMGUI iOS OS-Atlas 74.8/48.8, UGround 92.7/70.9 | – | n/f |
| **Gemini-3.1-Pro** [apple][mobileworld] | hosted | – | closed | n/f | n/f | 60.8 (Apple harness) | n/f | **iOSWorld 39.5** (Apple harness); MW 58.1 | n/f | eval yes |
| Gemini-3.5-Flash [apple][aw] | hosted | – | closed | n/f | n/f | 57.8 (Apple); 93.1 (Midscene harness) | n/f | iOSWorld 12.9 (Apple) | n/f | eval yes |
| GPT-5.6-Sol / GPT-5.5 [mobileworld] | hosted | – | closed | n/f | n/f | 100 (FluizAI harness) [aw] | n/f | MW 70.1 / 62.4 | GPT-5.5 needs long edge < 2000 px | n/f |
| Claude Opus 4.6 / 4.7 [iosworld][mobileworld] | hosted | – | closed | n/f | 17.1 (old Claude CU) | n/f | n/f | iOSWorld vision-only 26.3 (4.6); MW 56.4 (4.7) | n/f | eval yes |
| Kimi-K3 [mobileworld][blolabel] | hosted | n/f | n/f | n/f | n/f | n/f | n/f | MW 74.4; Blolabel iPhone (tree + image) 96.6%, 66 s/task | 66 s/task | eval yes (Blolabel) |
| Apple planner + 3B iOS grounder [apple] | system | 8B + 3B | internal | – | – | 31.9–32.8 | – | iOSWorld 9.8 (GiGPPO); UINavBench 28.4–32.4 | – | **trained on in-house iOS trajectories** |

Table notes: "SSv2 overall" means the paper reported only the overall SSv2 score. MMGUI = MMBench-GUI L2. AW values from different harnesses are not comparable.

## 3. Per-item notes

### 3.1 Benchmarks and leaderboards

- **AndroidWorld** ([official sheet][aw], archived 2026-11 as saturated). Top entries are at 100%: FluizAI (gpt-5.6-sol), Kirk, MobileRun (GPT-6 Astra), AGI-0 (screenshot-only), and agent-qa. Most of them read the accessibility tree as well as the screenshot. Below them: Artemis 99.1 (Gemini 3.7 Flash + Robotics ER 2), Seed1.8-GUI 97.4 (screenshot), Midscene.js + Gemini-3.5-Flash 93.1 (screenshot), Surfer2 (o3 + Holo1.5-72B) 87.1, AutoGLM-Mobile 9B 80.2 (a11y), AgentProg (Gemini 2.5 Pro + UI-TARS-1.5) 78.0, MAI-UI-235B 76.7, Gemini 2.5 CU 69.7. **The top entries are planner+grounder or harness systems, not single models.**
- **MobileWorld GUI-only** ([leaderboard][mobileworld]; 117 tasks, 50 steps). ColorGUI 83.76 (2026-11-13; Qwen3.8-27B planner/verifier + ColorGUI-27B operator), Qwen-UI-Agent 82.1 (end to end), seek-use / DeepSeek V4.1 Flash 77.78 (several actions per planner cycle plus an app knowledge base), Kimi-K3 74.4, Wuying-Mobile-27B 73.5, Micar (Sonnet 5.5 planner + MiMo flash executor) 70.9, GPT-5.6-Sol 70.1, MagicGUI 66.7, KnowAct-GUIClaw (skills and memory from earlier MobileWorld runs) 64.1, Seed-2.0-Pro 63.2, GPT-5.5 62.4, Gemini-3.1-Pro 58.1, Claude Opus 4.7 56.4 (keeps only 1 image of history), GUI-Owl-1.5-32B 43.9, MAI-UI-32B 36.2, MAI-UI-8B 27.5, Qwen3-VL-8B 9.4. UI-Venus-2-27B self-reports 76.1 ([card][venus2]).
- **ScreenSpot-Pro** ([board][sspro], updated 2026-11-10, 101 entries; desktop and professional apps, not mobile). Top: GAMA-Cascade 85.7 (tuned on the test set; not comparable), GroundCascade (Indeed-UI-32B + KV-Ground-8B) 85.1, Indeed-UI-32B with zoom 82.7, Indeed-UI-8B with zoom 81.0, KV-Ground-8B with zoom 80.5, Holo2-235B agentic 78.5, MAI-UI-32B (MVP) 77.5, DVB-Fovea (Qwen3.8-27B + Holo1.5-3B + Qwen3.5-9B) 74.4. Best single pass without zoom: Indeed-UI-8B 73.4 and Indeed-UI-32B 73.3. **The top entries are cascades or zoom systems** that make 2.6 model calls per example on average (GroundCascade).
- **ScreenSpot-v2 mobile** ([board][ssv2]). UI-Venus-72B 97.2, Holo1.5-72B 96.9, Manina-4B-HD 96.8, Duvo-Eye-1 96.6, Holo2-30B-A3B 96.4, Holo1.5-7B 95.8, Holo2-4B 95.3. The mobile split mixes iOS and Android screenshots: in a partial pull of the HF copy, 101 iOS rows against 199 Android rows ([HF dataset][ssv2data]). It is saturated, and a 1-point gap is about 5 elements out of 501.
- **iOSWorld** ([site][iosworld-site], [arXiv 2606.09764][iosworld]; 2026-06; Apache-2.0). 133 tasks across 26 SwiftUI apps in the iOS simulator. The vision-only action set is tap_xy, type, swipe, home, wait and stop, with coordinates on a 0–1000 grid and images capped at 1536 px. Results:
  - The best overall score is Opus 4.6 with vision+XML at 51.9%. Vision-only frontier models score 20–29%, and Opus vision-only scores 20% on multi-app tasks and 9% on memory tasks.
  - Qwen3.5-35B-A3B scores 13% vision-only, and about half of its failures are loops.
  - GPT-5.4 Mini does *better* vision-only (26%) than with XML (16%).
  - Manina-4B-HD + GPT-4o reaches 26.3% vision-only ([2612.00985][manina]).
- **Apple's iOS evaluation** ([2610.39264][apple]). Results on UINavBench / iOSWorld / AndroidWorld:

  | Model | UINavBench | iOSWorld | AndroidWorld |
  |---|---|---|---|
  | Gemini-3.1-Pro | 32.4 | 39.5 | 60.8 |
  | Gemini-3.5-Flash | 28.4 | 12.9 | 57.8 |
  | Qwen3.8-27B | 19.6 | 19.5 | 49.1 |
  | UI-TARS-72B | 11.0 | n/a | 46.6 |

  Note that Gemini-3.5-Flash scores 57.8 on Android but only 12.9 on iOS. The environments are cloud iOS VMs driven over VNC: 512 run in parallel, and a snapshot reset takes 10 s.
- **Blolabel** ([site][blolabel]; physical iPhone on iOS 26; reads the accessibility tree *and* the screenshot, so it is not pixel-only; 58 tasks). Kimi K3 96.6% (66 s/task); Gemini 3.1 Pro 93.1% (47 s, $0.023/task); DeepSeek v3.2 93.1% ($0.003); GPT-5.1 91.4% (38 s, $0.009); Opus 4.8 91.4% (47 s, $0.076). No pair of models differs significantly. Adding the image adds 35% to the cost. Apple's first-party apps expose a good accessibility tree; third-party apps expose a poor one. A first run failed because the image had been downscaled to 235x512. This is a measured community benchmark, not a paper.

### 3.2 Open-weight models

- **MAI-UI** ([2512.22047][maiui]; Tongyi). Sizes 2B, 8B, 32B and 235B-A22B; the 2B and 8B weights are Apache-2.0 ([HF][maiui-hf]).
  - AndroidWorld: 49.1 / 70.7 / 73.3 / 76.7 for 2B / 8B / 32B / 235B. AC-High: 67.3 (2B), 69.1 (8B), 75.5 (32B). GUI-Odyssey: 83.4 (32B).
  - MMBench-GUI L2 iOS (basic/advanced): 8B 97.1/90.0, 32B 97.1/92.4, 2B 95.2/85.2. For comparison: Qwen3-VL-8B 95.2/82.4, UI-TARS-1.5-7B 88.5/69.4.
  - In device-cloud collaboration, the on-device model gains 33% and cloud calls drop 42.7%. Online RL scaled from 32 to 512 environments adds 5.2 points.
- **GUI-Owl-1.5 / Mobile-Agent-v3 line** ([2602.16855][guiowl]; MIT; based on Qwen3-VL; 2B/4B/8B/32B, each as instruct and thinking).
  - AndroidWorld: 8B-Thinking 71.6.
  - SSv2 mobile text/icon: 8B 97.4/90.5, 4B 95.1/93.1.
  - Validated deployment: vLLM on an A100 with up to 3,072,000 pixels.
  - It is the base for Indeed-UI, KV-Ground-8B and GUI-Decisions-2B.
- **Qwen-UI-Agent** ([2607.28227][qwenui]; MAI-UI team, 2026-07-30). Sizes 4B, 27B and 35B-A3B; no weights on HF.
  - Grounding Table 8 (SS-Pro, zoom in brackets / SSv2 / MMGUI-L2): 27B 76.6 (81.5) / 97.5 / 92.6; 4B 67.8 (74.0) / 94.9 / 87.9. Baselines: Qwen3.5-4B 59.1 / 94.3; MAI-UI-8B 65.8 (70.9) / 95.2.
  - About 40% of outputs are batched actions (computer use). The paper names latency as the main obstacle.
- **UI-Venus-2** ([2609.00028][venus2]; Ant, 2026-08). The 9B base is Qwen3.5-9B; licence "pending final confirmation" ([HF card][venus2-hf]). AndroidWorld 80.2 (9B) and 84.0 (27B). The Qwen3.5-9B base scores 57.8 on AndroidWorld, so the fine-tune adds 22.4 points.
- **Holo3.1** ([H Company][holo31]; 2026-06-01; Apache-2.0; base Qwen3.5/3.6). Sizes 0.8B, 4B, 9B and 35B-A3B.
  - AndroidWorld: 35B-A3B 79.3 (Holo3: 67); 4B and 9B 71 (from 58).
  - Quantised weights: FP8, NVFP4, Q4 GGUF.
  - DGX Spark throughput: BF16 326 tok/s, FP8 404, NVFP4 568 (12k input, 1k output, three 1080p images, concurrency 1). Step time fell from 6.8 s to 3.3 s with harness optimisation plus NVFP4. Throughput is 5.5 req/min on an M4 Pro (Q4) and 18.1 on a Spark (NVFP4).
  - Duvo Eye-1 = Holo-3.1-35B-A3B + a rank-64 LoRA, 1 epoch on 14.9k synthetic rows: SS-Pro 72.9, SSv2 95.05 ([board][sspro]).
- **Manina-4B-HD-1.0** ([card][manina-hf], [2612.00985][manina]; 2026-12-01; base Qwen3.5-4B).
  - It predicts box, point and confidence with a spatial head in **one forward pass**, so it decodes no coordinate tokens. Visual budget: ≤1,280 tokens at 32 px per token.
  - SSv2 mobile 96.81%. With the same budget, the Qwen3.5-4B base scores 95.21%, and the fine-tune cuts icon errors by 36.4%.
  - The licence forbids commercial use, including in a "mobile application". The hosted "Lite" version answers in 84 ms (locate) and 113 ms (act), P50 on an A100, at $0.0003 per call (vendor numbers). Inference: the HD weights are good for evaluation only, not for shipping.
- **GUI-Decisions** ([2B card][gd2], [31B card][gd31], [blog][gd-blog]; 2026-10). A LoRA that turns a computer-use step into fixed slots (`action x y x2 y2 key sdir samt`), each read as a distribution over 256 coordinate bins in one forward pass. Measured with vLLM 0.30 on one RTX PRO 6000, cold screenshots:
  - 2B: 65 ms for the lazy slots, against 194 ms for decoding JSON at 1 MP and 323 ms at native resolution.
  - 31B: 190 ms in bf16, 146–152 ms in NVFP4, against 472–546 ms for JSON.
  - Accuracy is unchanged or slightly better: ScreenSpot 0.770 against 0.645 for the 2B.
  - Inference: this is the published form closest to a "Jev"-style typed decision over a fixed operation set, and it skips the separate element-list stage.
- **GUI-JEPA** ([2610.36877][jepa]; 2026-10-27). Decoder-free: it scores *candidate* actions in a JEPA latent space. On AndroidControl it runs 2.8–4.0x faster than a fine-tuned Qwen2.5-VL-7B and reaches 86–92% of its in-distribution accuracy with 6% of the parameters. The candidates come from the accessibility tree; on iOS, the screen parser would have to supply them.
- **Older models, in brief.**
  - UI-TARS-2 scores AndroidWorld 73.3 ([2509.02544][uitars2]). UI-TARS-1.5-7B is Apache-2.0 ([HF][uitars15]).
  - Ferret-UI Lite 3B (Apple) scores SSv2 91.6, SS-Pro 53.3 and AndroidWorld 28.0 ([2509.26539][ferretlite]).
  - OS-Atlas-7B, UGround-V1-7B, ShowUI-2B and Aria-UI are superseded (SS-Pro 7.7–31.1) ([board][sspro]).
  - AutoGLM-Phone-9B is MIT ([AW sheet][aw]).
  - Magma, InfiGUI and LLaDA-UI: not studied. LLaDA-UI is a 16.7B diffusion VLM agent that beats Qwen3-VL-8B on 4 of 6 GUI benchmarks ([2609.13287][llada]).

### 3.3 Hosted computer-use APIs

| API | Mobile support | Custom action space | Coordinates / image | Price ($/MTok in/out) |
|---|---|---|---|---|
| **Gemini Computer Use** ([docs][gemini-cu]; GA 2026-10-30) | **yes**: `mobile` environment with open_app, list_apps, click, long_press, drag_and_drop, type, press_key, go_back, wait, take_screenshot. "Android-optimized". | **yes**: `excluded_predefined_functions` plus custom functions | 0–999 normalised grid | 4 Carbon $4/$20; 4 Neon $3/$15; 4 Hydrogen $1.50/$7.50; 3.8 Flash $0.75/$3.75 (until 2026-12-31, then $1.50/$7.50); 3.5 Flash-Lite $0.30/$2.50 ([pricing][gemini-price]) |
| **Claude computer use** ([docs][claude-cu]) | no mobile environment (desktop-oriented) | yes: custom tools next to `computer_toolset_20260801` (17 members including zoom and batched actions) | Opus 4.7+ take up to 2,576 px long edge and 4,784 visual tokens, each token a 28 px square → 1170x2532 fits natively at about 3,822 tokens ([vision][claude-vision]) | Opus 5.5 $4/$20, Sonnet 5.5 $2/$10, Haiku 5.5 $0.10/$0.50, Opus 4.8 $5/$25, Fable 5.2 $8/$40 ([pricing][claude-price]) |
| **OpenAI computer tool** ([docs][oai-cu]; GA) | browser and desktop only | fixed action set (click, double_click, drag, move, scroll, keypress, type, wait, screenshot), batched actions, `detail:"original"` | pixel coordinates | gpt-6.2-sol $2/$10, gpt-6.2-astra $8/$40, gpt-6-astra $10/$50 (standard, short context) ([pricing][oai-price]) |

Inference: per-step cost of an image-only prompt.
- Sonnet 5.5: about 3.8k image tokens ≈ $0.008 input per step.
- Gemini Flash: the tokens per image at our size are not found, so I cannot compute a figure.
- Midscene estimates about 729 grounding steps per $1 for gemini-3.8-flash and about 4,141 per $1 for qwen3.8-flash ([Midscene README][midscene]; vendor estimate).

Measured hosted latency per step on mobile: **not found**. The closest figure is whole-task time on Blolabel: 38–66 s per task ([blolabel]).

### 3.4 Architectures for speed and accuracy, with measured effects

Ranked by measured effect on time per step or per task:

| # | Technique | Measured effect | Source |
|---|---|---|---|
| 1 | **Replay recorded traces and skills** (do not call the model) | About 80% fewer LLM tokens across 5 agents on AndroidWorld; ≥1.5x faster; on real Android/HarmonyOS 70.7–79.8% of actions reused, >2x faster | [Reuse/Rewrite/Reject 2610.31712][rrr] |
| 1b | Compiled skills | Replay 2.4x faster than full LLM execution; 49% fewer LLM calls; 85.3% success (+23 pts) | [SkillDroid 2604.14872][skilldroid] |
| 1c | Partial-match memory reuse | +10.3 pts success on AndroidWorld, +25.0 on SPA-Bench (accuracy, not speed) | [DeltaReplay 2610.11707][deltareplay] |
| 1d | Verified program store | Store-time verification worth 1.75–2.6 tasks per benchmark; the retriever type did not matter | [PreAct 2606.17929][preact] |
| 2 | **Read the decision instead of decoding it** | 2B: 65 ms against 323 ms per step (~5x); 31B: 190 ms against 472–546 ms (~2.7x) | [GUI-Decisions][gd2] |
| 2b | Candidate scoring with no decoder | 2.8–4.0x faster than a 7B VLM agent; 86–92% of its accuracy | [GUI-JEPA][jepa] |
| 2c | Single-pass localisation head | 84 ms locate (hosted, vendor); ~300 ms on ZeroGPU | [Manina][manina-hf] |
| 3 | **Reuse computation across steps** (cached encoder states, KV, and the previous step's response as a draft) | Up to 3.39x on offline benchmarks and 3.49x online on OSWorld; no training | [GUIFlow 2610.34959][guiflow] |
| 3b | GUI-specific speculative decoding plus history pruning | Decoding up to 3.35x faster; pruning 90% of history visual tokens keeps 96.8% of accuracy | [SpecGUI 2611.36290][specgui] |
| 3c | Start the next step while the action executes | 1.63–2.36x per action step on device | [PastForward 2609.32166][pastforward] |
| 3d | On-device engine (prefix reuse plus schema-guided speculation) | Prefill 2.6x and decode 2.5x faster; end to end 2.4x; < 1 pt success loss | [MobiInfer 2611.08496][mobiinfer] |
| 4 | **Weak model acts, strong model reviews** | Strong-model tokens −87.8% (OSWorld 2.0); 1.27x faster; −2.24 pts | [HybridSpec-CUA 2612.00870][hybridspec] |
| 4b | Step-level speculation judged against the screenshot | A 2B draft judged by Vanguard matches or beats its 8B target, which writes only a minority of steps | [Vanguard 2611.23917][vanguard] |
| 4c | Device-cloud split | Cloud calls −42.7%; on-device +33% | [MAI-UI][maiui] |
| 5 | **Several actions per call** | Up to 51% fewer LLM queries (UFO², Windows UIA validation); about 40% of Qwen-UI-Agent outputs are batched | [UFO² doc][ufo2], [Qwen-UI-Agent][qwenui] |
| 6 | Intent routing plus task memory (2B on-device) | 2.0x fewer VLM calls, 2.3x fewer tokens, 1.8x lower latency, success 57% → 71% | [AgOS 2612.02758][agos] |
| 7 | Quantisation | Holo3.1-35B-A3B NVFP4 568 tok/s against BF16 326 (1.74x) | [Holo3.1][holo31] |
| 8 | Prefix caching (vLLM) | 10-step run 13.55 s → 9.48 s (−30%), all of it from faster time to first token | [rdiachenko blog][rdiachenko] (measured blog) |
| 9 | Fewer history screenshots | Re-encoding full screenshots inflates prompts within a few steps; non-weight state can exceed the weights in VRAM | [AgOS 2612.02758][agos] |

Accuracy-side evidence:
- **Planner + grounder** splits lead every leaderboard, as §3.1 shows. Apple's ablation with an SFT planner scored UINavBench 12.7 with the 3B iOS grounder, 14.7 with Gemini-3.5-Flash, and **16.7** with the 3B grounder plus Flash for swipes ([2610.39264][apple]).
- **Verification and reflection**: ColorGUI's planner/verifier tops MobileWorld ([mobileworld]). A 2026 survey says the cost of verifiers is rarely reported honestly ([2609.02309][survey]). The Qwen3.8 card warns that lower reasoning effort can *increase* total task time because of retries ([HF][qwen38]).
- **Resolution**:
  - Claude takes our native screenshot without resizing ([claude-vision]).
  - GPT-5.5 needs a long edge under 2000 px on MobileWorld ([mobileworld]).
  - Blolabel's 235x512 downscale broke its results ([blolabel]).
  - Manina trains for 1,280 visual tokens and its "Lite" version uses 640 ([manina-hf]).
  - Inference: at 32 px per token, a Qwen3.5-family model sees 1170x2532 as about 37x80 ≈ 2,960 tokens. Halving each side gives about 740 tokens.

Not found: published, measured "stream the action before the reasoning" results for GUI agents, beyond slot reading (#2) and the fact that action-first output formats are common.

### 3.5 Fine-tuning data and recipes

| Dataset | Size | Licence | iOS |
|---|---|---|---|
| AndroidControl [androidcontrol] | 15,283 demonstrations, 14,548 unique tasks, 833 apps; high- and low-level instructions plus a11y trees | not stated in the README (GCS bucket) | no |
| AitW [aitw] | 715,142 episodes, 5.69M examples, 30,378 prompts | not stated in the README | no |
| AitZ [aitz] | 18,643 screens, 2,500+ instructions, CoAT labels | not found | no |
| GUI-Odyssey [odyssey] | 8,334 cross-app episodes, 15.3 steps on average, 6 devices, 212 apps | CC-BY-4.0 ([HF][odyssey-hf]) | no |
| AMEX [amex] | 104k screenshots, 3 levels of annotation | CC-BY-4.0 ([HF][amex-hf]) | no |
| OS-Atlas data [osatlas-hf] | large grounding corpus | Apache-2.0 | n/f |
| Aguvis stage 1/2 [aguvis1] | grounding plus trajectories | Apache-2.0 | n/f |
| **MONDAY** [monday] | 20,320 sequences, 312,754 frames, 2,479 apps, from YouTube; touch 79.8%, scroll 8.5% | licence field empty on HF | **about 50% iOS videos** |
| Ferret-UI 2 data [ferret2] | 112k iPhone images (elementary tasks) | not released (Apple) | yes |
| TransBench [transbench] | 1,459 seed screenshots, 429 of them iOS | see repo | yes |
| Apple in-house iOS trajectories [apple] | 1st- and 3rd-party apps, human | internal | yes |

**Android-to-iOS transfer evidence:**
- Ferret-UI 2, Table 4 (grounding): train on iPhone, test on iPhone = 84.1; train on Android, test on iPhone = **66.7**; train on iPhone, test on Android = 63.1 ([2410.18967][ferret2]).
- TransBench: fine-tuning Aria-UI on 5k Android samples raised iOS accuracy by 4.96 pts, against 4.42 pts for 5k iOS samples ([2505.17629][transbench]).
- Apple needed an iOS-specific grounder ([2610.39264][apple]).
- Inference: our own iPhone screenshots are the highest-value fine-tuning data, and mixing in Android data is still useful.

**Recipes and gains:**
- Duvo: a rank-64 / alpha-128 LoRA, 1 epoch on 14.9k synthetic rows, on Holo-3.1-35B-A3B ([sspro]).
- GUI-Decisions: a slot-reading LoRA trained on 5,000 AGUVIS steps plus Wave-UI ([gd31]).
- Manina: full fine-tune of Qwen3.5-4B (method in [2612.00985][manina]); it cuts mobile icon errors by 36.4% against its base.
- UI-Venus-2-9B gains 22.4 AndroidWorld points over Qwen3.5-9B ([venus2]).
- GPU hours: **not found** in the sources opened.

### 3.6 Real iPhones driven through HID or pixels

| Project | Eyes | Hands | Reported numbers |
|---|---|---|---|
| Ghosthand [ghosthand] | AirPlay to a Raspberry Pi | Pi as a BT mouse+keyboard, AssistiveTouch | **1–3 s per tap**: the pointer "can only move relatively and it accelerates", so it moves, finds the yellow ring, corrects, then clicks. Error about 0.5 pt. Calibrated per movement size on an iPhone 15 Pro Max. Default model gemini-flash. |
| ESP32 iPhone Agent / Handsy [espressif][manina-gh] | AirPlay into an ESP32-S3; mirror 480x1040, up to 5 fps | USB or BLE HID (relative), AssistiveTouch | Moves paced as 10 counts every 8 ms because iOS accelerates by report speed; re-homing into a corner; the app finds the pointer in the frame before a precise tap; planner/actor loop with any OpenAI-compatible model |
| await-ovo/esp32-iphone-agent [awaitovo] | ScreenCaptureKit on the phone (similar to our ReplayKit) | BLE HID | Uses the Midscene SDK; pointer calibration converts screenshot coordinates into relative moves |
| Tapveo Core [tapveo] | AirPlay + Rust CV tracking the cursor, 6.8 ms per frame | USB/BLE HID at 71 Hz | 89 ms reaction; **192 ms per target**; error 0.1–1.3 pt; "cloud VLM agents 1,000–5,000 ms per step" (vendor) |
| esp32-streamshot [streamshot] | on-demand pictures | ESP32-S3 BLE | 417–821 ms for input plus capture, excluding the model; "Relative HID is not absolute touch" |
| iphone-agent-harness [harness] | Safari screen capture | ESP32 BLE HID via WebRTC | Reuses screenshot file IDs with DeepSeek and Claude |
| minitap mobile-use [minitap] | — | — | Claims 100% on AndroidWorld; **physical iOS not supported** (simulator only, a11y) |

Limits iOS imposes on mirroring: no passcode entry, Apple Pay or DRM video; mirroring stops when the phone locks ([espressif]). Not found: Switch Control or macOS iPhone Mirroring agents with published numbers.

### 3.7 Serving the best open models

- **Holo3.1-35B-A3B** on a DGX Spark: BF16 326, FP8 404, NVFP4 568 tok/s, measured with 3x1080p images and 12k input tokens ([holo31]).
- **Holo3.1-4B** on a 16 GB RTX 5070 Ti (vLLM, BF16): 9.64 GiB of weights; about 1,000 tokens per 1280x800 screenshot; 11.6 ms per token as the bandwidth lower bound; 64 tokens per step; 10 steps in 9.48 s with prefix caching, so **about 0.95 s per step**. 8 concurrent agents produced fewer tokens per second than 4 ([rdiachenko]; measured blog).
- **GUI-Owl-1.5-2B / Gemma-4-31B with slot reading** on an RTX PRO 6000 (vLLM 0.30): 65–93 ms (2B) and 146–190 ms (31B) per step, images capped at 1 MP. The 31B needs 62 GB in bf16 ([gd2], [gd31]).
- **UI-TARS-1.5-7B** with HF transformers (bf16, FlashAttention 2), 5 screenshots, on an H200: more than 15 s per step on average, OSWorld-Verified ([GUI-KV][guikv]). Even with 8B models on an A100, steps take "several seconds" ([SpecGUI][specgui]).
- **MAI-UI-8B and GUI-Owl-1.5-8B**: vLLM recipes exist ([maiui-hf], [guiowl-hf]); measured time per step at 1170x2532 is **not found**.

Inference: at our resolution, prefill takes about 3k image tokens, while a single-action output is 20–60 tokens. An 8B model on one H100-class GPU should therefore sit in the few-hundred-ms range per step. The spike must measure this.

## 4. Open questions and a 1-day spike

Open questions:
1. Does our board send **absolute** pointer reports that iOS honours exactly, or does AssistiveTouch still apply acceleration? Every public project uses a relative mouse plus visual correction (§3.6).
2. How large is the iOS grounding gap on *our* screens? (Ferret-UI 2 suggests up to 17 points for Android-only training.)
3. Is a separate "screen parser → element list → Jev" stage worth its latency, or should Jev read slots directly from pixels (GUI-Decisions style)?
4. Gemini CU's mobile env is "Android-optimized": does it work on iOS screenshots with our custom functions (`home`=cmd+h, `spotlight_open_app`)?
5. Image tokens per 1170x2532 frame for Gemini: not found.

1-day spike (measure, do not build):
- **Data**: 150 ReplayKit frames from 15 apps (first-party and third-party, light and dark mode, keyboard up), each with 2–3 natural-language targets and hand-labelled boxes, giving about 400 items.
- **Grounding accuracy** (point inside box):
  - Open: MAI-UI-8B, GUI-Owl-1.5-8B, Holo3.1-4B/9B, UI-Venus-2-9B; Manina-4B-HD as a research reference only.
  - Hosted: Gemini 3.8 Flash and 3.1 Pro (CU mobile env), Sonnet 5.5, and gpt-6.2-sol.
  - Report the icon and text splits separately.
- **Latency**: on one rented H100/RTX PRO 6000 with vLLM, measure p50/p90 time to first token, total time per call, and tokens out, at native, half and 1 MP resolution, with prefix caching on and off. For hosted models, measure the same from the iPhone over LTE and Wi-Fi.
- **Pointer**: 50 taps on 44-pt and 24-pt targets through the board, recording hit rate and time from command to settled frame.
- **Loop**: 10 scripted tasks (Settings toggle, Spotlight open_app, compose a message, scroll a list), comparing a single hosted CU model with a hosted planner plus local grounder. Record steps, wrong taps, and seconds per task.
- **Decide**: choose the grounder by icon accuracy per 100 ms, and decide whether the element list (screen parser) earns its latency.

## 5. Sources (opened; dates are publication or last-update dates)

[iosworld]: https://arxiv.org/abs/2606.09764 "iOSWorld, arXiv 2606.09764, 2026-06"
[iosworld-site]: https://iosworld.io/ "iOSWorld site, 2026"
[apple]: https://arxiv.org/abs/2610.39264 "Apple iOS agent RL, arXiv 2610.39264, 2026-10"
[blolabel]: https://www.blolabel.ai/ "Blolabel physical-iPhone benchmark, 2026"
[aw]: https://docs.google.com/spreadsheets/d/1cchzP9dlTZ3WXQTfYNhh3avxoLipqHN75v1Tb86uhHo/edit?gid=0#gid=0 "AndroidWorld leaderboard, archived 2026-11"
[mobileworld]: https://tongyi-mai.github.io/MobileWorld/ "MobileWorld leaderboard, 2026-11"
[sspro]: https://gui-agent.github.io/grounding-leaderboard/ "ScreenSpot-Pro/v2 leaderboard, updated 2026-11-10"
[ssv2]: https://gui-agent.github.io/grounding-leaderboard/results/screenspot_v2.json "ScreenSpot-v2 leaderboard JSON, 2026"
[ssv2data]: https://huggingface.co/datasets/lscpku/ScreenSpot-v2 "ScreenSpot-v2 dataset"
[qwenui]: https://arxiv.org/abs/2607.28227 "Qwen-UI-Agent, arXiv 2607.28227, 2026-07-30"
[maiui]: https://arxiv.org/abs/2512.22047 "MAI-UI, arXiv 2512.22047, 2025-12"
[maiui-hf]: https://huggingface.co/Tongyi-MAI/MAI-UI-8B "MAI-UI-8B card"
[guiowl]: https://arxiv.org/abs/2602.16855 "GUI-Owl-1.5, arXiv 2602.16855, 2026-02"
[guiowl-hf]: https://huggingface.co/mPLUG/GUI-Owl-1.5-8B-Instruct "GUI-Owl-1.5-8B card"
[venus2]: https://arxiv.org/abs/2609.00028 "UI-Venus-2, arXiv 2609.00028, 2026-08"
[venus2-hf]: https://huggingface.co/inclusionAI/UI-Venus-2-9B "UI-Venus-2-9B card"
[indeed]: https://huggingface.co/intelligence-indeed/Indeed-UI-32B "Indeed-UI-32B card, 2026"
[holo31]: https://hcompany.ai/newsroom/holo3.1 "Holo3.1 release, 2026-06-01"
[manina]: https://arxiv.org/abs/2612.00985 "Manina-4B-HD, arXiv 2612.00985, 2026-12-01"
[manina-hf]: https://huggingface.co/manina-ai/Manina-4B-HD-1.0 "Manina-4B-HD card + LICENSE, 2026-11-30"
[gd2]: https://huggingface.co/infinitylogesh/GUI-Decisions-2B "GUI-Decisions-2B card, 2026-10"
[gd31]: https://huggingface.co/infinitylogesh/GUI-Decisions-31B "GUI-Decisions-31B card, 2026-10"
[gd-blog]: https://logeshumapathi.com/blog/2026/10/06/slot-reading.html "Slot reading blog, 2026-10-06 (linked from cards; not opened)"
[jepa]: https://arxiv.org/abs/2610.36877 "GUI-JEPA, arXiv 2610.36877, 2026-10-27"
[uitars2]: https://arxiv.org/abs/2509.02544 "UI-TARS-2, arXiv 2509.02544, 2025-09"
[uitars15]: https://huggingface.co/ByteDance-Seed/UI-TARS-1.5-7B "UI-TARS-1.5-7B card"
[ferretlite]: https://arxiv.org/abs/2509.26539 "Ferret-UI Lite, arXiv 2509.26539, 2025-09"
[ferret2]: https://arxiv.org/abs/2410.18967 "Ferret-UI 2, Table 4, ICLR 2025"
[transbench]: https://arxiv.org/abs/2505.17629 "TransBench, ACL Findings 2025"
[llada]: https://arxiv.org/abs/2609.13287 "LLaDA-UI, arXiv 2609.13287, 2026-09"
[gemini-cu]: https://aistudio.google.com/docs/computer-use "Gemini Computer Use docs, GA 2026-10-30"
[gemini-price]: https://aistudio.google.com/docs/pricing "Gemini API pricing, read 2026-12"
[claude-cu]: https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool "Claude computer use tool docs, read 2026-12"
[claude-vision]: https://platform.claude.com/docs/en/build-with-claude/vision#evaluate-image-size "Claude vision image limits"
[claude-price]: https://platform.claude.com/docs/en/about-claude/pricing "Claude pricing, read 2026-12"
[oai-cu]: https://developers.openai.com/api/docs/guides/tools-computer-use "OpenAI computer use docs, read 2026-12"
[oai-price]: https://developers.openai.com/api/docs/pricing "OpenAI pricing, read 2026-12-08"
[midscene]: https://github.com/web-infra-dev/midscene "Midscene README (vendor estimate)"
[rrr]: https://arxiv.org/abs/2610.31712 "Reuse, Rewrite, or Reject, arXiv 2610.31712, 2026-10-22"
[skilldroid]: https://arxiv.org/abs/2604.14872 "SkillDroid, arXiv 2604.14872, 2026-04-16"
[deltareplay]: https://arxiv.org/abs/2610.11707 "DeltaReplay, arXiv 2610.11707, 2026-10-08"
[preact]: https://arxiv.org/abs/2606.17929 "PreAct, arXiv 2606.17929, 2026-06-16"
[guiflow]: https://arxiv.org/abs/2610.34959 "GUIFlow, arXiv 2610.34959, 2026-10-26"
[specgui]: https://arxiv.org/abs/2611.36290 "SpecGUI, arXiv 2611.36290, 2026-11-26"
[pastforward]: https://arxiv.org/abs/2609.32166 "PastForward, arXiv 2609.32166, 2026-09-26"
[mobiinfer]: https://arxiv.org/abs/2611.08496 "MobiInfer, arXiv 2611.08496, 2026"
[hybridspec]: https://arxiv.org/abs/2612.00870 "HybridSpec-CUA, arXiv 2612.00870, 2026-12-01"
[vanguard]: https://arxiv.org/abs/2611.23917 "Vanguard, arXiv 2611.23917, 2026-11-18"
[agos]: https://arxiv.org/abs/2612.02758 "Telemetry-grounded on-device CUA eval (AgOS), arXiv 2612.02758, 2026-12"
[survey]: https://arxiv.org/abs/2609.02309 "Efficient GUI Agents survey, arXiv 2609.02309, 2026-09-02"
[ufo2]: https://github.com/microsoft/UFO/blob/main/documents/docs/ufo2/core_features/multi_action.md "UFO² speculative multi-action doc"
[guikv]: https://arxiv.org/abs/2510.00536 "GUI-KV, arXiv 2510.00536, 2025-10"
[rdiachenko]: https://rdiachenko.com/posts/inference/computer-use-agent-vllm/ "Serving a CUA on a 16 GB GPU, blog, 2026-11-09 (measured numbers)"
[qwen38]: https://huggingface.co/Qwen/Qwen3.8-27B "Qwen3.8-27B card"
[androidcontrol]: https://arxiv.org/abs/2406.03679 "AndroidControl, arXiv 2406.03679"
[aitw]: https://github.com/google-research/google-research/tree/master/android_in_the_wild "AitW README"
[aitz]: https://github.com/IMNearth/CoAT "AitZ / CoAT README"
[odyssey]: https://arxiv.org/abs/2406.08451 "GUI-Odyssey, arXiv 2406.08451"
[odyssey-hf]: https://huggingface.co/datasets/OpenGVLab/GUI-Odyssey "GUI-Odyssey HF (CC-BY-4.0)"
[amex]: https://arxiv.org/abs/2407.17490 "AMEX, arXiv 2407.17490"
[amex-hf]: https://huggingface.co/datasets/Yuxiang007/AMEX "AMEX HF (CC-BY-4.0)"
[osatlas-hf]: https://huggingface.co/datasets/OS-Copilot/OS-Atlas-data "OS-Atlas data HF (Apache-2.0)"
[aguvis1]: https://huggingface.co/datasets/xlangai/aguvis-stage1 "Aguvis stage-1 HF (Apache-2.0)"
[monday]: https://monday-dataset.github.io/ "MONDAY, CVPR 2025 (Android+iOS, 50:50)"
[ghosthand]: https://github.com/orange0730/Ghosthand "Ghosthand README"
[espressif]: https://developer.espressif.com/blog/2026/12/esp32-s3-usb-hid-iphone-agent/ "Espressif blog, 2026-12-04"
[manina-gh]: https://github.com/onehumanbeing/esp32-iphone-agent "ESP32 iPhone Agent README"
[awaitovo]: https://github.com/await-ovo/esp32-iphone-agent "await-ovo esp32-iphone-agent README"
[tapveo]: https://github.com/tapveo/core "Tapveo Core README (vendor numbers)"
[streamshot]: https://github.com/cctanfujun/esp32-streamshot "esp32-streamshot README"
[harness]: https://github.com/cccat6/iphone-agent-harness "iphone-agent-harness README"
[minitap]: https://github.com/minitap-ai/mobile-use "minitap mobile-use README"

Source list (same links as the reference definitions above, which do not render in most viewers):
- Benchmarks: [iOSWorld paper](https://arxiv.org/abs/2606.09764), [iOSWorld site](https://iosworld.io/), [AndroidWorld sheet](https://docs.google.com/spreadsheets/d/1cchzP9dlTZ3WXQTfYNhh3avxoLipqHN75v1Tb86uhHo/edit?gid=0#gid=0), [MobileWorld](https://tongyi-mai.github.io/MobileWorld/), [Grounding leaderboard](https://gui-agent.github.io/grounding-leaderboard/), [Blolabel](https://www.blolabel.ai/), [ScreenSpot-v2 data](https://huggingface.co/datasets/lscpku/ScreenSpot-v2).
- Models: [Apple 2610.39264](https://arxiv.org/abs/2610.39264), [Qwen-UI-Agent](https://arxiv.org/abs/2607.28227), [MAI-UI](https://arxiv.org/abs/2512.22047), [MAI-UI-8B HF](https://huggingface.co/Tongyi-MAI/MAI-UI-8B), [GUI-Owl-1.5](https://arxiv.org/abs/2602.16855), [GUI-Owl-1.5-8B HF](https://huggingface.co/mPLUG/GUI-Owl-1.5-8B-Instruct), [UI-Venus-2](https://arxiv.org/abs/2609.00028), [UI-Venus-2-9B HF](https://huggingface.co/inclusionAI/UI-Venus-2-9B), [Indeed-UI-32B](https://huggingface.co/intelligence-indeed/Indeed-UI-32B), [Holo3.1](https://hcompany.ai/newsroom/holo3.1), [Manina paper](https://arxiv.org/abs/2612.00985), [Manina HF](https://huggingface.co/manina-ai/Manina-4B-HD-1.0), [GUI-Decisions-2B](https://huggingface.co/infinitylogesh/GUI-Decisions-2B), [GUI-Decisions-31B](https://huggingface.co/infinitylogesh/GUI-Decisions-31B), [GUI-JEPA](https://arxiv.org/abs/2610.36877), [UI-TARS-2](https://arxiv.org/abs/2509.02544), [UI-TARS-1.5-7B](https://huggingface.co/ByteDance-Seed/UI-TARS-1.5-7B), [Ferret-UI Lite](https://arxiv.org/abs/2509.26539), [Ferret-UI 2](https://arxiv.org/abs/2410.18967), [TransBench](https://arxiv.org/abs/2505.17629), [LLaDA-UI](https://arxiv.org/abs/2609.13287), [Qwen3.8-27B](https://huggingface.co/Qwen/Qwen3.8-27B).
- Hosted APIs: [Gemini CU](https://aistudio.google.com/docs/computer-use), [Gemini pricing](https://aistudio.google.com/docs/pricing), [Claude CU](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool), [Claude vision limits](https://platform.claude.com/docs/en/build-with-claude/vision#evaluate-image-size), [Claude pricing](https://platform.claude.com/docs/en/about-claude/pricing), [OpenAI CU](https://developers.openai.com/api/docs/guides/tools-computer-use), [OpenAI pricing](https://developers.openai.com/api/docs/pricing), [Midscene](https://github.com/web-infra-dev/midscene).
- Speed: [Reuse/Rewrite/Reject](https://arxiv.org/abs/2610.31712), [SkillDroid](https://arxiv.org/abs/2604.14872), [DeltaReplay](https://arxiv.org/abs/2610.11707), [PreAct](https://arxiv.org/abs/2606.17929), [GUIFlow](https://arxiv.org/abs/2610.34959), [SpecGUI](https://arxiv.org/abs/2611.36290), [PastForward](https://arxiv.org/abs/2609.32166), [MobiInfer](https://arxiv.org/abs/2611.08496), [HybridSpec-CUA](https://arxiv.org/abs/2612.00870), [Vanguard](https://arxiv.org/abs/2611.23917), [AgOS telemetry](https://arxiv.org/abs/2612.02758), [Efficiency survey](https://arxiv.org/abs/2609.02309), [UFO² multi-action](https://github.com/microsoft/UFO/blob/main/documents/docs/ufo2/core_features/multi_action.md), [GUI-KV](https://arxiv.org/abs/2510.00536), [vLLM 16 GB blog](https://rdiachenko.com/posts/inference/computer-use-agent-vllm/).
- Data: [AndroidControl](https://arxiv.org/abs/2406.03679), [AitW](https://github.com/google-research/google-research/tree/master/android_in_the_wild), [AitZ](https://github.com/IMNearth/CoAT), [GUI-Odyssey](https://arxiv.org/abs/2406.08451), [AMEX](https://arxiv.org/abs/2407.17490), [OS-Atlas data](https://huggingface.co/datasets/OS-Copilot/OS-Atlas-data), [Aguvis](https://huggingface.co/datasets/xlangai/aguvis-stage1), [MONDAY](https://monday-dataset.github.io/).
- Real-iPhone HID: [Ghosthand](https://github.com/orange0730/Ghosthand), [Espressif blog](https://developer.espressif.com/blog/2026/12/esp32-s3-usb-hid-iphone-agent/), [ESP32 iPhone Agent](https://github.com/onehumanbeing/esp32-iphone-agent), [await-ovo](https://github.com/await-ovo/esp32-iphone-agent), [Tapveo](https://github.com/tapveo/core), [streamshot](https://github.com/cctanfujun/esp32-streamshot), [iphone-agent-harness](https://github.com/cccat6/iphone-agent-harness), [minitap](https://github.com/minitap-ai/mobile-use).
