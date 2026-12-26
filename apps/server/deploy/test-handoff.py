"""Exercise socket activation on macOS and Linux without a VM, systemd or user data."""
from contextlib import closing, contextmanager
import hashlib
from http.client import HTTPConnection, HTTPResponse
import json
import os
from pathlib import Path
import secrets
import select
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time

TOKEN = secrets.token_hex(32)
PROBE = secrets.token_hex(32)
STATUS = "/internal/status"
SPACE = "00000000-0000-4000-8000-000000000001"
CHANGES = f"/v1/workspaces/{SPACE}/changes"
ASSET = f"/v1/workspaces/{SPACE}/assets/{hashlib.sha256(b'abc').hexdigest()}"
SEED = json.dumps(dict(workspace=SPACE, operation=SPACE, seed=True, changes=[], assets=[]))
EDIT = json.dumps(dict(workspace=SPACE, operation=SPACE[:-1] + "2", seed=False, assets=[],
                       changes=[dict(id=SPACE[:-1] + "3", kind="folder", name="test", rows=[], removed=[])]))
EMPTY = {"events": [], "hasMore": False}


def prepare(data):
    # Seed one test session on disk. The release binary has no test login switch.
    oauth = {"client_id": "123-test.apps.googleusercontent.com", "client_secret": "test-only"}
    (data / "oauth.json").write_text(json.dumps({"installed": oauth}))
    (data / "v2").mkdir()
    schema = Path(__file__).resolve().parents[1] / "internal/catalog/schema.sql"
    user, org, request = [SPACE[:-1] + str(i) for i in (4, 5, 6)]
    db = sqlite3.connect(data / "v2/catalog.sqlite")
    try:
        with db:
            db.executescript("PRAGMA foreign_keys=ON; " + schema.read_text())
            db.execute("INSERT INTO users VALUES(?, 'test', 'test@example.invalid')", (user,))
            db.execute("INSERT INTO organizations VALUES(?, 'test', ?)", (org, user))
            db.execute("INSERT INTO memberships VALUES(?, ?, 'admin')", (user, org))
            db.execute("INSERT INTO workspaces VALUES(?, ?, 'test', ?, ?)", (SPACE, org, user, request))
            db.execute("INSERT INTO sessions VALUES(?, ?, ?, NULL)",
                       (hashlib.sha256(TOKEN.encode()).digest(), user, int(time.time()) + 3600))
    finally:
        db.close()


# Use a separate interpreter so LISTEN_PID survives exec and fd 3 need not be free in the parent.
ACTIVATE = """
import os, sys
fd = int(sys.argv[1])
if fd != 3:
    os.dup2(fd, 3)
    os.close(fd)
os.environ.setdefault("LISTEN_PID", str(os.getpid()))
os.execvp(sys.argv[2], sys.argv[2:])
"""


@contextmanager
def server(binary, listener, data, *, address=None, **override):
    fd = listener.fileno()
    rejected = bool(override) or address is not None
    address = address or f"127.0.0.1:{listener.getsockname()[1]}"
    command = [binary, "-systemd-socket", "-addr", address, "-data", str(data), "-google-oauth", str(data / "oauth.json")]
    if sys.platform == "linux":
        command = ["flock", "--no-fork", "--nonblock", str(data / ".writer.lock"), *command]
    env = {"PATH": os.environ["PATH"], "R6_PROBE_TOKEN": PROBE, "LISTEN_FDS": "1", **override}
    process = subprocess.Popen([sys.executable, "-I", "-c", ACTIVATE, str(fd), *command],
                               env=env, pass_fds=(fd,), stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL if rejected else None)
    try:
        yield process
    finally:
        if process.poll() is None:
            process.kill()
        process.wait(timeout=5)


def check_lock(data, busy):
    if sys.platform == "linux":
        result = subprocess.run(["flock", "-n", data / ".writer.lock", "true"], timeout=3)
        assert result.returncode == int(busy), result


def request(port, method, path=CHANGES, body=None, *, token=TOKEN, **headers):
    client = HTTPConnection("127.0.0.1", port, timeout=6)
    client.request(method, path, body, {"Authorization": f"Bearer {token}", **headers})
    return client


def receive(client, status=200):
    try:
        with client.getresponse() as response:
            body = response.read()
            assert response.status == status, (response.status, body)
            assert response.will_close, "socket-activated server kept the connection alive"
            return body, response.headers
    finally:
        client.close()


def payload(client):
    return json.loads(receive(client)[0])


def event(seq, raw):
    return dict(seq=seq, payload=raw, digest=hashlib.sha256(raw.encode()).hexdigest())


def polls(port):
    return [request(port, "GET", CHANGES + "?after=1&wait=20") for _ in range(8)]


def check_waiting(port, clients):
    # Give all eight initial reads time to finish. No waiter should have a 503 or an early page.
    assert not select.select([c.sock for c in clients], [], [], 0.2)[0], "poll returned early"
    _, headers = receive(request(port, "HEAD"), 204)
    assert "X-R6-Transfer-Active" not in headers
    _, headers = receive(request(port, "HEAD", STATUS, token=PROBE), 204)
    assert headers["X-R6-Transfer-Active"] == "0", headers


