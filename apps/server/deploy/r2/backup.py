"""Run the two R2 backup services and restore into a new directory."""
import argparse
from contextlib import closing
import fcntl
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))  # systemd runs isolated Python (-I).
import assets
import configure
import restore

DATA = Path("/var/lib/r6-sync")
STATE = Path("/var/lib/r6-litestream")
SOCKET = Path("/run/r6-litestream/control.sock")


def client():
    # Older Ubuntu SDKs use Content-MD5. Avoid optional streaming checksums on newer SDKs.
    os.environ["AWS_REQUEST_CHECKSUM_CALCULATION"] = "when_required"
    import boto3
    from botocore.config import Config
    return boto3.client("s3", endpoint_url=os.environ["R2_ENDPOINT"], region_name="auto",
                        config=Config(signature_version="s3v4", s3={"addressing_style": "path"},
                                      connect_timeout=10, read_timeout=120))


def sync(path):
    cmd = [restore.LITESTREAM, "sync", "-wait", "-json", "-timeout", "120", "-socket", SOCKET, path]
    # A newly created workspace may still be in the watcher's debounce window.
    for attempt in range(5):
        try:
            result = subprocess.run(cmd, capture_output=True, check=True, timeout=130)
            break
        except subprocess.CalledProcessError as error:
            if attempt == 4 or b"database not found" not in (error.stderr or b""):
                raise ValueError(f"Litestream 동기화 실패 · {path}") from None
            time.sleep(0.5)
    report = json.loads(result.stdout)
    txid = report["txid"]
    if (report["db_path"] != str(path) or type(txid) is not int or txid <= 0
            or report["replica_txid"] != txid):
        raise ValueError(f"R2 동기화 미확인 · {path}")
    return txid


def check_originals(path, transfers):
    # All references captured by this TXID must have a source for the next upload.
    folder = path.parent / "assets"
    if folder.is_symlink():
        raise ValueError("첨부 폴더가 링크입니다.")
    with closing(restore.live_db(path)) as db:
        restore.data.collect_transfers(transfers, db, path.parent.name, removed=True)
        restore.data.check_private_originals(db, path.parent)
        for name, size in db.execute("SELECT hash,size FROM assets"):
            if not assets.HASH.fullmatch(name):
                raise ValueError("첨부 해시 형식 오류")
            info = (folder / name).lstat()
            if not stat.S_ISREG(info.st_mode) or info.st_size != size:
                raise ValueError(f"첨부 원본 오류 · {path.parent.name}")


def checkpoint(v2, channel):
    index = restore.backup_index(v2, channel)
    positions = {"catalog": sync(v2 / "catalog.sqlite")}
    # The catalog can grow during backup. Never publish an incomplete list of DBs.
    with closing(restore.live_db(v2 / "catalog.sqlite")) as db:
        if index["workspaces"].keys() != {space for space, _ in restore.workspaces(db)}:
            raise ValueError("백업 중 새 공간이 등록됐습니다. 다음 주기에 재시도합니다.")
    # Receipts are append-only. Count only arrivals guaranteed before sync,
    # but require a match for every departure visible after it, even during a move.
    with restore.data.transfer_check() as transfers:
        for space, last in index["workspaces"].items():
            path = v2 / space / "workspace.sqlite"
            if last or path.exists():
                with closing(restore.live_db(path)) as db:
                    restore.data.collect_transfers(transfers, db, space, removed=False)
                positions[space] = sync(path)
                check_originals(path, transfers)
    index["txids"] = positions
    return index


def publish(s3, bucket, prefix, index):
    # Within one VM prefix, workspaces and events are append-only.
    try:
        previous, positions, previous_comments = restore.read_index(s3, bucket, prefix, index["channel"])
    except s3.exceptions.NoSuchKey:
        pass
    else:
        restore.check_txids(previous, positions)
        comments = index.get("comments", {})
        if (any(index["workspaces"].get(space, -1) < seq for space, seq in previous.items())
                or any(comments.get(space, 0) < seq for space, seq in previous_comments.items())
                or any(index["txids"].get(key, 0) < txid for key, txid in positions.items())):
            raise ValueError("기존 백업보다 작업 이력 또는 복제 시점이 뒤로 갔습니다.")
        if previous == index["workspaces"] and positions == index["txids"] and comments == previous_comments:
            return
    restore.save_index(s3, bucket, prefix, index)


def backup(s3, bucket, prefix, channel):
    v2 = DATA / "v2"
    try:
        index = checkpoint(v2, channel)
    finally:
        # Keep copying immutable files even when Litestream is unavailable.
        uploaded = assets.backup(s3, bucket, prefix, v2)
        print(f"새 첨부 {uploaded}개 업로드", flush=True)
    publish(s3, bucket, prefix, index)
    print(f"SQLite {len(index['txids'])}개 동기화 확인 · {bucket}/{prefix}", flush=True)


def run(args):
    channel = args.channel if args.action == "restore" else (DATA / ".channel").read_text()
    configure.validate(os.environ, channel)
    bucket, prefix = os.environ["R2_BACKUP_BUCKET"], os.environ["R6_BACKUP_PREFIX"]
    if args.action == "replicate":
        binary = restore.LITESTREAM
        os.execv(binary, [binary, "replicate", "-config", str(HERE / "litestream.yml")])
    if args.action == "restore":
        target = args.target.resolve()
        if target.is_relative_to(DATA) or target.is_relative_to(STATE) or args.target.is_symlink():
            raise ValueError("서비스 경로 밖의 새 복원 폴더가 필요합니다.")
        return restore.restore(client(), bucket, prefix, target, channel, checkpoint=args.checkpoint)

    # The offline archive holds this same directory lock before stopping Litestream.
    lock = os.open(STATE, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if args.action == "check":
            deadline = time.monotonic() + 45
            while not SOCKET.is_socket():
                if time.monotonic() >= deadline:
                    raise TimeoutError("Litestream 소켓 대기 시간 초과")
                time.sleep(0.5)
        s3 = client()
        backup(s3, bucket, prefix, channel)
        if args.action == "check":
            with tempfile.TemporaryDirectory(dir="/var/tmp") as scratch:
                return restore.restore(s3, bucket, prefix, Path(scratch) / "verify", channel,
                                       checkpoint=True)
    finally:
        os.close(lock)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    for command in ("replicate", "backup", "check"):
        actions.add_parser(command)
    recover = actions.add_parser("restore")
    recover.add_argument("channel", choices=("beta", "prod"))
    recover.add_argument("target", type=Path)
    recover.add_argument("--checkpoint", action="store_true")
    args = parser.parse_args()
    try:
        restored = run(args)
    except Exception as error:
        # Do not dump SDK requests, signed headers or user data in the journal.
        reason = str(error) if isinstance(error, (ValueError, OSError)) else type(error).__name__
        raise SystemExit(f"R2 {args.action} 실패 · {reason}") from None
    if restored:
        print(f"복원 검증 완료 · SQLite {restored[0]}개 · 첨부 {restored[1]}개")


if __name__ == "__main__":
    main()
