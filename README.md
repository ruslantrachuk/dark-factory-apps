# dark-factory-apps

Native status apps for a [dark-factory](https://github.com/ruslantrachuk/dark-factory) server: the factory at a
glance on a Mac (menu bar icon, drop-down, desktop widget), on an iPhone or iPad (app, Home Screen and Lock Screen
widgets) and on an Apple Watch (app and complication).

They read the `status.json` feed and its live `/events` stream that the factory's `fleet.py serve` publishes. They only
read; nothing on the server changes from here.

Source only: there is no App Store or TestFlight build. You build it yourself, and a free Apple ID is enough
([Build without a paid membership](#build-without-a-paid-membership)).

| iPhone app | Home Screen widget | Apple Watch | Mac menu bar |
|---|---|---|---|
| <img src="docs/screenshots/iphone-app.png" width="200" alt="iPhone app"> | <img src="docs/screenshots/iphone-widget.png" width="200" alt="Home Screen widget"> | <img src="docs/screenshots/watch.png" width="180" alt="Apple Watch app"> | <img src="docs/screenshots/mac-menu.png" width="200" alt="Mac menu bar drop-down"> |

The screenshots show a demo feed; the project names are made up.

## Where the data comes from

The apps show one thing: the `status.json` feed of a **dark-factory server**. They have no data of their own and no
demo mode. Without a running factory there is nothing to show.

The factory is a separate project: [ruslantrachuk/dark-factory](https://github.com/ruslantrachuk/dark-factory), a
Claude Code plugin that runs development and On-call agents for your projects on a Linux server. Its `fleet.py serve`
publishes the feed; the plugin's `/dark-factory:provision-server` skill sets it up (step "Status"). The feed's format
belongs to the factory and is described there.

```
dark-factory server ── fleet.py serve ──▶ status.json + /events ──▶ these apps (read only)
```

## Pick your way

| You want | You need | Go to |
|---|---|---|
| The factory in the Mac menu bar and a desktop widget | a Mac with Xcode; no Apple ID | [Mac](#mac-menu-bar-and-desktop-widget) |
| The iPhone app, its widgets and the Apple Watch | Xcode and a free Apple ID; re-sign every 7 days (a script does it) | [Build without a paid membership](#build-without-a-paid-membership) |
| A Home Screen widget on the iPhone without Xcode | the [Scriptable](https://scriptable.app) app | [scriptable/](scriptable/README.md) |
| The status on a phone with nothing to install | `FLEET_FEED_PAGE=on` on the server, a browser | [A phone page](#reach-the-feed-from-anywhere) |

Every way needs the feed reachable from the device: on the same tailnet, or through an https tunnel with a token
([Reach the feed from anywhere](#reach-the-feed-from-anywhere)).

## What you need

- A dark-factory server that serves the feed: `FLEET_FEED_ADDR=<private address>:<port>` in
  `~/.config/dark-factory/fleet.env`, then `fleet.py provision`, as in the factory's `/dark-factory:provision-server`
  skill, step "Status". Check it from the Mac: `curl http://<address>:<port>/status.json` answers JSON.
- A Mac with macOS 14 or newer and Xcode 16 or newer (what CI builds with).
- XcodeGen: `brew install xcodegen`. The `.xcodeproj` is generated from `project.yml` and is not in git.
- For the iPhone, iPad and Watch: iOS 17, watchOS 10, and an Apple ID added in Xcode → Settings → Accounts.
- A way for the device to reach the feed: the Tailscale app on the same tailnet, or a permanent tunnel with a token
  ([Reach the feed from anywhere](#reach-the-feed-from-anywhere)).

## Mac: menu bar and desktop widget

```bash
git clone https://github.com/ruslantrachuk/dark-factory-apps.git
cd dark-factory-apps
xcodegen
open FactoryBar.xcodeproj
```

Pick the `FactoryBar` scheme and Run. A Mac build needs no Apple ID at all: without a team it is signed ad hoc ("Sign
to Run Locally") and does not expire.

From the command line, with the tests:

```bash
xcodebuild -scheme FactoryBar build
xcodebuild test -scheme FactoryBar -destination 'platform=macOS'
```

If `xcodebuild` says the active developer directory is the command line tools, prefix it with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (or switch once with `sudo xcode-select -s`).

On first launch the drop-down asks for the feed URL, e.g. `http://100.x.y.z:8765/status.json`. The widget has its own
settings: right-click it → Edit "Factory" → Feed URL (and token).

**Start at login:** copy the built app to `/Applications` first (Xcode → Product → Show Build Folder, or
`build/Build/Products/Debug/` after `xcodebuild`), launch that copy, then gear → **Launch at Login**.

## Build without a paid membership

An iPhone, iPad or Watch accepts only signed apps. A free Apple ID ("Personal Team") signs them, with three limits:
the build stops launching **7 days** after its provisioning profile was made; at most 3 apps from a free team on a
device; and the widgets cannot share a Keychain with the app, so each widget keeps its own feed URL and token.

1. **Local settings.** `cp Local.xcconfig.example Local.xcconfig` and fill in:
   - `DEVELOPMENT_TEAM`: your team ID (Xcode → Settings → Accounts → your Apple ID → the team; or the OU of your
     "Apple Development" certificate in Keychain Access).
   - `BUNDLE_PREFIX`: a prefix of your own, e.g. `io.github.<you>`. A bundle id belongs to the first team that
     registers it, so the default `dev.darkfactory` is likely taken. Already have the apps installed from an earlier
     checkout? Keep the prefix they were built with (leave it out for the default): a new prefix makes new apps, and
     the installed ones' feed settings do not carry over.
   - Optionally `FACTORY_FEED_URL` and `FACTORY_FEED_TOKEN`: the build then carries the feed and needs no typing on
     the phone. Write the URL's `//` as `/$()/` (`//` starts a comment in an xcconfig).
2. **Trust the device.** Connect the iPhone by cable once, unlock it, tap Trust. On the iPhone turn on Settings →
   Privacy & Security → Developer Mode and restart when asked.
3. **The watch first.** `xcodegen`, then in Xcode pick the `FactoryBarWatch` scheme, the paired watch as the
   destination, and Run once. Building for the watch is what registers it with your team; skip it and the iPhone
   build fails on the watch app's profile.
4. **The iPhone.** Pick the `FactoryBarIOS` scheme and the phone, Run. The first launch says "Untrusted Developer":
   on the phone, Settings → General → VPN & Device Management → your Apple ID → Trust.
5. **Network install from then on.** Xcode → Window → Devices and Simulators → the phone → Connect via network.
   Later builds go over Wi-Fi, which the re-signing below needs.

An iPad is the same as step 4. Without a watch, skip step 3 and remove the `FactoryBarWatch` dependency from the
`FactoryBarIOS` target in `project.yml`.

A paid Apple Developer Program membership removes the 7 days (a year instead) and allows TestFlight; nothing in the
project changes, only `DEVELOPMENT_TEAM`.

## Re-sign every week by itself

`resign.sh` rebuilds and installs on the iPhone and the watch before the 7 days run out, so a free Apple ID works
like a paid one as long as the Mac is on.

- Each device is counted apart: one whose installed build has 3 days or more left is left alone, and one out of reach
  is tried next time without holding up the other. With the watch off, the iPhone is still re-signed; the watch gets
  its build once it answers (the build from earlier if it is fresh and its profile lists the watch, else a new one).
  The end of each device's signature is kept in `~/Library/Application Support/FactoryBar/signed-<udid>`. Reach
  means a live connection (`xcrun devicectl device info apps --device <udid>` answers); a watch can show as "paired" in Xcode and still be unreachable. A **locked** watch answers "The device
  rejected the Bluetooth connection attempt … may have been unpaired, re-pair": unlock it and keep it near the iPhone
  first; only if it still fails unlocked, unpair and pair it again in Xcode → Window → Devices and Simulators. With
  under a day left on a device out of reach, it warns.
- The 7 days run from the profile's creation, and Xcode reuses a cached profile while it is valid. The script moves
  this app's cached profiles aside (to `~/Library/Application Support/FactoryBar/old-profiles`, kept, not deleted),
  builds the watch scheme (when the watch is at hand) and then the iPhone scheme with fresh profiles, checks the new
  build has 6 days or more, and installs on the devices that are due and at hand. If the build fails, the old
  profiles go back.
- A notification says how it went; the details go to `~/Library/Logs/FactoryBar-resign.log`.
- `./resign.sh --now` re-signs at once. `RESIGN_IPHONE` / `RESIGN_WATCH` (UDIDs) pick the devices, otherwise the
  first physical iPhone and Apple Watch that Xcode knows.

**Run it from Shortcuts:**

1. Shortcuts → New Shortcut, named "Re-sign FactoryBar", with one action: **Run Shell Script**, the text being the
   full path to the script, e.g. `/Users/<you>/dark-factory-apps/resign.sh`. Shell: bash, Input: nothing.
2. Automation → New Personal Automation → **Time of Day** → daily (a second one in the evening raises the odds the
   phone is at home) → **Run Immediately** → the shortcut above.
3. The first run asks to let Shortcuts run scripts (Shortcuts → Settings → Advanced → Allow Running Scripts); allow
   it, and allow notifications for Shortcuts.

It needs the Mac awake (System Settings → Energy: prevent sleep on power adapter, or schedule a wake), the phone on
the same Wi-Fi with Connect via network on, the watch near the phone, and `Local.xcconfig` in this folder.

## Reach the feed from anywhere

Inside the tailnet the apps read `http://<tailscale address>:<port>/status.json` directly. A phone without the
Tailscale app on, and **the Apple Watch** (it uses the iPhone's network but not its Tailscale), need a public https
address. The reference setup is a permanent **Tailscale Funnel**; any tunnel that ends in https and passes the
`Authorization` header works the same (the seam: Cloudflare Tunnel, a reverse proxy of your own).

On the server, once:

1. **A token first.** The feed is about to be reachable from the internet, so it must ask for a token:
   `python3 -c 'import secrets; print(secrets.token_urlsafe(32))'` → `FLEET_FEED_TOKEN=<token>` in
   `~/.config/dark-factory/fleet.env` → `systemctl --user restart df-fleet-serve`. Every request now needs
   `Authorization: Bearer <token>`, from inside the tailnet too.
2. **Allow Funnel for the server** in the Tailscale admin console:
   - DNS → enable MagicDNS and **HTTPS Certificates**;
   - Access controls → the policy gets a node attribute for the server, e.g.
     `"nodeAttrs": [{"target": ["tag:server"], "attr": ["funnel"]}]` (or the machine's name / your user instead of
     the tag).
3. **Start it in the background:**
   `sudo tailscale funnel --bg --https=8443 http://<FLEET_FEED_ADDR>` (e.g. `http://100.x.y.z:8765`). `--bg` makes
   it **permanent**: tailscaled keeps the setting and brings it back after a restart or a reboot, with no unit or
   cron of yours. Funnel serves only on ports 443, 8443 and 10000; 8443 leaves anything already on 443 alone.
4. **Check:** `tailscale funnel status` lists `https://<host>.<tailnet>.ts.net:8443 (Funnel on)`. From a machine
   outside the tailnet (a phone on mobile data):
   `curl -s -o /dev/null -w '%{http_code}\n' https://<host>.<tailnet>.ts.net:8443/status.json` → `401`;
   with `-H "Authorization: Bearer <token>"` → `200`. The first request after setup can take a minute while the
   certificate is issued.

To stop it: `sudo tailscale funnel --https=8443 off`.

Then in the apps: URL `https://<host>.<tailnet>.ts.net:8443/status.json` plus the token, set in the app (gear), and
separately in each widget (long press → Edit Widget) and in the watch complication (edit the watch face, easiest in
the Watch app on the iPhone). The watch app itself takes the URL and token from the iPhone app.

**A phone page without building anything:** with `FLEET_FEED_PAGE=on` in `fleet.env` the same address serves the
status as a web app at `/`. In Safari on the phone open the https address, Share → Add to Home Screen, and give the
token once (gear) or open `…/#token=<token>`. No widgets and no watch, but no Xcode and no 7 days either.

## The feed token in the apps

- **Mac menu bar:** gear → **Feed URL and Token…**. The token is kept in the Keychain; after a rebuild macOS may ask
  once whether FactoryBar may read it (an ad hoc signature changes with every build).
- **Widgets:** each widget's own configuration (no shared Keychain without a paid team).
- A wrong or missing token shows as "Feed token rejected" / "Feed token missing", not as a lost connection.
- The token travels over **https**, or over plain http only to an address that stays in your own networks: this Mac,
  a private LAN IP (`10.x`, `172.16–31.x`, `192.168.x`) or `.local` name, or a Tailscale IP (`100.64–127.x`). For any other
  http address the apps send no token and say "Feed token needs https".
- A token put in `Local.xcconfig` (`FACTORY_FEED_TOKEN`) is compiled into the iPhone and watch apps. Anyone who gets
  the built app can read it, so never share such a build.

## What it shows

- **Mac icon:** filled green with the number of running agents — work is running; filled orange — nothing running,
  work waits for quota; outlined grey — nothing running; outlined red with "?" — no data (no connection for 10
  seconds, or the server's 15-minute update is older than 45 minutes).
- **Drop-down and Mac widget:** agents at work, each agent's quota, the projects working now and idle; a project
  opens to its agents, roles, stands, On-call, watchdog and queue. A click on a session opens it in Claude.
- **iPhone and iPad:** the factory's state (agents at work, or Idle / Waiting for quota / No data) with a Live pill,
  "Needs attention" (project errors, watchdog off, On-call down, failed timers), both quota
  windows as rings, the projects. A project opens its own screen: session, stands, services, modules, timers.
- **Home Screen widgets:** small (state and the 5-hour quota), medium (state, quota rings, the working projects),
  large (state, quota rings, what needs a look, the projects). A tap on a project opens the app at it.
- **Quota rings:** one per agent (Claude, Codex): the outer ring is the 5-hour window, the inner one the 7-day window,
  the number the 5-hour percent; red from 80 %.
- **Lock Screen widget and watch complication:** one circle read by shape: the agent count while working, an
  hourglass while waiting for quota, the outlined glyph when idle, "?" without data; the ring is the 5-hour quota.
- **Apple Watch:** pages turned with the crown — agents and quota rings, what needs a look, the projects; a swipe left
  leads to the factory: release, each agent's quota windows, scheduled work.
- **Updates:** the apps hold one connection to `/events` and change within seconds; the slower facts (On-call,
  watchdog, queue) come with the server's 15-minute update. A server without `/events` is read once a minute.
  Widgets are best-effort: the app asks the system to reload them at most every 30 seconds, and the system decides
  when they redraw.

## Troubleshooting

| You see | Why, and what to do |
|---|---|
| "Feed token missing" | The server has `FLEET_FEED_TOKEN` set. Give the token in the app's settings (gear), and separately in each widget. |
| "Feed token rejected" | The token differs from the server's `FLEET_FEED_TOKEN`. Copy it again; check for a space at either end. |
| "Feed token needs https" | Over plain http the token goes only to a private or Tailscale **IP** or a `.local` name; any other host name (a MagicDNS name too) is refused. Use the IP, or the https address ([Funnel](#reach-the-feed-from-anywhere)). |
| "Can't reach the server" | From the same device or network: `curl http://<address>:<port>/status.json`. No answer: the server's `df-fleet-serve` is not running, `FLEET_FEED_ADDR` is not set, or the device is not on the tailnet. |
| "feed not written yet" (503) | The server has just started; the first update comes within 15 minutes. |
| A widget stays grey or shows old data | Widgets keep their **own** URL and token: long press → Edit Widget. Then open the app once; the system redraws widgets when it chooses. |
| The watch shows nothing, the phone works | The watch does not use the phone's Tailscale. Give it the public https address ([Reach the feed from anywhere](#reach-the-feed-from-anywhere)). |
| The iPhone app stopped opening after a week | A free Apple ID's build lasts 7 days. Run `./resign.sh --now`, or set up the [weekly re-signing](#re-sign-every-week-by-itself). |
| "Untrusted Developer" on the first launch | On the phone: Settings → General → VPN & Device Management → your Apple ID → Trust. |
| The build fails on a bundle id or profile | Set your own `BUNDLE_PREFIX` in `Local.xcconfig`; build the watch scheme once before the iPhone one. |

## Security

The apps only read. The feed URL lives in the app's settings, the token in the Keychain (Mac, iPhone) or in each
widget's configuration. Found a vulnerability? See [SECURITY.md](SECURITY.md).

## Layout

| Folder | What |
|---|---|
| `App/` | the Mac menu bar app |
| `Widget/` | the widget (Mac and iPhone), its timeline and configuration |
| `iOS/` | the iPhone and iPad app |
| `PhoneWidget/` | the Home Screen widgets' own views |
| `Watch/`, `WatchWidget/` | the watch app and its complication |
| `Shared/`, `PhoneShared/`, `Common/` | the feed model, client, live stream and shared views |
| `Tests/` | unit tests of the feed client, state and stream (macOS) |
| `project.yml` | the XcodeGen spec; `Signing.xcconfig` + your `Local.xcconfig` |
| `resign.sh` | the weekly re-signing |
| `scriptable/` | the Scriptable widget: the same feed on the iPhone without Xcode |
| `docs/screenshots/` | the pictures above |

## License

MIT, see [LICENSE](LICENSE).
