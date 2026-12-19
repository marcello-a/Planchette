# Flatpak preview

The draft manifest packages the Linux 0.2.58 release for x86_64 and aarch64.
It builds VTE for GTK 4 and installs the release layout under `/app`. The
desktop entry starts `planchette-app` directly. The host installer is never run.

## Try it on Linux

From this directory with Flathub configured for the current user, run

```sh
flatpak-builder --user --install-deps-from=flathub --install build app.planchette.Planchette.yml
flatpak run app.planchette.Planchette
```

Check that the window opens and the application icon loads. Use a disposable
project to test a terminal. The preview grants display, graphics and shared
memory access only. It has no host-command bridge, network or home-directory
grant. A terminal opened inside the sandbox cannot be assumed to use the
host shell, installed agents or tools.

## Validation

Flatpak Builder 1.4.8 built and installed the x86_64 package with the GNOME
50 SDK on Fedora 42. Flatpak 1.16.6 launched it under Xvfb and D-Bus. The
aarch64 archive passed checksum verification only.

| Check | Result |
|---|---|
| `flatpak run app.planchette.Planchette` | A 1280 × 800 Planchette window opened. The loader warned about missing libcurl version information. |
| Hook installation | The app installed the forwarder and CLI under `~/.planchette` and updated `~/.claude/settings.json` inside the sandbox. Neither directory appeared in the test user's home outside it. |
| Control socket | In the same sandbox, `~/.planchette/planchette session list` returned `ok: true` with an empty session list. The socket under `/tmp` was invisible outside. |
| Terminal tools | Bash was available. The runtime had no `tmux`, `git` or `gh`. Host agents and durable sessions remain untested. |

## Host integrations that need a design

The Linux app is not a standalone viewer. It starts shells and coding agents, uses
`git`, `gh` and `tmux`, and installs hooks into the user's agent configuration. The
preview keeps these operations inside the sandbox.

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
