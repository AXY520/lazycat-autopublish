#!/usr/bin/env python3
"""AI 巡查 / 人工接入用的确定性工具集合。

把「issue → 查商店 → 下载旧 LPK → 分析旧包 → 生成接入草稿 → 兼容性检查」
里所有确定性的步骤封装成命令，AI 或维护者只负责判断和审核。

子命令：
  search-store <关键词> [--limit N]
      调用懒猫商店搜索 API，返回候选包 id / 名称 / 商店版本。

  fetch-old-lpk <包id> [--version VER] [--out 路径] [--list]
      查询商店详情页与历史页，列出历史 LPK 或下载指定版本（默认当前商店版本）。

  inspect-lpk <lpk 路径>
      判断 V1/V2，输出 package/manifest/deploy_params/content 等结构化信息。

  scaffold --app <名> --repo <owner/repo> --package <包id> --old-lpk <路径>
           [--apps-dir 目录] [--force]
      以旧 LPK 为基线生成 apps/<app>/ 草稿（默认推送商店，不写 SKIP_STORE_PUBLISH）。

  check-compat --old-lpk <路径> --app-dir <apps/app>
      对比旧 LPK 与新 packaging，检查平滑升级关键字段是否保留。

所有命令默认输出 JSON；失败时退出码非 0。依赖 Python 3.10+ 与 PyYAML。
"""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
import re
import shutil
import sys
import tarfile
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STORE_DETAIL = "https://lazycat.cloud/appstore/detail/{pkg}"
STORE_HISTORY = "https://lazycat.cloud/appstore/history/{pkg}"
STORE_SEARCH = "https://search.lazycat.cloud/api/v1/app?keyword={kw}&page=0&size={size}"
UA = "Mozilla/5.0 (lazycat-autopublish onboard tool)"


def fail(message: str, code: int = 1) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(code)


def emit(data) -> None:
    print(json.dumps(data, ensure_ascii=False, indent=2))


def http_get(url: str, timeout: int = 30) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def http_json(url: str, timeout: int = 30):
    return json.loads(http_get(url, timeout).decode("utf-8", "replace"))


def preprocess_yaml_templates(text: str) -> str:
    """把独立成值的未加引号 {{ ... }} 模板表达式加引号，避免被 YAML 当成 flow mapping。

    只处理非 block scalar 区域的整行值，避免破坏 setup_script / injects 里的脚本正文。
    """
    out: list[str] = []
    block_indent: int | None = None
    for raw in text.splitlines(keepends=True):
        line = raw.rstrip("\r\n")
        newline = raw[len(line):]
        stripped = line.strip()
        indent = len(line) - len(line.lstrip(" "))
        if block_indent is not None:
            if stripped and indent <= block_indent:
                block_indent = None
            else:
                out.append(raw)
                continue
        if re.search(r":\s*[|>][-+0-9]*\s*(?:#.*)?$", line):
            block_indent = indent
            out.append(raw)
            continue
        m = re.match(r"^(\s*(?:-\s+)?(?:[^:#\n]+:\s+)?)(\{\{.*?\}\})(\s*(?:#.*)?)$", line)
        if m:
            expr = m.group(2)
            quoted = "'" + expr.replace("'", "''") + "'"
            line = m.group(1) + quoted + m.group(3)
        out.append(line + newline)
    return "".join(out)


def load_yaml_text(text: str, label: str):
    try:
        import yaml
    except ImportError:
        fail("缺少 PyYAML：请先安装（pip install pyyaml）")
    try:
        return yaml.safe_load(preprocess_yaml_templates(text))
    except Exception as exc:
        fail(f"YAML 解析失败（{label}）：{exc}")


def load_yaml_file(path: Path):
    if not path.is_file():
        return None
    return load_yaml_text(path.read_text(encoding="utf-8"), str(path))


def dump_yaml(data) -> str:
    try:
        import yaml
    except ImportError:
        fail("缺少 PyYAML：请先安装（pip install pyyaml）")
    return yaml.safe_dump(data, allow_unicode=True, sort_keys=False, default_flow_style=False)


