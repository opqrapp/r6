"""Stream a UTF-8 text file into an exclusive, local paged document."""
import argparse
import os
import re
import sqlite3
from contextlib import closing
from pathlib import Path

BLOCK = 256
MAX_BYTES = 4 * 1024 * 1024
CONTROL = re.compile(r"[\x00-\x08\x0a-\x1f\x7f-\x9f\u2028\u2029]")


def chunks(stream):
    while True:
        lines = []
        size = 0
        for _ in range(BLOCK):
            raw = stream.readline(MAX_BYTES + 3)
            if not raw:
                break
            if raw.endswith(b"\n"):
                raw = raw[:-1].removesuffix(b"\r")
            size += len(raw) + bool(lines)
            if size > MAX_BYTES:
                raise ValueError("256행의 합이 4 MiB를 넘습니다.")
            line = raw.decode("utf-8")
            if CONTROL.search(line):
                raise ValueError("지원하지 않는 제어 문자가 있습니다.")
            lines.append(line)
        if not lines:
            return
        yield lines


def write(stream, db):
    db.execute("CREATE TABLE pages(id INTEGER PRIMARY KEY,prefix TEXT NOT NULL,body TEXT NOT NULL)")
    db.execute("CREATE TABLE manifest(total INTEGER NOT NULL)")
    total = 0
    for page, lines in enumerate(chunks(stream)):
        prefix = os.path.commonprefix(lines)
        suffixes = "\n".join(line[len(prefix):] for line in lines)
        db.execute("INSERT INTO pages VALUES(?,?,?)", (page, prefix, suffixes))
        total += len(lines)
        if not total % (BLOCK * 4096):
            db.commit()
    if not total:
        raise ValueError("빈 파일입니다.")
    db.execute("INSERT INTO manifest VALUES(?)", (total,))
    db.commit()
    return total


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    with args.source.open("rb") as stream:
        os.close(os.open(args.output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600))
        try:
            with closing(sqlite3.connect(args.output)) as db:
                print(write(stream, db))
        except BaseException:
            args.output.unlink(missing_ok=True)
            raise
