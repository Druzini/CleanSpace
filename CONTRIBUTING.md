# Contributing

Thanks for helping. Bug reports, ideas, translations, styles and code are all welcome.

## Send a change

1. Fork the repository and make a branch from `main`, for example `fix-weather-units`.
2. Make one change per pull request. For something big, open an issue first so we can agree on it.
3. Run `scripts/test.sh`. Add a test when you fix a bug or add logic.
4. If the change can be seen, run `scripts/snapshot.sh` and attach before and after pictures. Check them for your own files, mail or calendar first.
5. Open the pull request and say what changed and why.

## Rules of the house

- **Everything can be undone.** Anything that changes macOS settings must be backed up and restored by `SystemTakeover`, also after a crash.
- **Private by default.** No analytics. A new network request or permission needs a clear reason in the pull request.
- **No heavy dependencies.** The app builds with Command Line Tools alone.
- **Two checks on looks:** it works on light and dark photos, and nothing is cut off on a small screen (1440×900).
- Text in the app is in English, short and plain.
- Never commit keys, tokens or `Config/google-client.json`.

The code map is in the [README](README.md#layout). Some older design notes in `docs/` are in Hebrew.

By contributing you agree that your work is released under the GPL-3.0. Only add photos or icons you have the right to share, and say where they came from.

## Security

Please don't open a public issue for a security problem. Use **Report a vulnerability** in the repository's Security tab.
