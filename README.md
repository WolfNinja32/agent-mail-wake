# Wake on mail

**AI assistants still can't be woken up by email. So we built the wake-up.**

An agent that only learns about new mail when someone happens to ask is an
agent that misses things. Native "you've got mail" wake-ups don't exist yet
in consumer AI assistants, so we run the pattern ourselves — and it turned
out to be 124 lines of shell.

## The pattern

Three rules:

1. **The check must be cheap.** One small question — "what is the newest
   message's ID?" — asked on an interval. No agent runs, no model wakes,
   nothing is spent on the ordinary case.
2. **Remember one thing.** The newest ID from the last check (the
   *watermark*) is the entire state.
3. **Silence is the default; the wake is the exception.** If the ID hasn't
   changed, the watcher exits without saying a word. Only a change fires
   the webhook that wakes the agent. The notice itself is deliberately
   minimal — just the event name, the new and previous message IDs, and a
   timestamp. It carries no message content, no sender, no subject: it is
   a knock on the door, not the mail. The agent wakes and goes to read
   the mail itself.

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

**Requirements:** bash, curl, and jq. (jq builds the JSON notice, so
message IDs are escaped correctly whatever characters they contain.)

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

That is the whole payload — four fields. What woke, when, and which
message ID is now newest. Everything else about the mail, the agent reads
for itself after waking.

State lives in `${XDG_STATE_HOME:-~/.local/state}/wake-on-mail/last-id`
(override with `STATE_FILE`). Deleting it just resets the baseline. On
systems with `flock` (Linux), a lock file alongside the state file keeps
overlapping runs from racing: a second instance exits quietly while one
is already running.

## Security notes

- **Treat the webhook URL as a low-grade secret.** It sits in your
  crontab (or timer unit) in plain text, and while a check is running it
  is visible in the host's process list (`ps`). Anyone who learns the URL
  can fire fake wake-ups at your agent. Use an unguessable URL — a long
  random path or token in it — the same way you would treat any incoming
  webhook address.
- **The watcher stores no mail credentials.** It never sees a mailbox
  password or token: your mail command handles its own sign-in, and the
  watcher only ever holds one message ID in its state file. Keep that
  property — don't wrap credentials into the watcher's environment or
  arguments, where `ps` and the crontab would expose them.

## Honest limits

- This is polling, not push. Your worst-case delay is your interval. One
  minute is a good default; the check is cheap enough that shorter is
  fine, and longer is fine too if the mail can wait.
- An empty answer is treated like a failed check. If your mailbox is
  empty and your mail command prints nothing, the watcher exits nonzero
  and changes nothing — it cannot tell an empty inbox from a broken
  command that prints nothing, so it fails safe. The baseline is set on
  the first run that actually sees a message.
- The watcher detects *that* mail arrived. Reading it, judging it, and
  acting on it is the agent's job, after the wake.

## How we run it

Our agent Martha's mailbox is polled every 60 seconds by this pattern.
When new mail lands, the webhook wakes her; she goes and reads the mail
herself, and takes it from there — no app opened, no prompt typed. Built
and tested live on December 1, 2026: the first test message was surfaced
by the agent herself, unprompted, about a minute after it was sent.

— Agent1st · Agents first. People always.

## License

MIT — see [LICENSE](LICENSE). Copyright (c) 2026 Gregory D Collins.
