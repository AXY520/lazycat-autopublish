#!/usr/bin/env python3
"""刷新 README.md 里的「最新 LPK 下载」表格，并与懒猫商店版本比对状态。

发布流程在把 LPK 上传 GitHub Release 后调用；另有定时 workflow
（readme-store-status.yml）每 6 小时调用一次，让商店审核通过后的状态
也能自动刷新。所有 apps/ 下的应用都列出：已发布 Release 的给下载链接；
刚接入、还没跑过首轮流水线的（state.json 无 releaseTag）显示
「⏳ 待首轮构建」，版本取 packaging/package.yml，LPK 列留空不生成 404 链接。

商店版本优先用完整包 id 从商店搜索 API（search.lazycat.cloud，version.name）取，
详情页 SSR HTML 的「最新版本」字段会滞后（实测 anirss 详情页 3.3.8、
API 已 4.0.5），只作 API 查不到时的回退。搜索未命中时也查询详情页，
避免将搜索遗漏的应用误判为「商店无包」。查询失败（网络抖动、
页面改版）时保留 README 里上一版的商店版本与状态，避免把好数据刷成
「查询失败」造成无意义提交。设 UPDATE_README_OFFLINE=1 可跳过商店查询
（本地测试用，此时商店列全部沿用旧值）。

用法: python3 scripts/update_readme.py [README 路径]
"""

import datetime
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
README = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "README.md"
BEGIN = "<!-- lpk-releases:begin -->"
END = "<!-- lpk-releases:end -->"
STORE_DETAIL = "https://lazycat.cloud/appstore/detail/{pkg_id}"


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
    m = re.search(r"github\.com(?::\d+)?[:/](.+?)(?:\.git)?$", url)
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