def normalize_member(name: str) -> str:
    name = name.replace("\\", "/")
    while name.startswith("./"):
        name = name[2:]
    return name.lstrip("/")


class LpkArchive:
    """统一读取 tar / zip 形式的 LPK。"""

    def __init__(self, path: Path):
        self.path = path
        self._zip = None
        self._tar = None
        self._orig: dict[str, str] = {}
        if not path.is_file():
            fail(f"LPK 不存在: {path}")
        if zipfile.is_zipfile(path):
            self.kind = "zip"
            self._zip = zipfile.ZipFile(path)
            names = self._zip.namelist()
        elif tarfile.is_tarfile(path):
            self.kind = "tar"
            self._tar = tarfile.open(path)
            names = self._tar.getnames()
        else:
            fail(f"无法识别 LPK 格式（既不是 tar 也不是 zip）: {path}")
        for raw in names:
            norm = normalize_member(raw)
            if norm and not norm.endswith("/"):
                self._orig.setdefault(norm, raw)
        self.names = sorted(self._orig)

    def has(self, name: str) -> bool:
        return name in self._orig

    def read(self, name: str) -> bytes:
        raw = self._orig[name]
        if self._zip is not None:
            return self._zip.read(raw)
        member = self._tar.getmember(raw)
        fh = self._tar.extractfile(member)
        if fh is None:
            fail(f"无法读取 LPK 成员: {name}")
        return fh.read()

    def close(self) -> None:
        if self._zip is not None:
            self._zip.close()
        if self._tar is not None:
            self._tar.close()


def iter_content(archive: LpkArchive):
    """返回旧包 content 文件列表 [(相对路径, mode, bytes)]，跳过 __pycache__/.pyc。"""
    items: list[tuple[str, int, bytes]] = []
    if archive.has("content.tar"):
        data = archive.read("content.tar")
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as tar:
            for member in tar.getmembers():
                if not member.isfile():
                    continue
                name = normalize_member(member.name)
                if not name or _skip_content(name):
                    continue
                fh = tar.extractfile(member)
                if fh is None:
                    continue
                items.append((name, member.mode & 0o777, fh.read()))
        return items
    for name in archive.names:
        if not name.startswith("content/") or _skip_content(name):
            continue
        rel = name[len("content/"):]
        if not rel:
            continue
        items.append((rel, 0o644, archive.read(name)))
    return items


def _skip_content(name: str) -> bool:
    parts = Path(name).parts
    return "__pycache__" in parts or name.endswith((".pyc", ".pyo"))


def find_top(archive: LpkArchive, filename: str) -> str | None:
    if archive.has(filename):
        return filename
    for name in archive.names:
        if name.endswith("/" + filename) and name.count("/") == 1:
            return name
    return None


