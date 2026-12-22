# Immich Fork (eribssz/immich)

A personal, sideloaded build of the Immich Android app. Branch `fork` = an
Immich release tag (named in `.fork-base`) plus the fork's commits on top.

## Rules for changes

- Put new code in `mobile/lib/fork/`. In Immich's own files, keep edits to a
  few lines marked `// Immich Fork`, and don't reformat them: every extra
  changed line can conflict at the next rebase.
- Files that use CRLF line endings stay CRLF (for example `MainActivity.kt`
  and `mobile/lib/main.dart`; `git ls-files --eol | grep i/crlf` lists them).
  Rewriting one with LF changes every line and breaks the rebase.
- The passkey callback stays `app.immich:///passkey-callback`: the server
  hardcodes it. Android asks which app to open when both apps are installed.
- App id `app.alextran.immich.fork`, name "Immich Fork", arm64 APK only.
- Don't edit Immich's own `AGENTS.md`/`README.md`; fork notes go here.

## Workflows

- `fork-check.yml`: on every push to `fork`, rebases the fork's commits onto
  Immich's newest release (nothing built or pushed). Red = fix before the
  next release.
- `fork-release.yml`: daily 06:00 São Paulo and by hand (`rebuild` input).
  Rebases onto the newest release, builds a signed APK, publishes the
  release `fork-vX` (then `-r2`, `-r3` for rebuilds of the same Immich
  version) and sends the link to Telegram, or "rebase needed" on a conflict.
  Fix a conflict by hand, rebase onto the new tag, update `.fork-base`.
- Secrets: `KEY_JKS`, `KEY_PASSWORD`, `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID`.
