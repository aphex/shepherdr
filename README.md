# Shepherdr

An [Omarchy](https://omarchy.org/) bar plugin for the machines in your [herdr](https://herdr.dev) sidebar. Pause the ones you don't need today, wake them when you do.

<img src="preview.png" width="460" alt="The Machines tab: users grouped under each machine with a switch each, an agent waiting, one machine with a herdr update, and a laptop that's away">

## What it does

- **Pauses and wakes** a user on a machine, or everyone on it at once. A paused machine leaves herdr's sidebar and its SSH connection closes. Its sessions and agents keep running over there.
- **Only this** (`Alt+O`): keep one machine and pause the rest.
- **Presets:** save what's on now under a name, and switch to it later from the *Presets* tab. *Everything* is always there, and means whatever machines you have at the time.
- **Laptops:** mark a machine as one (`Alt+P`) and it's paused while Tailscale says it's offline, and woken when it's back. If you paused it yourself, it stays paused.
- **Folds:** collapse a machine to one line. It still says how many of its users are on, and if an agent there is waiting on you.
- **Agents:** shows which are working or waiting on you, and asks twice before pausing a machine with busy ones.
- **Versions:** shows each machine's herdr version, and offers an update when another of your machines has a newer one.
- **Adds, renames and removes** machines. It suggests users on this computer and machines on your tailnet.

### Folded

<img src="screenshots/folded.png" width="460" alt="Two machines folded to a line each, still showing how many users are on and which agents are working or waiting">

### Presets

<img src="screenshots/presets.png" width="460" alt="The Presets tab, with Everything first and five saved presets, one marked as what's on now">

### Adding a machine

<img src="screenshots/add.png" width="460" alt="Typing lassie@ to add a machine, with suggestions from Tailscale and whether each is online">

## Install

```
omarchy plugin add https://github.com/aphex/shepherdr.git --enable
```

It needs Omarchy 4.5 or later, plus:

- `herdr` 0.9 or later
- `python3`
- `ssh`, with a login to each machine that works without a prompt
- `tailscale`, optional: without it, only laptops and some suggestions are missing

To open it with a key, bind `omarchy-shell aphex.shepherdr toggle`.

## Remove

```
omarchy plugin remove aphex.shepherdr
```

Your machines stay in herdr, paused or not; `herdr machine enable <id>` wakes one. To forget your presets and laptops too, delete `~/.config/shepherdr` and `~/.local/state/shepherdr`.

## Keys

Click the magnifier to search, or just start typing. The best match is picked, and `Enter` pauses or wakes it. Letters always type, so shortcuts use `Alt`.

| Key | |
| --- | --- |
| `↑` `↓` / `Ctrl+K` `Ctrl+J` | Move |
| `Enter` | Pause or wake, everyone on it if it's a machine; switch to a preset |
| `←` `→` | Fold or unfold a machine, as clicking its name does |
| `Alt+F` | Search |
| `Esc` | Close the search, then the panel |
| `Alt+T` | Switch between Machines and Presets |
| `Alt+O` | Only this, pause the rest |
| `Alt+P` | Mark as a laptop, or not |
| `Alt+U` | Update herdr there |
| `Alt+N` | Rename |
| `Alt+X` / `Delete` | Remove, with a second press |
| `Alt+A` | Add a machine |
| `Alt+S` | Save what's on as a preset |
| `Alt+0`–`Alt+9` | In the Presets tab: switch to one; `0` is everything |
| `Alt+R` | Refresh |

## Updating herdr

Updates run in a terminal and ask first. If you own that machine's copy of herdr, it runs `herdr update --handoff`, which moves running panes to the new version. If the copy is shared, it uses `sudo` to update it, but only when that file and every folder above it belong to root and nobody else can write to them. Then it hands over your own server; other users on that machine do the same from their row. If herdr came from pacman, it offers a system update instead. It never stops a server. herdr calls handoff experimental.

## What it runs, and when

- herdr owns its list of machines. Shepherdr changes it only with `herdr machine` commands.
- With the panel open, it asks each connected machine for its version and agents every 15 seconds, over SSH.
- With the panel closed it does nothing, unless you've marked a laptop. Then it asks this computer's Tailscale who's online every 30 seconds, which contacts no other machine.

Laptops and presets are kept in `~/.config/shepherdr/config.json`.

## Development

```
node --test tests/*.mjs
python3 tests/test_helper.py
```

`Model.js` makes the decisions, `Service.qml` runs once per shell, `BarWidget.qml` once per monitor, and `bin/shepherdr` runs the commands. The tests use a stand-in for herdr, so they never touch your machines.

## License

MIT
