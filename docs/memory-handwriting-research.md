# Handwriting in Memory practice: research (2026-10-14)

## 2026-10-14 — Round 3: the author’s print and the checker

The supplied ink-only crop is half the iPad screenshot resolution, from an M2 iPad Air 13-inch running iPadOS 26.6.1 / app 0.73.0. **Claude’s supplied Mac measurements** (macOS 26.6, not rerun by this lane): accurate Vision without correction read six of seven words exactly; a printed m was read as n. Accurate with general correction read seven of seven, but offered respacing, a one-letter spelling variant and a possessive variant. Both accurate readings reported line confidence 1.00; correction-off offered one candidate per line. Fast without correction produced unusable text at 0.50. The hand is neat, mostly separate print; m/n, final e/c and r/w are plausible confusions. No ink, transcription, passage or real recall words are reproduced here or in regressions. Seven words cannot establish general accuracy or iPad latency.

**Quality follow-up after 72b43be (Claude’s outside-sandbox measurements):** a 17-word invented two-line sentence rendered in Bradley Hand, Noteworthy, Snell Roundhand and Chalkboard had 17/17 exact top readings. Three candidates alone nevertheless produced 3, 5, 3 and 4 unclear words; the raw pass left those counts unchanged. The author’s seven-word crop had 7/7 exact corrected top words but four unclear with alternatives and five unclear with raw checking. Most alternatives were misspellings or invalid English joins; the raw pass also disagreed at the m/n correction that helped him. Blanket disagreement was therefore an unacceptable usability rule, not a measured accuracy improvement.

**Final rule, amended after d8d5186:** retain corrected accurate Vision and the raw pass, with no expected passage or custom lexicon. Keep normalized alternative words, their boundaries, grouping and presence as evidence. Ordinary doubt does not block an exact top reading. A mismatching top is unclear only if some recorded reading of that spot could match the passage (including an exact split/join); otherwise it is wrong. Only the top can produce a match. An extra requires confirmation only if an alternative removes it or absorbs it into a matching group. Respacing two unrelated extras into one unrelated extra still leaves slips. Keep contiguous disagreement runs together between unchanged anchors: a noisy join must not be treated as an independent deletion plus substitution. Adjacent identical tokens retain genuine omission ambiguity. Evidence uses relative positions and validates original groups after human correction; first-attempt history and fixes remain intact.

Poor primary confidence (<0.5) stays strict. Meaning-changing evidence still blocks an otherwise matching top: negation/n't contractions (including apostrophe-lost raw forms), numeric boundaries and bounded legitimate English compounds, including notable/not able, nowhere/now here and maybe/may be. When neither meaning-changing reading could match a different target, the top is wrong. This is a conservative boundary/negation guard, not a general semantic model.

