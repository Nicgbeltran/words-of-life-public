#!/bin/bash
# A read-only Codex review of a plan or a branch, run the way the project trusts (the wol-review
# skill, .claude/skills/wol-review/SKILL.md): gpt-6.1-sol at xhigh, --sandbox read-only, the
# prompt from a file, and a clean environment, so no API key from Claude's shell or ~/.zshenv
# reaches the model (on 2026-10-13 `xctest -help` printed every key into a Codex run).
#
#   bash scripts/codex-review.sh <name> <prompt-file> [<folder to review>]
#
# The folder defaults to this checkout. Everything goes in the main checkout's ignored
# .local/reviews/<name>/: the prompt as given, Codex's events (events.jsonl), its errors, and its
# final answer (last.md), which is what you read. "Selected model is at capacity" ends a run before
# or during its turn, so it resumes the same Codex session (with everything it had read) after a
# growing wait, up to six times. Settings: CODEX_MODEL (gpt-6.1-sol), CODEX_EFFORT (xhigh).
set -u -o pipefail

name="${1:-}" prompt="${2:-}"
[ -n "$name" ] && [ -f "$prompt" ] || { sed -n 2,13p "$0"; exit 2; }
folder="$(cd "${3:-.}" && pwd)" || exit 2
case "$name" in *[!A-Za-z0-9._-]*) echo "name: letters, digits, . _ - only"; exit 2 ;; esac
main="$(cd "$folder" && cd "$(git rev-parse --git-common-dir)/.." && pwd)" || { echo "$folder isn't in a git checkout"; exit 2; }
out="$main/.local/reviews/$name"
mkdir -p "$out/zdot"
cp "$prompt" "$out/prompt.md"
rm -f "$out/last.md"
model=(-m "${CODEX_MODEL:-gpt-6.1-sol}" -c "model_reasoning_effort=\"${CODEX_EFFORT:-xhigh}\"")
# An empty ZDOTDIR keeps the `zsh -lc` Codex runs each command in from reading ~/.zshenv.
clean=(env -i HOME="$HOME" PATH="$PATH" USER="$USER" SHELL=/bin/zsh TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 ZDOTDIR="$out/zdot")
command -v codex >/dev/null || { echo "no codex on the PATH"; exit 2; }

echo "$(date +%H:%M:%S) Codex reviewing $folder ($name); answer in $out/last.md"
"${clean[@]}" codex exec "${model[@]}" --sandbox read-only -C "$folder" -o "$out/last.md" --json - \
    < "$out/prompt.md" > "$out/events.jsonl" 2> "$out/errors.txt"
thread="$(head -1 "$out/events.jsonl" | sed -E 's/.*"thread_id":"([^"]+)".*/\1/')"
for i in 1 2 3 4 5 6; do
    [ -s "$out/last.md" ] && { echo "$(date +%H:%M:%S) done: $out/last.md"; exit 0; }
    [ -n "$thread" ] || { echo "Codex didn't start: $(tail -3 "$out/errors.txt")"; exit 1; }
    echo "$(date +%H:%M:%S) stopped ($(tail -1 "$out/events.jsonl" | cut -c1-120)); resuming in $((i * 40)) s"
    sleep $((i * 40))
    (cd "$folder" && "${clean[@]}" codex exec resume "$thread" "${model[@]}" -c 'sandbox_mode="read-only"' \
        -o "$out/last.md" --json "Your turn stopped (the model was at capacity). Continue exactly where you left off, then give the answer your instructions ask for." \
        >> "$out/events.jsonl" 2>> "$out/errors.txt")
done
[ -s "$out/last.md" ] && echo "done: $out/last.md" || { echo "gave up; see $out/errors.txt"; exit 1; }
