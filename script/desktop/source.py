"""Bind a main-branch publisher to the signed build of an active release."""
import os
import re

from verify import WORKFLOW, api, check_beta, check_release, git, parse_tag

REPO = "opqrapp/r6"


def validate(run, jobs, artifact, attempt):
    if (run["event"] != "release" or run["path"] != f".github/workflows/{WORKFLOW}"
            or run["repository"]["full_name"] != REPO
            or (run["head_repository"] or {}).get("full_name") != REPO
            or run["status"] != "in_progress" or run["run_attempt"] != attempt):
        raise SystemExit("진행 중인 데스크톱 릴리스 실행을 확인하세요.")
    tag = run["head_branch"]
    try:
        parse_tag(tag or "")
    except ValueError as error:
        raise SystemExit(str(error)) from error
    # A publish-only retry reuses the last successful build of the same run.
    builds = [job for job in jobs if job["name"] == "build"]
    latest = max((job["run_attempt"] for job in builds), default=0)
    builds = [job for job in builds if job["run_attempt"] == latest]
    if len(builds) != 1 or builds[0]["conclusion"] != "success":
        raise SystemExit("성공한 릴리스 빌드가 필요합니다.")
    if not any(job["name"] == "publish" and job["status"] == "in_progress"
               and job["run_attempt"] == attempt for job in jobs):
        raise SystemExit("부모 게시 작업이 진행 중이어야 합니다.")
    if (not 1 <= latest <= attempt or artifact["expired"]
            or artifact["workflow_run"]["id"] != run["id"] or artifact["name"] != f"{tag}-{latest}"):
        raise SystemExit("서명된 배포 파일과 릴리스 빌드가 다릅니다.")


def main():
    if (os.environ["GITHUB_REPOSITORY"] != REPO or os.environ["GITHUB_REF"] != "refs/heads/main"
            or os.environ["GITHUB_ACTOR"] != "github-actions[bot]"
            or os.environ["GITHUB_EVENT_NAME"] != "workflow_dispatch" or os.environ["GITHUB_RUN_ATTEMPT"] != "1"):
        raise SystemExit("Desktop release의 publish 작업에서 게시를 요청하세요.")
    inputs = [os.environ[key] for key in ("SOURCE_RUN", "SOURCE_ATTEMPT", "RELEASE_ID", "ARTIFACT_ID")]
    if not all(re.fullmatch(r"[1-9][0-9]{0,19}", value) for value in inputs):
        raise SystemExit("릴리스 실행과 파일 번호를 확인하세요.")
    run_id, attempt, release_id, artifact_id = map(int, inputs)
    endpoint = f"repos/{REPO}/actions/runs/{run_id}"
    run = api(endpoint)
    history = api(f"{endpoint}/jobs?filter=all&per_page=100", "--paginate", "--slurp")
    jobs = [job for page in history for job in page["jobs"]]
    artifact = api(f"repos/{REPO}/actions/artifacts/{artifact_id}")
    validate(run, jobs, artifact, attempt)
    tag, sha = run["head_branch"], run["head_sha"]
    channel, version, _ = parse_tag(tag)
    if (git("rev-parse", f"refs/tags/{tag}^{{commit}}") != [sha]
            or sha not in git("rev-list", "--first-parent", "refs/remotes/origin/main")):
        raise SystemExit("릴리스 태그와 main 이력을 확인하세요.")
    release = api(f"repos/{REPO}/releases/tags/{tag}")
    check_release(release, tag, channel)
    if release["id"] != release_id:
        raise SystemExit("다른 릴리스로 교체되었습니다.")
    beta_tag, number = ("", run["run_number"]) if channel == "beta" else check_beta(REPO, version, sha)
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print(f"tag={tag}\nbuild={number + 1}\nbeta_tag={beta_tag}", file=output)


if __name__ == "__main__":
    main()
