# Security

## Reporting a vulnerability

Please report it privately: on GitHub, **Security → Report a vulnerability** in this repository. Do not open a public
issue.

## What the apps hold

- They only read the dark-factory feed (`status.json` and `/events`); nothing on the server changes from them.
- The feed URL is kept in the app's settings. The feed token is kept in the Keychain on the Mac and the iPhone, and in
  each widget's own configuration (a free Apple ID gives no shared Keychain).
- The token is sent as `Authorization: Bearer …` over https, or over plain http only to this machine, a private LAN,
  a `.local` name or a Tailscale address (100.64/10). To any other http address it is not sent.
- A token set at build time (`FACTORY_FEED_TOKEN` in `Local.xcconfig`) is compiled into the iPhone and watch apps:
  anyone with the built app can read it. Do not share such a build.
- Links from the feed are opened only when they are https links to claude.ai or a project's https stand; a Codex
  thread id is used only when it is letters, digits, `-` and `_`.

## Out of scope

The feed server itself (`fleet.py serve`) belongs to [dark-factory](https://github.com/ruslantrachuk/dark-factory);
report issues in it there.
