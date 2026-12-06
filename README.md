# shazam-spotify

Identifies what's playing on your Mac and adds it to your Shazam playlist on Spotify. Made for Raycast. macOS 14.2+.

## Install

Make an app at https://developer.spotify.com/dashboard with redirect URI `http://127.0.0.1:8898/callback`, then:

```sh
git clone https://github.com/IzieStratt/shazam-spotify
cd shazam-spotify
make install
~/.local/bin/shazam-spotify login <client id>
```

In Raycast, go to Settings > Extensions > + > Add Script Directory, pick `raycast/`, and run "Shazam". Allow System Audio Recording for Raycast when asked.

It adds to the first playlist with "shazam" in its name. For another one, add `--playlist <name>` to `raycast/shazam.sh`.

## Note

i dont wanna pay to get a signed app so i use the unofficial `amp.shazam.com` endpoint instead. it break any time and probs goes against Shazam's terms.
