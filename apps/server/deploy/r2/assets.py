"""Incremental backup and verified restore of immutable r6 attachments."""
from base64 import b64encode
from contextlib import closing, contextmanager
import hashlib
import os
import re
import stat
from tempfile import NamedTemporaryFile

SPACE = re.compile(r"[0-9A-F]{8}-(?:[0-9A-F]{4}-){3}[0-9A-F]{12}")
HASH = re.compile(r"[a-f0-9]{64}")
MAX_ASSET = 128 << 20
TREES = ("assets", "private-assets")
PUT_EVENT = "before-call.s3.PutObject"


def _check_size(size):
    if not 0 <= size <= MAX_ASSET:
        raise ValueError("첨부 크기 제한 초과")


def _verify(source, name, size, consume):
    sha256 = hashlib.sha256()
    remaining = size
    while chunk := source.read(1 << 20):
        remaining -= len(chunk)
        if remaining < 0:
            raise ValueError("첨부 크기 초과")
        sha256.update(chunk)
        consume(chunk)
    if remaining or sha256.hexdigest() != name:
        raise ValueError("첨부 크기 또는 SHA-256 불일치")


def _objects(s3, bucket, root, tree):
    previous = ""
    pages = s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=root)
    for page in pages:
        for item in page.get("Contents", ()):
            key, size = item["Key"], item["Size"]
            parts = key.removeprefix(root).split("/")
            depth = 3 if tree == "private-assets" else 2
            if (not key.startswith(root) or len(parts) != depth or not SPACE.fullmatch(parts[0])
                    or not all(HASH.fullmatch(part) for part in parts[1:])):
                raise ValueError("R2 첨부 경로 오류")
            if key <= previous:
                raise ValueError("R2 첨부 목록 순서 오류")
            previous = key
            _check_size(size)
            yield key, size


@contextmanager
def _directory(path, parent=None):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
    try:
        yield fd
    finally:
        os.close(fd)


def _local(v2, root, tree):
    with _directory(v2) as data:
        with os.scandir(data) as entries:
            spaces = sorted(e.name for e in entries if SPACE.fullmatch(e.name)
                            and e.is_dir(follow_symlinks=False))
        for space in spaces:
            with _directory(space, data) as folder:
                prefix = root + space + "/"
                if tree == "assets":
                    yield from _files(folder, tree, prefix)
                    continue
                if not _is_directory(folder, tree):
                    continue
                with _directory(tree, folder) as scopes:
                    for scope in sorted(filter(HASH.fullmatch, os.listdir(scopes))):
                        yield from _files(scopes, scope, prefix + scope + "/")


def _is_directory(parent, name):
    try:
        return stat.S_ISDIR(os.stat(name, dir_fd=parent, follow_symlinks=False).st_mode)
    except FileNotFoundError:
        return False


def _files(folder, directory, prefix):
    if not _is_directory(folder, directory):
        return
    with _directory(directory, folder) as files:
        for name in sorted(filter(HASH.fullmatch, os.listdir(files))):
            info = os.stat(name, dir_fd=files, follow_symlinks=False)
            if stat.S_ISREG(info.st_mode):
                _check_size(info.st_size)
                yield prefix + name, info.st_size, files, name


def _create_only(params, **kwargs):
    # Older distro boto3 packages lack the IfNoneMatch keyword for PutObject.
    params["headers"]["If-None-Match"] = "*"


def _upload(s3, bucket, key, size, files, name):
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=files)
    with os.fdopen(fd, "rb") as source:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise ValueError("첨부 파일 유형 오류")
        md5 = hashlib.md5(usedforsecurity=False)
        _verify(source, name, size, md5.update)
        source.seek(0)
        s3.put_object(Bucket=bucket, Key=key, Body=source, ContentLength=size,
                      ContentMD5=b64encode(md5.digest()).decode("ascii"))


def _backup_tree(s3, bucket, prefix, v2_path, tree):
    root = f"{prefix}/{tree}/"
    objects = _objects(s3, bucket, root, tree)
    current = None
    uploaded = 0
    for key, size, files, name in _local(v2_path, root, tree):
        while current is None or current[0] < key:
            current = next(objects, None)
            if current is None:
                break
        if current and current[0] == key:
            if current[1] != size:
                raise ValueError("기존 R2 첨부 크기 불일치")
            continue
        _upload(s3, bucket, key, size, files, name)
        uploaded += 1
    return uploaded


def backup(s3, bucket, prefix, v2_path):
    """Merge each sorted tree with its own R2 listing, reading only new files."""
    s3.meta.events.register(PUT_EVENT, _create_only)
    try:
        return sum(_backup_tree(s3, bucket, prefix, v2_path, tree) for tree in TREES)
    finally:
        s3.meta.events.unregister(PUT_EVENT, _create_only)


def _download(s3, bucket, key, size, target):
    response = s3.get_object(Bucket=bucket, Key=key)
    with closing(response["Body"]) as body:
        if response["ContentLength"] != size:
            raise ValueError("R2 첨부 크기 불일치")
        with NamedTemporaryFile(dir=target.parent) as output:
            _verify(body, target.name, size, output.write)
            output.flush()
            os.link(output.name, target)


def restore(s3, bucket, prefix, v2_path):
    """Use a private staging tree, allowing restored SQLite files but no existing assets."""
    if v2_path.is_symlink():
        raise ValueError("복원 경로가 링크입니다.")
    v2_path.mkdir(mode=0o700, exist_ok=True)
    restored = 0
    for tree in TREES:
        root = f"{prefix}/{tree}/"
        previous = previous_scope = None
        for key, size in _objects(s3, bucket, root, tree):
            space, *parts = key.removeprefix(root).split("/")
            folder = v2_path / space
            if space != previous:
                if folder.is_symlink():
                    raise ValueError("워크스페이스 경로가 링크입니다.")
                folder.mkdir(mode=0o700, exist_ok=True)
                (folder / tree).mkdir(mode=0o700)
                previous, previous_scope = space, None
            if tree == "private-assets" and parts[0] != previous_scope:
                (folder / tree / parts[0]).mkdir(mode=0o700)
                previous_scope = parts[0]
            _download(s3, bucket, key, size, (folder / tree).joinpath(*parts))
            restored += 1
    return restored