def stop_during_upload(port, process):
    upload = request(port, "PUT", ASSET, b"ab", **{"Content-Length": "3"})
    deadline = time.monotonic() + 2
    while True:
        _, headers = receive(request(port, "HEAD", STATUS, token=PROBE), 204)
        if headers["X-R6-Transfer-Active"] == "1":
            break
        assert time.monotonic() < deadline, "partial upload not counted"
        time.sleep(0.01)
    process.terminate()
    # A transfer may start just after the installer's idle check. Keep serving until it finishes.
    time.sleep(0.05)
    _, headers = receive(request(port, "HEAD"), 204)
    assert "X-R6-Transfer-Active" not in headers
    _, headers = receive(request(port, "HEAD", STATUS, token=PROBE), 204)
    assert headers["X-R6-Transfer-Active"] == "1", headers
    upload.send(b"c")
    receive(upload, 204)


def stop_during_headers(port, process):
    probe = request(port, "GET", STATUS + "?wait=20", token=PROBE)
    with socket.create_connection(("127.0.0.1", port), timeout=6) as delayed:
        headers = f"HEAD {STATUS} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAuthorization: Bearer {PROBE}\r\n"
        delayed.sendall(headers.encode())
        # A later HEAD confirms the server accepted the incomplete request before SIGTERM.
        receive(request(port, "HEAD", STATUS, token=PROBE), 204)
        assert not select.select([probe.sock], [], [], 0)[0], "probe returned before shutdown"
        process.terminate()
        assert payload(probe) == EMPTY
        delayed.sendall(b"\r\n")
        with HTTPResponse(delayed, method="HEAD") as response:
            response.begin()
            assert response.status == 204 and response.will_close, response.status


def exercise(binary, listener, data):
    listener.bind(("127.0.0.1", 0))
    listener.listen(512)
    port = listener.getsockname()[1]
    prepare(data)
    for invalid in ({"LISTEN_PID": "0"}, {"LISTEN_FDS": "2"}, {"address": "127.0.0.1:0"},
                    {"R6_PROBE_TOKEN": ""}):
        with server(binary, listener, data, **invalid) as process:
            assert process.wait(timeout=3) > 0, invalid
    with socket.socket() as inactive:
        inactive.bind(("127.0.0.1", 0))
        with server(binary, inactive, data, address=f"127.0.0.1:{inactive.getsockname()[1]}") as process:
            assert process.wait(timeout=3) > 0, "accepted a non-listening FD"

    incompatible = subprocess.run([binary, "-systemd-socket", "-worktree", "-data", str(data)],
                                  env={"R6_PROBE_TOKEN": PROBE}, input=b"", capture_output=True, timeout=3)
    assert incompatible.returncode > 0 and b"cannot be combined" in incompatible.stderr
    seed = request(port, "POST", body=SEED)
    with server(binary, listener, data) as process:
        assert payload(seed) == {"seq": 1}
        for path in (data / "v2/catalog.sqlite", data / "v2" / SPACE / "workspace.sqlite"):
            with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
                assert db.execute("PRAGMA journal_mode").fetchone() == ("wal",), path
        receive(request(port, "HEAD", token=PROBE), 401)
        receive(request(port, "HEAD", STATUS), 401)
        probe = request(port, "GET", STATUS + "?wait=20", token=PROBE)
        check_lock(data, True)
        waiting = polls(port)
        check_waiting(port, waiting)
        stop_during_upload(port, process)
        assert process.wait(timeout=7) == 0
        assert payload(probe) == EMPTY
        for client in waiting:
            assert payload(client) == {**EMPTY, "supportsCRDT": True}
    check_lock(data, False)

    # These requests arrive after the first process exits and before its successor exists.
    waiting = polls(port)
    queued = request(port, "HEAD")
    with server(binary, listener, data) as process:
        receive(queued, 204)
        check_lock(data, True)
        check_waiting(port, waiting)
        assert payload(request(port, "POST", body=EDIT)) == {"seq": 2}
        for client in waiting:
            assert payload(client) == {"events": [event(2, EDIT)], "hasMore": False, "supportsCRDT": True}
        assert payload(request(port, "POST", body=SEED)) == {"seq": 1}
        assert payload(request(port, "GET")) == {
            "events": [event(1, SEED), event(2, EDIT)], "hasMore": False, "supportsCRDT": True,
        }
        assert receive(request(port, "GET", ASSET))[0] == b"abc"
        stop_during_headers(port, process)
        assert process.wait(timeout=7) == 0
    check_lock(data, False)


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Run without Python optimization to enable assertions")
    with tempfile.TemporaryDirectory() as folder, socket.socket() as listener:
        exercise(os.path.abspath(sys.argv[1]), listener, Path(folder))
    print("소켓 인계, 대기 조회 8개 재접속, 작업 재전송 및 첨부 보존 검사 통과")
