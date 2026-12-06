// Tries the commentary beside the text over and over in a running app, the way a reader would:
// random chapters, one or two random commentaries, scrolling, selecting verses and clicking an
// entry's verses, checking after each step what the panel shows. Paste into the browser console
// of the QA copy (python3 -m server.app --data-home .local/qa-daily --port 4391), or run it with
// a browser tool; it resolves to a report. Read-only for the study: it selects verses but never
// saves anything. Run fuzz(40) for 40 rounds.
async function fuzz(rounds = 20, seed = Date.now() % 100000) {
  let state = seed;
  const random = () => ((state = (state * 48271) % 2147483647) / 2147483647);
  const pick = (list) => list[Math.floor(random() * list.length)];
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const until = async (test, ms = 4000) => {
    for (const end = Date.now() + ms; Date.now() < end; await wait(50)) if (test()) return true;
    return false;
  };
  const panel = () => document.querySelector(".commentary-beside");
  const reader = () => document.querySelector(".reading-scroll");
  const problems = [];
  const errors = [];
  const onError = (e) => errors.push(String(e.message || e.reason || e));
  window.addEventListener("error", onError);
  window.addEventListener("unhandledrejection", onError);
  // Smooth scrolling needs animation frames, which a hidden window doesn't draw: jump instead.
  const scrollTo = Element.prototype.scrollTo;
  Element.prototype.scrollTo = function (o) {
    if (o && typeof o === "object" && "top" in o) this.scrollTop = o.top;
    else scrollTo.apply(this, arguments);
  };
  const smooth = reader().style.scrollBehavior;
  reader().style.scrollBehavior = "auto";
  const setValue = (el, value) => {
    const proto = el instanceof HTMLSelectElement ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, "value").set.call(el, value);
    el.dispatchEvent(new Event(el instanceof HTMLSelectElement ? "change" : "input", { bubbles: true }));
  };
  // The entry that should be marked for a verse (the panel's own rule, restated).
  const expected = (entries, verse) => {
    let covering = -1, before = -1;
    entries.forEach((e, i) => {
      if (e.verse > verse || e.whole) return;
      if (before < 0 || e.verse > entries[before].verse) before = i;
      if (e.last >= verse && (covering < 0 || e.verse > entries[covering].verse)) covering = i;
    });
    return covering >= 0 ? covering : before;
  };
  const columns = () =>
    [...panel().querySelectorAll(".beside-column")].map((c) => ({
      el: c,
      source: c.querySelector("select").value,
      option: c.querySelector("select").selectedOptions[0]?.textContent || "",
      entries: [...c.querySelectorAll(".beside-entry")].map((a) => ({ verse: +a.dataset.verse, last: +a.dataset.last, whole: !!a.dataset.whole })),
      current: [...c.querySelectorAll(".beside-entry")].findIndex((a) => a.classList.contains("current")),
    }));
  const check = (where, verse) => {
    for (const col of columns()) {
      const listed = +(col.option.match(/\((\d+)\)/)?.[1] || 0);
      if (listed !== col.entries.length) problems.push(`${where} ${col.source}: lists ${listed}, shows ${col.entries.length}`);
      const verses = col.entries.filter((e) => !e.whole);
      const sorted = verses.every((e, i, all) => !i || all[i - 1].verse <= e.verse) && col.entries.every((e, i, all) => !i || !all[i - 1].whole || e.whole);
      if (!sorted) problems.push(`${where} ${col.source}: entries out of order`);
      if (verse) {
        const want = expected(col.entries, verse);
        if (col.current !== want)
          problems.push(`${where} v${verse} ${col.source}: marked entry ${col.current}, expected ${want}`);
        else if (want >= 0) {
          const body = col.el.querySelector(".beside-body");
          const entry = col.el.querySelectorAll(".beside-entry")[want];
          const gap = entry.getBoundingClientRect().top - body.getBoundingClientRect().top;
          const atEnd = body.scrollTop + body.clientHeight >= body.scrollHeight - 2;
          if ((gap < -2 || gap > 40) && !atEnd)
            problems.push(
              `${where} v${verse} ${col.source}: entry ${Math.round(gap)}px from the top ` +
                `(scrolled ${Math.round(body.scrollTop)} of ${body.scrollHeight - body.clientHeight})`,
            );
        }
      }
    }
  };
  if (!panel()) document.querySelector(".beside-toggle")?.click();
  await until(() => panel());
  const books = (await (await fetch("/api/library")).json()).books;
  let steps = 0;
  for (let round = 0; round < rounds; round++) {
    const book = pick(books);
    const chapter = 1 + Math.floor(random() * book.chapters);
    const where = `${book.book} ${chapter}`;
    const box = document.getElementById("passage");
    setValue(box, where);
    box.form.requestSubmit();
    const title = book.book + " " + chapter;
    const count = (await (await fetch(`/api/chapter?${new URLSearchParams({ book: book.book, chapter })}`)).json()).verses.length;
    const opened = () =>
      document.querySelector(".chapter-heading h1")?.textContent === title &&
      reader().querySelectorAll(".verse[id^='verse-']").length === count &&
      panel()?.querySelector(".beside-where")?.textContent.endsWith(" " + chapter);
    if (!(await until(opened))) {
      problems.push(`${where}: the reader or panel didn't open the chapter`);
      continue;
    }
    // One or two commentaries, chosen among those with something here.
    const sources = [...panel().querySelector(".beside-column select").options].map((o) => ({ id: o.value, n: +(o.textContent.match(/\((\d+)\)/)?.[1] || 0) }));
    const useful = sources.filter((s) => s.n);
    if (!useful.length) continue;
    const two = random() < 0.4 && useful.length > 1;
    if (two && columns().length < 2) panel().querySelector("[aria-label='Compare two commentaries side by side']")?.click();
    if (!two && columns().length > 1) panel().querySelectorAll(".beside-pick [aria-label^='Close']")[1]?.click();
    await until(() => columns().length === (two ? 2 : 1));
    const chosen = two ? [pick(useful), pick(useful)] : [pick(useful)];
    for (const [i, s] of chosen.entries()) {
      const select = panel().querySelectorAll(".beside-column select")[i];
      if (select && select.value !== s.id) setValue(select, s.id);
    }
    await until(() => columns().every((c) => !c.el.querySelector(".loading")) && columns().every((c) => c.entries.length === +(c.option.match(/\((\d+)\)/)?.[1] || 0)));
    await wait(150);
    const verses = [...reader().querySelectorAll(".verse[id^='verse-']")].map((v) => +v.id.slice(6));
    // Scroll the text to a few places; the panel follows the first verse in view.
    for (let k = 0; k < 3; k++, steps++) {
      const v = pick(verses);
      const el = document.getElementById("verse-" + v);
      if (!el) {
        problems.push(`${where}: verse ${v} isn't in the text (showing ${document.querySelector(".chapter-heading h1")?.textContent})`);
        break;
      }
      reader().scrollTop += el.getBoundingClientRect().top - reader().getBoundingClientRect().top - 2;
      reader().dispatchEvent(new Event("scroll"));
      await wait(220);
      const top = reader().getBoundingClientRect().top;
      const first = verses.find((x) => (document.getElementById("verse-" + x)?.getBoundingClientRect().bottom ?? 0) > top + 28);
      check(`${where} scroll`, first);
    }
    // Select a verse in the text; the panel marks the entry on it.
    const v = pick(verses);
    const number = document.querySelector(`#verse-${v} .verse-number`);
    if (!number) continue;
    number.click();
    await wait(450);
    check(`${where} select`, v);
    steps++;
    // Now and then close the column and open it again with the C key: it opens on the selection.
    if (random() < 0.35) {
      const press = () => document.body.dispatchEvent(new KeyboardEvent("keydown", { key: "c", bubbles: true }));
      press();
      if (!(await until(() => !panel(), 1500))) problems.push(`${where}: C didn't close the column`);
      press();
      await until(() => panel() && columns().every((c) => c.entries.length === +(c.option.match(/\((\d+)\)/)?.[1] || 0)));
      await wait(450);
      check(`${where} reopened`, v);
      steps++;
    }
    // Click an entry's verses: the text selects them.
    const labels = [...panel().querySelectorAll(".beside-entry")];
    if (labels.length) {
      const a = pick(labels);
      a.querySelector(".beside-verse").click();
      await wait(450);
      const want = +a.dataset.verse;
      const selected = [...reader().querySelectorAll(".verse.selected")].map((x) => +x.id.slice(6));
      if (want <= Math.max(...verses) && selected[0] !== want)
        problems.push(`${where}: clicking ${a.querySelector(".beside-verse").textContent} selected ${selected[0] ?? "nothing"}`);
      steps++;
    }
  }
  Element.prototype.scrollTo = scrollTo;
  reader().style.scrollBehavior = smooth;
  window.removeEventListener("error", onError);
  window.removeEventListener("unhandledrejection", onError);
  return { seed, rounds, steps, problems: problems.slice(0, 30), problemCount: problems.length, errors };
}
