"""Record the minimum event history and restore a private tree from R2."""
from contextlib import closing
import json
import os
from pathlib import Path
import runpy
import sqlite3
import subprocess
import tempfile
from types import SimpleNamespace

import assets

LITESTREAM = "/usr/local/bin/r6-litestream"
INDEX_LIMIT = 64 << 20
HERE = Path(__file__).resolve().parent
TOOL = Path("/usr/local/sbin/r6-data") if HERE == Path("/opt/r6/r2") else HERE.parent / "r6-data"
data = SimpleNamespace(**runpy.run_path(str(TOOL)))
require = data.require


def workspaces(db):
    for space, legacy in db.execute("""SELECT w.id,b.legacy_id FROM workspaces w
            LEFT JOIN legacy_bindings b ON w.id=b.workspace_id"""):
        require(isinstance(space, str) and data.ID.fullmatch(space), "공간 ID 오류")
        yield space, legacy is not None


def live_db(path):
    require(path.is_file() and not path.is_symlink(), "SQLite 파일이 없습니다.")
    return sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)


def backup_index(v2_path, channel):
    # Registration precedes the first operation. Only a recorded zero allows an absent replica.
    v2 = v2_path.absolute()
    require(channel in data.CHANNELS and not v2.is_symlink(), "서버 경로 또는 채널 오류")
    minimum = {}
    comments = {}
    with closing(live_db(v2 / "catalog.sqlite")) as catalog:
        for space, imported in workspaces(catalog):
            path = v2 / space / "workspace.sqlite"
            require(not path.parent.is_symlink() and not path.is_symlink(), "공간 경로 오류")
            try:
                path.stat()
            except FileNotFoundError:
                last = 0
            else:
                with closing(live_db(path)) as db:
                    db.execute("BEGIN")
                    last, = db.execute("SELECT coalesce(max(seq),0) FROM events").fetchone()
                    if seq := data.comment_sequence(db):
                        require(seq > 0 and last > 0, "댓글 이력 오류")
                        comments[space] = seq
            require(last >= 0 and (last or not imported), "이관한 공간에 작업이 없습니다.")
            minimum[space] = last
    index = {"channel": channel, "workspaces": minimum}
    if comments:
        index["comments"] = comments
    return index


def save_index(s3, bucket, prefix, index):
    body = json.dumps(index, separators=(",", ":")).encode()
    require(len(body) <= INDEX_LIMIT, "백업 목록 크기 초과")
    s3.put_object(Bucket=bucket, Key=f"{prefix}/inventory.json", Body=body)


def read_index(s3, bucket, prefix, channel):
    response = s3.get_object(Bucket=bucket, Key=f"{prefix}/inventory.json")
    with closing(response["Body"]) as stream:
        body = stream.read(INDEX_LIMIT + 1)
    require(len(body) <= INDEX_LIMIT, "백업 목록 크기 초과")
    index = json.loads(body)
    require(isinstance(index, dict) and index.get("channel") == channel, "백업 채널 불일치")
    minimum = index.get("workspaces")
    require(isinstance(minimum, dict), "백업 목록 오류")
    for space, last in minimum.items():
        require(data.ID.fullmatch(space) and type(last) is int and last >= 0, "백업 작업 기록 오류")
    comments = index.get("comments", {})
    require(isinstance(comments, dict), "백업 댓글 목록 오류")
    for space, last in comments.items():
        require(minimum.get(space, 0) > 0 and type(last) is int and last > 0, "백업 댓글 기록 오류")
    return minimum, index.get("txids"), comments


def check_txids(minimum, txids):
    require(isinstance(txids, dict) and "catalog" in txids, "카탈로그 복원 시점 누락")
    for key, txid in txids.items():
        require(key == "catalog" or key in minimum, "알 수 없는 공간의 복원 시점")
        require(type(txid) is int and 0 < txid < 1 << 64, "복원 시점 오류")
    for space, last in minimum.items():
        require(last == 0 or space in txids, "게시된 공간의 복원 시점 누락")


def restore_db(bucket, prefix, root, relative, *, optional=False, txid=None):
    output = root / relative
    output.parent.mkdir(mode=0o700, exist_ok=True)
    replica = {"type": "s3", "region": "auto", "force-path-style": True,
               "endpoint": os.environ["R2_ENDPOINT"], "bucket": bucket, "path": f"{prefix}/{relative}"}
    config = {"dbs": [{"path": str(output), "replica": replica}]}
    args = [LITESTREAM, "restore", "-config", "-", "-no-expand-env"]
    if txid is not None:
        args.extend(["-txid", f"{txid:016x}", "-json"])
    elif optional:
        args.append("-if-replica-exists")
    result = subprocess.run([*args, output], input=json.dumps(config), text=True, check=True,
                            stdout=subprocess.PIPE if txid is not None else None, timeout=1200)
    if txid is not None:
        restored = json.loads(result.stdout)
        require(isinstance(restored, dict) and restored.get("txid") == f"{txid:016x}", f"복원 시점 불일치 · {relative}")
    require(optional or output.is_file(), f"복제본 누락 · {relative}")
    return output.is_file()


def restore_workspaces(catalog, minimum, txids, bucket, prefix, root):
    count = 0
    for space, imported in workspaces(catalog):
        optional = minimum.get(space) == 0 and not imported
        if txids and space not in txids:
            require(optional, "공간 복원 시점 누락")
            continue
        if restore_db(bucket, prefix, root, f"v2/{space}/workspace.sqlite",
                      optional=optional and not txids, txid=txids.get(space)):
            count += 1
    return count


def restore(s3, bucket, prefix, target, channel, *, checkpoint=False):
    target = target.absolute()
    require(not os.path.lexists(target), "새 복원 경로를 지정하세요.")
    require(channel in data.CHANNELS, "서버 채널 오류")
    minimum, txids, comments = read_index(s3, bucket, prefix, channel)
    if checkpoint:
        check_txids(minimum, txids)
    else:
        txids = {}
    with tempfile.TemporaryDirectory(dir=target.parent) as scratch:
        copy = Path(scratch) / "restore"
        copy.mkdir(mode=0o700)
        v2 = copy / "v2"
        restore_db(bucket, prefix, copy, "v2/catalog.sqlite", txid=txids.get("catalog"))
        with closing(data.database(v2 / "catalog.sqlite", write=True)) as catalog, catalog:
            version, = catalog.execute("PRAGMA user_version").fetchone()
            require(version in (1, 2), "카탈로그 버전 오류")
            if version == 2:
                catalog.execute("SELECT workspace_id, display_name, deleted, revision FROM workspace_metadata LIMIT 0")
            databases = 1 + restore_workspaces(catalog, minimum, txids, bucket, prefix, copy)
            originals = assets.restore(s3, bucket, prefix, v2)
            for space, imported in workspaces(catalog):
                last = minimum.pop(space, 1)
                _, count, _ = data.check_space(v2 / space, published=imported or last > 0,
                                               minimum_comments=comments.get(space, 0))
                require(count >= last, f"복제본 작업 누락 · {space}")
            require(not minimum, "카탈로그에 등록된 공간 누락")
            catalog.execute("DELETE FROM sessions")
            require(catalog.execute("SELECT 1 FROM sessions LIMIT 1").fetchone() is None, "세션 폐기 실패")
        (copy / ".channel").write_text(channel)
        (copy / ".writer.lock").touch(mode=0o600, exist_ok=False)
        require(not os.path.lexists(target), "복원 대상이 이미 존재합니다.")
        copy.rename(target)
    return databases, originals
