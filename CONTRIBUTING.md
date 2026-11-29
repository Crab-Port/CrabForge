# Contributing

Thanks for helping. Please read [LEGAL.md](LEGAL.md) first: contributions must keep the project
free of game content and within its scope.

## Never include

- Game files, assets or excerpts of them: archives, textures, models, audio, video, maps, text,
  or raw bytes copied from game files, including in tests.
- Screenshots, renders or recordings of game content, in the repository, issues or pull requests.
- Encryption keys, key material, or code that decrypts game archives or bypasses any protection.
- Code copied from other projects unless its licence allows it and it is credited in
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Independent implementations based on lawfully obtained information are welcome; comply with all applicable third-party licence conditions.
- Executables or code from the game, decompiled or otherwise.
- Features for exporting or extracting game resources, porting content into other games, or integrating with multiplayer platforms.
  This applies to every program in the repository, including the research tool `tools/probe`:
  no code path may write game resources, or parts of them, to disk.

## Tests

Tests use synthetic data built in code. Describe the format fact being tested and construct the
bytes in the test; never paste bytes taken from game files.
`tests/policy_test.goose` checks that `core/` contains no cipher or decryption code and binds no
cryptography library; keep it passing. Run `goose crabforge_tests.goose`, the GUI tests
(`crabforge_gui_tests.goose`, built with `goose build`), and both again with `--debug`.

## Code style

- Goose, at the compiler commit the CI pins; the build must be free of warnings.
- Comments say why, never what; no banner comments, no commented-out code.
- Binary parsing through `core/bytes.goose` or explicit range checks: untrusted file data must
  never be able to abort the program. `docs/PORTING.md` lists the conventions and the Goose traps.
- Commit messages: one line, in English.
- A new dependency that ships in the release packages must be listed in
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), with its licence text in `licenses/`.

## Reporting format findings

Describe findings in your own words (offsets, field meanings, algorithms). Do not attach game
files or extracted content.
