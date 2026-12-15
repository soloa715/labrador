"""A tiny Newznab indexer for Prowlarr in the contract lab: answers caps
and returns two fixed releases for any search."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

CAPS = """<?xml version="1.0" encoding="UTF-8"?>
<caps>
  <server version="1.0" title="Labrador test indexer"/>
  <limits max="100" default="100"/>
  <searching>
    <search available="yes" supportedParams="q"/>
    <tv-search available="yes" supportedParams="q,season,ep"/>
    <movie-search available="yes" supportedParams="q"/>
  </searching>
  <categories>
    <category id="2000" name="Movies"/>
    <category id="5000" name="TV"/>
  </categories>
</caps>"""

ITEM = """<item>
  <title>{title}</title>
  <guid isPermaLink="true">http://fake-indexer:8080/details/{n}</guid>
  <link>http://fake-indexer:8080/getnzb/{n}.nzb</link>
  <pubDate>Mon, 14 Dec 2026 10:00:00 +0000</pubDate>
  <enclosure url="http://fake-indexer:8080/getnzb/{n}.nzb" length="{size}" type="application/x-nzb"/>
  <newznab:attr name="category" value="{cat}"/>
  <newznab:attr name="size" value="{size}"/>
  <newznab:attr name="grabs" value="12"/>
</item>"""


def rss(q):
    items = [
        ITEM.format(title=f"{q or 'Big Buck Bunny'} 2008 1080p BluRay x264", n=1, size=8_000_000_000, cat=2000),
        ITEM.format(title=f"{q or 'Labrador Test Show'} S01E01 720p WEB h264", n=2, size=1_200_000_000, cat=5000),
    ]
    return ('<?xml version="1.0" encoding="UTF-8"?>'
            '<rss version="2.0" xmlns:newznab="http://www.newznab.com/DTD/2010/feeds/attributes/">'
            '<channel><title>Labrador test indexer</title>' + "".join(items) + "</channel></rss>")


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        qs = parse_qs(urlparse(self.path).query)
        t = qs.get("t", [""])[0]
        body = CAPS if t == "caps" else rss(qs.get("q", [""])[0])
        data = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/xml")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
