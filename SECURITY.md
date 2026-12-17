# Security policy

## Supported versions

Only the latest release gets security fixes. Planchette updates itself, so a fix
reaches users as a normal release. Linux is a preview and has no auto-update yet:
install the newest tarball.

## Report a vulnerability

**Do not open a public issue for a security problem.** Report it privately instead:

- **GitHub:** [open a private security advisory](https://github.com/marcello-a/Planchette/security/advisories/new)
  (Security → Report a vulnerability). This is the preferred way.
- **E-mail:** marcello.alte@gmail.com, with "Planchette security" in the subject.

Please include the version (Planchette → About Planchette), the macOS or Linux version, what an attacker
can do, and the steps to reproduce it.

## What to expect

Planchette is maintained by one person in their free time. You can expect:

- an answer within **7 days** that confirms the report and says whether it is in scope;
- a fix, or a plan with a date, within **30 days** for a confirmed problem;
- a published advisory and a release note that credits you (unless you ask not to be named)
  once the fix is out.

Please give that time before you publish anything.

## Scope

These parts handle input from other programs or from the network and matter most:

- the control socket and the `planchette` CLI ([docs/API.md](docs/API.md)) — who may connect,
  and what a connected program can make the app do;
- the hook forwarder (`hook/planchette-hook.c`, `hook/planchette-hook`) and the agent hooks the
  app installs into `~/.claude/settings.json` and the other agents' settings;
- the updater (`UpdateService.swift`): the GitHub download, `SHA256SUMS`, the bundle checks and
  the swap;
- `scripts/install.sh` and the Linux `install.sh`;
- text from terminals, transcripts, GitHub or Jira that reaches the AI features (`claude -p`) —
  it must stay data, never a command;
- the telemetry report ([docs/TELEMETRY.md](docs/TELEMETRY.md)) — anything in it that is not
  listed there, such as a path, a name or terminal text.

Out of scope: problems in libghostty itself (report them to
[Ghostty](https://github.com/ghostty-org/ghostty/security)), in the agents Planchette runs, and
the Gatekeeper warning of the ad-hoc signed build, which the README explains.
