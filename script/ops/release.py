"""Build a fresh Linux server for each deployment and verify the release bundle."""
from contextlib import closing, contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "apps/server"
RECEIPT = ROOT / ".build/release/verified-beta"
BACKUPS = Path.home() / "Library/Application Support/r6-backups"
FILES = (
    "r6-server", "r6-backup", "r6-data", "r6-sync.service", "r6-sync.socket", "install.sh",
    "r2/assets.py", "r2/backup.py", "r2/configure.py", "r2/restore.py", "r2/setup.sh",
    "r2/install-litestream.sh", "r2/litestream.yml", "r2/r6-litestream.service", "r2/r6-r2@.service", "r2/r6-r2.timer",
)
PADDING = ["-pkeyopt", "rsa_padding_mode:oaep", "-pkeyopt", "rsa_oaep_md:sha256"]


def record_handoff(digest):
    RECEIPT.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=RECEIPT.parent, delete=False) as receipt:
        receipt.write(f"handoff-v1 {digest}\n")
    Path(receipt.name).replace(RECEIPT)


def release(channel, *, ci=False):
    if not ci and channel == "beta":
        RECEIPT.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        binary = Path(scratch).resolve() / FILES[0]
        print(f"{channel} · 동기화 서버 빌드 (linux/amd64, CGO_ENABLED=0)", flush=True)
        subprocess.run(["go", "build", "-trimpath", "-ldflags=-s -w", "-o", binary, "."],
                       check=True, cwd=SOURCE, env=dict(os.environ, CGO_ENABLED="0", GOOS="linux", GOARCH="amd64"))
        if ci:
            print(f"{channel} · 배포 실행 파일의 소켓 인계 검사", flush=True)
            subprocess.run([sys.executable, "-I", SOURCE / "deploy/test-handoff.py", binary],
                           check=True, timeout=120)
        bundle = {name: (binary if name == FILES[0] else SOURCE / "deploy" / name).read_bytes()
                  for name in FILES}
    digest = hashlib.sha256(b"".join(hashlib.sha256(data).digest() for data in bundle.values())).hexdigest()
    # CI verifies the source against a successful beta run before starting this job.
    if not ci and channel == "prod":
        if not RECEIPT.is_file() or RECEIPT.read_text().strip() != f"handoff-v1 {digest}":
            raise SystemExit("현재 배포 파일의 베타 검증 기록이 없습니다. beta부터 배포하세요.")
    return bundle, digest


@contextmanager
def staged(vm, bundle, token, *, feedback=None):
    if vm.run(["uname", "-m"], check=True).stdout.strip() != "x86_64":
        raise SystemExit("이 배포 파일은 Linux x86_64 VM용입니다.")
    stage = vm.run("mktemp -d /tmp/r6.XXXXXXXXXX", check=True).stdout.strip()
    if not re.fullmatch(r"/tmp/r6\.[A-Za-z0-9]{10}", stage):
        raise SystemExit("VM 임시 폴더를 확인할 수 없습니다.")
    try:
        vm.run(["mkdir", "r2"], cwd=stage, check=True)
        for name, data in bundle.items():
            vm.write_file(f"{stage}/{name}", data, mode=0o600)
        checks = "".join(f"{hashlib.sha256(data).hexdigest()}  {name}\n" for name, data in bundle.items())
        vm.write_file(f"{stage}/checks", checks)
        vm.run("sha256sum -c checks", cwd=stage, check=True)
        # SDK uploads embed base64 in the remote command. Only send ciphertext that way.
        key = vm.run("umask 077 && openssl genrsa -out key 3072 && openssl pkey -in key -pubout",
                     cwd=stage, check=True).stdout_bytes
        with tempfile.NamedTemporaryFile() as public:
            public.write(key)
            public.flush()
            encrypted = subprocess.run(["openssl", "pkeyutl", "-encrypt", "-pubin", "-inkey",
                                        public.name, *PADDING], input=(token + "\n").encode(),
                                       stdout=subprocess.PIPE, check=True).stdout
        vm.write_file(f"{stage}/sealed", encrypted, mode=0o600)
        vm.run("umask 077 && openssl pkeyutl -decrypt -inkey key -in sealed -out token "
               + " ".join(PADDING), cwd=stage, check=True)
        if feedback is not None:
            from feedback import stage_feedback
            stage_feedback(vm, stage, feedback)
        yield stage
    finally:
        vm.run(["rm", "-r", "--", stage], check=True)


def backup(vm, channel):
    path = vm.run("sudo -n /usr/local/sbin/r6-backup", check=True, timeout=600).stdout.strip()
    if not re.fullmatch(r"/var/backups/r6-sync/r6-sync-[0-9]{8}T[0-9]{6}Z-[a-zA-Z0-9]{8}\.tar\.gz", path):
        raise SystemExit("VM 백업 경로를 확인할 수 없습니다.")
    folder = BACKUPS / channel
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    target = folder / Path(path).name
    digest = vm.run(["sudo", "-n", "sha256sum", path], check=True).stdout.split()[0]
    with tempfile.TemporaryDirectory(dir=folder) as scratch:
        local = Path(scratch) / "download"
        with local.open("xb") as stream:
            vm.run(["sudo", "-n", "cat", path], check=True, capture=False,
                   on_stdout_bytes=stream.write, timeout=1200)
        with local.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                raise SystemExit("원격 백업과 받은 파일의 내용이 다릅니다.")
        os.link(local, target)
    vm.run(["sudo", "-n", "unlink", path], check=True)
    return target


