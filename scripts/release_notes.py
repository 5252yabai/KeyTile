"""Prepare a version locally or print the tagged commit range in GitHub Actions."""
import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def version(tag):
    if not re.fullmatch(r"v(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", tag):
        raise ValueError(f"잘못된 버전 {tag}")
    return tuple(map(int, tag[1:].split(".")))


def main():
    tag = sys.argv[1]
    target = version(tag)
    path = Path("Info.plist")
    info = plistlib.loads(path.read_bytes())
    tags = git("tag", "--merged", "HEAD", "--list", "v*.*.*").splitlines()
    previous = max((t for t in tags if t != tag), key=version, default=None)
    if previous and target <= version(previous):
        sys.exit(f"{previous}보다 높은 버전이 필요합니다.")

    if sys.argv[2:] == ["--prepare"]:
        if git("tag", "--list", tag):
            sys.exit(f"태그가 이미 있습니다. {tag}")
        info["CFBundleShortVersionString"] = tag[1:]
        info["CFBundleVersion"] = str(int(info["CFBundleVersion"]) + 1)
        path.write_bytes(plistlib.dumps(info, sort_keys=False))
        return

    if info["CFBundleShortVersionString"] != tag[1:] or git("rev-parse", f"{tag}^{{commit}}") != git("rev-parse", "HEAD"):
        sys.exit("태그, 체크아웃한 커밋, 앱 버전을 확인하세요.")
    repo = "https://github.com/" + os.environ["GITHUB_REPOSITORY"]
    span = f"{previous}..{tag}" if previous else tag
    commits = git("log", "--reverse", "--format=%H %s", span).splitlines()
    print(f"## {tag} · 커밋 {len(commits)}개\n")
    for commit in commits:
        sha, _, subject = commit.partition(" ")
        print(f"- [`{sha[:7]}`]({repo}/commit/{sha}) {subject}")
    if previous:
        print(f"\n[{previous} → {tag} 전체 변경]({repo}/compare/{previous}...{tag})")


if __name__ == "__main__":
    main()
