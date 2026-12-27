"""Checks a phone log from a ring test: what iOS really rang, against what the app did.
Run: python3 tools/check_rings.py ring-sing|ring-again alarm-log.txt"""
import sys
from datetime import datetime

test, path = sys.argv[1:]
events = []
for line in open(path, encoding="utf8", errors="replace"):
    kind = ("rang" if "mobiletimerd" in line and "Firing event" in line else
            "opened" if "[com.singrise.app:alarms] Singing screen opened" in line else
            "sung" if "[com.singrise.app:alarms] Sung off" in line else None)
    if kind:
        events.append((datetime.strptime(line[:23], "%Y-%m-%d %H:%M:%S.%f"), kind))
for when, kind in events:
    print(when.time(), kind)

def first(kind):
    return next((w for w, k in events if k == kind), None)

rang, opened, sung = first("rang"), first("opened"), first("sung")
problems = []
if not rang: problems.append("iOS never rang the alarm")
if not opened: problems.append("the singing screen never opened")
elif rang and opened < rang: problems.append("the singing screen opened before the alarm rang")
if test == "ring-sing":
    if not sung: problems.append("the alarm was never sung off")
    elif any(k == "rang" and w > sung for w, k in events): problems.append("it rang again after being sung off")
elif opened and not any(k == "rang" and w > opened for w, k in events):
    problems.append("it didn't ring again after the app was closed without singing")
for p in problems: print("::error::" + p)
print("RINGS OK" if not problems else "RINGS WRONG")
sys.exit(bool(problems))
