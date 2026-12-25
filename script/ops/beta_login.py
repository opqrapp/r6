"""An interactive, short-lived test session for the beta transfer exercise."""
import base64
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import secrets
import time
from urllib.parse import parse_qs, urlencode, urlsplit
import webbrowser

from release import expect


class Callback(BaseHTTPRequestHandler):
    timeout = 3

    def log_message(self, *_):
        # The request line contains the authorization code.
        pass

    def do_GET(self):
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        if url.path != "/callback" or query.get("state") != [self.server.state]:
            self.send_error(400)
            return
        codes = query.get("code", [])
        self.server.code = codes[0] if len(codes) == 1 and "error" not in query else ""
        self.send_response(200)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.end_headers()
        self.wfile.write("탭을 닫고 터미널에서 검사 결과를 확인하세요.".encode())


@contextmanager
def exercise_session(http):
    if str(http.base_url).rstrip("/") != "https://r6-beta.exe.xyz":
        raise SystemExit("베타 서버 주소를 확인하세요.")
    http.headers.pop("Authorization", None)
    verifier = secrets.token_urlsafe(32)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    with HTTPServer(("127.0.0.1", 0), Callback) as callback:
        callback.state = secrets.token_urlsafe(32)
        callback.code = None
        redirect = f"http://127.0.0.1:{callback.server_port}/callback"
        start = {"redirectURI": redirect, "codeChallenge": challenge}
        attempt = expect(http.post("/v1/auth/google/start", json=start), 200).json()
        params = dict(client_id=attempt["clientID"], redirect_uri=redirect, response_type="code",
                      nonce=attempt["nonce"], scope="openid email", state=callback.state,
                      code_challenge=challenge, code_challenge_method="S256", prompt="select_account")
        print("시험 계정으로 로그인하세요. 개인 조직에 약 192 MiB의 시험 자료를 등록합니다.", flush=True)
        if not webbrowser.open("https://accounts.google.com/o/oauth2/v2/auth?" + urlencode(params)):
            raise SystemExit("시스템 브라우저를 열 수 없습니다.")
        deadline = time.monotonic() + 270
        while callback.code is None:
            callback.timeout = deadline - time.monotonic()
            if callback.timeout <= 0:
                raise SystemExit("로그인 대기 시간이 지났습니다.")
            callback.handle_request()
        if not callback.code:
            raise SystemExit("로그인을 취소했거나 Google 인증에 실패했습니다.")
    finish = {"attemptID": attempt["attemptID"], "code": callback.code, "verifier": verifier}
    login = expect(http.post("/v1/auth/google/finish", json=finish), 200).json()
    http.headers["Authorization"] = "Bearer " + login["sessionToken"]
    try:
        yield
    finally:
        try:
            expect(http.delete("/v1/session"), 204)
        finally:
            http.headers.pop("Authorization", None)
