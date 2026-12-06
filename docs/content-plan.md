# Content plan (gpt-6.1-sol, xhigh, 2026-10-07)

The author asked: "Ask 6.1 sol xhigh what more content should be added to the app and add it all to it." Codex (codex-cli 0.159.2, `gpt-6.1-sol`, reasoning `xhigh`, live web search, read-only) was given an inventory of every source the reference databases held on 2026-10-07 and asked for a build plan: each item's source, licence checked at the source, size, Scripture keys, place in the app and pitfalls. Its answer follows unchanged below the lanes. The prompt, the inventory and the run's log are in `.local/content-research/` on the author's Mac (not in Git).

Everything in its three tiers was built, and "Checked and left out" stays out. The second round (2026-11-21, every free row of a new research report) is [content-plan-2026-11.md](content-plan-2026-11.md). One correction: Berkhof's *Systematic Theology* was already in the books (item 39 says so rightly).

## Lanes

Built in parallel worktrees from 0.60.0, one branch each, all landed on main by 2026-10-08 (each merge checked with the Python tests and Mac and iOS builds):

| Lane | Items | Landed | Decision | Where it is |
|---|---|---|---|---|
| Books | 5, 6, 20, 21, 22, 23, 25, 32, 33, 40 | beb090c | 64 | 30 books in `books.sqlite3`, a Background group |
| Hymns, harmony and Daily | 7, 16, 24, 34; *Faith's Checkbook* | 4cf70d7 | 67 | hymn collections, `harmony_*` tables, the `koechlin` plan |
| Textual variants | 9, 13, 14 (TAGNT), 30 | c7aad04 | 68 | `variants.sqlite3`; SBLGNT in `bible` |
| Facsimiles and audio | 35–38, 39 (all three volumes), 46 | ab00dfa | 69 | `facsimiles.sqlite3` and `facsimile-*.pdf`; WEB audio from the downloads (Mac) or AudioTreasure (iOS) |
| Language tools | 2, 3, 8 | 2ddd70e | 70 | `language_*` tables in the library |
| Atlas and pictures | 28, 29, 44, 45 | 75c6f06 | 71 | `atlas.sqlite3`; pictures with rights in the library |
| Syntax | 31, 41 | 63f61ff | 72 | `linguistics.sqlite3` |
| Bibles | 14 (TVTMS), 15, 17, 18, 26, 27, 42, 43 | 212663a | 73 | `bible` (eight more texts), `extra_verses`, the books outside the 66 |
| Commentaries and dictionaries | 1, 4, 10, 11, 12, 19; the gaps | 3d52b1a | 74 | `comments`, `articles` |

What the lanes couldn't do, and why (each lane's decision says more):

- **Strong's *Systematic Theology*** is page images at CCEL for all three volumes, so it is a facsimile (no text search), not a book.
- **Keil & Delitzsch's Song of Solomon** has no open source here (the Free Use Bible API's chapters are empty); the **Family Bible Notes and People's New Testament** lack Philemon (CrossWire's modules hold nothing for it). Recorded, not filled.
- **The books outside the 66** read side by side but take no notes yet.
- **Little Flock** prints only one Scripture reference, so only one of its hymns links to a passage.
- **Rotherham's** printed accent marks aren't in the module (only its punctuation carries emphasis); **unfoldingWord's** word alignments aren't stored.
- **UBS pictures**: 163 made with ChatGPT and 114 with no licence in their rights line are left out.

**The best additions are fuller language tools, missing Brethren material, a modern open commentary, and better access to background texts.** The app already has an unusually large collection of older commentaries. Adding another overlapping commentary is generally less valuable than completing Darby, replacing abridged lexicons, or making textual variants and biblical geography usable beside the passage.

I checked the repository inventory and the relevant loaders and native features, then researched the sources and permissions below on **7 October 2026**. Nothing was changed, downloaded, installed or launched.

**Build scope:** everything in the three recommendation tiers is intended for addition, with the specific limitations stated. **“Checked and left out” is excluded from the download/build instruction.** A collection with mixed image licences means import its eligible subset, not every file indiscriminately.

## How to read the plan

- **D / S** means download size / approximate final stored size. Sizes marked **reported** come from the publisher; all other sizes are **planning estimates**, not measurements.
- Git repositories are acceptable machine-readable sources. Fetch a pinned snapshot rather than cloning their entire histories.
- A checked catalogue page does not prove that its binary download is intact. Some linked ZIP, EPUB and XML files could not be inspected through the web tool; these are identified where relevant.
- Translations remain **comparison texts**. None supplies missing NASB95 text.
- “Books” below means the existing `books.sqlite3` reader, with `sections` and `section_refs`. Preserve footnotes, tables, Greek, Hebrew and section boundaries.
- The app’s `sermons.sqlite3` is presently Spurgeon-specific. Put additional preachers into Books initially; generalizing the sermon browser is separate app work.

### Reused permission statements

These apply only to the editions supplied by the named source, and individual notices take precedence.