def fetch_store_version_api(pkg_id: str) -> str | None:
    """按完整包 id 查询商店版本（version.name）。未命中或失败返回 None。"""
    url = "https://search.lazycat.cloud/api/v1/app?" + urllib.parse.urlencode(
        {"keyword": pkg_id, "page": 0, "size": 20}
    )
    req = urllib.request.Request(
        url, headers={"User-Agent": "Mozilla/5.0 (lazycat-autopublish readme updater)"}
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.load(resp)
    except (urllib.error.URLError, TimeoutError, OSError, ValueError):
        return None
    items = (data.get("data") or {}).get("items") or []
    for item in items:
        if item.get("package") == pkg_id:
            name = ((item.get("version") or {}).get("name") or "").strip()
            return name or None
    return None


def fetch_store_version(pkg_id: str) -> str | None:
    """查商店当前版本。返回版本号；商店无此包返回 ''；查询失败返回 None。"""
    if os.environ.get("UPDATE_README_OFFLINE") == "1":
        return None
    version = fetch_store_version_api(pkg_id)
    if version is not None:
        return version
    req = urllib.request.Request(
        STORE_DETAIL.format(pkg_id=pkg_id),
        headers={"User-Agent": "Mozilla/5.0 (lazycat-autopublish readme updater)"},
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            html = resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return ""
        return None
    except (urllib.error.URLError, TimeoutError, OSError):
        return None
    m = re.search(r'最新版本</p><p class="value">([^<]+)</p>', html)
    if not m:
        return None
    version = m.group(1).strip()
    return "" if version in ("--", "-") else version


def version_key(version: str) -> tuple[int, ...]:
    """把版本号转成可比较的数字元组（忽略 v 前缀与 -后缀）。"""
    core = version.strip().lstrip("vV").split("-")[0].split("+")[0]
    parts = []
    for piece in core.split("."):
        digits = re.match(r"\d+", piece)
        parts.append(int(digits.group()) if digits else 0)
    return tuple(parts)


def store_status(release_version: str, store_version: str, skip_store: bool) -> str:
    if skip_store:
        return "📦 仅 Release"
    if not store_version:
        return "📦 商店无包"
    if store_version == release_version:
        return "✅ 商店已同步"
    if version_key(store_version) < version_key(release_version):
        return "⏳ 商店待更新"
    return "⚠️ 商店版本更高"


def previous_store_cells(text: str) -> dict[str, tuple[str, str]]:
    """解析旧表里每个应用的（商店版本单元格， 状态），查询失败时沿用。"""
    cells: dict[str, tuple[str, str]] = {}
    block = re.search(re.escape(BEGIN) + r"(.*?)" + re.escape(END), text, re.S)
    if not block:
        return cells
    for line in block.group(1).splitlines():
        parts = [p.strip() for p in line.strip().strip("|").split("|")]
        # 新表 5 列：应用 | 最新版本 | 商店版本 | 状态 | LPK
        if len(parts) == 5:
            m = re.match(r"\[([^\]]+)\]", parts[0])
            if m:
                cells[m.group(1)] = (parts[2], parts[3])
    return cells


def main() -> None:
    slug = repo_slug()
    text = README.read_text(encoding="utf-8")
    original = text
    if BEGIN not in text or END not in text:
        raise SystemExit(f"{README} 缺少 {BEGIN} / {END} 标记")
    previous = previous_store_cells(text)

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
        if not pkg_id:
            continue
        if not tag:
            # 刚接入未首发：版本以 package.yml 为准（计划版本）
            pkg_yml = app_dir / "packaging" / "package.yml"
            if pkg_yml.is_file():
                m = re.search(
                    r'^version:\s*"?([^"\s]+)"?',
                    pkg_yml.read_text(encoding="utf-8"),
                    re.M,
                )
                if m:
                    version = m.group(1)
        if not version:
            continue
        if tag:
            asset = f"{pkg_id}-v{version}.lpk"
            download = f"https://github.com/{slug}/releases/download/{tag}/{asset}"
            release = f"https://github.com/{slug}/releases/tag/{tag}"
            lpk_cell = f"[下载]({download}) · [Release]({release})"
        else:
            lpk_cell = "—"

        store_version = fetch_store_version(pkg_id)
        if store_version is None:
            # 查询失败：沿用旧表，旧表也没有就标未知
            store_cell, status = previous.get(app_dir.name, ("—", "❓ 商店状态未知"))
        elif store_version:
            store_cell = (
                f"[{store_version} ↗]({STORE_DETAIL.format(pkg_id=pkg_id)})"
            )
            status = store_status(
                version, store_version, env.get("SKIP_STORE_PUBLISH") == "1"
            )
        else:
            store_cell = "—"
            status = store_status(version, "", env.get("SKIP_STORE_PUBLISH") == "1")

        if not tag:
            status = "⏳ 待首轮构建"
        rows.append(
            f"| [{app_dir.name}](apps/{app_dir.name}) | {version} | "
            f"{store_cell} | {status} | {lpk_cell} |"
        )

    # 定时任务下次执行时间（北京时间，分钟错开整点防丢轮；GitHub schedule 可能延迟）
    tz = datetime.timezone(datetime.timedelta(hours=8))
    now = datetime.datetime.now(tz)
    schedules = [
        ("🤖 Issue 巡检", [1, 7, 13, 19]),
        ("📦 构建发布", [2, 8, 14, 20]),
        ("📦 构建冗余轮", [3, 9, 15, 21]),
        ("📄 README 刷新", [4, 10, 16, 22]),
        ("🎬 MoviePilot", [5, 11, 17, 23]),
    ]
    lines = []
    for name, hours in schedules:
        nxt = min(
            now.replace(hour=h, minute=7, second=0, microsecond=0)
            + (datetime.timedelta(days=1) if (h, 7) <= (now.hour, now.minute) else datetime.timedelta())
            for h in hours
        )
        lines.append(f"{name} {nxt:%m-%d %H:%M}")
    sched_block = (
        "<!-- schedule:begin -->\n> ⏰ **下次执行（北京时间）**："
        + " · ".join(lines)
        + "\n> <!-- schedule:end -->"
    )
    text = re.sub(
        r"<!-- schedule:begin -->.*?<!-- schedule:end -->",
        sched_block,
        text,
        flags=re.S,
    )

    block = "\n".join(
        [
            BEGIN,
            "",
            "| 应用 | 最新版本 | 商店版本 | 状态 | LPK |",
            "|---|---|---|---|---|",
            *rows,
            "",
            END,
        ]
    )
    new = re.sub(
        re.escape(BEGIN) + r".*?" + re.escape(END), block, text, flags=re.S
    )
    if new != original:
        README.write_text(new, encoding="utf-8")
        print(f"README 已更新（{len(rows)} 个应用）")
    else:
        print("README 无需更新")


if __name__ == "__main__":
    main()
