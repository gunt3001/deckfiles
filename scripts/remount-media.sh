#!/bin/bash
#
# Force the NAS media mounts to reconnect right now (no sudo needed).
# Normally unnecessary: the mounts start at login and retry on their own.
# Set up with install-media-mount.sh first.

systemctl --user restart 'media-mount@*.service'
systemctl --user --no-pager --lines=0 status 'media-mount@*.service'
