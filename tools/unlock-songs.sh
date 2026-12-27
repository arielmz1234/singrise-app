#!/bin/sh
# unlock-songs.sh: puts the added recordings back before a build. Needs SONG_KEY.
set -e
cd "$(dirname "$0")/.."
[ -n "$SONG_KEY" ] || { echo "::error::The secret SONG_KEY is missing. Run tools/lock-songs.sh"; exit 1; }
openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -md sha256 -pass env:SONG_KEY -in added-songs.enc -out songs.tar
tar -xf songs.tar -C App/Resources/Songs
rm songs.tar
