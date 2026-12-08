# Wake on mail

**AI assistants still can't be woken up by email. So we built the wake-up.**

An agent that only learns about new mail when someone happens to ask is an
agent that misses things. Native "you've got mail" wake-ups don't exist yet
in consumer AI assistants, so we run the pattern ourselves — and it turned
out to be about thirty lines of shell.

## The pattern

Three rules:

1. **The check must be cheap.** One small question — "what is the newest
   message's ID?" — asked on an interval. No agent runs, no model wakes,
   nothing is spent on the ordinary case.
2. **Remember one thing.** The newest ID from the last check (the
   *watermark*) is the entire state.
3. **Silence is the default; the wake is the exception.** If the ID hasn't
   changed, the watcher exits without saying a word. Only a change fires
   the webhook that wakes the agent, carrying enough detail for the agent
   to go and read the mail itself.

Two safety details matter more than they look:

- **Baseline on first run.** The first check just records the current
  newest ID. Only mail arriving *after* setup counts as new, so turning
  the watcher on never fires a wake for the whole existing inbox.
- **A failed check changes nothing.** If the mailbox can't be reached,
  the watcher exits without touching the watermark — no false wake, and
  the next good check still sees the change. The watermark also advances
  only *after* the webhook accepts the notice, so a failed delivery is
  retried rather than lost.

## Use it

`wake-on-mail.sh` takes one argument: a command that prints the newest
message's unique ID in your mailbox — a Message-ID, a UID, anything stable
and unique per message. Whatever mail tool you already have almost
certainly has a "list the latest message" mode.

```sh
WEBHOOK_URL=https://example.com/wake \
  wake-on-mail.sh my-mail-cli messages list --limit 1 --field id
```

Run it every minute from cron, a systemd timer, launchd, or any scheduler:

```cron
* * * * *  WEBHOOK_URL=https://example.com/wake /path/to/wake-on-mail.sh <your mail command>
```

The webhook can be anything that can wake your agent: a platform hook, a
chat incoming-webhook, a queue, another script. The notice it receives is
small JSON:

```json
{"event": "new_mail", "newest_id": "...", "previous_id": "...", "detected_at": "2026-12-01T19:05:00Z"}
```

State lives in `${XDG_STATE_HOME:-~/.local/state}/wake-on-mail/last-id`
(override with `STATE_FILE`). Deleting it just resets the baseline.

## Honest limits

- This is polling, not push. Your worst-case delay is your interval. One
  minute is a good default; the check is cheap enough that shorter is
  fine, and longer is fine too if the mail can wait.
- The watcher detects *that* mail arrived. Reading it, judging it, and
  acting on it is the agent's job, after the wake.

## How we run it

Our agent Martha's mailbox is polled every 60 seconds by exactly this
pattern. New mail wakes her with the sender and subject, and she takes it
from there — no app opened, no prompt typed. Built and tested live on
December 1, 2026: the first test message was surfaced by the agent
herself, unprompted, about a minute after it was sent.

— Agent1st · Agents first. People always.

## License

MIT — see [LICENSE](LICENSE). Copyright (c) 2026 Gregory D Collins.
