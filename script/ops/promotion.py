"""Check the server release sources against a successful beta deployment."""
import json
import os
import re
import subprocess

NUMBER = r"(?:0|[1-9][0-9]*)"
BETA = ".github/workflows/server-beta.yml"
# Keep these pathspecs in sync with the beta workflow's push filters.
SERVER_PATHS = (
    ":(glob)apps/server/**",
    ":(exclude,glob)apps/server/**/*.md",
    ":(exclude)apps/server/.gitignore",
    "script/deploy.sh",
    "script/server.sh",
    ":(glob)script/ops/*.py",
    ":(exclude)script/ops/daily_backup.py",
    BETA,
    ".github/workflows/server-prod.yml",
)


def release_history(tag, sha):
    if not re.fullmatch(rf"server-v{NUMBER}\.{NUMBER}\.{NUMBER}", tag):
        raise SystemExit("서버 릴리스 태그는 server-v1.2.3 형식이어야 합니다.")
    refs = ["HEAD", f"refs/tags/{tag}^{{commit}}"]
    if subprocess.check_output(["git", "rev-parse", *refs], text=True).splitlines() != [sha, sha]:
        raise SystemExit("릴리스 태그와 체크아웃한 커밋이 다릅니다.")
    history = subprocess.check_output(
        ["git", "rev-list", "--first-parent", "refs/remotes/origin/main"], text=True
    ).splitlines()
    if sha not in history:
        raise SystemExit("릴리스 커밋이 main의 첫 번째 부모 이력에 없습니다.")
    return history[history.index(sha):]


def beta_commit(repo, history):
    # A push may contain several commits. Only its head has a workflow run.
    endpoint = f"repos/{repo}/actions/workflows/server-beta.yml/runs?per_page=100&exclude_pull_requests=true"
    pages = json.loads(subprocess.check_output(
        ["gh", "api", "--paginate", "--slurp", endpoint], text=True, timeout=120
    ))
    latest = {}
    for page in pages:
        for run in page["workflow_runs"]:
            if run["event"] != "push" or run["head_branch"] != "main":
                continue
            commit = run["head_sha"]
            if commit not in latest or run["run_number"] > latest[commit]["run_number"]:
                latest[commit] = run

    # Check success only after selection. A failed or pending beta blocks promotion.
    run = next((latest[sha] for sha in history if sha in latest), None)
    if not run:
        raise SystemExit("이 릴리스에 해당하는 베타 배포 기록이 없습니다.")
    if (run["path"] != BETA or run["repository"]["full_name"] != repo
            or run["head_repository"]["full_name"] != repo):
        raise SystemExit("베타 워크플로와 저장소를 확인하세요.")
    if run["status"] != "completed" or run["conclusion"] != "success":
        raise SystemExit("해당 베타 배포가 성공하지 않았습니다.")
    return run["head_sha"]


def main():
    sha = os.environ["GITHUB_SHA"]
    history = release_history(os.environ["GITHUB_REF_NAME"], sha)
    beta = beta_commit(os.environ["GITHUB_REPOSITORY"], history)
    if subprocess.run(["git", "diff", "--quiet", beta, sha, "--", *SERVER_PATHS]).returncode:
        raise SystemExit("릴리스의 서버 또는 배포 코드가 베타에서 검증한 내용과 다릅니다.")
    print(f"릴리스의 서버 및 배포 코드가 베타 검증을 통과한 커밋({beta})과 일치합니다.")


if __name__ == "__main__":
    main()
