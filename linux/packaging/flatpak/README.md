# Flatpak status

There is no Flatpak manifest yet. This is a first pass at the integration blockers,
not a claim that the Linux app works in a Flatpak sandbox. The current release is a
relocatable tarball; its package layout is documented in the [Linux README](../../README.md).

## What can stay in the sandbox

The GTK window, its private application state, and the bundled UI resources can live in
the Flatpak. The package will also need a pinned runtime that provides the Linux
frontend's GTK 4, VTE for GTK 4, and libcurl dependencies. The existing tarball relies
on those system libraries instead of bundling them.

## Host integrations that need a design

The Linux app is not a standalone viewer. It starts shells and coding agents, uses
`git`, `gh` and `tmux`, and installs hooks into the user's agent configuration. A
Flatpak manifest that only unpacks the current tarball will not make those host-side
integrations work automatically.

| Integration | Current behavior | Flatpak question |
|---|---|---|
| Shells, agents, `git`, `gh` and `tmux` | Started by the app from the user's environment; durable terminals use the host's `tmux`. | Which host commands may the app start, and how will it preserve their arguments, environment and working directory? |
| Agent hooks and CLI | The app deploys `~/.planchette/planchette-hook` and `~/.planchette/planchette`, then updates files such as `~/.claude/settings.json` and `~/.codex/hooks.json`. See [HookInstaller](../../../macos/Planchette/Sources/Planchette/HookInstaller.swift) and [AgentHookInstall](../../../macos/Planchette/Sources/Planchette/AgentHookInstall.swift). | How will a sandboxed app install, update and remove host-visible helpers and config entries without granting broad home access? |
| Hook and control socket | The app listens on `/tmp/planchette-<pid>.sock` and publishes a fallback path in `~/.planchette/socket`. Host-side hooks and CLI clients need to reach that socket. See [HookServer](../../../macos/Planchette/Sources/Planchette/HookServer.swift). | Choose a per-user, host-visible socket location and grant access only to that location; the current paths are not a host/sandbox protocol. |
| Project directories | Terminals and agents work in directories the user selects, and host processes need those same paths. | Decide whether the file chooser portal or narrower directory permissions can provide paths that the host-side process can also use. Avoid granting the whole home directory by default. |

## Permission trade-off

Flatpak normally isolates an app from host files and processes. Its
[`flatpak-spawn --host`](https://docs.flatpak.org/en/latest/flatpak-command-reference.html)
can run a command outside the sandbox, but requires access to the
`org.freedesktop.Flatpak` D-Bus interface. That is a host-command bridge running as
the logged-in user, so its scope needs an explicit decision. The
[sandbox permission guide](https://docs.flatpak.org/en/latest/sandbox-permissions.html)
recommends minimizing filesystem and D-Bus permissions; granting `host`, the full
home directory, or an unfiltered session bus would sidestep the main isolation boundary.

Before adding a manifest, settle the host-command bridge, the shared socket path, hook
installation and cleanup, and how selected project paths reach host processes. Then
build and test the package on Linux with only the permissions those choices require.
