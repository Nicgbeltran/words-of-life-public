#!/usr/bin/env python3
"""What the main thread spent its time on in a Time Profiler export (profile-save.sh), and what the
reader's own counters (ReaderWork, in the writing layer's dump) did between two dumps.

    python3 native/tools/profile-summary.py time-profile.xml dump-before.json dump-after.json

The export is `xcrun xctrace export --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]'`:
rows of samples whose elements are written once with an `id` and referred to after by `ref`. Each
sample's weight is counted once for every category any of its frames falls in (inclusive time).
"""
import json
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict

# Category: substrings of a frame's name (any one matches).
CATEGORIES = [
    ("chapter layout built (ChapterLayout.init)", ["ChapterLayout.init"]),
    ("chapter text set (setAttributedText)", ["setAttributedText", "setAttributedString"]),
    ("chapter text spliced (replaceCharacters)", ["replaceCharactersInRange:withAttributedString", "replaceCharacters(in:with:)"]),
    ("TextKit line layout", ["_fillLayoutHole", "NSTypesetter", "layoutCharactersInRange", "lineFragmentRect", "ensureLayout"]),
    ("TextKit glyphs", ["_fillGlyphHole", "generateGlyphs", "NSGlyphGenerator"]),
    ("ink placed (ScriptureInkLayer.relayout)", ["ScriptureInkLayer.relayout"]),
    ("writing placed (PageWritingLayer.relayout)", ["PageWritingLayer.relayout"]),
    ("glosses placed (MarginLayer.relayout)", ["MarginLayer.relayout"]),
    ("verse spans (InkGeometry.verseSpans)", ["InkGeometry.verseSpans"]),
    ("page canvas / writing canvases (PencilKit)", ["PKCanvasView", "PKDrawing", "PencilKit"]),
    ("study saved (ModelContext / Core Data save)", ["ModelContext.save", "NSManagedObjectContext save", "-[NSManagedObjectContext save:]"]),
    ("study fetched (SwiftData fetch)", ["ModelContext.fetch", "executeFetchRequest"]),
    ("SwiftUI update (AttributeGraph)", ["AG::Graph", "GraphHost", "ViewGraph"]),
    ("the reader's body (ReaderView)", ["ReaderView.body", "ReaderView.chapterText"]),
    ("AppModel.changed", ["AppModel.changed"]),
]


def load_samples(path):
    """(thread name, weight in ms, [frame names]) for each sample."""
    tree = ET.parse(path)
    by_id = {}

    def resolve(el):
        if el is None:
            return None
        ref = el.get("ref")
        if ref is not None:
            return by_id.get(ref)
        if el.get("id") is not None:
            by_id[el.get("id")] = el
        return el

    samples = []
    for row in tree.iter("row"):
        # Register every element with an id in this row first (frames nest inside backtraces).
        for el in row.iter():
            if el.get("id") is not None:
                by_id[el.get("id")] = el
        thread = resolve(row.find("thread"))
        weight = resolve(row.find("weight"))
        backtrace = resolve(row.find("tagged-backtrace"))
        if backtrace is None:
            backtrace = resolve(row.find("backtrace"))
        if thread is None or backtrace is None:
            continue
        name = thread.get("fmt", "")
        try:
            ms = int(weight.text) / 1e6 if weight is not None and weight.text else 1.0
        except ValueError:
            ms = 1.0
        frames = []
        for f in backtrace.findall("frame"):
            f = resolve(f)
            if f is not None:
                frames.append(f.get("name", ""))
        when = resolve(row.find("sample-time"))
        try:
            at = int(when.text) / 1e9 if when is not None and when.text else 0.0
        except ValueError:
            at = 0.0
        samples.append((name, ms, frames, at))
    return samples


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    samples = load_samples(sys.argv[1])
    main_samples = [s for s in samples if "Main Thread" in s[0]]
    total = sum(s[1] for s in main_samples)
    print(f"Main thread: {total:.0f} ms of CPU in {len(main_samples)} samples ({len(samples)} samples on all threads)")
    spent = defaultdict(float)
    for _, ms, frames, _ in main_samples:
        joined = "\n".join(frames)
        for label, needles in CATEGORIES:
            if any(n in joined for n in needles):
                spent[label] += ms
    width = max(len(label) for label, _ in CATEGORIES)
    for label, _ in CATEGORIES:
        print(f"  {label:<{width}}  {spent[label]:8.1f} ms")
    # Hitches: the main thread busy for 30 ms or more with no gap over 8 ms, each with its time,
    # length and what it was doing (one per save, if a save stalls the page).
    times = sorted((s[3], s[1], s[2]) for s in main_samples)
    bursts, current = [], []
    for at, ms, frames in times:
        if current and at - current[-1][0] > 0.008:
            bursts.append(current)
            current = []
        current.append((at, ms, frames))
    if current:
        bursts.append(current)
    long_ones = [b for b in bursts if sum(ms for _, ms, _ in b) >= 30]
    print(f"Main-thread hitches of 30 ms or more: {len(long_ones)}")
    for b in long_ones:
        busy = sum(ms for _, ms, _ in b)
        cats = defaultdict(float)
        for _, ms, frames in b:
            joined = "\n".join(frames)
            for label, needles in CATEGORIES:
                if any(n in joined for n in needles):
                    cats[label] += ms
            if "Accessibility" in joined:
                cats["accessibility"] += ms
        top = ", ".join(f"{k.split(' (')[0]} {v:.0f}" for k, v in sorted(cats.items(), key=lambda kv: -kv[1])[:5])
        print(f"  at {b[0][0]:7.2f} s: {busy:5.0f} ms  [{top}]")
    # The heaviest leaf-to-root frames of ours, for a look at anything not in a category.
    ours = defaultdict(float)
    for _, ms, frames, _ in main_samples:
        seen = set()
        for f in frames:
            if ("WordsOfLife" in f or "AppModel" in f or "Layout" in f) and f not in seen:
                seen.add(f)
                ours[f] += ms
    print("Heaviest frames of the app's own (inclusive):")
    for f, ms in sorted(ours.items(), key=lambda kv: -kv[1])[:25]:
        print(f"  {ms:8.1f} ms  {f[:150]}")
    if len(sys.argv) >= 4:
        try:
            before = json.load(open(sys.argv[2])).get("work", {})
            after = json.load(open(sys.argv[3])).get("work", {})
        except Exception as e:
            print(f"(no counters: {e})")
            return
        print("The reader's counters (ReaderWork) during the strokes: count, ms")
        for name in sorted(set(before) | set(after)):
            b, a = before.get(name, [0, 0]), after.get(name, [0, 0])
            print(f"  {name:<20} {a[0] - b[0]:8.0f} {a[1] - b[1]:10.1f}")


if __name__ == "__main__":
    main()
