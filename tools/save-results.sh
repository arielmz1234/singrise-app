#!/bin/sh
# save-results.sh <folder> <branch>: puts a folder on a branch by itself, replacing what was there.
set -e
cd "$1"
git init -q -b out
git add -A
git -c user.name=ci -c user.email=ci@users.noreply.github.com commit -qm "Results of $GITHUB_SHA" --allow-empty
git push -qf "https://x-access-token:$GITHUB_TOKEN@github.com/$GITHUB_REPOSITORY.git" "out:refs/heads/$2"
