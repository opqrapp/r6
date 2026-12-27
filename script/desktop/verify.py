"""Validate desktop release inputs before exposing a signing key or publishing."""
import json
import os
from pathlib import Path
import re
import subprocess

NUMBER = r"(?:0|[1-9][0-9]*)"
BETA = r"[1-9][0-9]*"
TAG = re.compile(rf"desktop-v({NUMBER}\.{NUMBER}\.{NUMBER})(?:-beta\.({BETA}))?")
WORKFLOW = "desktop-release.yml"


def parse_tag(tag):
    match = TAG.fullmatch(tag)
    if not match:
        raise ValueError("데스크톱 태그는 desktop-v1.2.3 또는 desktop-v1.2.3-beta.1 형식이어야 합니다.")
    version, beta = match.groups()
    return ("beta" if beta else "prod", version, int(beta or 0))


def build_version(tag):
    channel, version, _ = parse_tag(tag)
    if channel != "beta":
        raise ValueError("정식 릴리스는 새로 빌드할 수 없습니다. 검증한 베타를 승격하세요.")
    return version


def git(*args):
    return subprocess.check_output(["git", *args], text=True).splitlines()


def api(endpoint, *options):
    return json.loads(subprocess.check_output(["gh", "api", *options, endpoint], timeout=120))


def check_release(release, tag, channel):
    if (release["tag_name"] != tag or release["draft"] is not False
            or release["prerelease"] is not (channel == "beta")):
        raise SystemExit("베타 태그는 프리릴리스로, 운영 태그는 정식 릴리스로 발행하세요.")


def check_beta(repo, version, sha):
    endpoint = (f"repos/{repo}/actions/workflows/{WORKFLOW}/runs"
                f"?event=release&head_sha={sha}&exclude_pull_requests=true&per_page=100")
    pages = api(endpoint, "--paginate", "--slurp")
    latest = None
    for page in pages:
        for run in page["workflow_runs"]:
            tag = run["head_branch"] or ""
            if (run["event"] != "release" or run["head_sha"] != sha
                    or not re.fullmatch(rf"desktop-v{re.escape(version)}-beta\.{BETA}", tag)):
                continue
            if type(run.get("run_number")) is not int or run["run_number"] < 1:
                raise SystemExit("베타 릴리스의 실행 번호가 올바르지 않습니다.")
            if latest is None or run["run_number"] > latest["run_number"]:
                latest = run

    if (not latest or latest["path"].split("@", 1)[0] != f".github/workflows/{WORKFLOW}"
            or latest["repository"]["full_name"] != repo
            or (latest["head_repository"] or {}).get("full_name") != repo
            or latest["status"] != "completed" or latest["conclusion"] != "success"):
        raise SystemExit("같은 버전과 커밋의 마지막 데스크톱 베타 릴리스가 성공해야 합니다.")
    tag = latest["head_branch"]
    if git("rev-parse", f"refs/tags/{tag}^{{commit}}") != [sha]:
        raise SystemExit("베타 태그와 검증된 커밋이 다릅니다.")
    check_release(api(f"repos/{repo}/releases/tags/{tag}"), tag, "beta")
    print(f"베타 릴리스 {tag} 검증 통과")
    return tag, latest["run_number"]


def main():
    # main supplies this gate even when an old tag still runs a workflow that rebuilds for prod.
    if os.environ.get("DESKTOP_PROMOTION") != "1":
        raise SystemExit("베타를 그대로 승격하는 새 워크플로가 포함된 커밋을 사용하세요.")
    repo = os.environ["GITHUB_REPOSITORY"]
    sha = os.environ["GITHUB_SHA"]
    tag = os.environ["GITHUB_REF_NAME"]
    channel, version, _ = parse_tag(tag)
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    if event["action"] != "published" or os.environ["GITHUB_REF"] != f"refs/tags/{tag}":
        raise SystemExit("태그로 발행된 GitHub 릴리스에서만 실행할 수 있습니다.")
    check_release(event["release"], tag, channel)
    if git("rev-parse", "HEAD", f"refs/tags/{tag}^{{commit}}") != [sha, sha]:
        raise SystemExit("체크아웃과 릴리스 태그가 발행한 커밋과 일치하지 않습니다.")
    if sha not in git("rev-list", "--first-parent", "refs/remotes/origin/main"):
        raise SystemExit("릴리스 커밋이 main의 첫 번째 부모 이력에 없습니다.")
    current = api(f"repos/{repo}/releases/tags/{tag}")
    if current["id"] != event["release"]["id"]:
        raise SystemExit("발행할 때와 다른 릴리스입니다.")
    check_release(current, tag, channel)
    if channel == "prod":
        beta_tag, run_number = check_beta(repo, version, sha)
    else:
        run_number = int(os.environ["GITHUB_RUN_NUMBER"])
        if run_number < 1:
            raise SystemExit("베타 릴리스의 실행 번호가 올바르지 않습니다.")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        print(f"channel={channel}", file=output)
        # Local previews use the original bundle's build 1, before the first published release.
        print(f"build={run_number + 1}", file=output)
        if channel == "prod":
            print(f"beta_tag={beta_tag}", file=output)


if __name__ == "__main__":
    main()
