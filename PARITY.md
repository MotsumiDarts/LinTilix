# LinTilix compared with WinTilix

Checked against the WinTilix source in December 2026. "Tested" means driven in the real app on a virtual
display, with stand-in `ssh`, `claude` and Chrome programs.

## The same

| Feature | Checked |
| --- | --- |
| Toolbar: split, new shell, close pane, sync, agent group, SSH clusters, SSH config, debug report, updates | Tested |
| `Ctrl+Shift+E/O/W/I/T`, `Ctrl+Tab`, `Ctrl+Shift+Tab` | Tested |
| Tabs that rename on double click, a fresh shell after the last tab closes | Tested |
| Synchronized input per tab | Tested |
| Leaving one pane out with its keyboard icon | Tested |
| Copy on select, right click and `Ctrl+V` paste, a click opens web links in Chrome | Tested |
| Pane title: agent badge, Shell / SSH host list, connection state, sync, split and close buttons | Tested |
| SSH clusters: saved clusters, one pane per host, sync on, back to a shell when ssh ends | Tested |
| SSH config editor, including `Include` files | Tested; `Include` has unit tests only |
| Agent groups: templates, saved groups, roles, models, prompts, folders, worktrees, auto-compact | Tested |
| Fallback model and first message | Tested |
| "Needs you" badge and the count on the tab, role colours and their editor | Tested |
| Closing a group: save first, close now, cancel | Tested |
| `tab get`, `tab rename`, `compact` and their exit codes, Compact Now | Tested |
| Debug report | Tested, except opening the GitHub issue |
| Update check | Tested without a published release; downloading is not tested |
| The skill that designs groups | Install command tested |

## Different on purpose

- New agents and the templates name the exact models, `claude-opus-5-6` and `claude-sonnet-5-6`. WinTilix uses the
  short names `opus` and `sonnet`, which follow the latest version. The short names are still in the list.
- When ssh ends, the pane keeps the old text so the error can be read. WinTilix clears it.
- Save and Close gives each agent its own `HANDOFF-NAME.md`. WinTilix leaves the name open, so agents that share a
  folder can replace each other's note.
- When the computer shuts down or you log out, every Claude session in LinTilix is asked to save first. WinTilix does not.
- Coordinators and sidekicks start with Remote Control on, for the Claude mobile app. Each agent has a checkbox.
- A pane left out of synchronized input also does not send to the others, as in Tilix.
- `Ctrl+V` goes to the program when the clipboard has no text, so pasting a picture into Claude Code works.
- Shift or Ctrl with a right click opens the Tilix menu.
- A shell that exits closes its pane, as in Tilix. WinTilix keeps the dead pane.
- A new split starts in the folder of the current pane. WinTilix starts in the home folder.
- An agent's worktree reuses an existing `agent/NAME` branch, and never an unrelated folder of the same name.
- A broken saved groups or clusters file gives an error, so it is not overwritten.
- The files are in `~/.config/lintilix`, in the same JSON format. The log is in `~/.local/state/lintilix`.
- The Tilix extras stay: profiles, preferences, bookmarks, search, saved sessions, drag and drop, quake mode.

## Not there yet

- No packages or releases are published, so the update check has nothing to find.
- A crash writes a debug report but does not ask to send it.
