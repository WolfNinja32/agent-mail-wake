#!/usr/bin/env bash
# wake-on-mail — the poll-and-wake pattern for agent mailboxes.
#
# A tiny watcher that checks a mailbox on an interval and fires a webhook
# ONLY when new mail has arrived. It never wakes the agent to report
# "nothing changed" — silence is the default, the wake is the exception.
#
# How it works:
#   1. Ask the mailbox for the newest message's unique ID.
#   2. Compare it with the ID saved from the last check (the "watermark").
#   3. Same ID -> exit quietly.
#      New ID  -> POST a small JSON notice to $WEBHOOK_URL, then save the
#                 new watermark and exit.
#   First run ever: save the current ID as the baseline and exit quietly,
#   so only mail arriving after setup counts as new.
#
# The notice is deliberately minimal — the event name, the new and
# previous message IDs, and a UTC timestamp:
#   {"event":"new_mail","newest_id":"...","previous_id":"...","detected_at":"..."}
# It carries no message content and no sender or subject: the agent
# wakes and goes to read the mail itself.
#
# Usage:
#   WEBHOOK_URL=https://example.com/wake \
#   wake-on-mail.sh <command that prints the newest message's unique ID>
#
# The command is run as-is and must print exactly one line: the unique ID
# of the newest message in the mailbox (a Message-ID, a UID — anything
# stable and unique per message). Example:
#   wake-on-mail.sh my-mail-cli messages list --limit 1 --field id
#
# Requires: bash, curl, and jq (jq builds the JSON notice, so message
# IDs are escaped correctly). The watcher stores no mail credentials —
# your mail command handles its own sign-in; the watcher never sees it.
#
# Run it every minute from cron, a systemd timer, launchd, or any other
# scheduler:
#   * * * * *  WEBHOOK_URL=https://example.com/wake /path/to/wake-on-mail.sh <your mail command>
#
# Overlapping runs: on systems with flock (Linux), a lock file next to
# the state file makes a second instance exit quietly while one is
# already running.
#
# State: ${XDG_STATE_HOME:-~/.local/state}/wake-on-mail/last-id
# (override with STATE_FILE). Keep the state file; deleting it simply
# resets the baseline on the next run.
#
# Copyright (c) 2026 Gregory D Collins — MIT License (see LICENSE).
set -euo pipefail

WEBHOOK_URL="${WEBHOOK_URL:-}"
STATE_FILE="${STATE_FILE:-${XDG_STATE_HOME:-$HOME/.local/state}/wake-on-mail/last-id}"

if [[ -z "$WEBHOOK_URL" ]]; then
  echo "wake-on-mail: WEBHOOK_URL is not set" >&2
  exit 2
fi
if [[ $# -eq 0 ]]; then
  echo "usage: wake-on-mail.sh <command that prints the newest message's unique ID>" >&2
  exit 2
fi
if ! command -v jq >/dev/null 2>&1; then
  echo "wake-on-mail: jq is required (it builds the JSON notice)" >&2
  exit 2
fi

# Trim leading and trailing whitespace only — never strip characters
# from inside an ID.
trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

STATE_DIR="$(dirname "$STATE_FILE")"
mkdir -p "$STATE_DIR"

# One watcher at a time, where flock exists: if another instance holds
# the lock, it is already handling this minute — exit quietly.
if command -v flock >/dev/null 2>&1; then
  exec 9>"$STATE_DIR/.wake-on-mail.lock"
  if ! flock -n 9; then
    exit 0
  fi
fi

# 1. Ask the mailbox. A failed or empty answer changes nothing: exit
#    without touching the watermark, so a bad minute never fires a false
#    wake and never loses track of the real one. An empty answer is
#    treated the same way — the watcher cannot tell an empty inbox from
#    a broken command that prints nothing, so it fails safe, and the
#    baseline is set on the first run that actually sees a message.
NEW_ID="$("$@" 2>/dev/null)" || exit 1
NEW_ID="$(trim "$(printf '%s' "$NEW_ID" | head -n 1)")"
[[ -n "$NEW_ID" ]] || exit 1

LAST_ID=""
[[ -f "$STATE_FILE" ]] && LAST_ID="$(trim "$(cat "$STATE_FILE")")"

# First run: baseline only.
if [[ -z "$LAST_ID" ]]; then
  printf '%s' "$NEW_ID" > "$STATE_FILE"
  exit 0
fi

# 2. Nothing new: the normal, silent outcome.
[[ "$NEW_ID" == "$LAST_ID" ]] && exit 0

# 3. New mail: fire the webhook. jq builds the payload, so the IDs are
#    escaped as proper JSON strings whatever characters they contain.
#    The watermark advances only after the webhook accepts the notice,
#    so a failed delivery is retried on the next run instead of lost.
PAYLOAD="$(jq -cn \
  --arg event new_mail \
  --arg newest_id "$NEW_ID" \
  --arg previous_id "$LAST_ID" \
  --arg detected_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{event: $event, newest_id: $newest_id, previous_id: $previous_id, detected_at: $detected_at}')"
curl --fail --silent --show-error --max-time 15 \
  -H 'Content-Type: application/json' \
  -d "$PAYLOAD" "$WEBHOOK_URL" >/dev/null

printf '%s' "$NEW_ID" > "$STATE_FILE"
