#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
source ./app.env
VERSION="${2:?missing LPK version}"
IMAGE_TAG="${IMAGE_TAG:-v$VERSION}"
WORK="$(mktemp -d)"
compose=(docker compose -p "plane-smoke-$$" -f "$WORK/compose.json")
cleanup() {
  if [ -f "$WORK/compose.json" ]; then
    "${compose[@]}" down --volumes --remove-orphans >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

tar -xf "$PKG_ID-v$VERSION.lpk" -C "$WORK" manifest.yml
mkdir -p "$WORK/var/pgdata"

PYTHON=python3
if ! "$PYTHON" -c 'import yaml' 2>/dev/null; then
  python3 -m venv "$WORK/venv"
  PYTHON="$WORK/venv/bin/python"
  "$PYTHON" -m pip -q install 'PyYAML==6.0.2'
fi

"$PYTHON" - "$WORK" "$PKG_ID" "$IMAGE_TAG" "${REGISTRY_IMAGES[@]}" <<'PY'
import json
import os
import pathlib
import re
import secrets
import shlex
import subprocess
import sys

import yaml

work = pathlib.Path(sys.argv[1])
package, tag = sys.argv[2:4]
sources = dict(entry.replace("{tag}", tag).split("=", 1) for entry in sys.argv[4:])
manifest = yaml.safe_load((work / "manifest.yml").read_text())
route = manifest["application"]["routes"][0]
proxy, proxy_port = route.split("http://", 1)[1].split(f".{package}.lzcapp:")
services, volumes, image_configs, test_secrets = {}, {}, {}, {}
inspect = ["docker", "image", "inspect", "--format", "{{json .Config}}"]


def render(value):
    value = value.replace("{{ .S.AppDomain }}", "plane.example.test")
    value = re.sub(r'{{ stable_secret "([\w-]+)"(?: \| urlquery)? }}',
                   lambda match: test_secrets.setdefault(match[1], secrets.token_hex(24)), value)
    if "{{" in value:
        raise ValueError(f"Unsupported manifest template: {value}")
    return value.replace("$", "$$")


for name, service in manifest["services"].items():
    image = service["image"]
    if image not in image_configs:
        # Validate the release image from the LPK, with an upstream fallback when the
        # official repository requires a box credential or is still propagating it.
        image_configs[image] = image
        if os.environ.get("DRY_RUN") == "1":
            image_configs[image] = sources[name]
        elif image.startswith("registry.lazycat.cloud/") and subprocess.run(
            ["timeout", "40", "docker", "pull", "-q", image], stdout=subprocess.DEVNULL, check=False
        ).returncode:
            image_configs[image] = sources[name]
        resolved = image_configs[image]
        if subprocess.run(inspect + [resolved], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            subprocess.run(["docker", "pull", "-q", "--platform", "linux/amd64", resolved], check=True)
    image = image_configs[image]
    config = {
        "image": image,
        "environment": {key: render(val) for key, val in service.get("environment", {}).items()},
        "networks": {"default": {"aliases": [f"{name}.{package}.lzcapp"]}},
        "depends_on": {
            dep: {"condition": "service_healthy" if "healthcheck" in manifest["services"][dep]
                  else "service_started"}
            for dep in service.get("depends_on", [])
        },
    }
    for key in ("healthcheck", "user"):
        if key in service:
            config[key] = service[key]
    for bind in service.get("binds", []):
        source, target = bind.split(":", 1)
        volume = pathlib.PurePosixPath(source).name
        volumes[volume] = {}
        config.setdefault("volumes", []).append(f"{volume}:{target}")
    if "command" in service:
        config["command"] = shlex.split(render(service["command"]))
    if "setup_script" in service:
        original = json.loads(subprocess.check_output(inspect + [image], text=True))
        config["entrypoint"] = ["/bin/sh", "-ec", render(service["setup_script"]) + '\nexec "$${@}"', "setup"]
        config["command"] = (original.get("Entrypoint") or []) + (original.get("Cmd") or [])
    services[name] = config

services[proxy]["ports"] = [f"127.0.0.1::{proxy_port.rstrip('/')}"]
services["plane-postgres"].setdefault("volumes", []).append(f"{work}/var/pgdata:/lzcapp/var/pgdata:ro")
(work / "compose.json").write_text(json.dumps({"services": services, "volumes": volumes}))
PY

# A legacy data directory must stop PostgreSQL before it initializes a fresh database.
printf '16\n' > "$WORK/var/pgdata/PG_VERSION"
if timeout 45 "${compose[@]}" run --rm --no-deps plane-postgres > "$WORK/legacy.log" 2>&1 ||
   ! grep -q 'Legacy Plane database found' "$WORK/legacy.log"; then
  cat "$WORK/legacy.log" >&2
  exit 1
fi
rm "$WORK/var/pgdata/PG_VERSION"

if ! "${compose[@]}" up -d --pull never --wait --wait-timeout 360; then
  if api_container="$("${compose[@]}" ps -aq api)" && [ -n "$api_container" ]; then
    docker inspect --format '{{json .State.Health}}' "$api_container" >&2 || true
  fi
  "${compose[@]}" logs --tail 80 >&2
  exit 1
fi
address="$("${compose[@]}" port plane 80)"
origin="http://$address"
curl --fail --silent --show-error --retry 8 --retry-all-errors --max-time 10 "$origin/" >/dev/null
curl --fail --silent --show-error --max-time 10 "$origin/god-mode/" >/dev/null
curl --fail --silent --show-error --max-time 10 "$origin/api/instances/" |
  "$PYTHON" -c 'import json,sys; assert json.load(sys.stdin)["instance"]["id"]'

# Confirm the API created the bucket and a signed download goes through the proxy.
url="$("${compose[@]}" exec -T api python - "$origin" <<'PY'
import os
import sys

import boto3
from botocore.config import Config

bucket = os.environ["AWS_S3_BUCKET_NAME"]
key = "plane-smoke.txt"
boto3.client("s3", endpoint_url=os.environ["AWS_S3_ENDPOINT_URL"]).put_object(
    Bucket=bucket, Key=key, Body=b"plane-smoke"
)
print(boto3.client("s3", endpoint_url=sys.argv[1], config=Config(signature_version="s3v4")).generate_presigned_url(
    "get_object", Params={"Bucket": bucket, "Key": key}, ExpiresIn=60
))
PY
)"
[ "$(curl --fail --silent --show-error --max-time 10 "$url")" = plane-smoke ]
echo "Plane $VERSION smoke passed"
