# Shepherdr

An [Omarchy](https://omarchy.org/) bar plugin for the machines in your [herdr](https://herdr.dev) sidebar. Pause the ones you don't need today, wake them when you do.

## What it does

- **Pauses and wakes** a user on a machine, or everyone on it at once. A paused machine leaves herdr's sidebar and its SSH connection closes. Its sessions and agents keep running over there.
- **Only this** (`o`): keep one machine and pause the rest.
- **Presets:** save what's on now under a name, and switch to it later with a number key.
- **Laptops:** mark a machine as one (`p`) and it's paused while Tailscale says it's offline, and woken when it's back. If you paused it yourself, it stays paused.
- **Agents:** shows which are working or waiting on you, and asks twice before pausing a machine with busy ones.
- **Versions:** shows each machine's herdr version, and offers an update when another of your machines has a newer one.
- **Adds, renames and removes** machines. It suggests users on this computer and machines on your tailnet.

## Install

```
omarchy plugin add https://github.com/aphex/shepherdr.git --enable
```

It needs `herdr` 0.9 or later and `python3`. Tailscale is used if it's there; without it, only laptops and some suggestions are missing.

To open it with a key, bind `omarchy-shell aphex.shepherdr toggle`.

## Keys

| Key | |
| --- | --- |
| `↑` `↓` / `j` `k` | Move |
| `Enter` | Pause or wake; switch to a preset |
| `o` | Only this, pause the rest |
| `p` | Mark as a laptop, or not |
| `u` | Update herdr there |
| `n` | Rename |
| `x` | Remove, with a second press |
| `a` | Add a machine |
| `s` | Save what's on as a preset |
| `0`–`9` | Switch to a preset; `0` is everything |
| `r` | Refresh |

## Updating herdr

Updates run in a terminal and ask first. If you own that machine's copy of herdr, it runs `herdr update --handoff`, which moves running panes to the new version. If the copy is shared, it uses `sudo` to update it, then hands over your own server; other users on that machine do the same from their row. If herdr came from pacman, it offers a system update instead. It never stops a server. herdr calls handoff experimental.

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
