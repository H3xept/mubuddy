# Screen parsing for HIDPhone: screenshot → text element list

Research date: 2026-12-08. Scope: models and pipelines that turn an iPhone screenshot (≈1170×2532 JPEG, no accessibility tree) into a list of elements with boxes and text descriptions. A text-only chooser (TypeSafe Jev, a Choice over candidates) reads that list and gets no image. The owner's steer: **the parser's text output is everything the chooser knows about the screen.**

Conventions: every number names its source, benchmark and date. "Not found" means I searched and found no value. "Inference:" marks my own reasoning. Sources marked *(secondary)* are blogs or third-party repos. I used them only for measured numbers that no primary source publishes.

---

## 1. Summary (what matters for our system)

1. **No open parser ships a complete text record for each element.** OmniParser v2 gives each element only `type ∈ {text, icon}`, a box, `interactivity` and `content` (OCR text or a ≤20-token Florence-2 caption). It gives no widget type, no state (toggle on/off, selected tab), and no hierarchy ([utils.py](https://github.com/microsoft/OmniParser/blob/master/util/utils.py)). Types, states and grouping exist only in Apple's Screen Recognition (internal, VoiceOver only), Screen2UI (no weights found) and Screen2AX (macOS only).
2. **Open detectors miss about half of mobile targets.** On the ScreenSpot mobile split (class-agnostic Recall@IoU0.5), OmniParser v2 scores 0.489. The best open detector trained on ScreenParse, RT-DETRv2, scores 0.584 ([ScreenParse, arXiv 2602.14276](https://arxiv.org/abs/2602.14276), Feb 2026). A chooser cannot pick an element the parser never listed.
3. **Icon captions are the weakest link.** With GPT-judged same-meaning accuracy, OmniParser v2's Florence-2 captioner scores 0.44 and a fine-tuned BLIP scores 0.76 (988 macOS icons; [Screen2AX Table 5, arXiv 2507.16704](https://arxiv.org/abs/2507.16704), Jul 2025). On ScreenSpot mobile, GPT-4V+OmniParser scores 93.9 on text targets and only 57.0 on icon targets ([OmniParser v1, arXiv 2408.00203](https://arxiv.org/abs/2408.00203)).
4. **Captions are what make a text-only choice possible.** Adding local semantics (OCR + icon captions) lifted GPT-4V ID selection from 0.705 to 0.938 on SeeAssign ([arXiv 2408.00203](https://arxiv.org/abs/2408.00203)). In Screen2AX, a JSON-only agent failed a task because the ground-truth icon was captioned "go to next" ([arXiv 2507.16704 Fig. 10](https://arxiv.org/abs/2507.16704)).
5. **Image-only facts vanish from a text list.** On a physical iPhone, three frontier models answered pixel-only questions 30/30 with a screenshot and 0/30 with only a tree. All 30 blind answers substituted a wrong word, and none reported that it could not see ([Blolabel, 2026-09-15](https://blolabel.ai/blog/screenshot-removed-agents-substitute/), *(secondary, measured, data public)*).
6. **A clean tree helps big models and hurts small ones.** On iOSWorld (iOS Simulator, 133 tasks), adding an XCUITest XML tree to the screenshot took Opus 4.6 from 26.3 to 51.9. It took GPT-5.4 Mini from 26.3 to 15.8 and Qwen3.5-35B-A3B from 12.8 to 10.5 ([arXiv 2606.09764](https://arxiv.org/abs/2606.09764), Jun 2026). Inference: a small text-only chooser over a noisy parsed list carries the same risk unless it is trained on that list format.
7. **ID-based taps remove coordinate misses.** On iOSWorld, vision-only frontier models re-tap within 60 px 10–12% of the time; taps on accessibility IDs miss 0% ([arXiv 2606.09764](https://arxiv.org/abs/2606.09764)). A parsed element list brings this benefit back, but only for elements the detector found.
8. **Parsing costs 0.25–0.8 s per frame server-side.** OmniParser v2 takes 0.6 s/frame on an A100 and 0.8 s on a 4090 ([HF card](https://huggingface.co/microsoft/OmniParser-v2.0)). The YOLO stage alone is about 6 ms; captioning 87 icons is about 0.25 s ([demo.ipynb](https://github.com/microsoft/OmniParser/blob/master/demo.ipynb)). On the phone, YOLO26n INT8 takes 3.7 ms on an iPhone 17 Pro ([Ultralytics](https://github.com/ultralytics/yolo-ios-app/blob/main/docs/performance.md)). Apple Vision OCR takes 101 ms (fast) to 404 ms (accurate) on an iPhone 16 ([text_sight](https://github.com/LahaLuhem/text_sight/blob/main/doc/performance.md), *(secondary)*).
9. **Licences:** the OmniParser `icon_detect` YOLOv8 weights are AGPL. The new `icon_detect_v3` (YOLOv9-E) and the Florence-2 captioner are MIT. RF-DETR N/S/M/L are Apache-2.0. Ultralytics YOLO11/YOLO26 are AGPL ([rf-detr README](https://github.com/roboflow/rf-detr)).
10. **No open parser was trained on iOS screens.** Apple trained on iPhone screens (Screen Recognition on 77,637 screens; Ferret-UI), but released no usable weights. Open data with iOS screens: ScreenSpot-v2 mobile (110 iOS images, Apache-2.0) and MUIAnno iOS-1K (1,000 screens, CC BY-NC 4.0). Inference: an iOS fine-tune is required, and we must build the training data ourselves (§4).

---

## 2. Comparison table

Legend: OCR = text read from pixels; Cap = icon caption or functional label; Type = widget class; State = on/off, selected or checked; Hier = container or grouping. "—" = not provided.

| Parser | Text per element (OCR / Cap / Type / State / Hier) | Mobile detection quality | Icon caption quality | Stage latency | Size | Weights / licence | iOS in training |
|---|---|---|---|---|---|---|---|
| **OmniParser v2** (Microsoft) | OCR ✔ (PaddleOCR/EasyOCR) / Cap ✔ Florence-2 ≤20 tok / Type: only text vs icon / — / — ; `interactivity` bool | ScreenSpot mobile R@50 0.489, PixCov 0.521 [2602.14276] | GPT-judged acc 0.44, CIDEr 0.39 (macOS icons) [2507.16704 T5] | YOLO 6.1 ms; caption 87 icons 0.253 s [demo.ipynb]; total 0.6 s A100 / 0.8 s 4090 [card] | YOLOv8 (v3: YOLOv9-E) + Florence-2 captioner; param count not checked | YOLOv8 AGPL; **icon_detect_v3 YOLOv9-E MIT**; caption MIT [card, repo] | No: web DOM, 67k screenshots (v1 paper) |
| OmniParser v1 + GPT-4V (as an agent) | same | ScreenSpot mobile text 93.9 / icon 57.0 (end-to-end with GPT-4V) [2408.00203] | SeeAssign 0.705 → 0.938 with captions | not found | — | as above | No |
| **ScreenParse detectors** (IBM/ETH) | boxes + 55 classes / no caption / Type ✔ / not found / — | RT-DETRv2+SP (43M) R@50 0.584 PixCov 0.736; YOLO+SP (25M) 0.504/0.682; OP v2+SP 0.552/0.735 (ScreenSpot mobile) [2602.14276] | n/a | not found per detector | 25–43M | dataset CC-BY-4.0; detector weights: not confirmed | No: web, 771K screenshots |
| **ScreenVLM** (ScreenParse) | Type ✔ + text, structured markup | ScreenSpot mobile R@50 **0.066**, PixCov 0.847 (poor box transfer) [2602.14276] | n/a | 276 ms H100 vLLM (Qwen3-VL-2B 1289 ms) | 316M | see paper | No |
| **UI-DETR-1** (racineai) | boxes only, single class | web: WebClick 70.8 vs OP 58.8 (Gemini 2.5 Pro SoM); 82.3 vs 50.6 elems/img [card] | n/a | 0.82 s vs OP 0.77 s [card] | RF-DETR-M (33.7M) | **MIT** | No: 3,550 web images |
| **Screen2UI** (ICVGIP'25) | Type ✔ (11 types + 145 icon classes = closed-vocabulary label) / tappability ✔ / heuristic JSON tree ✔ | AP50 86.4 (Rico+MobileViews test); VINS mAP 95.75 [ACM] | icon class, not free text | 600 ms on Galaxy S25 INT8 TFLite | 10.2M YOLO11-s | weights: not found | Android (VINS has some iOS) |
| **Screen2AX** (MacPaw) | OCR ✔ Apple Vision / Cap ✔ tuned BLIP / Type ✔ AX roles / — / Hier ✔ AXGroup | macOS only; detection Acc@50 65.4 [2507.16704 T2] | GPT-judged 0.76, CIDEr 0.68 | detection 0.204 s M1 Pro; end-to-end "may not meet real-time" | YOLOv11 ×2 + BLIP | YOLO AGPL, BLIP MIT, datasets Apache-2.0 | No (macOS) |
| **Screen Recognition** (Apple, CHI'21) | Type ✔ 13 classes / State ✔ toggle sel/unsel / Hier ✔ heuristics; OCR via Vision | 71.3 mAP@0.5 on 5,002 iPhone screens [2101.04893] | n/a | ≈10 ms on iPhone 11 | 20 MB CoreML | **not released** (VoiceOver only) | **Yes**: 77,637 screens, 4,068 iPhone apps |
| **Ferret-UI 1 / 2 / Lite** (Apple) | MLLM: referring + grounding + description | Lite 3B: ScreenSpot-v2 91.6, SS-Pro 53.3, AndroidWorld 28.0 [2509.26539] | n/a | not found | 2B–8B (v1), 3B (Lite) | v1 research-only, data CC BY-NC; v2 and Lite: not found | **Yes** (AMP iPhone data) |
| **UI-UG 2** | 4B MLLM, 80-category taxonomy | not read in detail | — | not found | 4B | not found | Android sets (RICO/VINS/AITW/AndroidControl) |
| **Apple Vision OCR** (on device) | OCR text + line box only | n/a | n/a | iPhone 16: fast 101 ms / accurate 404 ms (63-line page) *(secondary)*; Mac M5 83 ms median per phone screenshot *(secondary)* | OS | free, on device | Yes (OS) |
| **Apple FoundationModels** image input (iOS 27) | free-text description | boxes "off by 1–2× object size"; Apple says use Vision for localization *(secondary forum report)* | not measured | not found | on device | OS | Yes |

---

## 3. Per-item notes

### 3.1 OmniParser v2 (Microsoft)
- Pipeline. A YOLO icon detector finds boxes. OCR (PaddleOCR or EasyOCR) reads text. Overlap removal merges icon boxes that OCR already covers. Every remaining box with no text goes to the Florence-2 captioner (`max_new_tokens=20`, greedy, batch 128) ([util/utils.py](https://github.com/microsoft/OmniParser/blob/master/util/utils.py), read 2026-12-08).
- **Output schema (code):** `{'type': 'text'|'icon', 'bbox', 'interactivity': bool, 'content': str, 'source'}`. The text list handed to the LLM is lines such as `Text Box ID 3: Settings` and `Icon Box ID 41: <caption>` ([utils.py](https://github.com/microsoft/OmniParser/blob/master/util/utils.py)). OCR text boxes get `interactivity: False`. There is no widget type, no state and no grouping. Inference: a toggle shows up as an unlabeled "icon" whose caption may or may not say "on".
- Latency, from the repo's own demo on a 1919×1079 Windows screenshot ([demo.ipynb](https://github.com/microsoft/OmniParser/blob/master/demo.ipynb), GPU not stated): YOLO took 3.7 ms preprocess, **6.1 ms inference** and 0.8 ms postprocess at 736×1280. Of 128 boxes, 41 came from OCR and 87 were icons to caption. **Captioning took 0.253 s.** OCR time was not printed. The model card gives the total: **0.6 s/frame on an A100 and 0.8 s on a 4090**, 60% faster than v1 ([HF card](https://huggingface.co/microsoft/OmniParser-v2.0)).
- Inference: captioning scales with the number of icons, so it dominates on icon-dense phone screens. OCR is the other large stage. Moving OCR to Apple Vision on the device removes it from the server path.
- Accuracy: OmniParser v2 + GPT-4o scores **39.6** on ScreenSpot-Pro, against 0.8 for GPT-4o alone (HF card, Feb 2025). This is a desktop benchmark. On the mobile split, see the ScreenParse recall numbers in §3.2.
- v1 paper ([arXiv 2408.00203](https://arxiv.org/abs/2408.00203)), ScreenSpot mobile with GPT-4V: text targets 93.9, icon targets 57.0, average 73.0. GPT-4V alone scored 22.6 (text) and 24.5 (icon). AITW: 57.7 vs 53.0. Failures the paper names: repeated icons or texts that the LLM cannot tell apart, coarse OCR boxes, and wrong icon semantics.
- Licences: the original `icon_detect` YOLOv8 is AGPL. **`icon_detect_v3` (YOLOv9-E, TorchScript, imgsz 1280, conf 0.05, single class) is MIT** (repo news, 2026-07). `icon_caption` (Florence-2) is MIT ([HF card](https://huggingface.co/microsoft/OmniParser-v2.0), [repo](https://github.com/microsoft/OmniParser)). The YOLOv9 MIT code base is [MultimediaTechLab/YOLO](https://github.com/MultimediaTechLab/YOLO) (LICENSE: MIT).
- Training data: about 67k web screenshots with DOM-derived interactable boxes (v1 paper). No iOS.

### 3.2 ScreenParse / ScreenVLM (arXiv 2602.14276, ICML 2026)
- Dataset: 771K web screenshots, 21M elements, 55 classes; `docling-project/screenparse` is CC-BY-4.0 ([arXiv 2602.14276](https://arxiv.org/abs/2602.14276)).
- **Mobile transfer is the key number for us.** Class-agnostic Recall@IoU0.5 / pixel coverage on the ScreenSpot (v1) mobile split:
  - OmniParser v2: 0.489 / 0.521.
  - OmniParser v2 fine-tuned on ScreenParse: 0.552 / 0.735.
  - YOLO+SP (25M): 0.504 / 0.682.
  - **RT-DETRv2+SP (43M): 0.584 / 0.736.**
  - ScreenVLM (316M): **0.066** / 0.847.
  - Qwen3-VL-8B: 0.193 / 0.311.
- Inference: web-trained detectors miss 40–50% of mobile targets at IoU 0.5. A general VLM used as a box parser is much worse. iOS-specific fine-tuning is the largest lever.
- ScreenVLM latency: 276 ms on an H100 with vLLM, against 1289 ms for Qwen3-VL-2B (same paper).

### 3.3 UI-DETR-1 (racineai)
- An RF-DETR-M detector fine-tuned on 3,550 web images; MIT ([HF card](https://huggingface.co/racineai/UI-DETR-1)).
- On WebClick with Gemini 2.5 Pro SoM it scores 70.8 vs 58.8 for OmniParser. It finds 82.3 elements per image vs 50.6, at 0.82 s vs 0.77 s (card; hardware not stated). Web only; boxes only, single class.
- The base architecture licence matters. RF-DETR N/S/M/L are Apache-2.0. Measured latencies in the [rf-detr README](https://github.com/roboflow/rf-detr) (hardware as stated there): N 2.3 ms, S 3.5 ms, M 4.4 ms, L 6.8 ms; params 30.5M, 32.1M, 33.7M, 33.9M. The README also states that Ultralytics YOLOv8, YOLO11 and YOLO26 are AGPL-3.0.
- Inference: RF-DETR-S/M is the cleanest licence for a fine-tuned iOS detector we would own.

### 3.4 Screen2UI (ICVGIP'25; [ACM doi 10.1145/3774521.3774535](https://doi.org/10.1145/3774521.3774535), published 2026-07-31)
- A multitask YOLO11-s (10.2M parameters) that outputs 11 element types, 145 icon classes and tappability. A heuristic step builds a JSON tree.
- Measured on Galaxy S25 and the paper's own test sets:
  - 600 ms per screen, INT8 TFLite.
  - AP50 86.4 on a 15k Rico+MobileViews test set.
  - VINS mAP 95.75.
  - Tappability AUC 0.908 (Taperception).
  - EditField recall 0.65.
  - 120k synthetic screens added 3.4 mAP.
- For a text chooser this is the right shape of output: type, icon class as a closed-vocabulary label, tappable flag and tree. But no weights were found, and the training data is Android.
- Inference: a 145-class icon vocabulary is more reliable for a chooser than free-text captions, but icons outside the vocabulary get no label.

### 3.5 Screen2AX (MacPaw, [arXiv 2507.16704](https://arxiv.org/abs/2507.16704))
- Pipeline: YOLOv11 elements (AX roles), Apple Vision OCR (`ocrmac`), a fine-tuned BLIP for icons without text, then a YOLOv11 AXGroup detector or heuristics to build a hierarchy. macOS only.
- **Icon caption quality, measured (Table 5):** test set of 988 macOS icons, GPT-4-captioned ground truth, GPT-4 judges same meaning.

  | Captioner | GPT-judged accuracy | CIDEr |
  |---|---|---|
  | Florence-2 (OmniParser v2) | 0.44 | 0.39 |
  | Fine-tuned BLIP (trained on 5,000 mobile icons from [Haque & Csallner, arXiv 2409.18060](https://arxiv.org/abs/2409.18060)) | 0.76 | 0.68 |

  Qualitative failures (Table 9):
  - Florence calls a trash icon a '"T" symbol'.
  - A settings icon becomes "User profile icon or settings".
  - The tuned BLIP fails on uncommon or desktop icons.
- Detection: YOLOv11 Acc@50 65.4 vs 37.8 for MSER; F1 43.8; **0.204 s per screenshot on an M1 Pro** (Tables 2–3).
- Agent effect. On ScreenSpot, GPT-4 chooses an ID with:
  - image only: 6.9
  - OmniParser v2: 31.9
  - Screen2AX flat: 34.3
  - Screen2AX hierarchy: 36.6

  On Screen2AX-Task:
  - built-in a11y: 16.9
  - OmniParser v2: 28.0
  - flat: 30.7
  - hierarchy: 33.7

  **The hierarchy adds 2–3 points over a flat list.**
- The paper's failure analysis says JSON-only agents fail when captions are wrong in dense UIs. Its limitations section says inference speed "may not meet the latency requirements of real-time applications".
- Licences: YOLO weights AGPL, BLIP MIT, datasets Apache-2.0.

### 3.6 Apple Screen Recognition (CHI'21, [arXiv 2101.04893](https://arxiv.org/abs/2101.04893))
- The only published parser trained on iPhone screens at scale: 77,637 screens from 4,068 iPhone apps (internal AMP data, not released).
- Model: an SSD with 13 classes, **including toggle selected/unselected, slider, segmented control and page control**. 71.3 mAP@0.5 on 5,002 test screens. 20 MB CoreML, about 10 ms on an iPhone 11 (iOS 14). Heuristics group tabs, containers and picture+subtitle.
- Not available to third-party apps. It ships only as VoiceOver Screen Recognition.
- Inference: this paper is the reference design for our own iOS detector: a class set with states, plus grouping heuristics.

### 3.7 Ferret-UI family (Apple)
- Ferret-UI v1 checkpoints (Gemma-2B, Llama3-8B) were released on 2024-10-08 for research only; the dataset is CC BY-NC ([apple/ml-ferret](https://github.com/apple/ml-ferret)). Trained on iPhone (AMP, 84,685 images) and Android.
- Ferret-UI 2 ([arXiv 2410.18967](https://arxiv.org/abs/2410.18967)) covers iPhone, Android, iPad, Web and AppleTV. Weights: not found.
- Ferret-UI Lite 3B ([arXiv 2509.26539](https://arxiv.org/abs/2509.26539)): ScreenSpot-v2 91.6, ScreenSpot-Pro 53.3, OSWorld-G 55.3, AndroidWorld 28.0. Weights: not released as of the Apple ML page, Feb 2026.
- These are grounding MLLMs, not list parsers. They matter as evidence that iOS-trained data helps, not as components we can use.

### 3.8 ScreenAI (Google), UI-UG 2, SparkUI-Parser
- ScreenAI: weights not released ([Google blog 2024-03-19](https://research.google/blog/screenai-a-visual-language-model-for-ui-and-visually-situated-language-understanding/)). Its Screen Annotation dataset (Rico-based) is CC BY 4.0 ([repo](https://github.com/google-research-datasets/screen_annotation)). Its "screen schema" (type + text + box + hierarchy) is a good template for our text list.
- UI-UG 2 ([arXiv 2611.00926](https://arxiv.org/abs/2611.00926)): a 4B MLLM with an 80-category taxonomy. Weights: not found.
- SparkUI-Parser ([arXiv 2509.04908](https://arxiv.org/abs/2509.04908)): not read; no numbers cited.

### 3.9 On-device Apple stages (no server round trip)
- **Detector on the phone:** YOLO26n INT8 at 640 runs in **3.7 ms on CPU+ANE (8.8 ms CPU only) on an iPhone 17 Pro, iOS 27.0.1** ([Ultralytics yolo-ios-app performance.md](https://github.com/ultralytics/yolo-ios-app/blob/main/docs/performance.md)). It is AGPL. Inference: an RF-DETR or YOLOv9-MIT model converted to CoreML is the licence-clean path. Its latency: not found.
- **OCR on the phone:** the iPhone 16 numbers come from [text_sight performance.md](https://github.com/LahaLuhem/text_sight/blob/main/doc/performance.md) *(secondary, measured)*, on a 63-line page, p50:

  | Mode | Without language correction | With language correction |
  |---|---|---|
  | fast | 101 ms | 199 ms |
  | accurate | 404 ms | 736 ms |

  Vision returned nothing for 15.8 pt text on their 127-line page. On a Mac M5, Vision accurate (rev3) takes a median 83 ms per 1290×2796 phone screenshot ([catscan BENCHMARKS.md](https://github.com/gatalifeltd/catscan/blob/main/docs/BENCHMARKS.md), 2026-11-03, *(secondary)*). Inference: run OCR with correction off. Use `fast` for the hot path and `accurate` only when the chooser needs exact strings.
- Vision `RecognizeDocumentsRequest` (iOS 26, [WWDC25 272](https://developer.apple.com/videos/play/wwdc2025/272/)) returns paragraphs, lists and tables. It is built for documents; its value on app UIs is not measured.
- **FoundationModels image Attachment** (iOS 27, [WWDC26 237](https://developer.apple.com/videos/play/wwdc2026/237/)). A forum report quoted in a developer guide says its boxes are off by 1–2× the object size and that Apple recommends Vision for localization *(secondary)*. Image latency and token cost: not found. Inference: usable for captioning crops on the device, not for boxes.

---

## 4. What a text-only list loses, and what to add

### 4.1 Evidence
- **Pixel-only content.** In Blolabel's pre-registered run on a physical iPhone (2026-09-08), the answer lived only in an image. Models scored 30/30 with the screenshot and 0/30 with tree only. All 30 blind answers named the other on-page word, and none abstained ([blog](https://blolabel.ai/blog/screenshot-removed-agents-substitute/), [data](https://huggingface.co/datasets/blolabel/phoneshell-bench), *(secondary, measured)*). In their survey of 13 first-party iOS screens, 2 had render-only text (map tile labels in Maps, cover art in Books).
- **Multimodal vs text.** On DailyDroid, a multimodal input beats text by 4–5.7 points. "UI Retrieval" failures cause 30.7–33.3% of task failures, UI parsing 4–6.7% ([arXiv 2604.17817](https://arxiv.org/abs/2604.17817)).
- **Text tree vs image on AndroidWorld** (Aguvis Table 5, [arXiv 2412.04454](https://arxiv.org/abs/2412.04454)):
  - a11y tree, GPT-4-Turbo: 30.6
  - image + tree as SoM: 25.4
  - image, GPT-4o + UGround: 32.8
  - GPT-4o + Aguvis-7B: 37.1

  A text-only list is competitive, but it was a *real* accessibility tree, not a parsed one.
- **Small models and long lists.** On iOSWorld, the XML tree adds about 3,100 tokens per step, and GPT-5.4 Mini drops from 26.3 to 15.8 ([arXiv 2606.09764](https://arxiv.org/abs/2606.09764)).

### 4.2 What the chooser cannot know from a typical parsed list, and fixes
- Columns: "Covered by OmniParser" and "Covered by Screen Recognition-style" say whether each pipeline's output already carries the fact. "Fix" is Inference throughout.

| Lost fact | Agent need | Covered by OmniParser | Covered by Screen Recognition-style | Fix |
|---|---|---|---|---|
| Toggle on/off, checkbox, selected tab or segment | settings, filters, "is it already on?" | no | yes (sel/unsel classes) | train a state class; or a cheap crop classifier |
| Widget type (button, text field, switch, slider, tab bar) | choosing type vs tap, finding the field | no (text/icon only) | yes | detector with a type taxonomy |
| Text-field content vs placeholder, cursor or focus | typing, clearing | OCR text only; placeholder grey is lost | no | colour/contrast feature or a type subclass |
| Container / grouping (which "Delete" belongs to which row, cell boundaries) | repeated labels, lists | no; OmniParser names this failure | heuristics | row grouping heuristics + row index; Screen2AX hierarchy +2–3 pts |
| Images, thumbnails, map tiles, charts, video frames | "open the red shoe", read a chart, pick a photo | caption at most | no | caption image elements; escalate to a VLM with the image |
| Colour and emphasis (red destructive button, badge counts, disabled grey) | safety, avoiding disabled targets | no | partial | colour name + enabled flag per element |
| Layout region (status bar, nav bar, tab bar, keyboard, sheet, alert) | modals and keyboard handling | no | partial | region tag per element; alert/sheet detector |
| Off-screen or scroll position | scroll decisions | no | no | "list continues" flag from edge-cut elements |
| Transient state (loading spinner, toast, animation) | waiting | no | no | a settle detector already exists in the loop; add a spinner class |

---

## 5. Recommendation: what to spike and how to build the fine-tune set

Inference throughout, grounded in §2–§4.

### 5.1 Parsers to spike (pick 3)
1. **OmniParser v2 with `icon_detect_v3` (MIT) and Apple Vision OCR on the phone**, Florence-2 captions on the server. This baseline works today, it is the only open pipeline that emits per-icon text, and its licence is clean after the v3 swap.
2. **A fine-tuned RF-DETR-S/M (Apache-2.0), starting from UI-DETR-1 (MIT)**, retrained on iOS with a Screen Recognition-style taxonomy including states. Vision OCR and a small crop captioner/classifier fill the text. Spike it zero-shot first to measure the iOS gap.
3. **ScreenParse RT-DETRv2+SP** as the strongest measured mobile detector (R@50 0.584); its detector weight licence must be checked first. Alternatively, a small VLM captioner (Qwen3-VL-2B class) run only on icon crops, to replace Florence-2's 0.44-accuracy captions.

### 5.2 Fine-tune data plan
- **Auto-labelled iOS screens from the Simulator.** `idb` exposes the Simulator accessibility hierarchy: frame, role, label and value, which includes switch state ([fbidb docs](https://fbidb.io/docs/idb/accessibility/)). Pair each Simulator screenshot with its tree to get types, states, labels and grouping for free. This only works for apps that run in the Simulator (first-party and open-source apps).
- **Physical-device screens via our own ReplayKit capture.** Pseudo-label them with a large VLM (box proposals from detector #1, labels from the VLM), then verify by hand. This is the only way to cover App Store apps.
- **Public data:**

  | Dataset | Use | Licence |
  |---|---|---|
  | ScreenSpot-v2 mobile ([HF](https://huggingface.co/datasets/OS-Copilot/ScreenSpot-v2)): 110 iOS images, 238 iOS instructions (138 text, 100 icon), counted 2026-12-08 | held-out eval | Apache-2.0 |
  | MUIAnno iOS-1K ([arXiv 2605.17656](https://arxiv.org/abs/2605.17656)): 1,000 screens, 38 apps, 27,367 elements, 36 classes, clickable flag | eval / research only | CC BY-NC 4.0 |
  | MobileViews (600K Android screens + view hierarchy) | Android pretraining | MIT |
  | AMEX | Android pretraining | CC BY 4.0 |
  | OS-Atlas data | Android pretraining | Apache-2.0 |
  | ScreenParse (771K web) | detector pretraining | CC-BY-4.0 |
  | GroundCUA (desktop) | pretraining | MIT |
  | Haque & Csallner mobile icon alt-text set ([arXiv 2409.18060](https://arxiv.org/abs/2409.18060)) | caption fine-tune, as Screen2AX did | not checked |
  | Rico / CLAY | pretraining candidates | not confirmed; avoid until confirmed |
- **Label schema = the chooser's text format.** Each element gets: `id`, `type`, `text` (OCR), `label` (caption), `state`, `enabled`, `region`, `group/row`, `box`. Train the chooser on exactly this serialization.

---

## 6. Open questions and the 1-day spike

### 6.1 Open questions
- How much recall does each parser have on **our** iPhone screens (iOS 27 Liquid Glass UI)? No published iOS number exists for any open detector.
- Do icon captions or a closed icon vocabulary (Screen2UI-style) lead to more correct text-only choices?
- How often is the chooser's needed fact missing from the list (§4.2)? This rate sets how often we escalate to an image-capable model.
- What does the whole parse cost end to end on the phone + server path (JPEG upload + detect + OCR + caption)? Not measured anywhere for iPhone screens.
- The ScreenParse detector weight licence: not confirmed.

### 6.2 The 1-day spike: measurements
1. **Corpus.** 60 screens from our phone: 20 Settings/first-party, 20 popular third-party apps, 10 with sheets/alerts/keyboard, 10 image-heavy (Photos, Maps, shopping). Hand-label the targets for 3 tasks per screen. Add the 110 ScreenSpot-v2 iOS images as an external check.
2. **Recall@IoU0.5 of target elements** for spike parsers 1–3 (zero-shot). Pass mark: ≥0.9 on targets the tasks need.
3. **Per-stage latency, p50/p95.** Stages: detect on GPU, Vision OCR fast/accurate on the phone, caption per icon and per screen, serialization tokens per screen. Track how the icon count drives caption time.
4. **Caption usefulness.** Blind-judge each icon label: would a human choose correctly from the label alone? Compare Florence-2, a small-VLM crop caption and a closed vocabulary.
5. **Text-only choice accuracy.** Feed the serialized list plus the task to the chooser (or a stand-in small LLM), with no image. Score the correct ID. Compare against the same model given the image (upper bound) to price the text-only loss.
6. **Missing-fact rate.** For each task, tag which §4.2 facts were needed and whether the list carried them.
7. **Output of the spike:** pick a parser, decide the state/type taxonomy, and set the escalation trigger: when to send the image to a VLM instead.

---

## 7. Sources (all opened; *(secondary)* marked)

**Parsers and models**
- OmniParser v2 HF card: https://huggingface.co/microsoft/OmniParser-v2.0
- OmniParser repo: https://github.com/microsoft/OmniParser
  - util/utils.py: https://github.com/microsoft/OmniParser/blob/master/util/utils.py
  - demo.ipynb: https://github.com/microsoft/OmniParser/blob/master/demo.ipynb
- OmniParser v1 paper: https://arxiv.org/abs/2408.00203
- ScreenParse / ScreenVLM: https://arxiv.org/abs/2602.14276
- UI-DETR-1: https://huggingface.co/racineai/UI-DETR-1
- RF-DETR README (licences, latency): https://github.com/roboflow/rf-detr
- YOLOv9 MIT code: https://github.com/MultimediaTechLab/YOLO
- Screen2UI: https://doi.org/10.1145/3774521.3774535
- Screen2AX: https://arxiv.org/abs/2507.16704
- Icon alt-text dataset: https://arxiv.org/abs/2409.18060
- Screen Recognition: https://arxiv.org/abs/2101.04893
- Ferret-UI repo: https://github.com/apple/ml-ferret
- Ferret-UI 2: https://arxiv.org/abs/2410.18967
- Ferret-UI Lite: https://arxiv.org/abs/2509.26539
- ScreenAI blog: https://research.google/blog/screenai-a-visual-language-model-for-ui-and-visually-situated-language-understanding/
- Screen Annotation dataset: https://github.com/google-research-datasets/screen_annotation
- UI-UG 2: https://arxiv.org/abs/2611.00926
- SparkUI-Parser (not read): https://arxiv.org/abs/2509.04908

**Benchmarks and ablations**
- iOSWorld: https://arxiv.org/abs/2606.09764 and https://iosworld.io/
- Aguvis: https://arxiv.org/abs/2412.04454
- DailyDroid: https://arxiv.org/abs/2604.17817
- MUIAnno iOS-1K: https://arxiv.org/abs/2605.17656
- ScreenSpot-v2: https://huggingface.co/datasets/OS-Copilot/ScreenSpot-v2
- idb accessibility: https://fbidb.io/docs/idb/accessibility/

**Apple on-device**
- WWDC26 237 (FoundationModels images): https://developer.apple.com/videos/play/wwdc2026/237/
- WWDC25 272 (RecognizeDocumentsRequest): https://developer.apple.com/videos/play/wwdc2025/272/
- Ultralytics iOS performance: https://github.com/ultralytics/yolo-ios-app/blob/main/docs/performance.md

**Secondary (measured numbers only)**
- text_sight iPhone 16 Vision OCR timings: https://github.com/LahaLuhem/text_sight/blob/main/doc/performance.md
- catscan Mac Vision OCR on phone screenshots: https://github.com/gatalifeltd/catscan/blob/main/docs/BENCHMARKS.md
- Blolabel screenshot ablation on iPhone: https://blolabel.ai/blog/screenshot-removed-agents-substitute/ and data at https://huggingface.co/datasets/blolabel/phoneshell-bench
