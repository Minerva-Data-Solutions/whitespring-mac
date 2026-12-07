# Whitespring for Mac

A small native menu bar app for [Whitespring](https://github.com/Minerva-Data-Solutions/whitespring): the running
timer at a glance, start the suggested task, switch or stop with one click, and jot something down on today's quick
list from anywhere with a global shortcut (⌃⌥Space by default). Everything else stays in the web app.

It is built to be light: no Dock icon, no web view, no dependencies, about 1 MB on disk and under 20 MB of memory. It
reads the server every 30 seconds, when the Mac wakes and after each action, and shows the time as `h:mm`, so it
stays at 0 % CPU between reads. The server holds the truth: offline, the app shows it and changes nothing.

## Requirements

- macOS 15 or later, Apple silicon or Intel.
- A Whitespring installation. Signing in uses the installation's OAuth server (`MCP_OAUTH=on`, Whitespring 0.32 or
  later). Without it, the app asks for a personal API token (read and write) instead.

## Signing in

Open **Configuració…**, type the installation's address and press **Entra**. The browser asks you to sign in and
allow «Whitespring per a Mac»; it then returns to the app through `app.whitespring.desktop:/oauth`. The tokens live in
your login Keychain on this Mac only. **Tanca la sessió** revokes them on the server.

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
  PKCE, the session (one token renewal at a time), the API client and the time formatting.
- `Sources/Whitespring`: the app: the menu, the quick capture panel, settings, the Keychain and the global shortcut.
- `Tests/WhitespringKitTests`: behaviour tests against a fake server.

## License

Apache License 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
