#!/usr/bin/env python3
"""刷新 README.md 里的「最新 LPK 下载」表格。

发布流程在把 LPK 上传 GitHub Release 后调用。只列出 state.json 里带 releaseTag
的应用——没有 release 的条目不展示，避免生成 404 链接。

用法: python3 scripts/update_readme.py [README 路径]
"""

import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
README = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "README.md"
BEGIN = "<!-- lpk-releases:begin -->"
END = "<!-- lpk-releases:end -->"


def repo_slug() -> str:
    slug = os.environ.get("GITHUB_REPOSITORY", "").strip()
    if slug:
        return slug
    try:
        url = subprocess.check_output(
            ["git", "-C", str(ROOT), "remote", "get-url", "origin"],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip()
    except (OSError, subprocess.CalledProcessError):
        return "AXY520/lazycat-autopublish"
    m = re.search(r"github\.com[:/](.+?)(?:\.git)?$", url)
    return m.group(1) if m else "AXY520/lazycat-autopublish"


def read_app_env(path: Path) -> dict[str, str]:
    """读取 app.env 里的 KEY=value（不执行其中的 shell 代码）。"""
    values: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        m = re.match(r"([A-Za-z_][A-Za-z0-9_]*)=(.*)", line)
        if not m:
            continue
        value = m.group(2).strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
            value = value[1:-1]
        values[m.group(1)] = value
    return values


def main() -> None:
    slug = repo_slug()
    rows: list[str] = []
    for app_dir in sorted((ROOT / "apps").iterdir()):
        if not app_dir.is_dir():
            continue
        state_file = app_dir / "state.json"
        env_file = app_dir / "app.env"
        if not state_file.is_file() or not env_file.is_file():
            continue
        state = json.loads(state_file.read_text(encoding="utf-8"))
        env = read_app_env(env_file)
        version = str(state.get("publishedVersion") or "")
        tag = str(state.get("releaseTag") or "")
        pkg_id = env.get("PKG_ID", "")
        if not version or not tag or not pkg_id:
            continue
        asset = f"{pkg_id}-v{version}.lpk"
        download = f"https://github.com/{slug}/releases/download/{tag}/{asset}"
        release = f"https://github.com/{slug}/releases/tag/{tag}"
        rows.append(
            f"| [{app_dir.name}](apps/{app_dir.name}) | {version} | "
            f"[下载]({download}) · [Release]({release}) |"
        )

    block = "\n".join(
        [BEGIN, "", "| 应用 | 版本 | LPK |", "|---|---|---|", *rows, "", END]
    )
    text = README.read_text(encoding="utf-8")
    if BEGIN not in text or END not in text:
        raise SystemExit(f"{README} 缺少 {BEGIN} / {END} 标记")
    new = re.sub(
        re.escape(BEGIN) + r".*?" + re.escape(END), block, text, flags=re.S
    )
    if new != text:
        README.write_text(new, encoding="utf-8")
        print(f"README 已更新（{len(rows)} 个应用）")
    else:
        print("README 无需更新")


if __name__ == "__main__":
    main()