The engine and private acceptance harness both call `MemoryRecognition.pageWords`. The builder retains meaning evidence found only in a raw-pass alternative, even if the raw top agrees. Readings use global unit-cost alignment with exact joins; practice alone keeps the cheap unwritten tail and anchored short-attempt alignment. Noisy spelling variants cannot turn a different top word into a match. Conversely, top-reading equality is not proof that OCR transcribed the ink correctly; deliberate-error false-acceptance measurements remain necessary. These correlated Vision passes are not independent recognizers. [Apple’s language-correction option](https://developer.apple.com/documentation/vision/recognizetextrequest/useslanguagecorrection) describes correction at recognition time, not a recall correctness guarantee.

**Outside-sandbox acceptance on d8d5186 (Claude’s report):** all five correctly written pages (four fonts and the author’s page against what he wrote) were fully matched with no slips or unclear words. The separate 32 deliberate-error font checks produced 29 slip results, three unclear and no clean results. Against the reviewed passage, the private page still had four unnecessary unclear words: candidate spellings were all wrong, or alternate spacing still left extras. That P2 result motivated verdict-dependent doubt; no private words or passage are reproduced here.

**Offline replay in this revision:** the supplied dump has 32 invented pages (four correct and 28 mistakes), not the separate 32-error live set. Its two JSON files are now test resources in both Mac and iOS handwriting targets. Each of Bradley Hand, Noteworthy-Light, Snell Roundhand and Chalkboard gives the same matched/slips/unclear counts: correct 17/0/0 (Good); omission, changed word and plural 16/1/0; added negation, extra word and repetition 17/1/0; swap 16/2/0. Every mistake suggests Hard and no mistaken word is accepted. The invented partial-page analogue matches the two written opening words, makes the plural wrong, keeps unrelated extras as slips and suggests Again. Focused tests retain unclear when a candidate really could match, including raw-only candidates and split/join groups, and retain strict confidence/meaning guards.

Vision itself fails in this sandbox (`Foundation._GenericObjCError.nilError`); the shared `/private/tmp/wol-memory-harness/run.sh <worktree>` and private crop must be rerun outside it for this revision. The harness API and pages are unchanged. Physical M2 latency, the private-page result against its passage and a larger held-out corpus remain separate checks.

The draft’s short-attempt win, workers, integer ties, caching, recheck/history fixes, DEBUG guard, visible transcript and format-2 benchmark metrics are retained. The earlier invented 160-target/1,024-input Debug checker-only case measured 1.19 s before caching and about 0.21 s after on this Mac; that is not a Vision or M2 timing.

**Later:** benchmark [PKStrokeRecognizer](https://developer.apple.com/videos/play/wwdc2026/203/) once the author and the build SDK support OS 27; it directly reads strokes offline. Do not add an API unavailable in the current 26.5 SDK. Retain [Scribble in Full words](https://developer.apple.com/documentation/uikit/uiscribbleinteraction) as the existing text-input alternative; it changes the writing experience and cannot replay the ink corpus. [ML Kit digital ink](https://developers.google.com/ml-kit/vision/digital-ink-recognition/ios) needs a model download/stroke adapter and its [terms](https://developers.google.com/ml-kit/terms) describe usage/performance telemetry. With six of seven raw words already correct in this sample, there is no measured benefit justifying that dependency or a larger OCR model now. Select any future engine on held-out normal writing plus deliberate errors, not transcript accuracy alone.


**Follow-up: marked Questions, Prayers and Actions (2026-10-14, mark-reading lane).** Decision 89 builds a separate marked-ink reader, leaving Memory recognition files alone. It reuses the findings below: accurate Vision, three alternatives, correction off/on/customWords, natural line context, and private measurement before any quality claim. The existing PencilConversion snapshot already respects erasure masks. A synthetic connected stroke reproduces the old lasso sampled-point rule dropping all ink inside a small region; interpolated loop clipping fixes that mechanism. Tiny regions can now scale above 3x within a grayscale 2,200-pixel/3-million-pixel budget. These findings do not identify the cause of an individual private blank mark.

The OS 26 Foundation Models **text** interface is used for an optional spelling suggestion, not image recognition or authoritative transcription. Apple documents runtime availability checks and asynchronous generation that may take several seconds; the installed macOS SDK confirms `LanguageModelSession` and `GenerationOptions(maximumResponseTokens:)`. The lane bounds context/output and serializes model requests. Unavailable/busy models retain the Vision reading. A strict evidence/sequence validator rejects invented additions, missing words, numeric/negation/punctuation changes and large substitutions; suggestions still require the author's acceptance. The app's llama model is an embedding model, so it cannot perform instruction cleanup. There is no measured benefit justifying another model download. [Apple usage and availability](https://developer.apple.com/documentation/foundationmodels/generating-content-and-performing-tasks-with-foundation-models), [generation controls](https://developer.apple.com/documentation/FoundationModels/GenerationOptions).

Round 2 (2026-10-14): reader version 2 now renders assigned row ink and assigns overlapping observations to one strip, preventing neighboring tiny rows from repeating. Region rereads retain text boxes using the lasso overlap rule; guards reject existing-word permutations, ambiguous substitutions and punctuation changes. MarkReadingReviewTests uses synthetic adjacent rows, mixed ink/text and the same guarded/choose/cleaned paths used by the app. These regressions establish the intended behavior once executed; they do not establish personal cursive accuracy. Saved-source leases, independent correction consensus and draft rebasing are described in decision 89.

No personal ink was read or benchmarked by this lane. `MarkReadingEvaluationTests` skips unless `TEST_RUNNER_WOL_MARK_EVAL_DIR` names a private corpus; it records baseline/configuration word errors only after the author confirms truth, plus per-pass and total latency, with no private transcript in XCTest output. Peak working memory, real M2/M5 latency, Apple Intelligence availability, cursive accuracy and false correction rate remain unmeasured. The procedure and release gates are in `docs/verification.md`.

Codex (gpt-6.1-sol, xhigh, with web search) researched how to add handwriting to Memory practice, at the author's request: "I want [it] to really explore the best one." The research was read-only. **Recommendation now implemented in branch `memory-writing`, pending integration and runtime validation** (decision 88): both Scribble-backed Full words and an ink-retaining Vision page, sharing the whole-passage checker. The author subsequently chose a whole verse/passage per page, up to five verses, and calibration available in Release. The original phrase-first and debug-only recommendations below are superseded by that brief. No personal cursive accuracy or performance has been measured. Prompt: .local/logos-lanes/handwriting-research-prompt.md (not in git).

**Built, awaiting validation: a handwriting canvas that keeps your ink visible, checks the whole verse/passage when you tap “Check,” and uses Vision first on your current iPad, alongside Full words.** No model download. Round 3 supersedes the original single-pass default: `.accurate`, `en-US`, three candidates, correction on with correction-off verification and no verse lexicon; the harness retains single passes, custom words and genuinely correction-off `.fast`. Round 2 adds actual mask clipping, split/join uncertainty and shared history across First letters too. See [native verification](verification.md) for regressions and remaining release checks. Capture pages from Memory → Calibrate handwriting; replay the local folder with [HandwritingBenchmarkTests](../native/Tests/HandwritingBenchmarkTests.swift), setting WOL_CALIBRATION_DIR (TEST_RUNNER_WOL_CALIBRATION_DIR with xcodebuild).

That gives you the experience closest to writing on paper, works offline, and builds on recognition already in Words of Life. Its release should depend on a small benchmark of **your actual cursive handwriting**.

There is also a strong next option: **Apple now exposes handwriting recognition directly from PencilKit strokes through `PKStrokeRecognizer`, but it requires iPadOS/macOS 27.** It cannot run on your current 26.6 devices. Apple says it uses the technology behind Notes and Freeform, runs offline, and includes its model in the OS. Once you use 27, I would benchmark this before adding a third-party model. [Apple, WWDC26, June 2026](https://developer.apple.com/videos/play/wwdc2026/203/).

Research checked **14 October 2026**. I read the requested project documents and implementation. No files were changed, models downloaded, builds run, or private handwriting uploaded.

**1. Recommendation**

For the first version:

- **iPad:** write full words in your normal handwriting on a lined PencilKit canvas.
- **Default unit:** one phrase of roughly 5–12 words, with room to wrap naturally.
- **Check:** tap a button when finished; keep the handwriting in place.
- **Recognition:** Vision `.accurate`, with uncertainty handled explicitly.
- **Checking:** compare recognized words with the library’s NASB95 text.
- **Grading:** suggest a grade only from confirmed recall mistakes; you still choose Again, Hard, Good or Easy.
- **Storage:** retain the schedule in the existing synced `MemoryVerse`; don’t save practice ink by default.

The known verse makes checking substantially easier: the app can align words and identify omissions without needing a general-purpose AI assistant. But it must **not force unclear handwriting into the expected answer**. Otherwise it could congratulate you for a word you wrote incorrectly.

If Vision falls short:

1. Try **Scribble as a “write into typed text” alternative** if you like that experience.
2. On OS 27, benchmark **`PKStrokeRecognizer`** using the same saved ink.
3. On OS 26, **Google ML Kit Digital Ink** is the most practical small stroke-based challenger—about 20 MB per language—but its usage telemetry needs a privacy decision.
4. Only then investigate a downloadable OCR model.

Cloud recognition should be **ruled out for the initial feature under your iCloud-only study rules**. It could become an explicitly chosen fallback if you later change that policy.

**2. Comparison**

“Unknown” below means there is no defensible published measurement for your M2 iPad and handwriting. Model download size is **not** the same as peak working memory.

| Option | Evidence for cursive handwriting | Latency, download and memory | Offline, licence and OS | Effort and experience |
|---|---|---|---|---|
| **Scribble → text field** | A purpose-built handwriting input system. No published accuracy for your hand. Single letters and punctuation still need testing. | Interactive system conversion; exact M2 delay/RAM unpublished. No app-bundled model. | On-device; Apple platform API. iPadOS 14+, with Apple Pencil. | **Low effort.** Ink becomes typed text as you write. Convenient, but interrupts the paper-like experience. [Apple, WWDC20](https://developer.apple.com/videos/play/wwdc2020/10106/). |
| **PencilKit + Vision, accurate** | Image recognition with line-level context; suitable to benchmark for connected handwriting. No personal accuracy guarantee. | M2 timing/RAM unknown. No model download. Existing renderer uses images up to 2,200 pixels on the longest side. | Fully on-device; Apple API. `VNRecognizeTextRequest`: iOS 13/macOS 10.15+. | **Low–medium effort here.** Ink stays visible; recognition happens on Check. Best starting point on 26. [Apple text-recognition documentation, checked 2026-10-14](https://developer.apple.com/documentation/vision/recognizing-text-in-images). |
| **Vision, fast** | Character-oriented recognition offers less context for joined cursive. Worth testing, not assuming equivalent accuracy. | Prioritizes speed; actual M2 improvement unknown. Same packaging advantages. | Same local processing and OS coverage. | Easy alternate configuration. Use only if it passes the same mistake-detection bar. [Apple documentation, checked 2026-10-14](https://developer.apple.com/documentation/vision/recognizing-text-in-images). |
| **PencilKit `PKStrokeRecognizer`** | Direct stroke recognition using Apple’s Notes/Freeform technology. Promising fit; no published accuracy for your hand. | Apple describes it as fast; exact M2 RAM/latency unpublished. Model included in OS. | Offline; Apple API. **iOS/iPadOS/macOS/visionOS 27+.** No Apple Intelligence requirement stated for this recognizer. | **Low–medium effort.** Keeps ink and avoids raster OCR. Preferred challenger when your OS supports it. [Apple, WWDC26](https://developer.apple.com/videos/play/wwdc2026/203/). |
| **Google ML Kit Digital Ink** | Recognizes ordered pen strokes using the Gboard handwriting technology. Designed for handwriting, rather than photographs. Your cursive still needs calibration. | **About 20 MB/language.** Google’s 2020 report gives about **100 ms/line on a typical mobile device**, not an M2 measurement. Current peak RAM unpublished. | Offline after download; proprietary Google SDK terms. Current documented iOS minimum 15.5; no native macOS SDK route. **Usage/performance metrics go to Google; ink and results do not.** | **Medium effort:** stroke adapter, model management and SDK dependency. Good fit for phrase input. [Google, 2020-08-06](https://developers.googleblog.com/digital-ink-recognition-in-ml-kit/), [terms, 2025-05-14](https://developers.google.com/ml-kit/terms). |
| **MyScript iink** | Dedicated handwriting technology with cursive recognition resources, custom lexicons and recognition alternatives. No verified head-to-head result for your hand. | Current complete English package size and M2 peak RAM/latency not established publicly. | Native recognition avoids sending ink to a server; proprietary licensing and activation conditions need checking. SDK 4.2 lists iOS 15 minimum, qualification through 18.7.1, and no native macOS entry. | **Medium–high effort.** Strong interactive writing features, but licensing and a larger integration are disproportionate for this first feature. [MyScript resources](https://developer.myscript.com/docs/interactive-ink/4.1/android/advanced/custom-recognition/), [platform matrix, checked 2026-10-14](https://developer.myscript.com/doc/interactive-ink/4.2/overview/platforms/). |
| **TrOCR-small → Core ML** | Actually trained on handwritten lines. Microsoft reports **4.22% cased character error on IAM**; that is neither word error nor your handwriting accuracy. | **62M parameters; published checkpoint 246 MB.** FP16 weights would be approximately 124 MB before conversion overhead. M2 latency/peak RAM unknown. | Local after installation. Microsoft’s repository is MIT; confirm the exact weight-distribution terms before bundling. Core ML integration can target the app’s existing OS range. | **High effort:** conversion, preprocessing, tokenizer and autoregressive decoder. Single-line input suits it; no verified ready-made Apple package was established. [Microsoft results](https://github.com/microsoft/unilm/tree/master/trocr), [checkpoint files](https://huggingface.co/microsoft/trocr-small-handwritten/tree/main), [licence](https://github.com/microsoft/unilm/blob/master/LICENSE). |
| **SmolVLM-256M / 500M** | General image-to-text models. Published broad multimodal results do not establish dependable cursive checking. | 256M weights: **513 MB** in the published file. Authors report **under 1 GB GPU memory for one-image inference**, not total iPad app memory. M2 timing unknown. | Offline with local runtime; Apache 2.0. MLX Swift’s base package supports iOS 17/macOS 14. | **High effort.** Small for a VLM, but much larger than dedicated stroke recognition. Not my first handwriting choice. [Hugging Face, 2025-01-23](https://huggingface.co/blog/smolervlm), [model and memory claim](https://huggingface.co/HuggingFaceTB/SmolVLM-256M-Instruct), [files](https://huggingface.co/HuggingFaceTB/SmolVLM-256M-Instruct/tree/main). |
| **Qwen3.5-0.8B / 2B** | Published OCR/document benchmarks make these plausible challengers. Those scores do not prove faithful transcription of your cursive. | One published 0.8B bundle is **580 MB Q4_K_M + 205 MB vision component ≈785 MB**. Working memory exceeds the files; M2 timing unknown. 2B is larger. | Offline; Apache 2.0. Needs compatible multimodal llama.cpp or MLX integration. | **High effort.** Test 0.8B before 2B. Existing embedding inference does not make image inference a drop-in change. [Qwen model card, checked 2026-10-14](https://huggingface.co/Qwen/Qwen3.5-0.8B), [conversion files](https://huggingface.co/bartowski/Qwen_Qwen3.5-0.8B-GGUF/tree/main). |
| **GLM-OCR** | A specialized 0.9B document OCR model; strong document benchmarks, but no established result for your cursive practice. | Published GGUF pair: **950 MB + 484 MB ≈1.43 GB**. M2 peak RAM/latency unknown. | Can run locally. Model MIT; full layout pipeline includes Apache-licensed components. | **High effort.** More relevant than a general chat model if OCR becomes necessary, but still too large and unproven to start here. [Author repository/report, March 2026](https://github.com/zai-org/GLM-OCR), [model licence](https://huggingface.co/zai-org/GLM-OCR), [GGUF files](https://huggingface.co/ggml-org/GLM-OCR-GGUF/tree/main). |
| **Apple Foundation Models** | **26’s public framework cannot directly read images.** OS 27 adds image prompts, but handwriting-verification accuracy is unproven. | No app-bundled weights; system-managed assets. Exact recognition RAM/latency unpublished. | Explicit on-device model can work locally once available. Requires eligible hardware, Apple Intelligence and ready models. Image input requires **27**. | Simple prompting, but less suitable than dedicated recognition for judging exact words. [Apple, WWDC26](https://developer.apple.com/videos/play/wwdc2026/241/), [availability requirements](https://developer.apple.com/documentation/FoundationModels/adding-intelligent-app-features-with-generative-models). |
| **Cloud vision, including Claude** | Can interpret images, but superiority on your cursive remains unmeasured. A model may complete familiar Scripture rather than transcribe faithfully. | Network/upload/server delay; no large local weights. API charges apply. | Requires sending handwriting outside your devices/iCloud. Provider service terms apply. | Medium integration effort; unsuitable for the initial privacy policy. Optional only after explicit consent. [Anthropic vision documentation, checked 2026-10-14](https://platform.claude.com/docs/en/build-with-claude/vision). |

I would not train a custom online recognizer first. Stroke-based recognition is attractive because it retains writing order, but implementing an architecture is only part of the work: suitable licensed weights, training data and reliable evaluation are also needed. ML Kit and OS 27’s PencilKit API are the practical ways to try this advantage.

**3. How practice should feel**

On iPad, the default should resemble this:

```text
Memory · [reference]                 Free practice
Input: [First letters] [Full words] [Handwriting]

Phrase 2 of 4                         [Show answer]

┌──────────────────────────────────────────────────┐
│                                                  │
│   Your handwriting stays here                    │
│   ____________________________________________   │
│   ____________________________________________   │
│                                                  │
└──────────────────────────────────────────────────┘

[Undo] [Eraser]                         [Check]
```

After Check:

```text
Your ink remains visible.

Matched: 8 words   Recall slips: 1   Unclear: 1

Unclear word: “I read …”
[Correct what the app read] [Rewrite]

[Try again]                            [Next phrase]
```

After the passage, show the answer with aligned words and the review controls. For free practice, show **Finish/Next verse** and leave the schedule unchanged.

My choices:

- **Full words for handwriting.** First-letter practice remains excellent for the keyboard. Isolated handwritten letter streams have little linguistic context and can be grouped into unintended words.
- **Phrase checking first.** It reduces recognition and alignment complexity while allowing natural cursive. A whole-verse lined page can follow if the benchmark supports it.
- **Check on demand.** Don’t flash red while you are still dotting an “i,” crossing a “t,” or finishing punctuation.
- **Three feedback states:** matched, confirmed mistake, and unclear. Unreadable handwriting is not a memory failure.
- **Show the transcription after checking**, especially around uncertainty. Colour alone would hide why the app judged a word.
- **Ignore capitals and presentation punctuation for the score.** Display the original NASB95 form, including `LORD`. Don’t accept synonyms or changes such as `can`/`cannot`.
- **Keep the first checked attempt for the grade suggestion.** Fixing an OCR error shouldn’t count as a recall slip; rewriting after seeing the answer shouldn’t turn that attempt into effortless recall.
- **Suggest Good for a clean unaided attempt, Hard for a few confirmed slips, Again for substantial help or early reveal.** Easy remains your choice. Unresolved recognition gets no automatic suggestion.

On Mac, keep first-letter typing and add full-word typing using the same comparison logic. I would not build trackpad handwriting: it does not resemble Pencil writing and adds little value. iPhone should retain typing; finger handwriting can be considered separately.

**Scribble details.** The existing iOS practice field is already a `UITextField`, which normally supports Scribble. `UIScribbleInteraction` customizes or suppresses that input; `UIIndirectScribbleInteraction` connects a writable-looking region to a real text input. Neither is an arbitrary `PKDrawing` recognition API. The documented interfaces expose no verse-specific vocabulary, recognition confidence or candidate list. [Apple UIKit documentation, checked 2026-10-14](https://developer.apple.com/documentation/uikit/uiscribbleinteraction), [indirect interaction](https://developer.apple.com/documentation/uikit/uiindirectscribbleinteraction-2dap8).

For first letters, test individual letters, spaces, punctuation and correction gestures before offering Scribble. The current practice logic consumes **each recognized character as the next word’s initial**; a whole word accidentally entered there would advance several words.

**Technical section for Claude**

**4. Recognition and alignment**

The current [HandwritingReading.swift](native/WordsOfLife/Model/HandwritingReading.swift) already:

- renders visible pen strokes in black on white;
- excludes highlighter strokes and existing typed text;
- crops ink with margins and divides tall pages into overlapping bands;
- uses accurate English recognition with language correction;
- retains only `topCandidates(1)` and line rectangles.

That is useful infrastructure, but search transcription and practice checking should have separate configurations.

For practice:

1. Capture an immutable snapshot of the current ink and passage/source hash.
2. Render **ink only**. Never include the printed answer, reference or ruled background in the recognition image.
3. Start with `.accurate`, `en-US`, and three candidates per observation. Vision allows up to ten; these are alternatives for the observed text region, not an independent word probability distribution. [Apple candidate API, checked 2026-10-14](https://developer.apple.com/documentation/vision/recognizedtextobservation/topcandidates(_:)).
4. Benchmark correction **off**, correction **on**, and correction **on with verse words in `customWords`**. Custom words take precedence over the normal lexicon and are ignored when correction is off. [Apple custom-word documentation, checked 2026-10-14](https://developer.apple.com/documentation/vision/recognizetextrequest/customwords).
5. Recognize a phrase with its natural line context. Compare that with whole-canvas recognition; avoid cropping every word separately as the default.
6. Normalize case, whitespace and agreed punctuation rules while retaining the original strings and rectangles.
7. Align word sequences with dynamic programming: substitutions, insertions and deletions. Consider split/join alternatives for spacing errors, without losing repeated-word order.
8. Use character edit distance to identify a plausible alignment or ambiguity—not to automatically forgive a different word.
9. Use alternate candidates conservatively. Don’t pick whichever candidate matches the expected verse and call it correct. Preserve the unrestricted reading and calibrate acceptance on deliberately wrong examples.

The existing `VN` API covers the app’s macOS 14 minimum. Swift’s newer `RecognizeTextRequest` starts at iOS 18/macOS 15; I confirmed those boundaries in the installed SDK. Changing API syntax alone is not evidence of better recognition.

For OS 27, add a separate PencilKit adapter using `updateDrawing` and `recognizedText`, optionally with stroke IDs. Apple’s `indexableContent` deliberately concatenates possible interpretations for search; it must not be treated as the transcription used to grade practice. Recognition results can change across OS versions. [Apple PencilKit recognition guide, checked 2026-10-14](https://developer.apple.com/documentation/pencilkit/recognizing-handwriting-and-converting-to-text).

Known text can also help a small model score plausible readings against alternatives. It cannot safely reduce the problem to “choose this expected word”: the candidate set must include wrong words, omissions and “unclear.” A VLM should receive a neutral transcription prompt, **without the expected verse or reference**, then be checked separately.

The current llama integration performs embeddings. A VLM also needs image preprocessing, vision weights and a compatible multimodal runtime. MLX provides VLM support, but adds another dependency; its current package’s OS 27 Foundation Models bridge is separate from its older-OS inference support. [MLX package, checked 2026-10-14](https://github.com/ml-explore/mlx-swift-lm/blob/main/Package.swift).

**5. Private benchmark**

Build a debug-only **Memory → Calibrate handwriting** screen before committing to an engine.

**What the author writes once**

- Eight NASB95 passages selected from his installed library, covering short and longer wording.
- Each twice: ordinary sermon-note speed and careful handwriting.
- A small set of handwritten first-letter strings for the Scribble comparison.
- About 50 deliberate mistakes across short snippets: wrong short words, omitted negation, missing/extra words, repeated words and swapped order.
- Several erasures, rewritten words, late dots/crossbars, blank canvases and non-text squiggles.

Aim for roughly **400–700 correctly written words**, plus the negative examples. Split the passages in advance into calibration and held-out evaluation groups.

Save privately:

- original `PKDrawing` data;
- stroke order/timing where available;
- canvas dimensions and zoom;
- NASB95 target and source hash;
- **a human-verified transcription of what was actually written**;
- engine configuration, version, candidates and timings.

The human transcription matters: intentionally wrong handwriting must not be labelled with the correct verse as its recognition ground truth.

Use an explicitly local benchmark folder, excluded from backups, archives and ReferenceSync. Never put real ink, Scripture text or benchmark screenshots in Git. The app’s shared drawing JSON keeps coordinates and pressure but omits the timing information useful to online recognizers, so preserve the original PencilKit capture for this experiment.

**What Claude runs**

- **Mac harness:** render the same ink through the existing renderer; evaluate Vision settings and, if justified, local OCR models.
- **iPad harness:** replay the same captures through Vision and ML Kit; evaluate PencilKit recognition when OS 27 is available.
- **Scribble:** the author writes into an actual text input. Its public API cannot replay stored `PKDrawing` data, so this is a separate input/usability trial.
- **Cloud:** excluded unless the author separately authorizes uploading these samples.

Mac results can validate rendering, alignment and identify promising configurations. They cannot establish M2 latency, memory, Pencil feel, or identical recognition results: OS versions, model revisions and execution hardware may differ.

Measure:

| Measure | Purpose |
|---|---|
| Word error rate against the human transcription | Measures recognition, separately from memory |
| Correct/incorrect/unclear decisions against NASB95 | Measures the complete practice checker |
| **False “correct” rate on deliberately wrong words** | Detects answer-forcing and hidden mistakes |
| Unclear rate and false “wrong” rate | Measures how often the author must intervene |
| Cold and warm median/p95 Check latency | Includes rendering, recognition, alignment and display |
| Peak added physical memory and repeated-session growth | Includes model/runtime allocations, not only image buffers |
| UI responsiveness and Pencil usability | Checks that recognition doesn’t interrupt writing |

**Proposed acceptance bar—not measured results:**

- At least **95% normalized word accuracy** on held-out normal-speed handwriting.
- No more than **5% unclear words**.
- Warm phrase Check **p95 ≤1 second**; cold Check **≤2 seconds**.
- No main-thread recognition and no growing memory usage during a 20-minute session.
- **Zero false-correct decisions in the initial deliberate-error set.**

Fifty negative examples are enough to reject an unsafe configuration, but not to establish a sub-1% error rate. Before making that stronger claim, collect at least **300 representative wrong examples with zero false acceptance**; the approximate 95% statistical upper bound is then 1%. Include omissions and wrong short words, not just easy substitutions.

Pick the smallest, simplest local engine that passes. A more accurate transcript does not win if it quietly accepts genuine recall errors.

**6. Build plan**

Start with a benchmark prototype, then implement the selected engine.

| File or area | Proposed work |
|---|---|
| `Model/MemoryPractice.swift` | Add ephemeral full-word/handwriting attempt state, first-attempt results, uncertainty and shared grade suggestions. Preserve free/due session rules. |
| New `Model/MemoryTextComparison.swift` | Pure normalization and alignment, with original text preserved. |
| New `Model/MemoryHandwritingRecognition.swift` | Engine interface, Vision adapter, candidates, rectangles and cancellation/generation handling. |
| New `iOS/MemoryInkCanvas.swift` | Lightweight stable PencilKit canvas: pen, eraser, undo, ruled paper and Pencil/finger policy. Avoid mounting the full study drawing editor for transient practice. |
| `Views/MemoryPage.swift` | Shared input choice, Check/results, uncertainty correction and existing grade/next controls. Today continues using the shared practice view. |
| `iOS/MemoryPracticeField.swift` | Preserve the actual 44-point UIKit control; deliberately configure Scribble for each input mode. |
| `App/DebugScene.swift` and new benchmark harness | Private sample capture, replay and measured output, enabled only for explicit calibration/testing. |
| `native/Tests` / `native/UITests` | Comparison, session, worker-ordering and touch regressions. |
| Project documentation | Record the selected engine and measured limits; update native-plan, verification, reliability and README when implemented. |

**Models and sync.** Version one needs **no new SwiftData model or schema migration**. Ink, transcription and checking state remain transient; the existing schedule syncs through `MemoryVerse`. Keep transient ink when switching input modes within the session, and make leaving an unfinished attempt clear.

If the author later wants saved attempts or cross-device resume, add a synced attempt model with optional/defaulted attributes and optional relationships with inverses. Saved ink must use the study’s existing drawing route. Do not implement durable resume through a local file or `UserDefaults`.

**Claude ops.** No new grading or ink-writing op is needed. The current [ops policy](docs/claude-ops.md:330) intentionally excludes both handwritten input and grading the author’s memory reviews. Keep `open {view:"memory"}`. If saved attempts are added later, provide their read API and any appropriate reversible organization ops.

**Tests and reliability.**

- XCTest: repeated words, omissions, insertions, punctuation, `LORD`, contractions, ambiguous candidates and false-correct traps.
- Session tests: free practice changes no schedule; stale due reviews, retired verses and changed sources cannot be graded incorrectly.
- Worker tests: erase, rewrite, change verse or leave while recognition is running; an old result must never replace a newer attempt.
- iPad XCUITest: draw actual strokes into the canvas, Check, erase/undo, rotate and resize, then query responding controls. Use deterministic recognition for the UI flow; real cursive accuracy belongs in the private benchmark.
- Retain the existing `MemoryPageUITests` and `MemoryDrawingUITests`, including preservation of an unfinished sermon drawing.
- Test populated wide/narrow **Release** layouts with the existing 1 MB simulator stack, plus the physical M2 iPad and installed Mac.
- Choose layout from **parent-offered space**. Keep canvas identity stable; don’t resize it from recognized text or measured content.
- Snapshot ink briefly on its owning actor, then render, recognize and align on an explicit worker. `Task {}` alone does not move work off the main actor.
- Bound image size and queued jobs. A 2,200 × 2,200 grayscale buffer is about **4.8 MB**, but that excludes Vision’s internal memory.

**Size.** The recommended version adds **no model download** and no new inference runtime. Exact compiled-code growth should be measured. Any later model must justify its complete download, working memory and simulator/device integration against the benchmark.

The useful new finding to preserve for a future session is the **OS 27 stroke-recognition option and its grading limits**. I can record that with the approved implementation plan.

Mark-reading round 3 follow-up: spacing evidence alone cannot justify splitting a numeric token or a negative word. The shared guard now preserves numeric tokens and explicit negative words/contractions, including nowhere/nobody/nothing; the guard, Vision candidate chooser and model cleanup have the same synthetic regressions. Saved-source validation compares actual geometry and ink/text, using drawing-save precision on a worker. Changed unsaved writing is read locally and reread from its immutable source after a successful save. This tightens faithfulness; it does not establish real-cursive accuracy or latency.

Mark-reading round 4 follow-up: identical concatenated letters do not justify automatic resegmentation: names and phrases can change meaning. Mark reading now rejects splits, merges and same-letter boundary shifts in guard/chooser/cleanup, retaining explicit correction beside the raw reading. Unfinished cross-device pages now carry marks, provenance and original comparison state as well as ink; fingerprints and continuation acknowledgements cover that metadata so an older/incomplete consumer cannot silently retire the complete local recovery. This changes ownership and transport, not the unmeasured real-cursive recognition claims.
