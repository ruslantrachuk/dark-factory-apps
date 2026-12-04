# Factory widget for iPhone and iPad

`Factory.js` is a [Scriptable](https://scriptable.app) widget: the factory at a glance on the home screen or the lock
screen, read from the `status.json` feed that `fleet.py serve` publishes on the VPS (the same feed as the native
apps in this repository). It only reads.

## Install

1. Save `Factory.js` to Files → iCloud Drive → Scriptable as `Factory.js` (copying the text from GitHub on the phone
   breaks it). Run it once in Scriptable: it asks for the feed address (the Funnel one from `tailscale funnel status`
   on the server, `https://<name>:8443/status.json` — reachable without Tailscale on the phone) and the token
   (`FLEET_FEED_TOKEN` in the server's `fleet.env`), keeps both in the phone's Keychain — neither is in the script —
   then the accordion screen with data shows.
2. Home screen: long press → `+` → Scriptable → a size → tap the widget → Script: "Factory". The widget uses the same
   address and token — Scriptable's Keychain is shared by the app and its widgets. The widget's Parameter field, when
   set, overrides the address (e.g. the Tailscale one `http://<tailscale ip>:8765/status.json`).

To update, save the new file over the old one. A wrong address or token: run the script in Scriptable, it asks again
(an empty token field keeps the saved token).

## What it shows

- Sizes: small (how many work, how many stand with queued tasks), medium (3 projects), large (5), extra large on
  iPad (8); lock screen: circular, inline, rectangular.
- Header: quota of both windows and, from medium up, when each resets.
- Per project: Working · 1 session · 3 agents · N queued (green), Idle, N queued / Waiting for quota
  (orange), Idle · last worked HH:MM (grey). Icons on the right: dev stand (`display`), On-call
  (`person.bubble`), watchdog (shield). Green means running, pale means stopped; no icon means the project does not
  have it.
- The second layer is one screen in Scriptable with accordions: "Factory" and every project, a tap folds or unfolds
  one. A tap on a project row in the widget opens it with that project unfolded, a tap on "Factory" (the whole widget
  on the small size) with the factory unfolded; running the script in the app opens it all folded. Rows with ↗ open
  their link:
  - a project: the session and the On-call in Claude; each dev stand with its state and how current it is (on main /
    N behind main / branch · +N ahead of main), plus its link; the watchdog and the queue; the project's own timers (On-call watch, dev stand updater) — how often, the last run and how it ended;
  - the factory: the server's scheduled jobs (janitor, watch, feed, the cloud check) with the last and
    next run, the account's recurring cloud routines (a tap opens the last run's session; a disabled one is pale)
    and the quota with its resets.
- A warning triangle next to "Factory" means a server job failed, is not installed or is off, or an enabled cloud
  routine failed.
- Stands, the On-call's link and the reset times come from the server's feed once it runs a plugin with them;
  without those fields the widget shows what it showed before.
- "Factory ?": no connection, the token missing or rejected (run the script in Scriptable), a token for a plain-http
  address outside your own networks ("token needs https": use the https address or the Tailscale IP), or the server's heavy
  update is older than 45 minutes.
- iOS redraws widgets every 15–30 minutes at best; for "a session waits for you" rely on Claude's own push.
