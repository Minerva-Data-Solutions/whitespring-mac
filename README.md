# Whitespring for Mac

The Mac app for [Whitespring](https://github.com/Minerva-Data-Solutions/whitespring): the whole of your installation
in a window of its own (Dock, ⌘Tab, back and forward, downloads), and in the menu bar the running timer at a glance,
start the suggested task, switch or stop with one click, and jot something down on today's quick list from anywhere
with a global shortcut (⌃⌥Space by default).

The window is the installation's own web app in a `WKWebView`, so everything the web gains shows up here with no
work. Pages of the installation stay in the window; any other address opens in your browser. The menu bar part is
native and light: it reads the server every 30 seconds, when the Mac wakes and after each action, and shows the time
as `h:mm`. The server holds the truth: offline, the app shows it and changes nothing. No dependencies, about 1 MB on
disk.

## Requirements

- macOS 15 or later, Apple silicon or Intel.
- A Whitespring installation. Signing in uses the installation's OAuth server (`MCP_OAUTH=on`, Whitespring 0.32 or
  later). Without it, the app asks for a personal API token (read and write) instead.

## Signing in

The first time, the window asks for the installation's address and shows its sign-in page. Once you are in, the menu
bar asks for its own access on the installation's consent page, in the same window («Whitespring per a Mac»); the
answer comes back through `app.whitespring.desktop:/oauth` without leaving the app. If you skip it, use **Connecta la
barra de menús…** later. The tokens live in your login Keychain on this Mac only, the web's cookies in the app.
**Tanca la sessió** (Configuració) signs out of both, revokes the token on the server and forgets the cookies.

You can see and revoke the app's access from the web: Configuració → Accés per API → Assistents connectats.

## Building

With Xcode or only the Command Line Tools (Swift 6):

```sh
swift build                 # debug build
scripts/test.sh             # tests (Swift Testing)
scripts/build-app.sh        # dist/Whitespring.app and dist/Whitespring-<version>.dmg (universal, ad-hoc signed)
```

An ad-hoc signed build opens on another Mac only after allowing it once in System Settings → Privacy & Security →
«Open Anyway». For distribution, sign with a Developer ID and notarize (see the header of `scripts/build-app.sh`).

## Layout

- `Sources/WhitespringKit`: everything that can be tested without a screen: the installation address, OAuth with
  PKCE, the session (one token renewal at a time), the API client, download names and the time formatting.
- `Sources/Whitespring`: the app: the window (`WebWindow.swift`), the menu, the quick capture panel, settings, the
  Keychain and the global shortcut.
- `Tests/WhitespringKitTests`: behaviour tests against a fake server.

## License

Apache License 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
