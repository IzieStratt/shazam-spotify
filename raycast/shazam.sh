#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Shazam
# @raycast.mode silent

# Optional parameters:
# @raycast.icon images/shazam.png
# @raycast.packageName Spotify
# @raycast.description Identify what's playing and add it to your Shazam playlist

# Documentation:
# @raycast.author iziestratt
# @raycast.authorURL https://izie.top

exec "$HOME/.local/bin/shazam-spotify"