def read_lpk_metadata(path: Path) -> dict:
    archive = LpkArchive(path)
    try:
        manifest_name = find_top(archive, "manifest.yml")
        package_name = find_top(archive, "package.yml")
        if not manifest_name:
            fail(f"LPK 缺少 manifest.yml: {path}")
        manifest = load_yaml_text(archive.read(manifest_name).decode("utf-8", "replace"), f"{path}:manifest.yml") or {}
        package = None
        if package_name:
            package = load_yaml_text(archive.read(package_name).decode("utf-8", "replace"), f"{path}:package.yml") or {}
        fmt = "V2" if package is not None else "V1"
        meta = package if package is not None else manifest
        deploy_name = None
        for candidate in ("lzc-deploy-params.yml", "deploy_params.yml"):
            found = find_top(archive, candidate)
            if found:
                deploy_name = found
                break
        deploy = None
        if deploy_name:
            deploy = load_yaml_text(archive.read(deploy_name).decode("utf-8", "replace"), f"{path}:{deploy_name}") or {}
        icon_name = None
        for candidate in ("icon.png", "icon.jpg", "icon.jpeg"):
            found = find_top(archive, candidate)
            if found:
                icon_name = found
                break
        content_files = sorted(name for name, _, _ in iter_content(archive))
        services = {}
        for svc_name, svc in (manifest.get("services") or {}).items():
            if not isinstance(svc, dict):
                continue
            services[svc_name] = {
                "image": svc.get("image"),
                "network_mode": svc.get("network_mode"),
                "binds": svc.get("binds") or [],
                "environment": svc.get("environment") or [],
                "setup_script": svc.get("setup_script"),
                "healthcheck": svc.get("healthcheck"),
                "command": svc.get("command"),
                "entrypoint": svc.get("entrypoint"),
            }
        params = []
        for item in (deploy or {}).get("params") or []:
            if isinstance(item, dict):
                params.append({
                    "id": item.get("id"),
                    "type": item.get("type"),
                    "default_value": item.get("default_value"),
                    "optional": item.get("optional"),
                    "name": item.get("name"),
                })
        result = {
            "path": str(path),
            "format": fmt,
            "package": meta.get("package"),
            "version": str(meta.get("version")) if meta.get("version") is not None else None,
            "name": meta.get("name"),
            "description": meta.get("description"),
            "author": meta.get("author"),
            "license": meta.get("license"),
            "homepage": meta.get("homepage"),
            "min_os_version": meta.get("min_os_version"),
            "unsupported_platforms": meta.get("unsupported_platforms"),
            "locales": sorted((meta.get("locales") or {}).keys()) if isinstance(meta.get("locales"), dict) else [],
            "permissions": meta.get("permissions"),
            "application": manifest.get("application") or {},
            "services": services,
            "deploy_params": params,
            "content_files": content_files,
            "ext_config": manifest.get("ext_config"),
            "has_icon": bool(icon_name),
            "icon": icon_name,
            "warnings": [],
        }
        if not icon_name:
            result["warnings"].append("旧 LPK 中没有 icon.png/icon.jpg，打包前需要补图标")
        if fmt == "V1":
            result["warnings"].append("旧包为 V1，scaffold 会自动转换为 V2 草稿，请核对权限与字段")
        return result
    finally:
        archive.close()


# ── 子命令：search-store ──────────────────────────────────────────────
def cmd_search_store(args) -> int:
    url = STORE_SEARCH.format(kw=urllib.parse.quote(args.keyword), size=args.limit)
    try:
        data = http_json(url)
    except Exception as exc:
        fail(f"商店搜索请求失败: {exc}")
    items = ((data.get("data") or {}).get("items") or [])[: args.limit]
    results = []
    for item in items:
        info = item.get("information") or {}
        ver = item.get("version") or {}
        creator = item.get("create_user") or {}
        results.append({
            "package": item.get("package"),
            "name": info.get("name"),
            "storeVersion": ver.get("name"),
            "brief": info.get("brief"),
            "developer": creator.get("nickname") or creator.get("username"),
            "isOriginal": item.get("is_original"),
        })
    emit({"keyword": args.keyword, "results": results})
    return 0


# ── 子命令：fetch-old-lpk ─────────────────────────────────────────────
def fetch_store_version(pkg_id: str) -> str | None:
    try:
        html = http_get(STORE_DETAIL.format(pkg=pkg_id)).decode("utf-8", "replace")
    except Exception:
        return None
    m = re.search(r'最新版本</p><p class="value">([^<]+)</p>', html)
    if not m:
        return None
    version = m.group(1).strip()
    return "" if version in ("--", "-") else version


def fetch_history(pkg_id: str) -> list[dict]:
    html = http_get(STORE_HISTORY.format(pkg=pkg_id)).decode("utf-8", "replace")
    import html as html_mod
    text = html_mod.unescape(html)
    urls = list(dict.fromkeys(re.findall(r'https://[^"\s<>]+?\.lpk', text)))
    items = []
    for url in urls:
        filename = url.rsplit("/", 1)[-1]
        m = re.search(r"-v([^/]+)\.lpk$", filename)
        version = m.group(1) if m else None
        items.append({"version": version, "url": url, "filename": filename})
    return items


