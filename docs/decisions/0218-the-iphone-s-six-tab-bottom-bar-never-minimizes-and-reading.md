# 218. The iPhone's six-tab bottom bar never minimizes, and reading tabs swipe left and right in organized groups (2026-11-28)

- **Date:** 2026-11-28
- **Status:** In force. Amended by decision 255 (one grid in any order) and by decision 117's 2026-12-05 amendment (the bar tab named Reader).
- **Area:** Look, layout and first use
- **Lane:** `docs/lanes/iphone-tabs-dock.md`
- **Amends:** Decisions 117 and 152 (retires iPhone tab bar scroll-minimization; adds Tabs as the sixth always-visible bottom-bar destination and horizontal swipeable organized reading tabs).

## Context

The author (2026-11-28, comparing Logos Mobile and Words of Life on iPhone):
- Wanted left/right horizontal swiping between open reading tabs (keeping the existing tap/menu switching too) with tabs organized so moving left and right makes sense.
- Reported that iOS 26's scroll-to-minimize `TabView` collapsed the bottom bar down to a single circle icon while scrolling ("I always want all the buttons all the time").
- Asked for a smaller, always-visible bottom bar with six destinations including a holistic **Tabs** button with a live open-tab count reachable from anywhere in the app.

## Decision

- **Always-visible compact 6-tab bottom bar (`PhoneBottomBar` in `Views/PhoneRoot.swift`, `PhoneTab.tabs` in `App/TilesModel.swift`):**
  - Replaces iOS's 5-tab collapsing `TabView` on iPhone (`Device.isPhone` only) with a compact frosted floating pill dock holding **Today**, **Bible**, **Tabs `[N]`**, **Notes**, **Library**, and **Browse** (`PhoneTab.minimizes(_:)` always returns `false`).
  - Uses lazy first-visit mounting inside a `ZStack` so cold launch builds only the active tab while subsequent tab switches preserve scroll position and pushed navigation stacks (including Browse's Memory/Prayer).
  - Stacks cleanly via `.safeAreaInset(edge: .bottom)` with `RootView`'s `ChapterAudioBar` and `PrayerStatusStrip`, and ignores the keyboard's bottom inset so typing never floats the bar above the keyboard.
- **Holistic grouped Tabs destination (`PhoneTabsView` in `Views/BookTabs.swift`):**
  - Reached from any tab via the bottom bar's **Tabs `[N]`** button (`tabs.overview`), keeping the bottom bar visible (replacing the iPhone's modal `TabOverview` sheet and retiring the top-right `[N]` button from `PhoneReaderTabs`).
  - Displays all open reading tabs grouped in exact left-to-right swipe order (**Bibles**, **Commentaries**, **Books**, **Sermons**) with active highlight, `×` close, left/right within-group reorder, and **Open from the Library**.
- **Organized left/right swipeable reading tabs (`Model/PhoneTabsLayout.swift`, `Views/BookReader.swift`, `Views/BookTabs.swift`):**
  - `PhoneTabsLayout.ordered(_:)` deterministically orders reading tabs as **Bibles** (`NASB95` first, then secondary Bibles) → **Commentaries** → **Books** (classic, vault, books outside the 66) → **Sermons** (sermon books and single sermons).
  - `ReadingPane` wraps open reading tabs in a native horizontal paging `TabView(.page(indexDisplayMode: .never))` (materializing only active ±1 pages for low memory; bypassing paging when The Pen or paged book mode is active).
  - `PhoneReaderTabs` unifies the top strip into one horizontally scrollable pill row matching exact swipe order, where tapping the active pill opens the full grouped `phone.tabs.switch` menu and tapping any neighbor pill jumps directly to it.

## Proof

- `PhoneTabsDockTests` (5/5), `ReaderPhoneTests` (3/3), `TilesModelTests` (71/71), `tests/test_native_source.py` (274/274), `scripts/app_map.py check`, `scripts/decisions.py check`, and iPhone 17 Pro simulator screenshot confirming the compact 6-tab bottom bar layout.
