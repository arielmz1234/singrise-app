#!/bin/sh
# lock-songs.sh: locks the added recordings into added-songs.enc, with a new key that goes straight
# to GitHub. Run it after tools/add_song.py. The recordings themselves stay out of git.
set -e
cd "$(dirname "$0")/../App/Resources/Songs"
SONG_KEY=$(openssl rand -hex 32); export SONG_KEY
tar -cf - added.json *.mp3 | openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -md sha256 -salt -pass env:SONG_KEY -out ../../../added-songs.enc
# The key isn't kept anywhere else, so be sure it opens the file first.
openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -md sha256 -pass env:SONG_KEY -in ../../../added-songs.enc | tar -xOf - added.json | cmp - added.json
printf '%s' "$SONG_KEY" | gh secret set SONG_KEY --repo arielmz1234/singrise-app