def cmd_fetch_old_lpk(args) -> int:
    pkg_id = args.package
    try:
        history = fetch_history(pkg_id)
    except Exception as exc:
        fail(f"查询商店历史页失败（{pkg_id}）: {exc}")
    store_version = fetch_store_version(pkg_id)
    if args.list:
        emit({"package": pkg_id, "storeVersion": store_version, "versions": history})
        return 0
    if not history:
        fail(f"商店历史页没有找到 LPK 链接: {pkg_id}")
    target = None
    if args.version:
        wanted = args.version.lstrip("vV")
        target = next((x for x in history if (x["version"] or "").lstrip("vV") == wanted), None)
        if not target:
            fail(f"历史版本里没有 {args.version}；可用版本: " + ", ".join(str(x["version"]) for x in history))
    elif store_version:
        target = next((x for x in history if x["version"] == store_version), None)
    target = target or history[0]
    if args.out:
        out = Path(args.out)
        if out.is_dir():
            out = out / target["filename"]
    else:
        out = ROOT / "pending-apps" / pkg_id / "old" / target["filename"]
    out.parent.mkdir(parents=True, exist_ok=True)
    try:
        data = http_get(target["url"], timeout=120)
    except Exception as exc:
        fail(f"下载旧 LPK 失败: {exc}")
    out.write_bytes(data)
    emit({
        "package": pkg_id,
        "storeVersion": store_version,
        "selectedVersion": target["version"],
        "url": target["url"],
        "path": str(out),
        "size": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    })
    return 0


# ── 子命令：inspect-lpk ───────────────────────────────────────────────
def cmd_inspect_lpk(args) -> int:
    emit(read_lpk_metadata(Path(args.lpk)))
    return 0


# ── 子命令：scaffold ─────────────────────────────────────────────────
def _pick_locales(old_locales: dict, name: str, description: str) -> dict:
    old_locales = old_locales if isinstance(old_locales, dict) else {}
    zh = old_locales.get("zh-CN") or old_locales.get("zh_CN") or old_locales.get("zh") or {}
    en = old_locales.get("en-US") or old_locales.get("en") or {}
    return {
        "zh-CN": {
            "name": zh.get("name") or name,
            "description": zh.get("description") or description,
        },
        "en-US": {
            "name": en.get("name") or name,
            "description": en.get("description") or description,
        },
    }


def _infer_permissions(manifest: dict) -> dict:
    required: list[str] = []
    optional: list[str] = []

    def add(bucket: list[str], perm: str) -> None:
        if perm not in bucket:
            bucket.append(perm)

    services = manifest.get("services") or {}
    all_binds: list[str] = []
    for svc in services.values():
        if not isinstance(svc, dict):
            continue
        if svc.get("network_mode") == "host":
            add(required, "net.host")
        for bind in svc.get("binds") or []:
            if isinstance(bind, str):
                all_binds.append(bind)
    add(required, "net.internet")
    if not any("net.host" == p for p in required):
        add(optional, "net.lan")
    if any("/lzcapp/run/mnt/home" in b for b in all_binds):
        add(required, "document.read")
        add(required, "document.write")
    if any("/lzcapp/documents" in b for b in all_binds):
        add(required, "document.private")
    perms = {"required": required}
    if optional:
        perms["optional"] = optional
    return perms


