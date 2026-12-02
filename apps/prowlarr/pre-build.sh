#!/usr/bin/env bash
# apps/prowlarr/pre-build.sh — 把 Prowlarr 的四段版本号映射为商店接受的 semver。
#
# 上游 tag/镜像版本形如 3.1.0.5799（四段），商店要求合法 semver；
# 映射规则：a.b.c.d → a.b.c-d（例如 3.1.0.5799 → 3.1.0-5799）。
# 这样既保留上游 a.b.c 语义，又能按第四段单调递增；已是 semver 的版本原样保留。
set -euo pipefail

UPVER="${UPSTREAM_VERSION:?缺少 UPSTREAM_VERSION}"
: "${APP_DIR:?缺少 APP_DIR}"
PKG_DIR="$APP_DIR/packaging"

NEW_VERSION="$(python3 - "$UPVER" <<'PY'
import re, sys
v = sys.argv[1]
m = re.fullmatch(r"(\d+\.\d+\.\d+)\.(\d+)", v)
print(f"{m.group(1)}-{m.group(2)}" if m else v)
PY
)"

sed -i -E "s/^version: .*/version: \"$NEW_VERSION\"/" "$PKG_DIR/package.yml"
grep -q "^version: \"$NEW_VERSION\"" "$PKG_DIR/package.yml" \
  || { echo "pre-build: 版本号写入失败" >&2; exit 1; }

printf '%s' "$NEW_VERSION" > "$APP_DIR/.version"
echo "pre-build: 包版本 $NEW_VERSION（上游 $UPVER）" >&2
