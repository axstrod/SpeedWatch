"""Serves sketchfab.html at /sketchfab for the login test. The live copy belongs in website/."""
import http.server, pathlib, sys

PAGE = pathlib.Path(__file__).with_name("sketchfab.html").read_bytes()


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        ok = self.path.split("?")[0] == "/sketchfab"
        self.send_response(200 if ok else 404)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        if ok:
            self.wfile.write(PAGE)


http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
