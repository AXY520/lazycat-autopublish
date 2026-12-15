#!/usr/bin/env python3
"""生成 releases.json：只收录 SKIP_STORE_PUBLISH=1 的应用的 LPK 下载信息。

数据来源：
  - apps/<app>/app.env      SKIP_STORE_PUBLISH=1 / PKG_ID
  - apps/<app>/state.json   publishedVersion / releaseTag / releaseSha256 / releaseSize
  - release-apps/moviepilot/release.json（独立发布工作流写入）

用法: python3 scripts/update_releases_json.py [输出路径]
只有内容变化时才重写文件并刷新 updatedAt。
"""

import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "releases.json"
SCHEMA_VERSION = 1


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


def make_entry(
    *,
    name: str,
    package_id: str,
    version: str,
    upstream_tag: str,
    release_tag: str,
    asset: str,
    sha256: str,
    size: int,
    slug: str,
) -> dict:
    if not re.fullmatch(r"[a-f0-9]{64}", sha256):
        raise ValueError(f"{name}: lpkSha256 格式无效: {sha256!r}")
    if size <= 0:
        raise ValueError(f"{name}: lpkSize 无效: {size!r}")
    return {
        "name": name,
        "packageId": package_id,
        "version": version,
        "upstreamTag": upstream_tag,
        "releaseTag": release_tag,
        "lpkUrl": f"https://github.com/{slug}/releases/download/{release_tag}/{asset}",
        "lpkSha256": sha256,
        "lpkSize": size,
        "arch": "amd64",
    }


def main() -> None:
    slug = repo_slug()
    apps: list[dict] = []

    for app_dir in sorted((ROOT / "apps").iterdir()):
        if not app_dir.is_dir():
            continue
        env_file = app_dir / "app.env"
        state_file = app_dir / "state.json"
        if not env_file.is_file() or not state_file.is_file():
            continue
        env = read_app_env(env_file)
        if env.get("SKIP_STORE_PUBLISH") != "1":
            continue
        state = json.loads(state_file.read_text(encoding="utf-8"))
        version = str(state.get("publishedVersion") or "")
        release_tag = str(state.get("releaseTag") or "")
        pkg_id = env.get("PKG_ID", "")
        sha256 = str(state.get("releaseSha256") or "")
        size = state.get("releaseSize")
        if not (version and release_tag and pkg_id and sha256 and isinstance(size, int)):
            print(f"跳过 {app_dir.name}：缺少 releaseTag/releaseSha256/releaseSize", file=sys.stderr)
            continue
        asset = f"{pkg_id}-v{version}.lpk"
        apps.append(
            make_entry(
                name=app_dir.name,
                package_id=pkg_id,
                version=version,
                upstream_tag=str(state.get("lastSeenTag") or ""),
                release_tag=release_tag,
                asset=asset,
                sha256=sha256,
                size=size,
                slug=slug,
            )
        )

    moviepilot = ROOT / "release-apps" / "moviepilot" / "release.json"
    if moviepilot.is_file():
        meta = json.loads(moviepilot.read_text(encoding="utf-8"))
        apps.append(
            make_entry(
                name="moviepilot",
                package_id=meta["packageId"],
                version=str(meta["version"]),
                upstream_tag=str(meta.get("upstreamTag") or f"v{meta['version']}"),
                release_tag=meta["releaseTag"],
                asset=meta["asset"],
                sha256=meta["lpkSha256"],
                size=int(meta["lpkSize"]),
                slug=slug,
            )
        )

    apps.sort(key=lambda item: item["name"])

    if OUT.is_file():
        old = json.loads(OUT.read_text(encoding="utf-8"))
        if old.get("schemaVersion") == SCHEMA_VERSION and old.get("apps") == apps:
            print(f"{OUT.name} 无需更新")
            return

    doc = {
        "schemaVersion": SCHEMA_VERSION,
        "updatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "apps": apps,
    }
    OUT.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"{OUT.name} 已更新（{len(apps)} 个应用）")


if __name__ == "__main__":
    main()
