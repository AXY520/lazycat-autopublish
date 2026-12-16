#!/usr/bin/env python3
"""把当前开发者账号加入某个懒猫商店应用的协作者。

背景见 docs/lazycat-app-collaborator-api.md：平台没有「作者给别人加
协作者」的接口，加入协作者是发布账号用自己的 token 主动申请、立即生效。
本脚本供本地或 GitHub Action 在开启商店发布前调用：先查是否已是协作者，
不是才发 POST，之后复核。默认策略不变——新接入应用仍先
SKIP_STORE_PUBLISH=1，等维护者确认后再开启商店发布；是否在流水线里
自动调用本脚本由维护者决定。

认证：环境变量 LZC_CLI_TOKEN，或 ~/.config/lazycat/box-config.json 的
token 字段（lzc-cli appstore login 写入）。token 绝不打印。

请求纪律：串行、间隔至少 1.5 秒、4xx 不重试。

用法:
  python3 scripts/join_collaborator.py --package cloud.lazycat.app.radarr
  python3 scripts/join_collaborator.py --app-id 296
  python3 scripts/join_collaborator.py --package cloud.lazycat.app.radarr --check
      # 只查询报告，不发 POST；无 token 时只做公开搜索
"""

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://appstore.api.lazycat.cloud/api/v3/developer"
SEARCH = "https://search.lazycat.cloud/api/v1/app"
_last_call = 0.0


def call(method: str, url: str, token: str | None = None) -> tuple[int, str]:
    global _last_call
    wait = 1.5 - (time.monotonic() - _last_call)
    if wait > 0:
        time.sleep(wait)
    headers = {"Accept": "application/json", "User-Agent": "lazycat-autopublish"}
    if token:
        headers["X-User-Token"] = token
    req = urllib.request.Request(url, headers=headers, method=method)
    _last_call = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status, resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")


def load_token() -> str:
    token = (os.environ.get("LZC_CLI_TOKEN") or "").strip()
    if token:
        return token
    config = Path.home() / ".config" / "lazycat" / "box-config.json"
    if config.is_file():
        try:
            return str(json.loads(config.read_text(encoding="utf-8"))["token"]).strip()
        except (KeyError, ValueError):
            pass
    return ""


def search_app(package: str) -> dict | None:
    """按包 id 精确搜索（公开接口，无需登录）。"""
    qs = urllib.parse.urlencode({"keyword": package, "page": 0, "size": 10})
    status, body = call("GET", f"{SEARCH}?{qs}")
    if status != 200:
        raise SystemExit(f"搜索应用失败: HTTP {status}")
    items = json.loads(body).get("data", {}).get("items", [])
    exact = [i for i in items if i.get("package") == package]
    if len(exact) != 1:
        candidates = ", ".join(
            f"{i.get('package')}(id={i.get('id')})" for i in items
        ) or "无"
        raise SystemExit(
            f"包 id {package} 未唯一命中（候选: {candidates}），请改用 --app-id"
        )
    return exact[0]


def developer_ids(app: dict) -> list[str]:
    return [
        x.strip()
        for x in str(app.get("developer_ids") or "").split(",")
        if x.strip()
    ]


def main() -> None:
    parser = argparse.ArgumentParser(description="加入懒猫商店应用协作者")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--package", help="商店包 id，如 cloud.lazycat.app.radarr")
    group.add_argument("--app-id", type=int, help="商店应用数字 id")
    parser.add_argument(
        "--check", action="store_true", help="只查询报告，不发 POST"
    )
    args = parser.parse_args()

    app_id = args.app_id
    package = args.package
    if app_id is None:
        found = search_app(package)
        app_id = int(found["id"])
        print(f"搜索命中: {package} app_id={app_id}")

    token = load_token()
    if not token:
        if args.check:
            print("无 token，仅完成公开搜索；加入协作者需要先 lzc-cli appstore login")
            return
        raise SystemExit(
            "缺少 token：设 LZC_CLI_TOKEN，或先运行 lzc-cli appstore login"
        )

    status, body = call("GET", f"{API}/user/info", token)
    if status != 200:
        raise SystemExit(f"user/info 失败: HTTP {status}（token 可能失效，重新登录）")
    dev_id = str(json.loads(body)["id"])

    status, body = call("GET", f"{API}/app/{app_id}", token)
    if status == 200:
        app = json.loads(body)
        package = app.get("package") or package
        if dev_id in developer_ids(app):
            print(f"已是协作者: {package} (app_id={app_id})，无需操作")
            return
        print(f"尚未加入: {package} (app_id={app_id})，当前 developer_ids={developer_ids(app)}")
    elif status == 403:
        # 非协作者可能连应用详情都无权看（如 jackett，2026-12-16 实测）；
        # 详情 403 不代表不能加入，直接发 POST create 试。
        print(f"应用详情 403（非协作者无权查看），直接尝试加入: {package} (app_id={app_id})")
    else:
        raise SystemExit(f"应用详情失败: HTTP {status}")
    if args.check:
        print("--check 模式，不发 POST")
        return

    status, body = call("POST", f"{API}/app/{app_id}/collaborator/create", token)
    if status == 403 and "already a developer" in body:
        print(f"已是该应用开发者: {package}，无需操作")
        return
    if status != 200:
        raise SystemExit(f"加入协作者失败: HTTP {status} {body[:200]}")

    status, body = call("GET", f"{API}/app/{app_id}", token)
    if status == 200 and dev_id in developer_ids(json.loads(body)):
        print(f"加入成功并已复核: {package} (app_id={app_id})")
    else:
        print(
            f"POST 已成功但复核未确认（HTTP {status}），"
            "稍后再查，不要立刻重发 POST",
            file=sys.stderr,
        )
        raise SystemExit(1)


if __name__ == "__main__":
    main()
