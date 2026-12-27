"""Adds a finished recording to the built-in songs.
Run: python tools/add_song.py <file name in App/Resources/Songs> <lyrics.lrc> <title> <first line to sing, from 1> <how many lines>"""
import json, os, re, subprocess, sys
songs = os.path.join(os.path.dirname(__file__), '..', 'App', 'Resources', 'Songs')
file, lrc, title, first, count = sys.argv[1:6]
length = float(subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', os.path.join(songs, file)], capture_output=True, text=True, check=True).stdout)
lines = [dict(text=m[3].strip(), time=round(int(m[1]) * 60 + float(m[2]), 2))
         for m in (re.match(r'\[(\d+):(\d+\.\d+)\](.*\S.*)', l) for l in open(lrc, encoding='utf-8-sig')) if m]
path = os.path.join(songs, 'added.json')
added = json.load(open(path, encoding='utf8')) if os.path.exists(path) else []
slug = os.path.splitext(file)[0]
added = [s for s in added if s['slug'] != slug] + [dict(slug=slug, file=file, title=title, artist='', duration=round(length, 2), partStart=int(first) - 1, partCount=int(count), lines=lines)]
json.dump(added, open(path, 'w', encoding='utf8', newline='\n'), indent=1, ensure_ascii=False)
print(f'{len(lines)} lines, {length:.1f} s')
