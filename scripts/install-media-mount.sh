#!/bin/bash
#
# Sets up rootless, always-on SMB mounts for the media shares on the NAS.
#
# Instead of a root-owned CIFS mount (which needs sudo, and a sudoers entry that
# SteamOS updates wipe), this uses rclone's FUSE mount running as the `deck` user
# under a systemd *user* service. Everything lives in $HOME, so it survives
# SteamOS updates, never asks for a password, and starts automatically at login
# (including Game Mode). If the NAS is unreachable the service keeps retrying
# in the background, and rclone reconnects on its own after network changes.
#
# Run once (re-run any time to update rclone or the credentials).

set -euo pipefail

# ── Config ────────────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CREDENTIALS_FILE="$SCRIPT_DIR/smb.txt"
SHARES=("Anime" "Entertainment")      # mounted at ~/media/<share>
REMOTE_NAME="nas"
BIN_DIR="$HOME/.local/bin"
RCLONE="$BIN_DIR/rclone"
RCLONE_CONF="$HOME/.config/rclone/rclone.conf"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT_NAME="media-mount@.service"

# ── Helpers ───────────────────────────────────────────────────────────────────
info()    { echo "[INFO]  $*"; }
success() { echo "[OK]    $*"; }
warn()    { echo "[WARN]  $*" >&2; }
error()   { echo "[ERROR] $*" >&2; exit 1; }

# ── Credentials ───────────────────────────────────────────────────────────────
if [[ ! -f "$CREDENTIALS_FILE" ]]; then
    echo "Credentials file not found! Create $CREDENTIALS_FILE with the following content:"
    echo "server=\"{server IP or hostname}\""
    echo "samba_user=\"{samba username}\""
    echo "samba_pass=\"{samba password}\""
    exit 1
fi
# shellcheck source=/dev/null
source "$CREDENTIALS_FILE"
[[ -n "${server:-}" && -n "${samba_user:-}" && -n "${samba_pass:-}" ]] \
    || error "smb.txt must define server, samba_user and samba_pass."

# ── Install / update rclone into ~/.local/bin ─────────────────────────────────
info "Downloading the latest rclone..."
mkdir -p "$BIN_DIR"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
curl -fL --retry 3 -o "$tmp_dir/rclone.zip" \
    "https://downloads.rclone.org/rclone-current-linux-amd64.zip" \
    || error "Failed to download rclone."
if command -v unzip &>/dev/null; then
    unzip -q "$tmp_dir/rclone.zip" -d "$tmp_dir"
elif command -v bsdtar &>/dev/null; then
    bsdtar -xf "$tmp_dir/rclone.zip" -C "$tmp_dir"
else
    python3 -m zipfile -e "$tmp_dir/rclone.zip" "$tmp_dir"
fi
install -m 0755 "$tmp_dir"/rclone-*-linux-amd64/rclone "$RCLONE"
success "Installed $("$RCLONE" version | head -n1) to $RCLONE"

# ── Write rclone remote config (password stored obscured, file mode 600) ──────
info "Writing rclone remote '$REMOTE_NAME' to $RCLONE_CONF..."
mkdir -p "$(dirname "$RCLONE_CONF")"
obscured_pass="$(printf '%s' "$samba_pass" | "$RCLONE" obscure -)"
# Drop any existing [nas] section, keep other remotes untouched.
if [[ -f "$RCLONE_CONF" ]]; then
    awk -v name="[$REMOTE_NAME]" '
        /^\[.*\]$/ { skip = ($0 == name) }
        !skip
    ' "$RCLONE_CONF" > "$tmp_dir/rclone.conf"
else
    : > "$tmp_dir/rclone.conf"
fi
cat >> "$tmp_dir/rclone.conf" <<EOF
[$REMOTE_NAME]
type = smb
host = $server
user = $samba_user
pass = $obscured_pass
idle_timeout = 30s
EOF
install -m 0600 "$tmp_dir/rclone.conf" "$RCLONE_CONF"
success "rclone remote configured."

# ── systemd user unit (one instance per share) ────────────────────────────────
info "Installing systemd user unit $UNIT_NAME..."
mkdir -p "$UNIT_DIR"
cat > "$UNIT_DIR/$UNIT_NAME" <<'EOF'
[Unit]
Description=Mount NAS media share %i at ~/media/%i (rclone)
# Keep retrying forever: the NAS may only be reachable some of the time.
StartLimitIntervalSec=0

[Service]
Type=notify
ExecStartPre=/usr/bin/mkdir -p %h/media/%i
# Clean up a stale mount left behind by a crash before mounting again.
ExecStartPre=-/usr/bin/fusermount3 -uz %h/media/%i
ExecStart=%h/.local/bin/rclone mount nas:%i %h/media/%i \
    --read-only \
    --dir-cache-time 1m \
    --vfs-cache-mode full \
    --vfs-cache-max-size 10G \
    --vfs-cache-max-age 24h \
    --vfs-read-ahead 256M \
    --buffer-size 32M \
    --log-level NOTICE
ExecStopPost=-/usr/bin/fusermount3 -uz %h/media/%i
Restart=always
RestartSec=15

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload
for share in "${SHARES[@]}"; do
    unit="media-mount@${share}.service"
    systemctl --user enable "$unit" >/dev/null
    systemctl --user restart "$unit" || warn "$unit failed to start yet (NAS unreachable?). It will keep retrying."
    if mountpoint -q "$HOME/media/$share"; then
        success "Mounted $share at ~/media/$share"
    else
        warn "$share is not mounted yet. Check: journalctl --user -u $unit"
    fi
done

info "Done. The shares will now mount automatically at every login."
