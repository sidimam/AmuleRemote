#!/usr/bin/env python3
"""Servizio amule-info finto, solo per collaudare le app in modalità demo.

Risponde come il vero servizio (v1/hello, v1/lookup, v1/detail) con una scheda
inventata per ogni risultato multimediale e una copertina disegnata al volo.
Nessuna fonte, chiave o rete esterna: tutto in locale.

Uso:
    python3 scripts/mock_amule_info.py [porta]          # predefinita 8799
    xcrun simctl launch <sim> com.sdimambro.amule-remote-ios \
        -demo -infoService http://127.0.0.1:8799/info -infoPassword prova

Poi nell'app: Ricerca → cerca un titolo → tocca una copertina mentre la
ricerca è ancora in corso (la ricerca demo dura circa 7 secondi).
"""
import json
import sys
import zlib
import struct
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8799
MEDIA = (".mkv", ".mp4", ".avi", ".epub", ".pdf", ".mp3", ".flac", ".cbz", ".cbr")


def png(w, h, rgb):
    """PNG a tinta unita (niente dipendenze)."""
    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))

    def chunk(kind, data):
        c = struct.pack(">I", len(data)) + kind + data
        return c + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def colour(name):
    h = zlib.crc32(name.encode())
    return (60 + h % 150, 60 + (h >> 8) % 150, 60 + (h >> 16) % 150)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        sys.stderr.write("mock: " + fmt % args + "\n")

    def send_json(self, obj):
        body = json.dumps(obj).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def base(self):
        return f"http://127.0.0.1:{PORT}/info"

    def do_GET(self):
        if self.path.endswith("/v1/hello"):
            return self.send_json({"service": "amule-info", "public_url": None})
        if "/img/" in self.path:
            name = self.path.rsplit("/", 1)[-1]
            big = "big" in self.path
            data = png(300 if big else 60, 450 if big else 90, colour(name))
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        self.send_error(404)

    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        req = json.loads(self.rfile.read(length) or b"{}")
        if self.path.endswith("/v1/lookup"):
            results = {}
            for i, n in enumerate(req.get("names", [])):
                if n.lower().endswith(MEDIA):
                    key = str(zlib.crc32(n.encode()))
                    results[n] = {"img": f"{self.base()}/img/small/{key}", "kind": "movie", "cat": "film",
                                  "vote": 6 + (int(key) % 30) / 10, "score": 6 + (int(key) % 30) / 10,
                                  "title": n, "key": key}
            return self.send_json({"results": results, "pending": [], "have": {}})
        if self.path.endswith("/v1/detail"):
            card = req.get("card", {})
            key = card.get("key", "0")
            return self.send_json({
                "source": "Collaudo", "title": card.get("title", "Titolo"), "sub": "Scheda di prova",
                "meta": ["2026", "120 min"], "ratings": [],
                "plot": "Trama di prova: serve a vedere se la scheda resta ferma mentre la ricerca è in corso.",
                "credits": [["Regia", "Nessuno"]], "links": [], "big": f"{self.base()}/img/big/{key}",
                "square": False, "preview": None})
        self.send_error(404)


if __name__ == "__main__":
    print(f"amule-info finto su http://127.0.0.1:{PORT}/info")
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
