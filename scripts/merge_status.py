#!/usr/bin/env python

import apt_pkg
from pathlib import Path
import subprocess

def parse(file):
  tag_obj = apt_pkg.TagFile(open(file, "r"))
  listings={}
  while tag_obj.step() == 1:
      listings[tag_obj.section.get("Package")] = str(tag_obj.section) + "\n"
  return listings

status = '/var/lib/dpkg/status-diff'
old_status = '/var/lib/dpkg/status-orig'
listing = parse(status)
old_listing = parse(old_status)

# Extract only absent dependencies. Existing packages and their dpkg records
# must stay together, especially version-locked graphics libraries.
fallback = Path('/var/lib/dpkg/status-fallback')
if fallback.exists():
  archive = fallback.with_name('fallback.tar')
  missing = {key: value for key, value in parse(fallback).items()
             if ' ok installed\n' not in old_listing.get(key, '')}
  if missing:
    subprocess.run(['tar', '-xf', archive, '-C', '/', '--strip-components=1', '--', *missing], check=True)
    old_listing.update(missing)
  archive.unlink()
  fallback.unlink()

for key, value in listing.items():
  old_listing[key] = value

olf = open(old_status, "a")
olf.seek(0)
olf.truncate()
for key in old_listing:
    olf.write(old_listing[key])
