#!/usr/bin/env python3
"""Sign in to Google once and save a refresh token for google-calendar-days.py.

Usage: google-calendar-auth.py <config dir>

Reads the OAuth client from google-client-id and google-client-secret in the
config dir, opens the Google consent page in the browser, and writes the
refresh token it gets back to google-token in the same dir. Only read-only
calendar access is asked for. The client must be a "Desktop app" OAuth client,
which allows the redirect back to a local port.
"""

import http.server
import json
import os
import secrets
import subprocess
import sys
import urllib.parse
import urllib.request

AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth"
TOKEN_URL = "https://oauth2.googleapis.com/token"
SCOPE = "https://www.googleapis.com/auth/calendar.readonly"


def read(path):
    with open(path) as file:
        return file.read().strip()


def main():
    config_dir = sys.argv[1]
    client_id = read(os.path.join(config_dir, "google-client-id"))
    client_secret = read(os.path.join(config_dir, "google-client-secret"))
    state = secrets.token_urlsafe(16)
    reply = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            query = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            if "code" not in query and "error" not in query:
                self.send_response(404)
                self.end_headers()
                return
            reply.update({key: values[0] for key, values in query.items()})
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.end_headers()
            self.wfile.write(b"Done. You can close this tab.")

        def log_message(self, *args):
            pass

    # Port 0 picks any free port; Desktop clients accept any loopback port.
    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    redirect_uri = f"http://127.0.0.1:{server.server_port}"

    url = AUTH_URL + "?" + urllib.parse.urlencode({
        "client_id": client_id,
        "redirect_uri": redirect_uri,
        "response_type": "code",
        "scope": SCOPE,
        "state": state,
        # Ask for a refresh token, and for consent again so one is always sent.
        "access_type": "offline",
        "prompt": "consent",
    })
    print(f"Opening the Google sign-in page. If it doesn't open, visit:\n\n{url}\n", flush=True)
    subprocess.Popen(["xdg-open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    while "code" not in reply and "error" not in reply:
        server.handle_request()

    if "error" in reply:
        sys.exit(f"Sign-in failed: {reply['error']}")
    if reply.get("state") != state:
        sys.exit("Sign-in failed: the reply didn't match this request")

    body = urllib.parse.urlencode({
        "client_id": client_id,
        "client_secret": client_secret,
        "code": reply["code"],
        "redirect_uri": redirect_uri,
        "grant_type": "authorization_code",
    }).encode()
    with urllib.request.urlopen(TOKEN_URL, body, timeout=10) as response:
        tokens = json.load(response)

    if "refresh_token" not in tokens:
        sys.exit("Sign-in failed: Google didn't send a refresh token")

    token_path = os.path.join(config_dir, "google-token")
    # Only readable by you.
    fd = os.open(token_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as file:
        file.write(tokens["refresh_token"] + "\n")
    print(f"Saved the refresh token to {token_path}")


if __name__ == "__main__":
    main()