def expect(response, code):
    if response.status_code != code:
        raise SystemExit(f"동기화 검사 실패 (예상 {code}, 응답 {response.status_code})")
    return response


def verify(http, proxy, token):
    probe = "/internal/status"
    expect(http.head(probe), 401)
    if proxy:
        http.headers["X-Exedev-Authorization"] = "Bearer " + proxy
        expect(http.head(probe), 401)
    http.headers["Authorization"] = "Bearer " + token
    expect(http.head(probe), 204)
    expect(http.get("/v1/me"), 401)
    print("관리용 상태 검사와 사용자 권한 분리 확인")


def test_beta(http, vm):
    if vm.name != "r6-beta":
        raise SystemExit("beta VM에서만 검사할 수 있습니다.")
    me = expect(http.get("/v1/me"), 200).json()
    registration = {"name": "r6 동기화 검사", "organizationID": me["personalOrganizationID"],
                    "requestID": str(uuid.uuid4()).upper()}
    result = expect(http.post("/v1/workspaces", json=registration), 200).json()
    workspace = result["id"]
    if workspace != str(uuid.UUID(workspace)).upper():
        raise SystemExit("워크스페이스 ID를 확인하세요.")
    root = f"/v1/workspaces/{workspace}"
    chunk = bytes(1024 * 1024)
    digest = hashlib.sha256()
    for _ in range(128):
        digest.update(chunk)
    asset = f"{root}/assets/{digest.hexdigest()}"
    expect(http.put(asset, content=(chunk for _ in range(128)), timeout=300), 204)
    with http.stream("GET", asset, timeout=300) as response:
        expect(response, 200)
        received = hashlib.sha256()
        for data in response.iter_bytes():
            received.update(data)
        if digest.digest() != received.digest():
            raise SystemExit("첨부 파일 해시가 다릅니다.")
    file = {"id": str(uuid.uuid4()).upper(), "kind": "file", "name": "r6 동기화 검사",
            "asset": digest.hexdigest(), "rows": [], "removed": []}
    metadata = {"hash": digest.hexdigest(), "format": "application/octet-stream", "size": 128 * len(chunk)}
    seed = {"workspace": workspace, "operation": str(uuid.uuid4()).upper(),
            "seed": True, "changes": [file], "assets": [metadata]}
    path = f"{root}/changes"
    raw = json.dumps(seed).encode().ljust(64 * 1024 * 1024)
    for _ in range(2):
        response = http.post(path, content=raw, headers={"Content-Type": "application/json"}, timeout=300)
        if expect(response, 200).json()["seq"] != 1:
            raise SystemExit("재전송 순번이 다릅니다.")
    events = expect(http.get(path + "?after=0&wait=0"), 200).json()["events"]
    if len(events) != 1 or events[0]["payload"].encode() != raw:
        raise SystemExit("수신 기록이 다릅니다.")
    start = time.monotonic()
    page = expect(http.get(path + "?after=1&wait=20"), 200).json()
    if page["events"] or time.monotonic() - start < 19:
        raise SystemExit("20초 대기 조회 결과가 다릅니다.")
    archive = backup(vm, "beta")
    with tempfile.TemporaryDirectory() as scratch:
        restored = Path(scratch).resolve() / "restored"
        subprocess.run([sys.executable, "-I", SOURCE / "deploy/r6-data",
                        "beta", restored, "restore", archive], check=True)
        v2 = restored / "v2"
        with closing(sqlite3.connect((v2 / "catalog.sqlite").as_uri() + "?mode=ro", uri=True)) as db:
            if db.execute("SELECT 1 FROM sessions LIMIT 1").fetchone():
                raise SystemExit("백업에서 세션이 복원됐습니다.")
            target = db.execute("SELECT organization_id FROM workspaces WHERE id=?", (workspace,)).fetchone()
            if target != (registration["organizationID"],):
                raise SystemExit("백업의 조직이 다릅니다.")
        path_db = v2 / workspace / "workspace.sqlite"
        with closing(sqlite3.connect(path_db.as_uri() + "?mode=ro", uri=True)) as db:
            if db.execute("SELECT operation FROM events WHERE seq=1").fetchone() != (seed["operation"],):
                raise SystemExit("백업 데이터베이스의 작업을 복구하지 못했습니다.")
        with (v2 / workspace / "assets" / digest.hexdigest()).open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").digest() != digest.digest():
                raise SystemExit("백업 첨부를 복구하지 못했습니다.")
    expect(http.head(path), 204)
    print(f"128 MiB 첨부, 64 MiB 변경 재전송, 20초 대기, 백업 복원 통과 · {archive}")