| Label used below | Permission checked at its source |
|---|---|
| **STEM personal-use permission** | STEM permits users to “freely access and use all this material for personal study.” This supports the author’s private library; it is not a blanket permission to republish the site. [STEM Publishing](https://www.stempublishing.com/) |
| **CCEL personal-use permission** | CCEL permits “personal, educational, or non-profit purposes,” subject to notices and exceptions for particular material. Where an old work is independently public domain, that provides an additional basis. [CCEL copyright policy](https://www.ccel.org/about/copyright.html) |
| **On the Wing personal-use permission** | William Gross states that “everything I have given you is free for your personal use.” Keep the modernizer’s notices, preserve his wording and follow the restrictions against selling or modifying these editions. Format conversion should not become editorial rewriting. [Permission statement](https://onthewing.org/Copyright.html) |
| **Gutenberg public domain** | Each Gutenberg catalogue page cited below explicitly identifies its work as “Public domain in the USA.” Keep the electronic edition’s attribution and distinguish it from later introductions or translations. |

Canada’s extension did not revive works whose copyright had already expired. That supports the Canadian public-domain selections below, including authors who died before 1972. [Copyright Board explanation](https://cb-cda.gc.ca/en/unlocatable-owners/general-information-0)

# Tier 1 — must-have

These fill definite gaps in material the author is likely to use regularly. Within the tier, the numbering is my value ranking.

## 1. Complete Darby’s *Synopsis*, especially the Old Testament

The inventory contains the **New Testament only**. Completing this is more valuable for the author than adding another general older commentary.

- **Source and format:** [STEM’s complete HTML contents](https://www.stempublishing.com/authors/darby/synopsis/index.html), covering Genesis through Revelation, with general introductions. Fallback: retain the existing NT module while importing the missing OT from STEM.
- **Licence:** original nineteenth-century work, public domain in Canada and the US; **STEM personal-use permission** covers its electronic presentation.
- **D / S:** approximately **5–15 MB / 10–25 MB** for the complete text.
- **Scripture keys:** book, chapter and section ranges. Darby discusses stretches of text rather than commenting on every verse individually.
- **App placement / effort:** `comments` + `intros` + appropriate `chapter_intros`; **medium**.
- **Pitfalls:** reconcile the NT against the existing source rather than creating two indistinguishable Darby entries. Preserve sections spanning chapters, footnotes and introductory essays.

## 2. Unabridged Brown–Driver–Briggs Hebrew lexicon

The existing TBESH is abridged. Full BDB adds the examples, distinctions and cited passages needed for serious Hebrew word study.

- **Source and format:** [unfoldingWord’s Brown–Driver–Briggs Enhanced repository](https://github.com/unfoldingWord/Brown-Driver-Briggs-Enhanced): `Entries` HTML, `json_output`, `Placeholders` images and [`bdbToStrongsMapping.csv`](https://github.com/unfoldingWord/Brown-Driver-Briggs-Enhanced/blob/main/bdbToStrongsMapping.csv). Prefer the HTML plus assets if JSON drops formatting or images. Fallback: the [original dictionary scan](https://fada.birzeit.edu/handle/20.500.11889/4953), **167.02 MB reported**.
- **Licence:** underlying BDB is public domain. The repository says its changes and additions are “released under a CC BY license”; **it does not specify a version in that statement**. Preserve that exact attribution rather than silently calling it CC BY 4.0. [Source README](https://raw.githubusercontent.com/unfoldingWord/Brown-Driver-Briggs-Enhanced/main/README.md)
- **D / S:** estimated **10–50 MB / 20–80 MB** for the enhanced electronic edition.
- **Scripture keys:** Hebrew/Aramaic headword, BDB entry identifier, cited passages and **many-to-many** Strong’s mappings.
- **App placement / effort:** `articles` + `article_strongs`, with `lexicon` links into entries; extend the native lexicon panel to Hebrew. **Medium**.
- **Pitfalls:** retain subentries, the Aramaic material and image placeholders for scripts not yet represented as Unicode. An Open Scriptures BDB outline is not a substitute for the full dictionary.

## 3. STEP’s full LSJ entries for biblical Greek vocabulary

This complements the existing Intermediate Liddell and Dodson. It provides substantially fuller classical usage for words occurring in biblical Greek.

- **Source and format:** [STEP Bible’s Lexicons directory](https://github.com/STEPBible/STEPBible-Data/tree/master/Lexicons), specifically **“TFLSJ  0-5624 — Translators Formatted full LSJ Bible lexicon”** and **“TFLSJ extra”**. Tab-delimited text; the main file is **22.7 MB reported**. Fallback: the existing Intermediate Liddell remains available.
- **Licence:** **CC BY 4.0**, identified in the [STEP data repository](https://github.com/STEPBible/STEPBible-Data) and file headers.
- **D / S:** approximately **23–30 MB / 30–60 MB**.
- **Scripture keys:** Greek headword and STEP/Strong’s identifiers; cited biblical passages where supplied.
- **App placement / effort:** `lexicon` or full `articles` with `article_strongs`; existing word-study panel. **Medium**.
- **Pitfalls:** this is full LSJ **entries for the supplied biblical vocabulary**, not the entire classical dictionary. Preserve extended identifiers, aliases and shared entries instead of truncating everything to a single Strong’s number.

## 4. Morrish’s *New and Concise Bible Dictionary*

This is particularly well matched to an assembly Bible student. Its book surveys, doctrinal articles, typology, chronological tables and synonym appendix add a perspective absent from the present general dictionaries.

- **Source and format:** [complete STEM HTML index](https://www.stempublishing.com/dictionary/index.html), including the [chronological and synonym appendix](https://www.stempublishing.com/dictionary/858_877.html). Fallback: the same publisher’s individual alphabetical pages.
- **Licence:** original work is public domain in Canada and the US; **STEM personal-use permission** for the electronic edition.
- **D / S:** approximately **5–15 MB / 10–25 MB**.
- **Scripture keys:** dictionary headword, topic and Scripture references; appendices additionally by historical period and Greek synonym group.
- **App placement / effort:** `articles`, `article_refs`, selected `article_strongs`; retain chronology tables as structured articles. **Medium**.
- **Pitfalls:** preserve aliases and tabular alignment. Older dates and archaeological identifications should remain attributed historical conclusions, not become the app’s unquestioned timeline.

## 5. Three foundational F. B. Hole books

Hole’s commentary is already present; these systematic instructional books are separate additions. They are concise, readable and especially appropriate to the author’s church setting.

| Exact book and HTML source | Value | Estimated D / S |
|---|---|---|
| [*Foundations of the Faith*](https://www.stempublishing.com/authors/hole/Faith/Foundations.html) | A compact doctrinal foundation. | 0.3–1 MB / 0.5–2 MB |
| [*The Great Salvation*](https://www.stempublishing.com/authors/hole/Salv/Great_Salvation.html) | Explains salvation’s principal terms and distinctions. | 0.3–1 MB / 0.5–2 MB |
| [*Outlines of Truth*](https://www.stempublishing.com/authors/hole/Truth/Truth.html) | A useful reference for connected doctrinal study. | 0.3–1 MB / 0.5–2 MB |

- **Licence:** Hole died in 1964: public domain in Canada; **STEM personal-use permission** independently supports these electronic editions. Do not assume every later Hole edition is public domain in the US.
- **Fallback:** publisher EPUBs where available in [STEM’s ebook catalogue](https://www.stempublishing.com/ebooks/_catalog/79f2a652/79f2a652_books.html).
- **Keys / placement / effort:** chapter or doctrinal section, with extracted Scripture references; Books, Theology group; **small** using a reusable STEM HTML loader.
- **Pitfalls:** keep the three works separate and distinguish their book sections from existing Hole commentary rows.

## 6. Five Samuel Ridout books

These add practical study method, tabernacle interpretation, ecclesiology and a whole-Bible survey from another major Brethren writer.

**Import these five titles from the [publisher’s HTML index](https://www.stempublishing.com/authors/S_Ridout/index.html):**

| Title | Why it belongs |
|---|---|
| *How to Study the Bible* | Practical help with the author’s actual study process. |
| *Lectures on the Tabernacle* | Extended treatment of Exodus and typology. |
| *The Church and Its Order* | Relevant to assembly practice and ecclesiology. |
| *The Person and Work of the Holy Spirit* | A connected doctrinal treatment. |
| *From Genesis to Revelation* | A useful survey and orientation resource. |

- **Licence:** public-domain originals; **STEM personal-use permission**. Fallback: publisher EPUBs through its ebook catalogue.
- **D / S:** approximately **0.5–2 MB / 1–4 MB per title**, **3–8 MB / 5–15 MB combined**.
- **Keys / placement:** Books, by lecture/chapter, with `section_refs`; tabernacle chapters may also link from Exodus.
- **Pitfalls:** *How to Study the Bible* has multiple parts that should form one book. Do not import Ridout’s entire author directory merely because this bounded five-book selection is recommended.
- **Effort:** **small to medium**, sharing the STEM loader.

## 7. *Little Flock*, 1881 edition — hymn words

This is the most personally relevant hymn addition. The existing Open Hymnal is useful, but it does not replace a Brethren hymnbook.

- **Source and format:** [STEM’s 1881 hymn index and individual HTML texts](https://www.stempublishing.com/hymns/1881/index.html). Fallback: the publisher’s first-line index, used to verify the import.
- **Licence:** 1881 texts are public domain in Canada and the US; **STEM personal-use permission**. This recommendation covers **this edition’s words**, not later tune books or modern revisions.
- **D / S:** approximately **1–3 MB / 2–5 MB**.
- **Keys:** collection, printed hymn number, first line, metre and explicit biblical references.
- **App placement / effort:** `hymns` + `hymn_refs`; add collection, number, metre and first-line metadata. Mac and iPad should offer a collection picker and number lookup. **Medium**.
- **Pitfalls:** retain alternate stanzas and printed numbering. Do not invent a complete hymn count before traversing the source. Exclude the separately copyrighted history and modern arrangements discussed below.

## 8. unfoldingWord Hebrew and Aramaic grammars; published Greek grammar material

These make morphology codes intelligible at the point of study. Hebrew and Aramaic are the strongest additions; the Greek grammar is useful but unfinished.

- **Sources and formats:** [Hebrew grammar](https://uhg.readthedocs.io/en/latest/front.html), [Aramaic grammar](https://uag.readthedocs.io/en/latest/front.html), [Greek grammar](https://ugg.readthedocs.io/en/latest/front.html). RST sources: [Hebrew ZIP](https://git.door43.org/unfoldingWord/en_uhg/archive/master.zip), [Aramaic ZIP](https://git.door43.org/unfoldingWord/en_uag/archive/master.zip); the Greek front matter links its Door43 source. Fallback: the published Read the Docs HTML.
- **Licence:** each identifies **“Creative Commons Attribution-ShareAlike 4.0 International License.”**
- **D / S:** approximately **1–10 MB per grammar**, **3–20 MB combined** after text conversion.
- **Keys:** grammatical term, morphology category and example passages.
- **App placement / effort:** `articles` + `article_refs`, optionally mirrored as Books. Link morphology explanations from the word-study panel: popover on Mac, sheet on iPad. **Medium**.
- **Pitfalls:** Greek pages marked **UNDER CONSTRUCTION** must remain visibly incomplete; omit empty placeholders. Preserve right-to-left examples and the publisher’s derivative-work/trademark instructions.

## 9. UBS Hebrew Old Testament Text Project

This adds actual discussion of difficult OT readings, with ratings and explanatory factors. It fills a much larger gap than another short devotional commentary.

- **Source and format:** [UBS HOTTP repository folder](https://github.com/ubsicap/ubs-open-license/tree/main/HOTTP): `HOTTP.XML`, `HOTTP-FACTORS-EN.HTML`, `HOTTP-RATINGS-EN.HTML`. Fallback: retain the explanatory HTML alongside the parsed XML.
- **Licence:** **CC BY-SA 4.0**, stated in the source folder.
- **D / S:** estimated **2–10 MB / 5–20 MB**.
- **Keys:** disputed OT passage, reading, A–D rating and explanatory factors; map Hebrew numbering explicitly.
- **App placement / effort:** initially `comments` with a distinct “Textual notes” category; preferably structured variant/rating tables feeding a native Textual Variants panel. **Medium initially; large for the complete feature**.
- **Pitfalls:** these are the project’s **preliminary/interim reports**, not the later complete *Critique textuelle de l’Ancien Testament*, and not the BHS/BHQ apparatus. Preserve exactly what each rating evaluates.

## 10. Repair JFB’s missing Song of Songs

This is a completeness repair, not a new commentary purchase.

- **Source and format:** [CCEL’s JFB edition](https://www.ccel.org/ccel/jamieson/jfb.html), offering ThML XML, EPUB, HTML and PDF. Prefer its advertised XML; fallback: [HTML contents](https://ccel.org/ccel/jamieson/jfb.toc.html).
- **Licence:** nineteenth-century original, public domain in Canada and the US; **CCEL personal-use permission**.
- **D / S:** full-source estimate **5–15 MB / 10–30 MB**; the missing-book addition is much smaller.
- **Keys / placement:** verse/range commentary and introductions; existing `comments` + `intros`.
- **Pitfalls:** the app’s current commentary has 65 books while its introductions have 66. Verify Song’s actual comments and repair the loader/import. This compact JFB edition should not be relabelled as the much larger six-volume work.
- **Effort:** **small to medium**.

## 11. Finish ingesting UBS flora, fauna and realia

The download configuration already names these files, but the inventory does not show their articles. This is an inexpensive way to explain plants, animals, objects and everyday practices.

- **Source and format:** [UBS flora/fauna/realia XML folder](https://github.com/ubsicap/ubs-open-license/tree/main/flora-fauna-realia), including [`FAUNA_1.1_en.xml`](https://raw.githubusercontent.com/ubsicap/ubs-open-license/main/flora-fauna-realia/XML/FAUNA_1.1_en.xml) and the corresponding `FLORA_1.1_en.xml` and `REALIA_1.1_en.xml`.
- **Licence:** **CC BY-SA 4.0** under the [UBS repository statement](https://raw.githubusercontent.com/ubsicap/ubs-open-license/main/README.md).
- **D / S:** approximately **2–10 MB / 5–20 MB**; downloads may already be available to the implementing agent.
- **Keys / placement:** topic/headword, biblical occurrences and supplied language identifiers; `articles`, `article_refs`, `article_strongs`.
- **Pitfalls:** uncertain plant and animal identifications should stay uncertain. Preserve alternative identifications and distinctions between an ancient object and a modern illustration.
- **Effort:** **medium**, principally a new XML parser.

## 12. Bob Utley’s complete Bible commentary and Special Topics

This is the best clearly permitted modern commentary addition I found. Its introductions, textual observations and substantial topical essays complement the app’s predominantly older material.

- **Sources and formats:** [NT HTML commentary index](https://freebiblecommentary.org/new_testament_studies/written_commentaries.htm) and [OT source index](https://freebiblecommentary.org/old_testament_studies/old_testament_studies.htm). Prefer linked HTML; fallback: publisher PDFs, such as [Genesis 1–11](https://freebiblecommentary.org/pdf/eng/VOL01AOT.pdf) and [Daniel](https://freebiblecommentary.org/pdf/eng/VOL14OT.pdf).
- **Licence:** the publisher requires copies/distribution to “be made available at no cost,” with author and website attribution. This is a **free-use permission**, not public domain or a Creative Commons licence. [Publisher’s permission statement](https://freebiblecommentary.org/new_testament_studies/nt_PdfEngIndex.html)
- **D / S:** HTML estimate **20–60 MB / 40–100 MB**; complete PDFs would be larger and are unnecessary for the normal reader.
- **Keys / placement:** `comments`, `intros`, `chapter_intros`; Special Topics in `articles` with reference links.
- **Pitfalls:** preserve his interpretive position. In particular, keep the **1996 and 2024 Revelation editions distinct**; they represent different approaches. Embedded modern Bible quotations remain commentary quotations, not a new translation dataset.
- **Effort:** **medium**; HTML coverage and section-range extraction need verification.

# Tier 2 — strong additions

These provide substantial value, but some require new interfaces or serve less frequent study needs.

## 13. SBL Greek New Testament, with its edition-comparison apparatus

This supplies a clearly licensed Greek NT and an accessible introduction to textual differences.

- **Source and format:** [Faithlife’s SBLGNT repository](https://github.com/Faithlife/SBLGNT). Prefer the [TEI conversion repository](https://github.com/jjmccollum/sblgnt-tei), especially `xml/sblgnt_tei.xml`; fallback: upstream USFM/text files.
- **Licence:** **CC BY 4.0**, under the [current SBLGNT licence](https://sblgnt.com/license/) and [TEI conversion licence](https://raw.githubusercontent.com/jjmccollum/sblgnt-tei/main/LICENSE).
- **D / S:** approximately **1–5 MB / 5–15 MB**.
- **Keys:** verse, variant unit and reading supported by a named printed edition.
- **App placement / effort:** Greek comparison in `bible`; structured `variant_units`, `readings` and `witnesses` in a new reference feature. Mac sidebar panel and iPad sheet should show competing readings with provenance. **Large overall**.
- **Pitfalls:** this apparatus compares **printed editions**, not a comprehensive set of manuscript witnesses. Do not label it “NA28 apparatus.” Pin the edition, preserve conversion corrections and retain the handling of John 7:53–8:11.

## 14. STEP versification mappings and the TAGNT readings currently discarded

This improves the accuracy of resources already present. It also exposes edition differences the current TAGNT import throws away.

- **Source and format:** [STEP Versification directory](https://github.com/STEPBible/STEPBible-Data/tree/master/Versification), especially **TVTMS**; **5.52 MB reported**. Reuse TAGNT from the [same data repository](https://github.com/STEPBible/STEPBible-Data).
- **Licence:** **CC BY 4.0**, identified in the repository and file headers.
- **D / S:** TVTMS approximately **5.5 MB / 5–15 MB**; retaining additional TAGNT readings approximately **5–30 MB extra stored**.
- **Keys:** edition-specific book/chapter/verse mappings, including Hebrew, English, Latin and Greek traditions; TAGNT additionally by edition and token.
- **App placement / effort:** new reusable versification tables; edition-aware word/textual-variant views. **Medium for mappings; large for the edition UI**.
- **Pitfalls:** TVTMS contains conditional rules, not a universal offset table. TAGNT’s edition readings are not a manuscript apparatus. Do not present all editions’ tokens as one sentence.

## 15. Complete and correctly number the Septuagint; add Updated Brenton English

The current import excludes the Apocrypha and uses approximate canonical verse matching. Fixing that makes the existing LXX substantially more trustworthy.

- **Sources and formats:** [Greek Brenton with Apocrypha](https://ebible.org/bible/details.php?id=grcbrent), whose publisher links `grcbrent_usfm.zip`; [original English Brenton](https://ebible.org/bible/details.php?id=eng-Brenton), with [`eng-Brenton_usfm.zip`](https://ebible.org/Scriptures/eng-Brenton_usfm.zip); and [Updated Brenton English](https://ebible.org/bible/details.php?id=englxxup), offering EPUB and developer formats. Fallback: publisher HTML. The Greek archive contents were not inspected.
- **Licence:** Greek and original English are explicitly **public domain**. Updated Brenton states **“CC0 Public Domain dedication on language updates by Adam Boyd in 2020.”**
- **D / S:** combined estimate **5–15 MB / 15–35 MB**.
- **Keys:** retain **native LXX numbering**, Psalm superscriptions and distinct additional books; provide mapped NASB references where a validated mapping exists.
- **App placement / effort:** `bible`, with a separate Background/Deuterocanonical selector and versification metadata. **Medium to large**.
- **Pitfalls:** Brenton’s Greek is not a modern Göttingen critical edition. Preserve alternative Daniel/Esther material as supplied. Never force every extra passage into the Protestant 66-book namespace or use textual similarity as an authoritative mapping.

## 16. Robertson/Broadus *Harmony of the Gospels*

The app already has parallel-passage groups. A named, ordered harmony adds narrative sequence, section titles and explanatory essays.

- **Source and format:** [Gutenberg catalogue](https://www.gutenberg.org/ebooks/36264) and [complete HTML](https://www.gutenberg.org/files/36264/36264-h/36264-h.htm). Fallback: catalogue EPUB.
- **Licence:** “Public domain in the USA”; 1922 edition, also public domain in Canada.
- **D / S:** approximately **1–3 MB / 3–8 MB**.
- **Keys:** ordered harmony section and multiple Gospel passage ranges; retain its analytical outline and OT quotation index.
- **App placement / effort:** extend `parallels` with source, section title and order; explanatory material in Books. Mac shows Gospel columns; iPad provides stacked or horizontally selectable passage panels. **Medium**.
- **Pitfalls:** use the author’s NASB95 in the panels while retaining the book’s RV text as part of the historical edition. Chronological decisions are Robertson’s reconstruction, not established dates.

## 17. Open English Bible, Commonwealth edition

A modern open comparison text with familiar Canadian spelling. Its value is comparison, particularly where modern phrasing helps reveal a translation decision.

- **Source and format:** stable [2025.6 Commonwealth USFM ZIP](https://openenglishbible.org/oeb/2025.6/OEB-2025.6-Cth.usfm.zip); fallback: [same release’s HTML](https://openenglishbible.org/oeb/2025.6/OEB-2025.6-Cth.html).
- **Licence:** **CC0**, under the [publisher’s release and rights statement](https://openenglishbible.org/).
- **D / S:** approximately **1–4 MB / 5–12 MB**.
- **Keys / placement:** verse-based comparison in `bible`; **small** with a competent USFM loader.
- **Pitfalls:** the published OT is **partial**, although the NT is complete. Show its real coverage and do not import unfinished repository drafts as completed translation books.

## 18. unfoldingWord Literal Text and Simplified Text

ULT and UST are complementary translator-oriented renderings: one exposes form, the other makes implied meaning explicit. Together they can clarify why English translations differ.

- **Sources and formats:** publisher-linked USFM repositories, [ULT](https://git.door43.org/unfoldingWord/en_ult) and [UST](https://git.door43.org/unfoldingWord/en_ust), through the [official content catalogue](https://unfoldingword.org/for-translators/content/). Fallback: official release PDFs, including the checked [ULT v85 PDF](https://git.door43.org/unfoldingWord/en_ult/releases/download/v85/en_ult_v85.pdf).
- **Licence:** **CC BY-SA 4.0**, explicitly listed for both resources in the publisher’s catalogue.
- **D / S:** combined estimate **5–20 MB / 15–40 MB**.
- **Keys / placement:** verse-based comparisons in `bible`; retain supplied alignment identifiers separately if useful. **Medium**.
- **Pitfalls:** label their translator-oriented purposes. Remove USFM alignment markup from displayed sentences without losing the underlying mappings. Pin matching releases; do not assume the checked PDF version will remain the latest.

## 19. translationWords, translationQuestions and translationAcademy

These complement existing translationNotes without duplicating it. The first is a term dictionary, the second supplies passage comprehension questions, and the third explains translation and interpretation concepts.

- **Sources and formats:** publisher-linked repositories [translationWords](https://git.door43.org/unfoldingWord/en_tw), [translationQuestions](https://git.door43.org/unfoldingWord/en_tq) and [translationAcademy](https://git.door43.org/unfoldingWord/en_ta), using Markdown/TSV and supporting metadata. Fallback: published online versions linked from the [official catalogue](https://unfoldingword.org/for-translators/content/).
- **Licence:** **CC BY-SA 4.0**, stated for these resources by the publisher.
- **D / S:** approximately **1–10 MB per resource / 10–30 MB combined stored**.
- **Keys / placement:** words by topic and linked passages in `articles`; questions by verse range in `comments` with a “Questions” category; Academy as articles or Books.
- **Pitfalls:** repair internal `rc://` links. Keep questions and answers distinguishable. TranslationAcademy is somewhat marginal for the author, but its interpretive explanations justify a small English-only pack.
- **Effort:** **medium**, sharing Door43 metadata and Markdown parsing.

## 20. Five further F. W. Grant books

These provide connected Brethren theology beyond the existing *Numerical Bible*.

Import from [STEM’s complete author index](https://www.stempublishing.com/authors/FW_Grant/index.html):

| Title | Value | Estimated D / S |
|---|---|---|
| *Christian Holiness* | Justification, acceptance and practical holiness. | 0.5–2 MB / 1–4 MB |
| *The Lessons of the Ages* | A connected dispensational survey. | 0.3–1 MB / 0.5–2 MB |
| *The Crowned Christ* | A substantial Christological treatment. | 0.5–2 MB / 1–4 MB |
| *Genesis in the Light of the New Testament* | Connections between Genesis and NT interpretation. | 0.5–2 MB / 1–4 MB |
| *The Prophetic History of the Church* | Grant’s interpretation of Revelation 2–3. | 0.3–1 MB / 0.5–2 MB |

- **Licence:** public-domain originals; **STEM personal-use permission**.
- **Format / fallback:** linked HTML chapters; publisher EPUB where available.
- **Keys / placement:** Books with `section_refs`; retain Revelation and Genesis section ranges.
- **Pitfalls:** label prophetic and typological interpretation as Grant’s. Deduplicate material repeated in miscellaneous collections; do not add another copy of the *Numerical Bible*.
- **Effort:** **small to medium**, using the STEM loader.

## 21. Four major Puritan books missing from the inventory

These add practical contentment, pastoral consolation and compact systematic theology.

| Title and preferred EPUB | Why it is worth adding | Estimated EPUB D / S |
|---|---|---|
| Burroughs, [*The Rare Jewel of Christian Contentment*](https://onthewing.org/user/Burroughs%20-%20Jewel%20of%20Contentment%20-%20Modern.epub) | One of the most useful Puritan treatments of contentment. | 0.3–2 MB / 1–3 MB |
| Sibbes, [*The Bruised Reed*](https://onthewing.org/user/Sibbes%20-%20Bruised%20Reed%20-%20Updated.epub) | Gentle, Christ-centred pastoral encouragement. | 0.2–1 MB / 0.5–2 MB |
| Bridge, [*A Lifting Up for the Downcast*](https://onthewing.org/user/Bridge_Wm%20-%20Lifting%20Up%20the%20Downcast.epub) | Thirteen sermons addressing spiritual discouragement. | 0.3–2 MB / 1–4 MB |
| Ames, [*The Marrow of Sacred Divinity*](https://onthewing.org/user/Ames%20-%20Marrow%20of%20Sacred%20Divinity.epub) | A compact Reformed theological reference. | 0.5–3 MB / 2–6 MB |

- **Licence:** these are **William Gross’s modernized editions**, covered by **On the Wing personal-use permission**; do not describe the modernized wording as wholly public domain.
- **Fallback:** publisher PDFs in the [Classics catalogue](https://onthewing.org/Classics.html), reporting approximately **1.375, 0.4, 1.7 and 3 MB**, respectively. Some EPUBs returned a binary-format limitation or cache miss to the web tool; the publisher links and permission were checked.
- **Keys / placement:** Books, chapter/sermon sections and `section_refs`.
- **Pitfalls:** preserve the modernization notice and editorial wording. Bridge’s separate “No Reason for Discouragements” is an excerpt from this book, not another addition.
- **Effort:** **small** once the EPUB loader preserves navigation and footnotes.

## 22. Watson’s *Ten Commandments* and *Lord’s Prayer*

*A Body of Divinity* is already present. These complete the most useful related Watson treatments and provide substantial help with prayer and Christian conduct.

- **Sources and formats:** [*Ten Commandments*](https://www.ccel.org/ccel/watson/commandments.html), advertised [ThML XML](https://www.ccel.org/ccel/w/watson/commandments.xml); [*Lord’s Prayer*](https://www.ccel.org/ccel/watson/prayer.html), advertised [ThML XML](https://www.ccel.org/ccel/w/watson/prayer.xml). XML fetches returned cache misses; fallback: linked HTML or EPUB.
- **Licence:** public-domain originals; **CCEL personal-use permission**.
- **D / S:** approximately **0.5–2 MB / 1–4 MB each**.
- **Keys / placement:** Books, by commandment or petition; `section_refs`, particularly Exodus 20, Deuteronomy 5, Matthew 6 and Luke 11.
- **Pitfalls:** do not re-import *A Body of Divinity*. Retain headings that distinguish exposition from objections and applications.
- **Effort:** **small**, using the existing CCEL ThML loader.

## 23. Three practical theology and biography additions

| Work and preferred source | Value | Licence and fallback | Estimated D / S |
|---|---|---|---|
| Machen, [*Christianity and Liberalism* — HTML](https://ccel.org/ccel/machen/liberalism/home.html) | Clear distinctions concerning doctrine, Scripture, Christ and salvation. | Source explicitly says public domain and distribution without restriction; 1923 work. Fallback: chapter HTML through the same contents. | 0.2–1 MB / 0.5–2 MB |
| Ryle, [*Practical Religion* — HTML](https://www.gutenberg.org/files/38162/38162-h/38162-h.htm) | Complements *Holiness* with practical treatments of prayer, Bible reading and Christian life. | “Public domain in the USA” on [catalogue](https://www.gutenberg.org/ebooks/38162); also Canadian PD. EPUB fallback there. | 0.5–2 MB / 1–4 MB |
| Pierson, [*George Müller of Bristol* — HTML](https://www.gutenberg.org/cache/epub/26522/pg26522-images.html) | A major prayer-and-faith biography, particularly appropriate to the author. | “Public domain in the USA” on [catalogue](https://www.gutenberg.org/ebooks/26522); also Canadian PD. EPUB fallback there. | 0.5–2 MB / 1–5 MB |

- **Keys / placement:** Books by chapter, with actual cited Scripture in `section_refs`; biography dates may be searchable metadata.
- **Pitfalls:** Machen’s electronic edition notes spelling modernization. Do not import a modern publisher’s introduction into Ryle or Müller by substituting a different edition.
- **Effort:** **small per book** with CCEL/Gutenberg HTML parsing.

## 24. Jean Koechlin’s five-year *Day by Day* commentary

A particularly relevant Brethren devotional reading companion. It adds an organized multi-year journey rather than another collection of isolated daily quotations.

- **Source and format:** [publisher’s download page](https://www.stempublishing.com/authors/koechlin/dbd/index.html). English EPUBs: [Year 1](https://www.stempublishing.com/authors/koechlin/dbd/en/DaybyDayYear1.epub), [Year 2](https://www.stempublishing.com/authors/koechlin/dbd/en/DaybyDayYear2.epub), [Year 3](https://www.stempublishing.com/authors/koechlin/dbd/en/DaybyDayYear3.epub), [Year 4](https://www.stempublishing.com/authors/koechlin/dbd/en/DaybyDayYear4.epub), [Year 5](https://www.stempublishing.com/authors/koechlin/dbd/en/DaybyDayYear5.epub). Fallback: publisher web edition. The page expressly offers downloads for computer/tablet/phone; individual payloads were not inspected.
- **Licence:** **STEM personal-use permission** and explicit publisher download provision. **Not public domain**: Koechlin died in 2009.
- **D / S:** approximately **2–8 MB / 5–15 MB combined**.
- **Keys:** year and day ordinal, passage range and commentary.
- **App placement / effort:** extend `reading_calendar` and `devotional` for multi-year plans. Mac and iPad Daily views need a shared start date and progress stored in SwiftData. **Medium import; large complete feature**.
- **Pitfalls:** the source deliberately omits some passages; do not call it an exhaustive whole-Bible reading plan. Display the author’s NASB95 for readings rather than manufacturing another KJV variant from its quotations.

## 25. Philo, in C. D. Yonge’s translation

Josephus is already present. Philo adds a different first-century Jewish voice: creation, law, allegorical interpretation, virtue and diaspora life.

- **Source and format:** [CCEL’s *Works of Philo Judaeus*](https://www.ccel.org/ccel/philo/works.html), advertised [ThML XML](https://www.ccel.org/ccel/p/philo/works.xml). Fallback: the [45-work Yonge HTML collection](https://www.earlychristianwritings.com/yonge/). The XML returned a cache miss.
- **Licence:** Yonge’s translation is explicitly identified as **public domain** by the fallback source; **CCEL personal-use permission** for its edition.
- **D / S:** approximately **3–10 MB / 5–20 MB**.
- **Keys / placement:** Books → Background, by treatise and numbered section; Scripture links only for actual biblical citations.
- **Pitfalls:** this is the Yonge corpus, **not every surviving Philo work**. Exclude modern introductions and new editorial material, including a modern reprint’s introduction. Philo’s interpretation is a background source, not evangelical commentary.
- **Effort:** **small with ThML; medium with HTML**.

## 26. Targum Onkelos, Etheridge’s English translation

A useful comparison for how the Pentateuch was rendered and interpreted in Jewish Aramaic tradition.

- **Source and format:** [eBible’s Onkelos catalogue](https://ebible.org/bible/details.php?id=engoke), [USFM ZIP](https://ebible.org/Scriptures/engoke_usfm.zip). Fallback: publisher EPUB/HTML.
- **Licence:** publisher marks it **“public domain”**; Etheridge’s nineteenth-century translation is public domain in Canada and the US.
- **D / S:** approximately **1–3 MB / 3–8 MB**.
- **Keys / placement:** Pentateuch verse references, with Hebrew/English numbering mappings; `bible` under Background comparisons.
- **Pitfalls:** import **Onkelos**, not a purported complete collection of all Targums. Preserve additions and paraphrases as part of its interpretation. Do not convert them into NASB notes without attribution.
- **Effort:** **small to medium**.

## 27. KJV Apocrypha

This supplies a compact historical collection the author can consult for Second Temple background and the history of biblical canons.

- **Source and format:** [eBible KJV catalogue](https://ebible.org/bible/details.php?id=eng-kjv), [USFM ZIP](https://ebible.org/Scriptures/eng-kjv_usfm.zip). Fallback: publisher EPUB.
- **Licence:** publisher marks the text **public domain**, with the UK royal-patent qualification; Canada/US use is covered by the stated public-domain basis.
- **D / S:** whole archive estimated **3–8 MB**; additional Apocrypha approximately **1–3 MB stored**.
- **Keys / placement:** separate book identifiers and native chapter/verse numbering; `bible` → Background/Apocrypha.
- **Pitfalls:** import only the missing books, not a second canonical KJV. Esther/Daniel additions and Esdras names need explicit mappings. Keep canon status visible.
- **Effort:** **medium**, chiefly the additional-book namespace and reader.

## 28. OpenBible’s newer Bible geocoding dataset

This improves the atlas with evidence, uncertainty and multiple candidate locations. That is more useful than treating every ancient name as one certain modern coordinate.

- **Source and format:** [Bible-Geocoding-Data repository](https://github.com/openbibleinfo/Bible-Geocoding-Data): `ancient.jsonl`, `modern.jsonl`, `geometry.jsonl`, `image.jsonl`, `source.jsonl`. Fallback: publisher’s existing geodata presentation.
- **Licence:** **CC BY 4.0** for its data; OpenStreetMap-derived geometry has separate **ODbL 1.0** terms; images have individual licences. [Dataset README](https://raw.githubusercontent.com/openbibleinfo/Bible-Geocoding-Data/main/readme.md)
- **D / S:** approximately **5–30 MB / 10–60 MB**, excluding photographs.
- **Keys:** ancient place identifier, candidate modern location, evidence/source and Scripture occurrences.
- **App placement / effort:** extend `people.sqlite3` geography or add a dedicated geo database. Mac/iPad Atlas should show alternative locations and confidence/source details. **Medium**.
- **Pitfalls:** do not merge same-named places indiscriminately. Keep polygon provenance and ODbL attribution separate from CC BY data. Preserve uncertainty rather than selecting one coordinate silently.

## 29. Two bounded illustration/photo collections

These add tangible historical and natural-world context to the dictionaries and atlas.

| Collection | Source and format | Size | Rights and selection |
|---|---|---|---|
| **OpenBible place photographs** | Publisher [512-pixel thumbnail ZIP](https://a.openbible.info/geo/thumbnails.zip), joined to `image.jsonl` in the [geodata repository](https://github.com/openbibleinfo/Bible-Geocoding-Data). Fallback: individual URLs recorded in metadata. | **180 MB download reported**; selected stored subset up to roughly 180 MB. | **Per-image licences**, not the dataset’s blanket CC BY licence. Import only images whose metadata clearly permits this use. |
| **UBS translation illustrations** | [UBS images repository](https://github.com/ubsicap/ubs-open-license/tree/main/images), images and accompanying metadata. Fallback: the repository’s individual assets. | Estimate **100–500 MB download / 50–250 MB stored** after appropriate resizing; exact eligible count unmeasured. | The [repository statement](https://raw.githubusercontent.com/ubsicap/ubs-open-license/main/README.md) requires respect for **individual image copyrights/licences**. Filter for explicit PD, CC BY, CC BY-SA or suitable non-commercial permission. |

- **Value:** place photographs help geography; UBS illustrations help explain animals, objects and customs. Neither collection should be downloaded at original photographic resolution merely for sidebar use.
- **Keys / placement:** `pictures` + `picture_refs`, plus place joins. Add per-image creator, licence, licence URL, source URL and caption metadata.
- **Native work:** the picture UI currently assumes Doré or the two historical map collections. Add named Photos and Illustrations collections on both Mac and iPad.
- **Pitfalls:** no guessed Scripture links from a vague caption; no blanket licence inheritance; retain original captions and uncertainty.
- **Effort:** **medium for each collection**.

## 30. CNTR early Greek manuscript transcriptions

These supply actual manuscript readings, which are fundamentally different from SBLGNT’s comparison of printed editions. They are valuable for advanced NT study.

- **Source and format:** [Center for New Testament Restoration transcriptions repository](https://github.com/Center-for-New-Testament-Restoration/transcriptions): manuscript classes 1–3, in its **Manuscript Encoding Standard** text format. Use the supplied `MES.g4` grammar and [technical documentation](https://greekcntr.org/resources/technical.pdf). Fallback: the project’s [online collation tools](https://greekcntr.org/).
- **Licence:** **CC BY-SA 4.0**, explicitly stated in the [repository README](https://raw.githubusercontent.com/Center-for-New-Testament-Restoration/transcriptions/master/README.md).
- **D / S:** estimated **10–60 MB / 50–200 MB**, depending on alignment and indexing.
- **Keys:** manuscript/witness, passage, page/column/line and reading; retain correction hands and fragment boundaries.
- **App placement / effort:** a new witness browser and textual-variant reference database. Mac can show aligned witnesses; iPad should show a selected variant with expandable diplomatic readings. **Large**.
- **Pitfalls:** lacunae, damaged letters, corrections and nomina sacra are meaningful markup. An absent verse in a fragment is not evidence of deliberate omission. Do not strip the encoding into plain sentences. This recommendation covers the licensed manuscript transcriptions, not every separately sourced “critical text” file in the repository.

## 31. MACULA Greek and Hebrew syntax datasets

These make clauses, grammatical relationships and referents explorable rather than leaving the app at word-by-word morphology.

| Dataset | Machine-readable source | Estimated D / S |
|---|---|---|
| Greek | [macula-greek](https://github.com/Clear-Bible/macula-greek), choosing one documented XML/TSV representation and one base-text edition. | 10–80 MB / 30–150 MB |
| Hebrew | [macula-hebrew](https://github.com/Clear-Bible/macula-hebrew), choosing one version and representation. | 30–150 MB / 100–400 MB |

- **Licence:** core datasets are **CC BY 4.0**. Read the component-level [Greek licence](https://raw.githubusercontent.com/Clear-Bible/macula-greek/main/LICENSE.md) and [Hebrew licence](https://raw.githubusercontent.com/Clear-Bible/macula-hebrew/main/LICENSE.md), which distinguish base texts and other contributors.
- **Important scope:** exclude Greek Louw–Nida/domain fields and Hebrew SDBH fields identified as **used by permission**, unless a separately checked open grant covers them. Relink the app’s existing openly licensed UBS senses where appropriate.
- **Fallback:** a simpler documented TSV export from the same repositories, retaining stable identifiers.
- **Keys:** stable word/node IDs, clause IDs, syntax edges, participants/referents and edition-specific verse references.
- **App placement / effort:** new `linguistics.sqlite3`, registered with reference sync. On both devices, tapping a word should offer clause structure and referent information; Mac can additionally show a persistent indented clause panel. **Large**.
- **Pitfalls:** Hebrew segmentation and multiple words per printed token break ordinal-only matching. Syntax and referent analyses are scholarly interpretations; present their source and retain exact IDs.

# Tier 3 — nice to have

These are worthwhile additions, but less likely to improve the author’s everyday passage study immediately. Several should be optional downloadable packs.

## 32. Two twentieth-century classics permitted for this private library

| Work | Value and source | Licence | Estimated D / S |
|---|---|---|---|
| Tozer, *The Pursuit of God* | A devotional classic; [complete HTML](https://www.gutenberg.org/files/25141/25141-h/25141-h.htm). Fallback: EPUB from [catalogue](https://www.gutenberg.org/ebooks/25141). | Catalogue: “Public domain in the USA.” Tozer died in 1963, also Canadian PD. | 0.2–1 MB / 0.5–2 MB |
| Lewis, *Mere Christianity* | Useful apologetics, with less direct exegetical value; [Faded Page HTML](https://www.fadedpage.com/books/20150620/html.php). Fallback: publisher-linked EPUB. | [Source explicitly states](https://www.fadedpage.com/showbook.php?pid=20150620) “public domain in Canada.” **Not a US public-domain recommendation.** | 0.3–1 MB / 1–3 MB |

- **Keys / placement:** Books by chapter, with actual Scripture references where present.
- **Pitfalls:** retain the supplied edition and source attribution. Lewis should be classified as apologetics, not presented as the app’s doctrinal authority.
- **Effort:** **small each**.

## 33. Sermons from Moody and Archibald G. Brown

These diversify the sermon library without another huge corpus. Brown is particularly close to Spurgeon’s preaching tradition.

| Work | Source / fallback | Licence | Estimated D / S |
|---|---|---|---|
| Moody, *Wondrous Love* | [Gutenberg HTML](https://www.gutenberg.org/cache/epub/33520/pg33520-images.html); EPUB at [catalogue](https://www.gutenberg.org/ebooks/33520). | “Public domain in the USA”; also Canadian PD. | 0.2–1 MB / 0.5–2 MB |
| Brown, *East London Tabernacle Sermons* | [Publisher EPUB](https://onthewing.org/user/Brown_AG%20-%20Sermons.epub); PDF in [Classics catalogue](https://onthewing.org/Classics.html), approximately **2.2 MB reported**. | **On the Wing personal-use permission** for its modernized edition. | EPUB estimate 0.5–3 MB / 1–5 MB |

- **Keys / placement:** sermon section, preached text and supporting references; Books initially.
- **Pitfalls:** do not force these into Spurgeon’s numbering/volume schema. Retain Brown’s modernization notice and sermon titles.
- **Effort:** **small import**, **large** only if expanding the native sermon feature to multiple authors.

## 34. Scottish Metrical Psalter, 1650, with the supplied paraphrases

This adds a historically important way of singing the Psalms. It is less immediately relevant than *Little Flock*, but compact and useful.

- **Source and format:** [CCEL edition](https://www.ccel.org/ccel/anonymous/scotpsalter.html), with advertised XML; fallback: [CCEL PDF](https://www.ccel.org/ccel/a/anonymous/scotpsalter/cache/scotpsalter.pdf).
- **Licence:** old words are public domain in Canada and the US; **CCEL personal-use permission**. A [matching PDF source](https://www.threemacs.org/music/hymns/scotpsalter.pdf) explicitly identifies public-domain rights.
- **D / S:** approximately **1–3 MB / 2–5 MB**.
- **Keys / placement:** Psalm number, alternate metrical version and paraphrase passage; `hymns` + `hymn_refs`, sharing the collection metadata added for *Little Flock*.
- **Pitfalls:** distinguish Psalm versions from the later paraphrase collection. This recommendation does **not** include modern tunes or a modern Git repository’s musical arrangements.
- **Effort:** **medium**.

## 35. R. H. Charles’s 1913 *Pseudepigrapha*, volume II

This provides Enoch, Jubilees and other influential Jewish background writings in a public-domain scholarly edition.

- **Source and format:** [Commons PDF and rights page](https://commons.wikimedia.org/wiki/File:Apocrypha-and-Pseudepigrapha-Charles-B.pdf); fallback: [Internet Archive volume](https://archive.org/details/apocryphapseudep02char).
- **Licence:** source explicitly identifies **US public domain** for the 1913 edition.
- **D / S:** **81.16 MB download reported**, approximately **85–100 MB stored** with a section index.
- **Keys:** work, chapter and verse/section in its own numbering; biblical allusions are secondary links.
- **App placement / effort:** new **Facsimile Books** support: retain the original PDF as an optional reference asset, with a searchable contents/section index. PDFKit reader on Mac and iPad. **Large feature; medium ingestion**.
- **Pitfalls:** 894 pages, dense notes and unreliable Greek/Hebrew OCR. Do not advertise machine-extracted OCR as verified clean text. Its scholarship and reconstructed texts are a century old.

## 36. Moulton–Milligan, *Vocabulary of the Greek Testament*

Its documentary papyri examples give historical context unavailable in a short Strong’s definition. It is useful, although less convenient than the clean electronic lexicons above.

- **Source and format:** [publisher’s public-domain source page](https://gospelstudies.org.uk/biblicalstudies/book_vocabulary-of-the-greek-testament_moulton-milligan.html), [direct PDF](https://gospelstudies.org.uk/biblicalstudies/pdf/e-books/moulton_james-h/vocabulary-of-the-greek-testament_moulton-milligan.pdf). Fallback: the same file through BiblicalStudies.org.uk.
- **Licence:** source explicitly says **“Public domain.”**
- **D / S:** **40.81 MB reported**, approximately **41–50 MB stored**.
- **Keys:** Greek lemma, entry page, documentary citation and actual biblical references.
- **App placement / effort:** Facsimile Books, with a lemma/page index linked from word study; later verified entries could become `articles`.
- **Pitfalls:** documentary references are often papyri identifiers, not Bible verses. Do not automatically turn them into Scripture links or Strong’s mappings. Greek OCR needs checking.
- **Effort:** **medium ingestion after the large facsimile feature**.

## 37. Gesenius–Kautzsch–Cowley Hebrew grammar, 1910 edition

A fuller historical grammar complements the approachable unfoldingWord grammar. It is mainly for advanced reference use.

- **Source and format:** [Commons scan and rights page](https://commons.wikimedia.org/wiki/File:Gesenius%27_Hebrew_Grammar_%281910_Kautzsch-Cowley_edition%29.djvu), **19.06 MB DJVU reported**; fallback: [Wikisource transcription](https://en.wikisource.org/wiki/Gesenius%27_Hebrew_Grammar).
- **Licence:** public-domain original and scan as identified by Commons. Do not infer that a later rewritten grammar or modern edition is covered.
- **D / S:** approximately **19 MB / 25–50 MB** after a suitable PDF conversion and index.
- **Keys / placement:** numbered grammar paragraphs, grammatical topics and cited biblical examples; Facsimile Books with links from morphology explanations.
- **Pitfalls:** [Wikisource’s transcription index](https://en.wikisource.org/wiki/Index:Gesenius%27_Hebrew_Grammar_%281910_Kautzsch-Cowley_edition%29.djvu) shows incomplete proofreading. Hebrew OCR is not reliable enough to become grammatical data. Keep the scan authoritative.
- **Effort:** **medium ingestion after facsimile support**.

## 38. Trench’s *Synonyms of the New Testament* — a verified early edition

This offers sustained distinctions between related Greek words. Its value is interpretive discussion rather than another concise definition list.

- **Source and format:** [Commons’ verified early-edition PDF](https://commons.wikimedia.org/wiki/File:Synonyms_of_the_New_Testament_-_being_the_substance_of_a_course_of_lectures_addressed_to_the_theological_students%2C_King%27s_College%2C_London_%28IA_synonymsofnewtes00trenrich%29.pdf). Fallback: the original Archive item named by that Commons page.
- **Licence:** Commons identifies **US public domain**; Trench’s original work is also Canadian PD.
- **D / S:** **14.74 MB reported**, approximately **15–20 MB stored**.
- **Keys / placement:** synonym group and Greek lemma; Facsimile Books with a lemma/section index.
- **Pitfalls:** this is a **shorter early edition**, not the latest expanded edition. The already-installed *Seven Churches* is a different Trench book. I did not verify a complete clean electronic later edition with equally clear source rights today.
- **Effort:** **medium after facsimile support**.

## 39. A. H. Strong’s complete *Systematic Theology*

This remains worth adding, but is lower priority because Hodge and Berkhof are already present.

- **Sources and formats:** [Volume I](https://www.ccel.org/ccel/strong/theology1.html), [Volume II](https://www.ccel.org/ccel/strong/theology2.html), [Volume III](https://www.ccel.org/ccel/strong/theology3.html).
- **Licence:** public-domain originals; **CCEL personal-use permission**.
- **D / S:** estimated **20–100 MB / 25–120 MB** for the full collection; volumes II–III as text are much smaller.
- **Keys / placement:** theological division, numbered section and Scripture references; Books for II–III, Facsimile Books for I.
- **Pitfalls:** **Volume I is offered as digital images, not the same clean XML text as II–III.** Do not claim the full three-volume set is searchable clean text without doing and verifying OCR.
- **Fallback:** linked publisher text/PDF formats for II–III and original images for I.
- **Effort:** **small for II–III; medium ingestion plus large facsimile feature for I**.

## 40. Three compact ancient Near Eastern background books

These are useful historical comparisons, with dated scholarship clearly identified.

| Work and HTML source | What it contributes | Licence / fallback | Estimated D / S |
|---|---|---|---|
| Johns, [Hammurabi’s laws](https://www.gutenberg.org/cache/epub/17150/pg17150-images.html) | Legal context for comparing ancient law collections. | “Public domain in the USA” on [catalogue](https://www.gutenberg.org/ebooks/17150); EPUB fallback. | 0.1–0.5 MB / 0.3–1 MB |
| Budge, [*The Babylonian Legends of the Creation*](https://www.gutenberg.org/cache/epub/9914/pg9914-images.html) | Early translations and discussion of creation narratives, including *Enuma Elish* material. | “Public domain in the USA” on [catalogue](https://www.gutenberg.org/ebooks/9914); EPUB fallback. | 1–5 MB / 2–8 MB |
| Jastrow/Clay, [*An Old Babylonian Version of the Gilgamesh Epic*](https://www.gutenberg.org/cache/epub/11000/pg11000-images.html) | A documented Old Babylonian text and scholarly discussion. | “Public domain in the USA” on [catalogue](https://www.gutenberg.org/ebooks/11000); EPUB fallback. | 0.5–3 MB / 1–5 MB |

- **Keys / placement:** Books → Background, by law number, tablet, line or scholarly section. Bible links only for actual citations.
- **Pitfalls:** these are older translations. Jastrow/Clay is **not a complete modern twelve-tablet Gilgamesh translation**. Narrative parallels do not establish literary dependence. Preserve plates and transliteration when relevant.
- **Effort:** **small to medium per book**.

## 41. ETCBC BHSA Hebrew linguistic database

This supports richer Hebrew linguistic searches, but overlaps MACULA enough to come later.

- **Source and format:** [ETCBC BHSA repository](https://github.com/ETCBC/bhsa), Text-Fabric `.tf` files. Choose one documented data version. Fallback: the archival release identified in its [README](https://raw.githubusercontent.com/ETCBC/bhsa/master/README.md).
- **Licence:** **CC BY-NC 4.0 for the data**. The README expressly permits using it to create software applications. The repository’s software licence is not the data licence.
- **D / S:** estimated **50–200 MB / 150–500 MB**.
- **Keys:** word, phrase, clause, sentence and book nodes; Hebrew versification and morphological features.
- **App placement / effort:** `linguistics.sqlite3`, preserving this analysis as a distinct source; advanced morphology/syntax filters on Mac and iPad. **Large**.
- **Pitfalls:** do not download every historical version. Other ETCBC repositories have their own terms. This does not include the copyrighted BHS apparatus, and its clause analysis should not silently overwrite MACULA’s.

## 42. CNTR *Statistical Restoration* Greek text

A small advanced comparison source accompanying the manuscript project. Its marginal value is seeing how a documented computational reconstruction differs from conventional editions.

- **Source and format:** [CNTR SR repository](https://github.com/Center-for-New-Testament-Restoration/SR): `SR.tsv`, `SR.txt`, `SR usfm.zip`. Fallback: another supplied format from the same pinned release.
- **Licence:** **CC BY 4.0**, stated by the repository.
- **D / S:** approximately **1–3 MB / 3–8 MB**.
- **Keys / placement:** verse-based Greek comparison in `bible`; associate edition metadata with the textual-variant feature.
- **Pitfalls:** label it **Statistical Restoration**, with its method and version. Do not present a computationally reconstructed text as uniquely established or substitute it for the app’s normal study text.
- **Effort:** **small to medium**.

## 43. Three historical comparison translations

These are less urgent than the modern open translations but useful for particular questions.

| Translation | Checked source and preferred format | Licence | D / S |
|---|---|---|---|
| **Douay–Rheims, 1899 edition** | [eBible catalogue](https://ebible.org/bible/details.php?id=engDRA), [USFM ZIP](https://ebible.org/Scriptures/engDRA_usfm.zip); EPUB fallback. | Publisher: “public domain.” | Estimate 3–8 MB / 8–15 MB |
| **Rotherham, *The Emphasised Bible*** | [CrossWire module page](https://www.crosswire.org/sword/modules/ModInfo.jsp?modName=Rotherham), linked SWORD download; fallback: original printed edition linked by the module. | “Distribution License Public Domain.” | Download not reported; **1.82 MB installed reported**; app estimate 5–10 MB |
| **Clementine Vulgate** | [CrossWire module page](https://www.crosswire.org/sword/modules/ModInfo.jsp?modName=VulgClementine), linked SWORD download; fallback: [Clementine Vulgate Project](https://vulsearch.sourceforge.net/). | “Distribution License Public Domain.” | Download not reported; **2.24 MB installed reported**; app estimate 5–12 MB |

- **Keys / placement:** `bible`, comparison-only. Douay and Vulgate need their native book/verse systems and additional-book handling.
- **Pitfalls:** preserve Rotherham’s emphasis conventions or much of its distinct value disappears. The Clementine text is the specified later Vulgate edition, not simply “Jerome, AD 405.” CrossWire download endpoints were checked but archive contents were not inspected.
- **Effort:** Douay **medium**; Rotherham/Vulgate **medium**, including a SWORD Bible decoder—the current SWORD support should not be assumed to cover Bible modules.

## 44. William Blake’s *Illustrations of the Book of Job*

A compact, distinct art collection for Job. Its value is historical interpretation and visual meditation, rather than literal reconstruction.

- **Source and format:** [Gutenberg’s illustrated edition](https://www.gutenberg.org/ebooks/30526), offering HTML/image ZIP and EPUB. Fallback: individual public-domain museum images where separately verified.
- **Licence:** catalogue explicitly says **“Public domain in the USA”**; Blake’s originals are Canadian PD.
- **D / S:** estimated **5–30 MB / 5–25 MB**.
- **Keys / placement:** plate number, inscribed biblical text and verified passage links; `pictures` + `picture_refs`, under a named Blake collection.
- **Pitfalls:** verify all plate captions against the images. Blake’s symbolism is interpretive, not a biblical scene caption to be treated as factual. Do not replace supplied images with unverified commercial reproductions.
- **Effort:** **medium**, sharing the collection UI and image metadata work.

## 45. Natural Earth shaded relief for an offline biblical atlas

A relief background makes terrain, valleys and travel routes easier to understand. Download globally once, then store only a suitable biblical-region crop.

- **Source and format:** [Natural Earth II raster catalogue](https://www.naturalearthdata.com/downloads/10m-raster-data/10m-natural-earth-2/), medium shaded-relief product **`NE2_LR_LC_SR.zip`**. The publisher’s download link was malformed through the web tool; **a working direct archive URL was not verified**. Use the publisher’s corrected download route rather than treating a guessed mirror as checked.
- **Licence:** publisher says all versions of its raster/vector data are **public domain**. [Terms](https://www.naturalearthdata.com/about/terms-of-use/)
- **D / S:** **111.45 MB download reported**; approximately **2–15 MB stored** for a cropped/resized regional background.
- **Keys / placement:** georeferenced coordinates, not verse numbers; Atlas, underneath place points and the routes already present.
- **Pitfalls:** retain projection/georeferencing. Relief is modern geography, not a reconstruction of an ancient coastline or political boundary.
- **Effort:** **medium to large**, depending on the existing atlas rendering. **Acquisition is an explicitly unchecked step.**

## 46. Public-domain WEB audio, David Williams recording

This gives the author an offline listening option without a paid audio licence. It is a comparison Bible recording, not NASB95 audio.

- **Source and format:** [AudioTreasure’s WEB page](https://audiotreasure.com/webindex.htm), with publisher-labelled **`WEB_NT_Audio.zip`** and **`WEB_OT_Audio.zip`**, containing chapter MP3s. Fallback: individual chapter downloads linked there. The archive payloads and resolved binary links were not inspected.
- **Licence:** the recording’s source says **“public domain without restriction.”** This applies to this recording, not every recording of the public-domain WEB text.
- **D / S:** **300 MB NT + 900 MB OT reported**; approximately **1.2 GB stored** for the complete recording.
- **Keys / placement:** Bible book and chapter; new native audio player with speed, background playback and optional offline book packs on Mac/iPad/iPhone.
- **Pitfalls:** its older WEB wording can differ from current WEB text. No verified verse-level timestamps were found. Store audio as per-device optional assets, not a giant SQLite BLOB or compulsory 1.2 GB iCloud reference file.
- **Effort:** **large**.

# Checked and left out

These are **not** instructions to download or import.

| Resource | Decision and checked reason |
|---|---|
| **Thomas Constable’s 2026 notes** | The [official HTML source](https://soniclight.com/constable-notes-html/) permits personal downloads but also prohibits unauthorized file duplication. I could not confidently extend that to converting the whole work into a synced SQLite library. **Permission clarification needed for this implementation.** |
| **David Gooding / Myrtlefield books** | The [publisher offers free downloads](https://www.myrtlefieldhouse.com/browse-our-books), but the [*According to Luke* PDF](https://mh316.com/s/ATL-ENG.pdf) prohibits reproduction/storage in a retrieval system without prior permission. **Free EPUB/PDF availability is not an import grant.** Excellent future permission candidates, especially Luke, Acts and Hebrews. |
| **NET Bible notes** | [Current rights page](https://netbible.com/copyright/) does not establish permission for importing the full notes here. The [older free-notes SWORD entry](https://www.crosswire.org/sword/copyright/ModInfoCopyright.jsp?modName=NETnotesfree) is still copyrighted and does not solve the complete-notes requirement. |
| **Enduring Word / David Guzik** | [Permissions](https://enduringword.com/permissions/) and [FAQ](https://enduringword.com/faqs-for-david-guzik/) do not supply an unrestricted whole-commentary app-import grant. Limited copying provisions are not equivalent to importing the corpus. |
| **EasyEnglish commentaries** | [Copyright/licensing](https://www.easyenglish.bible/copyright-and-licensing/) and [FAQ](https://www.easyenglish.bible/faqs/) impose limits and require permission for app publication/platform use. Leave the bulk corpus out. |
| **Monergism’s 2018 *Bruised Reed* edition** | Its [PDF](https://www.monergism.com/thethreshold/sdg/sibbes/The_Bruised_Reed_-_Richard_Sibbes.pdf) carries restrictive modern-edition notices. Use the explicitly permitted On the Wing edition above. Do not infer a blanket licence for Monergism downloads. |
| **Kindorf’s modern *Method for Prayer* edition** | The [2013 edition PDF](https://mrmatthewhenry.com/wp-content/uploads/2015/05/a-method-for-prayer-1710-edition.pdf) prohibits storage/transmission without permission. Henry’s original is PD, but that does not license this edition’s additions. I did not verify a clean unrestricted original replacement today. |
| **Modern Believers Hymn Book compilation/tunes** | [Current source](https://gospelriver.com/believershymnbook/) carries modern compilation copyright. No adequate bulk-copy grant was verified. A historical original could be researched separately. |
| **Frank Wallace’s history of *Little Flock*** | Its [individual copyright notice](https://www.stempublishing.com/hymns/HISTRYLF.html) restricts retrieval-system storage. STEM’s general personal-use statement should not override this explicit notice. |
| **Modern Scottish Psalter arrangements** | The [Git repository examined](https://github.com/dieuwedeboer/scottishmetricalpsalter) does not establish a suitable licence for all modern music. Import the old words from the licensed source above. |
| **Complete Meyer *Our Daily Homily*** | The [CCEL index](https://www.ccel.org/m/meyer/homily/homily.htm) lists five volumes but does not provide a verified complete clean electronic set. Do not claim all Bible chapters are available merely from the contents list. |
| **Hudson Taylor’s *Spiritual Secret*, CCEL download** | The [checked page](https://www.ccel.org/ccel/taylor_h/secret/home.html) offers only a Microsoft Reader link, which returned **404**. A usable complete source remains unverified; the clean Müller biography above is ready instead. |
| **CATSS LXX morphology / MT–LXX alignment** | Potentially very valuable, but the [original CCAT directory](https://ccat.sas.upenn.edu/gopher/text/religion/biblical/lxxmorph/) timed out and the original user agreement could not be retrieved. A [recent SQLite wrapper](https://github.com/curran-gehring/catss) explicitly distinguishes its software licence from the data agreement. **Do not import based solely on the wrapper’s licence.** |
| **ORACC royal inscriptions and other corpora** | [Project documentation](https://oracc.museum.upenn.edu/doc/about/) and [JSON download catalogue](https://oracc.museum.upenn.edu/json/) could not be adequately retrieved to check the selected projects’ individual conditions and payloads. Hold until those checks succeed. |
| **Full STEP datasets only announced for future release** | The [STEP repository](https://github.com/STEPBible/STEPBible-Data) lists additional planned resources. A name on the roadmap is not a downloadable corpus. |
| **Unstarted unfoldingWord resources** | The [official catalogue](https://unfoldingword.org/for-translators/content/) distinguishes published resources from projects not yet started. Do not build placeholder libraries for future handbooks/commentaries/maps. |
| **Standalone OSHB/MorphGNT additions** | Considerable overlap with present word-study material and the recommended MACULA datasets. Avoid more parallel stores of essentially the same morphology without a demonstrated missing capability. |
| **More Josephus, Fathers and Spurgeon sermon sets** | Already present. Additional downloads mostly duplicate existing content. Repair coverage/provenance instead. |
| **A large Book of Common Prayer scan** | The original edition is historically interesting, but the examined large facsimile was roughly 794 MB and is marginal for this Brethren user. Modern church-hosted formatting permissions were not sufficiently verified. Watson’s prayer exposition is a stronger initial addition. |
| **Spurgeon *Lectures to My Students*, the On the Wing PDFs examined** | The checked files include later publisher front matter; a clean complete edition and the scope of rights for that added material were not established. Do not add these particular PDFs automatically. |

The user-specified exclusions—unlicensed modern NIV/ESV additions, BST, NICNT and Logos-only material—remain outside the plan. Ownership of Logos does not make its resources downloadable open data.

# Gaps and quality problems in the current inventory

Chapter counts are useful warning signs, but **a section commentary is not incomplete merely because it lacks one row per chapter**.

| Existing source | Finding | Concrete next step |
|---|---|---|
| **Darby Synopsis** | Definitely NT-only: 27 books. | Import the missing OT and general introductions from the complete STEM source, recommendation 1. |
| **JFB** | Commentary covers 65 books; introductions cover 66. Song of Songs is the known gap. | Repair against CCEL, recommendation 10. |
| **Keil & Delitzsch** | 38 OT books / 883 chapters is suspicious for a collection intended to cover the OT. | Compare its actual book list and section ranges against the module/source contents. I did **not** verify a replacement complete electronic edition today; do not guess which book is missing from the aggregate count alone. |
| **Ryle Gospel material** | Existing material combines a clean Matthew source with other volumes from unproofread OCR. | Collate against original page images, especially quotations, Greek, footnotes and chapter boundaries. No verified complete clean replacement set was found today. |
| **Family NT / People’s NT** | Both report 26 books. | Audit the actual missing-book identity and upstream contents. It may reflect a short book’s combined treatment, a source omission or a parser error; the count alone does not decide. |
| **Cambridge / Gill / Kretzmann and similar near-complete sources** | Counts fall slightly below all 1,189 chapters. | Check sections spanning chapters and empty-commentary chapters before declaring lost text. |
| **Calvin, Kelly, Hole, Grant and other selected writers** | Historically partial coverage is often intentional. | Publish accurate coverage metadata. Do not generate missing comments or describe these as complete whole-Bible works. |
| **TBESH and Intermediate Liddell** | Useful but abridged. | Add full BDB and the fuller LSJ biblical entries, recommendations 2–3. |
| **TAGNT loader** | Discards readings outside its preferred edition selection. | Preserve edition-specific readings with their own IDs, recommendation 14. |
| **LXX/Brenton import** | Apocrypha discarded; canonical alignment approximated. | Preserve native versification and import additional books, recommendation 15. |
| **UBS Hebrew senses** | Source is itself unfinished in places. | Mark actual upstream completeness. Do not treat missing definitions as an instruction to invent or scrape replacements. |
| **UBS flora/fauna/realia** | Download configuration exists, article ingestion appears absent. | Complete the parser and expose articles, recommendation 11. |
| **Theographic licence metadata** | Older documentation can describe it less restrictively than its current CC BY-SA 4.0 terms. | Correct attribution/licence metadata; do not redownload the same people/event dataset as a “new” addition. |
| **Faith’s Checkbook** | Already installed as a book, rather than a day-addressable devotional. | Reuse existing text in `devotional`; do not download a second copy merely to add the Daily view. |
| **UBS parallels and routes** | Already present: parallel groups and biblical routes should not be counted as new content. | Improve their presentation where needed; reuse them in harmony and atlas work. |
| **Pictures and hymns** | Storage/UI assumptions are tied to the initial collections. | Add source collections and per-item rights metadata before importing new art, photographs or hymnbooks. |

# Build order for the implementing agent

## 1. Establish one source manifest and verify coverage

For each accepted source, record edition, checked rights URL, exact permission statement, source URL, fetched filename, hash, actual bytes and expected coverage. Keep the source text/assets outside Git as the repository already requires.

The main lesson from this research is that **a free download, a public-domain underlying work and an open software repository are three different things**. The manifest must capture the rights of the particular electronic edition and its components.

## 2. Deliver the existing-loader wins first

These give useful content before substantial app changes:

- **CCEL/ThML:** Watson’s two books, Philo, Strong II–III, JFB repair.
- **STEM HTML:** Darby repair, Morrish, Hole, Ridout, Grant.
- **Gutenberg HTML:** Ryle, Müller, Tozer, Moody and the three ancient-background books.
- **EPUB:** the four Puritans and Brown.
- **Existing text reused:** expose *Faith’s Checkbook* in Daily.

Use source IDs and content hashes to avoid duplicated works and repeated miscellaneous extracts.

## 3. Complete dictionary and language-reference ingestion

Build BDB, LSJ, the unfoldingWord grammars and UBS flora/fauna/realia. These share headword, article, Strong’s and Scripture-reference indexing.

Extend the native word-study panel to Hebrew and add reliable footnote/RTL rendering. Do not flatten rich lexicon entries just to fit the existing one-definition-per-number model.

## 4. Build versification and additional-book support before more Bible imports

TVTMS and a source-aware reference model should precede the full LXX, Apocrypha, Douay and Vulgate imports.

Then one reusable **USFM loader** can serve OEB, ULT, UST, Onkelos, KJV Apocrypha and the eBible LXX sources. Add SWORD Bible decoding only for the historical modules that need it.

## 5. Add modern commentary and linked instructional material

Import Utley’s complete available English commentary and Special Topics, followed by translationWords, translationQuestions and translationAcademy.

Check verse-range boundaries, source links and the two Revelation editions. Keep topical articles searchable independently of the passage panel.

## 6. Extend the hymn, harmony and Daily features

- Hymn collection/number/metre metadata serves *Little Flock* and the Scottish Psalter.
- Named, ordered harmony sections serve Robertson without duplicating existing UBS parallels.
- A multi-year plan model serves Koechlin; progress and start dates must sync through SwiftData.

## 7. Build one textual-variant feature

Start with HOTTP and SBLGNT’s edition apparatus. Add retained TAGNT edition readings, then CNTR manuscript transcriptions.

Keep **edition comparisons**, **manuscript testimony** and **editorial ratings** distinct in the interface and schema. Each reading needs a source and stable identifier.

## 8. Build syntax and referent exploration

MACULA first; BHSA afterward. Use one new reference database with source-separated analyses and stable word/node IDs.

Exclude permission-only component fields. Register the new database in `ReferenceSync.swift` and add the appropriate read interface to `wol`/MCP.

## 9. Improve Atlas and media collections

Load OpenBible geodata, then filtered place photographs and UBS illustrations. Add per-image credits and rights metadata before rendering them.

Add Blake and the cropped relief background after the collection UI works. The relief archive still requires a working publisher download route.

## 10. Add optional facsimile and audio packs

A shared PDFKit-based reader supports Charles, Moulton–Milligan, Gesenius, Trench and Strong I. Preserve originals; searchable OCR can be an explicitly labelled convenience.

Audio comes last because it needs a new player and storage policy. Download chapter/book packs on demand rather than requiring every phone to hold the full recording.

## Storage budget and completion criteria

A reasonable **planning allowance**, not a measured total, is:

| Additional material | Approximate stored allowance |
|---|---:|
| Texts, books, commentaries, dictionaries and apparatus | 0.3–1 GB |
| Syntax datasets and their indexes | 0.3–1 GB |
| Selected photographs, illustrations and art | 0.2–0.5 GB |
| Facsimile books | 0.2–0.5 GB |
| Complete optional WEB audio | 1.2 GB |

**Allow roughly 2–5 GB for the full plan**, plus temporary downloads/build files. That is reasonable against 65 GB free on the Mac, but facsimiles, images and audio should be selectable packs for iPad/iPhone.

An addition is finished only after its actual payload, rights notices, coverage, reference mapping and rendering are verified. Check the native Mac and iPad readers, including Greek/Hebrew, footnotes, tables, additional-book references and offline availability. Any new progress, bookmarks or annotations belong in the synced SwiftData study and need the corresponding app operations/read API.
