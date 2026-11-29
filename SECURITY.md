# Security policy

## Supported versions

Only the latest release receives fixes.

## Reporting a vulnerability

If you find a security issue in CrabForge itself (for example a crash or code execution when
opening a crafted file, or a problem with the updater), please report it privately through
GitHub's "Report a vulnerability" button on this repository, or contact the maintainer through
GitHub. Include steps to reproduce using synthetic files only.

## Out of scope

- Requests for, or reports containing, game encryption keys or ways to decrypt or bypass the
  protection of game files.
- Reports that include game files or extracted content.

## Updates

At startup CrabForge asks the GitHub API over HTTPS (through `curl`) for the release list of
this repository and looks for a newer release tagged `goose-v<version>`. It sends no game or user
data. Nothing is installed until you choose Settings > Install Update or run `crabforge update`:
then it downloads the release archive for your system from GitHub over HTTPS, unpacks it beside
the program and replaces the program's files, keeping the old executable as a `.old` file that is
deleted at the next start. The archive is not signed; HTTPS to github.com is the integrity check.
Run from a git checkout, it updates with `git pull --ff-only` and rebuilds with `goose` instead.
