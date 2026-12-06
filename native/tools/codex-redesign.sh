#!/bin/bash
# Runs Codex on this Mac, round after round, until the redesign's handoff is done
# (docs/redesign-mac-handoff.md: its "Done means" checklist, kept ticked in the worktree's
# .local/redesign-progress.md). The author asked (2026-10-09) for Claude to start this and Codex to do
# the long work, so a Claude session only launches it and reads the progress file at the end
# (.claude/skills/codex-redesign/SKILL.md).
#
#   bash native/tools/codex-redesign.sh            # set up (once) and run rounds until done
#   ROUNDS=3 bash native/tools/codex-redesign.sh   # at most 3 rounds this time
#
# Each round is a fresh `codex exec` (so a full context never stops the work); it reads the handoff
# and the progress file and carries on from the first unticked box. The loop stops when no box is
# left unticked, when the progress file says it's blocked on the author, after ROUNDS rounds, or when
# a round fails twice running. Logs: <worktree>/.local/codex-redesign/round-N.log.
#
# Settings (environment): CODEX (the command, default `codex`), CODEX_MODEL (gpt-6.1-sol),
# CODEX_EFFORT (xhigh), CODEX_FLAGS (extra `codex exec` flags; none by default, so Codex's own
# config decides its sandbox and approvals), WORKTREE (../wol-redesign), ROUNDS (12).
#
# The work runs xcodebuild, the simulators, `defaults`, git push and the install, outside the
# worktree, so Codex's sandbox must allow that for a round to get far unattended. Whether to lift
# it is the author's call, made by him when he starts this, e.g.
#   CODEX_FLAGS="--dangerously-bypass-approvals-and-sandbox" bash native/tools/codex-redesign.sh
set -uo pipefail

say() { printf '[codex-redesign %s] %s\n' "$(date '+%H:%M:%S')" "$*"; }

# The words-of-life checkout: the one it's run from (the script may be a copy in /tmp), else the
# one it sits in.
repo="$(git rev-parse --show-toplevel 2>/dev/null || true)"
[ -n "$repo" ] && [ -f "$repo/AGENTS.md" ] && [ -d "$repo/native" ] || repo="$(cd "$(dirname "$0")/../.." && pwd)"
if [ ! -f "$repo/AGENTS.md" ] || [ ! -d "$repo/native" ]; then
    say "Run this from your words-of-life folder (cd into it first)"
    exit 2
fi
branch="claude/charming-knuth-7jm09i"
worktree="${WORKTREE:-$(dirname "$repo")/wol-redesign}"
codex="${CODEX:-codex}"
model="${CODEX_MODEL:-gpt-6.1-sol}"
effort="${CODEX_EFFORT:-xhigh}"
rounds="${ROUNDS:-12}"
read -r -a flags <<< "${CODEX_FLAGS:-}"

command -v "$codex" >/dev/null || { say "No '$codex' on the PATH: install the Codex CLI or set CODEX"; exit 2; }

# Set up once: a clean worktree of the branch (AGENTS.md: never build in a checkout other sessions
# edit), llama.cpp's framework copied in, the board's pictures, and the app's preferences saved.
if [ ! -d "$worktree/.git" ] && [ ! -f "$worktree/.git" ]; then
    say "Making the worktree $worktree from origin/$branch"
    git -C "$repo" fetch origin "$branch" || exit 1
    # Its own local branch (the remote branch may be checked out in the main folder), pushed to
    # the remote branch by name.
    git -C "$repo" worktree add "$worktree" -B wol-redesign "origin/$branch" || exit 1
else
    say "Bringing $worktree up to date with origin/$branch"
    git -C "$worktree" fetch origin "$branch" && git -C "$worktree" merge --no-edit "origin/$branch" || say "Merge didn't go cleanly: Codex will see it"
fi
framework="native/Packages/Llama/llama.xcframework"
if [ -d "$repo/$framework" ] && [ ! -d "$worktree/$framework" ]; then
    cp -R "$repo/$framework" "$worktree/native/Packages/Llama/"
fi
mkdir -p "$worktree/.local/codex-redesign"
if [ -d "$repo/.local/redesign-board" ] && [ ! -d "$worktree/.local/redesign-board" ]; then
    cp -R "$repo/.local/redesign-board" "$worktree/.local/"
