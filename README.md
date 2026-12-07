# deckfiles

Some setup scripts for my Steam Deck.

Just `cd` to the Desktop on the deck and clone this repo.

```shell
cd ~/Desktop
git clone https://github.com/gunt3001/deckfiles.git
```

Scripts will be located under `scripts/`.

To run from game mode, use the convenient GUI menu built using `zenity` by running `scripts-menu.sh`. You can add that script to Steam via Non-Steam Game option.

## NAS media mounts

Create `scripts/smb.txt` (git-ignored) with `server`, `samba_user` and `samba_pass`, then run `scripts/install-media-mount.sh` once.
The `Anime` and `Entertainment` shares mount at `~/media/<share>` using rclone as a systemd user service: there's no sudo, they mount automatically at login, they survive SteamOS updates, and they reconnect by themselves after network changes.
To reconnect immediately, run `scripts/remount-media.sh`.