def cmd_scaffold(args) -> int:
    app = args.app
    if not re.fullmatch(r"[a-z0-9][a-z0-9_-]*", app):
        fail(f"应用名不合法（建议小写字母/数字/-/_）: {app}")
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", args.repo):
        fail(f"上游仓库格式应为 owner/repo: {args.repo}")
    old_path = Path(args.old_lpk)
    meta = read_lpk_metadata(old_path)
    apps_dir = Path(args.apps_dir) if args.apps_dir else ROOT / "apps"
    app_dir = apps_dir / app
    if app_dir.exists() and not args.force:
        fail(f"目标目录已存在: {app_dir}（如需覆盖请加 --force）")
    if app_dir.exists():
        shutil.rmtree(app_dir)
    packaging = app_dir / "packaging"
    content_dir = packaging / "content"
    content_dir.mkdir(parents=True, exist_ok=True)

    archive = LpkArchive(old_path)
    warnings = list(meta.get("warnings") or [])
    try:
        manifest_name = find_top(archive, "manifest.yml")
        package_name = find_top(archive, "package.yml")
        manifest = load_yaml_text(archive.read(manifest_name).decode("utf-8", "replace"), "manifest.yml") or {}
        package = load_yaml_text(archive.read(package_name).decode("utf-8", "replace"), "package.yml") if package_name else None

        # 1) package.yml
        if package is not None:
            package_text = archive.read(package_name).decode("utf-8", "replace")
            if package.get("package") not in (None, args.package):
                warnings.append(f"旧 package.yml 的 package={package.get('package')} 与参数 {args.package} 不一致，已保留旧值")
        else:
            meta_keys = {
                "lzc-sdk-version", "package", "version", "name", "description",
                "author", "license", "homepage", "locales", "permissions",
                "min_os_version", "unsupported_platforms",
            }
            old_locales = manifest.get("locales") or {}
            name = manifest.get("name") or app
            description = manifest.get("description") or name
            permissions = manifest.get("permissions") if isinstance(manifest.get("permissions"), dict) else None
            if not permissions:
                permissions = _infer_permissions(manifest)
                warnings.append("旧 V1 包未声明权限，已按 manifest 推断，需人工核对")
            pkg_doc = {
                "package": args.package,
                "version": str(manifest.get("version") or ""),
                "name": name,
                "description": description,
                "author": manifest.get("author") or "",
                "license": manifest.get("license") or "",
                "homepage": manifest.get("homepage") or f"https://github.com/{args.repo}",
                "min_os_version": str(manifest.get("min_os_version") or "1.5.0"),
                "locales": _pick_locales(old_locales, name, description),
                "permissions": permissions,
            }
            if manifest.get("unsupported_platforms"):
                pkg_doc["unsupported_platforms"] = manifest["unsupported_platforms"]
            package_text = dump_yaml(pkg_doc)
            package_text = re.sub(r'^version:\s*(.+)$', lambda m: f'version: "{m.group(1).strip().strip(chr(34))}"', package_text, count=1, flags=re.M)
            package_text = re.sub(r'^min_os_version:\s*(.+)$', lambda m: f'min_os_version: "{m.group(1).strip().strip(chr(34))}"', package_text, count=1, flags=re.M)
        (packaging / "package.yml").write_text(package_text.rstrip() + "\n", encoding="utf-8")

        # 2) lzc-manifest.yml
        if package is not None:
            manifest_text = archive.read(manifest_name).decode("utf-8", "replace")
        else:
            runtime = dict(manifest)
            for key in (
                "lzc-sdk-version", "package", "version", "name", "description",
                "author", "license", "homepage", "locales", "permissions",
                "min_os_version", "unsupported_platforms",
            ):
                runtime.pop(key, None)
            binds = [
                b for svc in (runtime.get("services") or {}).values()
                if isinstance(svc, dict) for b in (svc.get("binds") or []) if isinstance(b, str)
            ]
            if any("/lzcapp/run/mnt/home" in b for b in binds):
                ext = runtime.get("ext_config")
                if not isinstance(ext, dict):
                    ext = {}
                if not ext.get("enable_document_access"):
                    ext["enable_document_access"] = True
                    warnings.append("旧包访问 /lzcapp/run/mnt/home，已自动添加 ext_config.enable_document_access")
                runtime["ext_config"] = ext
            manifest_text = dump_yaml(runtime)
        (packaging / "lzc-manifest.yml").write_text(manifest_text.rstrip() + "\n", encoding="utf-8")

        # 3) deploy params
        deploy_name = None
        for candidate in ("lzc-deploy-params.yml", "deploy_params.yml"):
            found = find_top(archive, candidate)
            if found:
                deploy_name = found
                break
        if deploy_name:
            (packaging / "lzc-deploy-params.yml").write_text(
                archive.read(deploy_name).decode("utf-8", "replace").rstrip() + "\n",
                encoding="utf-8",
            )

        # 4) content
        content_items = iter_content(archive)
        for rel, mode, data in content_items:
            target = content_dir / rel
            try:
                target.resolve().relative_to(content_dir.resolve())
            except ValueError:
                warnings.append(f"跳过不安全的 content 路径: {rel}")
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            try:
                os.chmod(target, mode)
            except OSError:
                pass
        if not content_items:
            (content_dir / ".gitkeep").write_text("", encoding="utf-8")

        # 5) icon
        icon_name = meta.get("icon")
        if icon_name:
            suffix = Path(icon_name).suffix or ".png"
            icon_file = f"icon{suffix}"
            (packaging / icon_file).write_bytes(archive.read(icon_name))
        else:
            icon_file = "icon.png"
            warnings.append("缺少图标：请补充 packaging/icon.png")
    finally:
        archive.close()

    # 6) lzc-build.yml
    build_yml = (
        "manifest: ./lzc-manifest.yml\n"
        "contentdir: ./content\n"
        "pkgout: ./\n"
        f"icon: ./{icon_file}\n"
    )
    (packaging / "lzc-build.yml").write_text(build_yml, encoding="utf-8")

    # 7) app.env
    images = [f"{name}={svc.get('image')}" for name, svc in (meta.get("services") or {}).items() if svc.get("image")]
    env_lines = [
        f"# apps/{app}/app.env — 由 scripts/onboard.py 生成（草稿，需人工/AI 审核）",
        f"UPSTREAM_REPO={args.repo}",
        f"PKG_ID={args.package}",
        "IMAGE_REPO=",
        "IMAGE_MODE=registry",
        "# 默认推送商店；发布权限未解决时才加 SKIP_STORE_PUBLISH=1",
        "# TODO: 根据旧包/上游镜像补全 IMAGE_REPO、TAG_PREFIX、IMAGE_TAG_PREFIX、PKG_VERSION_FROM_STATE 等",
    ]
    if images:
        env_lines.append("# 旧包服务镜像：")
        for item in images:
            env_lines.append(f"#   {item}")
    (app_dir / "app.env").write_text("\n".join(env_lines) + "\n", encoding="utf-8")

    # 8) state.json：让下一轮 CI 直接尝试发布上游最新版；旧版本作为 publishedVersion 基线
    state = {
        "lastSeenTag": "",
        "publishedVersion": meta.get("version") or "",
        "lastAction": "onboard-draft",
    }
    (app_dir / "state.json").write_text(
        json.dumps(state, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )

    # 9) README.md
    readme = (
        f"# {meta.get('name') or app}\n\n"
        f"- 上游仓库：<https://github.com/{args.repo}>\n"
        f"- 商店包 id：`{args.package}`\n"
        f"- 旧包基线版本：{meta.get('version') or '未知'}（来自旧 LPK）\n\n"
        "由 `scripts/onboard.py` 自动生成的接入草稿，请核对：\n"
        "- `app.env` 的镜像/版本映射配置\n"
        "- `packaging/` 的权限、deploy params、binds/routes\n"
        "- `smoke.sh`（当前未生成，需要按应用补充）\n"
    )
    (app_dir / "README.md").write_text(readme, encoding="utf-8")

    warnings.append("尚未生成 smoke.sh，需要按应用补充冒烟脚本")
    warnings.append("app.env 的 IMAGE_REPO 等版本/镜像映射需要人工或 AI 补全")
    emit({
        "app": app,
        "appDir": str(app_dir),
        "upstreamRepo": args.repo,
        "package": args.package,
        "oldVersion": meta.get("version"),
        "oldFormat": meta.get("format"),
        "createdFiles": sorted(str(p.relative_to(app_dir)) for p in app_dir.rglob("*") if p.is_file()),
        "detectedImages": images,
        "warnings": warnings,
    })
    return 0


# ── 子命令：check-compat ─────────────────────────────────────────────
def _collect_binds(manifest: dict) -> list[str]:
    binds = []
    for svc in (manifest.get("services") or {}).values():
        if isinstance(svc, dict):
            for bind in svc.get("binds") or []:
                if isinstance(bind, str):
                    binds.append(bind)
    return sorted(set(binds))


def _collect_routes(manifest: dict):
    app = manifest.get("application") or {}
    return sorted(map(str, app.get("routes") or []))


def _collect_upstreams(manifest: dict):
    app = manifest.get("application") or {}
    ups = []
    for up in app.get("upstreams") or []:
        if isinstance(up, dict):
            ups.append((str(up.get("location")), str(up.get("backend"))))
    return sorted(ups)


def _param_key(item: dict):
    return (
        item.get("id"),
        item.get("type"),
        item.get("default_value"),
        item.get("optional"),
    )


def _list_new_content(content_dir: Path) -> list[str]:
    if not content_dir.is_dir():
        return []
    out = []
    for path in content_dir.rglob("*"):
        if not path.is_file():
            continue
        rel = path.relative_to(content_dir).as_posix()
        if rel == ".gitkeep" or _skip_content(rel):
            continue
        out.append(rel)
    return sorted(out)


def cmd_check_compat(args) -> int:
    old = read_lpk_metadata(Path(args.old_lpk))
    app_dir = Path(args.app_dir)
    packaging = app_dir / "packaging"
    new_pkg = load_yaml_file(packaging / "package.yml") or {}
    new_manifest = load_yaml_file(packaging / "lzc-manifest.yml") or {}
    new_deploy = load_yaml_file(packaging / "lzc-deploy-params.yml") or {}
    checks: list[dict] = []

    def check(name: str, status: str, detail: str) -> None:
        checks.append({"name": name, "status": status, "detail": detail})

    def eq_check(name: str, old_val, new_val) -> None:
        if old_val in (None, "", [], {}):
            return
        if old_val == new_val:
            check(name, "ok", f"{old_val!r}")
        else:
            check(name, "error", f"旧包={old_val!r}，新包={new_val!r}")

    eq_check("package", old.get("package"), new_pkg.get("package"))
    old_app = old.get("application") or {}
    new_app = new_manifest.get("application") or {}
    eq_check("application.subdomain", old_app.get("subdomain"), new_app.get("subdomain"))
    eq_check("application.multi_instance", old_app.get("multi_instance"), new_app.get("multi_instance"))

    old_routes, new_routes = _collect_routes(old), _collect_routes(new_manifest)
    if old_routes:
        if old_routes == new_routes:
            check("application.routes", "ok", f"{len(old_routes)} 条")
        else:
            check("application.routes", "error", f"旧包={old_routes!r}，新包={new_routes!r}")
    old_ups, new_ups = _collect_upstreams(old), _collect_upstreams(new_manifest)
    if old_ups:
        if old_ups == new_ups:
            check("application.upstreams", "ok", f"{len(old_ups)} 条")
        else:
            check("application.upstreams", "error", f"旧包={old_ups!r}，新包={new_ups!r}")

    old_binds = _collect_binds({"services": old.get("services") or {}})
    new_binds = _collect_binds(new_manifest)
    missing_binds = sorted(set(old_binds) - set(new_binds))
    if missing_binds:
        check("services.binds", "error", f"新包缺少旧包 binds: {missing_binds}")
    else:
        check("services.binds", "ok", f"{len(old_binds)} 条旧 binds 均保留")

    # setup_script
    old_services = old.get("services") or {}
    new_services = new_manifest.get("services") or {}
    for svc_name, svc in old_services.items():
        old_setup = svc.get("setup_script")
        if not old_setup:
            continue
        new_setup = (new_services.get(svc_name) or {}).get("setup_script")
        if old_setup == new_setup:
            check(f"services.{svc_name}.setup_script", "ok", "保留")
        elif not new_setup:
            check(f"services.{svc_name}.setup_script", "error", "新包缺少旧包 setup_script")
        else:
            check(f"services.{svc_name}.setup_script", "error", "新包 setup_script 内容与旧包不一致")

    # deploy params
    old_params = {p["id"]: p for p in old.get("deploy_params") or [] if p.get("id")}
    new_params = {}
    for item in new_deploy.get("params") or []:
        if isinstance(item, dict) and item.get("id"):
            new_params[item["id"]] = {
                "id": item.get("id"),
                "type": item.get("type"),
                "default_value": item.get("default_value"),
                "optional": item.get("optional"),
            }
    if old_params:
        for pid, p in old_params.items():
            if pid not in new_params:
                check(f"deploy_params.{pid}", "error", "新包缺少该参数")
                continue
            new_p = new_params[pid]
            for field in ("type", "default_value", "optional"):
                if p.get(field) != new_p.get(field):
                    check(f"deploy_params.{pid}.{field}", "error", f"旧包={p.get(field)!r}，新包={new_p.get(field)!r}")
                    break
            else:
                check(f"deploy_params.{pid}", "ok", "id/type/default/optional 保留")
        extra = sorted(set(new_params) - set(old_params))
        if extra:
            check("deploy_params.extra", "warn", f"新包新增参数: {extra}")

    # content files
    old_content = set(old.get("content_files") or [])
    new_content = set(_list_new_content(packaging / "content"))
    missing_content = sorted(old_content - new_content)
    if missing_content:
        check("content.files", "error", f"新包 content 缺少旧包文件: {missing_content}")
    else:
        check("content.files", "ok", f"{len(old_content)} 个旧 content 文件均保留")

    # home access / document permissions
    home_used = any("/lzcapp/run/mnt/home" in b for b in old_binds)
    if home_used:
        ext = new_manifest.get("ext_config") or {}
        perms = new_pkg.get("permissions") or {}
        flat_perms = set(perms.get("required") or []) | set(perms.get("optional") or [])
        if not (isinstance(ext, dict) and ext.get("enable_document_access") is True):
            check("ext_config.enable_document_access", "error", "旧包访问 /lzcapp/run/mnt/home，新包未开启 document access")
        else:
            check("ext_config.enable_document_access", "ok", "已开启")
        missing_perms = sorted({"document.read", "document.write"} - flat_perms)
        if missing_perms:
            check("permissions.document", "error", f"缺少权限: {missing_perms}")
        else:
            check("permissions.document", "ok", "document.read/write 已声明")

    # old permissions subset
    old_perms = old.get("permissions")
    if isinstance(old_perms, dict):
        old_req = set(old_perms.get("required") or [])
        new_perms = new_pkg.get("permissions") or {}
        new_flat = set(new_perms.get("required") or []) | set(new_perms.get("optional") or [])
        missing = sorted(old_req - new_flat)
        if missing:
            check("permissions.old_required", "error", f"新包缺少旧包必需权限: {missing}")
        else:
            check("permissions.old_required", "ok", "旧包必需权限均保留")

    errors = [c for c in checks if c["status"] == "error"]
    warnings = [c for c in checks if c["status"] == "warn"]
    emit({
        "oldLpk": str(args.old_lpk),
        "appDir": str(app_dir),
        "ok": not errors,
        "summary": {"ok": len(checks) - len(errors) - len(warnings), "warn": len(warnings), "error": len(errors)},
        "checks": checks,
    })
    return 0 if not errors else 1


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="懒猫应用接入 / AI 巡查确定性工具集（默认输出 JSON）",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("search-store", help="搜索懒猫商店应用")
    p.add_argument("keyword")
    p.add_argument("--limit", type=int, default=10)
    p.set_defaults(func=cmd_search_store)

    p = sub.add_parser("fetch-old-lpk", help="查询历史版本并下载旧 LPK")
    p.add_argument("package")
    p.add_argument("--version")
    p.add_argument("--out", help="输出文件或目录路径（默认 pending-apps/<包id>/old/）")
    p.add_argument("--list", action="store_true", help="只列出历史版本，不下载")
    p.set_defaults(func=cmd_fetch_old_lpk)

    p = sub.add_parser("inspect-lpk", help="解析旧 LPK 的 V1/V2 元数据与内容")
    p.add_argument("lpk")
    p.set_defaults(func=cmd_inspect_lpk)

    p = sub.add_parser("scaffold", help="根据旧 LPK 生成 apps/<app>/ 接入草稿")
    p.add_argument("--app", required=True)
    p.add_argument("--repo", required=True)
    p.add_argument("--package", required=True)
    p.add_argument("--old-lpk", required=True)
    p.add_argument("--apps-dir", help="apps 目录（默认仓库根 apps/）")
    p.add_argument("--force", action="store_true")
    p.set_defaults(func=cmd_scaffold)

    p = sub.add_parser("check-compat", help="检查新 packaging 是否保留旧包平滑升级关键字段")
    p.add_argument("--old-lpk", required=True)
    p.add_argument("--app-dir", required=True)
    p.set_defaults(func=cmd_check_compat)

    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