fi
[ -d "$worktree/.local/redesign-board" ] || say "No .local/redesign-board: unzip redesign-board.zip into $repo/.local/ (Codex works from docs/redesign.md without it)"
prefs="$HOME/wol-prefs-before-redesign.plist"
if [ ! -f "$prefs" ]; then
    # The app's preferences domain is its bundle id (native/Identity.xcconfig, docs/identity.md).
    . "$repo/native/tools/identity.sh" || exit 1
    defaults export "$WOL_BUNDLE_ID" "$prefs" 2>/dev/null && say "Preferences saved to $prefs"
fi

progress="$worktree/.local/redesign-progress.md"
first_prompt="Finish the Words of Life redesign on this Mac (decision 80). You are in a clean worktree at $worktree, on the local branch wol-redesign made from origin/$branch (push with: git push origin HEAD:$branch; pull with: git pull --no-rebase origin $branch) (already made: skip the worktree, llama.xcframework and board steps of step 0 if they're done; the app's preferences are saved at $prefs). Read AGENTS.md, docs/redesign-mac-handoff.md (do every step in it, in order), docs/redesign.md (the spec, the author's notes, and each lane's 'what was built' with its 'check these first' list) and native/WordsOfLife/Views/Theme.swift. The branch was written in a Linux container and never compiled: make it build for the Mac, the iPad simulator and the unit-test target, fixing toward the design, never by deleting features. Use scratch stores only, never the author's study. The board's pictures are in .local/redesign-board/: compare every screen, light and dark, Mac and iPad, with shots/annotated/ and fix until it reads the same. The author's answers to the open questions are in the handoff's step 5: build them, don't ask. Keep the checklist in .local/redesign-progress.md (create it from the handoff's 'Done means' list), tick each box as it's truly done with a line on what you did, and don't stop until every box is ticked; if something truly needs the author, write it as a '- ' line under a '## Blocked on the author' heading at the top of that file (leave the heading out when nothing blocks) and do everything else. Commit as you go, git pull --no-rebase origin $branch before pushing, push with git push origin HEAD:$branch, never force-push."
next_prompt="Continue finishing the Words of Life redesign on this Mac (decision 80), in the worktree $worktree (local branch wol-redesign; push with git push origin HEAD:$branch). Read AGENTS.md, docs/redesign-mac-handoff.md and .local/redesign-progress.md (your own progress from earlier rounds), check the state of the worktree (git status, the last commits), and carry on from the first unticked box, ticking each as it's truly done. The author's answers are in the handoff's step 5: don't ask. Don't stop until every box is ticked; anything truly needing the author goes under 'Blocked on the author' at the top of the progress file. Commit as you go, git pull --no-rebase origin $branch before pushing, push with git push origin HEAD:$branch, never force-push."

left() { if [ -f "$progress" ]; then grep -c '^[[:space:]]*- \[ \]' "$progress"; else echo "?"; fi; }
blocked() { [ -f "$progress" ] && sed -n '/Blocked on the author/,/^## /p' "$progress" | grep -q '^[[:space:]]*- '; }

failures=0
for ((round = 1; round <= rounds; round++)); do
    if [ -f "$progress" ] && [ "$(left)" = "0" ] && grep -q '\- \[x\]' "$progress"; then
        say "Every box is ticked: done"; exit 0
    fi
    if blocked; then say "Blocked on the author: see $progress"; exit 3; fi
    prompt="$next_prompt"; [ -f "$progress" ] || prompt="$first_prompt"
    log="$worktree/.local/codex-redesign/round-$(date '+%Y%m%d-%H%M%S')-$round.log"
    say "Round $round of $rounds ($(left) boxes left); log: $log"
    if "$codex" exec --cd "$worktree" -m "$model" -c "model_reasoning_effort=\"$effort\"" ${flags[@]+"${flags[@]}"} "$prompt" > "$log" 2>&1; then
        failures=0
    else
        failures=$((failures + 1))
        say "Codex stopped with an error (see the log's end)"
        tail -n 5 "$log"
        [ $failures -ge 2 ] && { say "Two failed rounds running: stopping"; exit 1; }
    fi
done
say "Stopped after $rounds rounds with $(left) boxes left: run again to carry on"
exit 4
