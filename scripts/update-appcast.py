#!/usr/bin/env python3
"""Add a release to appcast.xml (the feed the app checks for updates).
usage: update-appcast.py <version> <build> <zip url> <sign_update output> [min macOS]"""
import re, sys
from datetime import datetime, timezone
version, build, url, sig = sys.argv[1:5]
min_os = sys.argv[5] if len(sys.argv) > 5 else "14.0"
attrs = dict(re.findall(r'(sparkle:edSignature|length)="([^"]+)"', sig))
item = f"""    <item>
      <title>Version {version}</title>
      <pubDate>{datetime.now(timezone.utc).strftime('%a, %d %b %Y %H:%M:%S +0000')}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{min_os}</sparkle:minimumSystemVersion>
      <link>https://github.com/Salopian15/FilmSimMac/releases/tag/v{version}</link>
      <enclosure url="{url}" type="application/octet-stream" sparkle:edSignature="{attrs['sparkle:edSignature']}" length="{attrs['length']}"/>
    </item>
"""
path = "appcast.xml"
xml = open(path).read()
xml = xml.replace("  </channel>", item + "  </channel>", 1)
open(path, "w").write(xml)
print(f"added {version} (build {build})")
