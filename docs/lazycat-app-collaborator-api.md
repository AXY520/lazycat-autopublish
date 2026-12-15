# 懒猫开发者平台「应用协作者」API 文档

抓包来源：`https://developer.lazycat.cloud/manage/#/collaborator`（页面「协作者应用」→「加入协作者」弹窗）。
所有操作均可直接通过 HTTP API 完成，不需要浏览器。

> 本仓库用法：`scripts/join_collaborator.py --package <包id>`（先查后加、复核、限速 1.5s），
> `--check` 只查询不写。CI 里 token 来自 `lzc-cli appstore login` 写入的
> `~/.config/lazycat/box-config.json`，或环境变量 `LZC_CLI_TOKEN`。
> 默认策略不变：新接入应用先 `SKIP_STORE_PUBLISH=1`，维护者确认后再开启商店发布；
> 是否在流水线自动调用加入协作者由维护者决定，不要擅自开启。

> 请求纪律：**一次只发一个请求，请求之间至少间隔 1.5 秒**；先把参数（token、目标应用 id）准备好再发写请求；4xx 不要重试；不要在聊天/日志/响应中回显 token。

## 1. 认证

- 请求头：`X-User-Token: <开发者 token>`
- token 来源（与 `lzc-cli` 相同）：
  1. 环境变量 `LZC_CLI_TOKEN`
  2. `~/.config/lazycat/box-config.json` 的 `token` 字段（由 `lzc-cli appstore login` 写入）

```bash
TOKEN=$(python3 -c 'import json,os;print(json.load(open(os.path.expanduser("~/.config/lazycat/box-config.json")))["token"])')
```

## 2. 核心语义

- **加入协作者 = 当前 token 对应的开发者账号主动申请成为目标应用的协作者**，调用后立即生效（页面提示「加入成功」）。
- 平台**没有**「作者给其他账号添加协作者」的接口。要给某个开发者账号添加某应用，必须用**那个账号的 token** 调用 `collaborator/create`。
- 一个应用可以有多个协作者，写入后应用的 `developer_ids`（逗号分隔字符串）包含当前开发者 id。
- 应用作者本人或已是协作者调用 `create` 会返回 `403 {"code":403,"message":"you are already a developer of <package>"}`。
- 退出协作者只能退出自己（DELETE 同样作用于当前 token 身份），**不可撤销**。

## 3. 接口清单

Base：`https://appstore.api.lazycat.cloud/api/v3/developer`

| 操作 | 方法 | 路径 | 认证 |
| --- | --- | --- | --- |
| 当前开发者信息 | GET | `/user/info` | 需要 |
| 我的协作者应用列表 | GET | `/app/list` | 需要 |
| 应用详情 | GET | `/app/{app_id}` | 需要 |
| **加入协作者** | POST | `/app/{app_id}/collaborator/create` | 需要，**空 body** |
| 退出协作者 | DELETE | `/app/{app_id}/collaborator/remove` | 需要 |

搜索接口（无需登录）：

| 操作 | 方法 | URL |
| --- | --- | --- |
| 搜索应用 | GET | `https://search.lazycat.cloud/api/v1/app?keyword=<kw>&page=0&size=10` |

### 3.1 当前开发者信息

```bash
curl -sS 'https://appstore.api.lazycat.cloud/api/v3/developer/user/info' \
  -H "X-User-Token: $TOKEN" -H 'Accept: application/json'
```

响应（扁平对象）：

```json
{
  "id": 179,
  "nickname": "xxx",
  "github_username": "xxx",
  "status": 1
}
```

`id` 即后文用于判断协作者关系的开发者 id。

### 3.2 搜索应用（无需登录）

```bash
curl -sS 'https://search.lazycat.cloud/api/v1/app?keyword=LibreChat&page=0&size=10' \
  -H 'Accept: application/json'
```

响应：

```json
{
  "errorCode": 0,
  "message": "ok",
  "data": {
    "items": [
      {
        "id": 5029,
        "package": "cloud.lazycat.app.librechat",
        "developer_ids": "179",
        "status": 1,
        "information": { "name": "LibreChat" },
        "create_user": { "developer_id": 290, "id": 1, "username": "u30387910" }
      }
    ],
    "keyword": "LibreChat",
    "page": 0,
    "size": 10,
    "total": 2
  }
}
```

- 关键词可能命中多个应用（例如 `LibreChat` 同时命中 LibreChat 和 Free LLM Gateway），需按 `package` 精确筛选或改用应用详情接口。
- `developer_ids` 为逗号分隔字符串；空则为 `""` 或 `null`。

### 3.3 我的协作者应用列表

```bash
curl -sS 'https://appstore.api.lazycat.cloud/api/v3/developer/app/list?sort=-id&page=0&size=20&developer_type=1' \
  -H "X-User-Token: $TOKEN" -H 'Accept: application/json'
```

查询参数：

- `sort=-id`（默认按 id 倒序）
- `page`（从 0 开始）、`size`
- `developer_type`：`0` = 我创建的应用；`1` = 协作者应用（页面「协作者应用」）；`2` = 应用搜索
- `seek=<keyword>`（可选，按关键词筛选）
- 其他可选：`review_status`、`filters`（JSON，如 `["status",d]`）、`is_incentived`、`first_audit_at_start` / `first_audit_at_end`

响应：

```json
{ "items": [ { "id": 6575, "package": "...", "name": null, "developer_ids": "179,5", "status": 1, "create_user": 1, "version": "..." } ], "page": 0, "size": 20, "total": 170 }
```

### 3.4 应用详情

```bash
curl -sS 'https://appstore.api.lazycat.cloud/api/v3/developer/app/6575' \
  -H "X-User-Token: $TOKEN" -H 'Accept: application/json'
```

响应为扁平对象，含 `id`、`package`、`developer_ids`、`status`、`version` 等。判断当前开发者 id 是否在 `developer_ids` 中：

```python
"179" in [x.strip() for x in (app.get("developer_ids") or "").split(",") if x.strip()]
```

### 3.5 加入协作者（写操作）

```bash
curl -sS -X POST 'https://appstore.api.lazycat.cloud/api/v3/developer/app/6363/collaborator/create' \
  -H "X-User-Token: $TOKEN" -H 'Accept: application/json'
```

- **空 body**（不要传 JSON），与浏览器请求一致。
- 成功：HTTP 200，`{"message": "..."}`（页面文案「加入成功」）。
- 已是开发者/协作者：HTTP 403 `{"code":403,"message":"you are already a developer of <package>"}`。
- token 失效/无权限：401/403（message 非 already a developer）→ 重新 `lzc-cli appstore login`。

### 3.6 退出协作者（写操作，不可撤销）

```bash
curl -sS -X DELETE 'https://appstore.api.lazycat.cloud/api/v3/developer/app/6363/collaborator/remove' \
  -H "X-User-Token: $TOKEN" -H 'Accept: application/json'
```

## 4. 推荐的加入流程（先准备再请求）

1. 读取 token，确认当前开发者身份：`GET /user/info` → 得到 `dev_id`。
2. 确定目标应用：
   - 已知 `app_id`：直接下一步；
   - 已知 `package` 或关键词：`GET https://search.lazycat.cloud/api/v1/app`，必须唯一命中（多命中则列出候选，改用 `package` 或 `id`）。
3. `GET /app/{app_id}`，读取 `package` 与 `developer_ids`。
4. 若 `dev_id` 已在 `developer_ids` 中：直接结束，**不发 POST**。
5. 发 `POST /app/{app_id}/collaborator/create`（空 body，带 `X-User-Token`）。
6. 间隔 ≥1.5s 后 `GET /app/{app_id}` 复核 `developer_ids` 已包含 `dev_id`；未包含则稍后再查，**不要立刻重发 POST**。

整个过程所有请求串行，每步间隔至少 1.5 秒。批量加入多个应用时逐个应用依次执行，不要并行发请求。

## 5. 错误码速查

| HTTP | 响应 | 含义 / 处理 |
| --- | --- | --- |
| 200 | `{"message":"..."}` | 成功 |
| 403 | `{"code":403,"message":"you are already a developer of <package>"}` | 已是该应用开发者/协作者，无需重试 |
| 401 / 403（其他 message） | — | token 失效或无权限：重新登录或换 token |
| 其他 4xx | — | 参数/状态错误，核对 app id，不要重试 |
| 5xx / 网络错误 | — | 等几十秒后最多手动重试一次 |

## 6. 最小 Python 参考实现

```python
import json, os, time, urllib.request

API = "https://appstore.api.lazycat.cloud/api/v3/developer"
SEARCH = "https://search.lazycat.cloud/api/v1"

def token():
    t = (os.environ.get("LZC_CLI_TOKEN") or "").strip()
    if t:
        return t
    with open(os.path.expanduser("~/.config/lazycat/box-config.json")) as f:
        return json.load(f)["token"].strip()

def call(method, url, tok=None, params=None):
    if params:
        from urllib.parse import urlencode
        url += "?" + urlencode(params)
    headers = {"Accept": "application/json"}
    if tok:
        headers["X-User-Token"] = tok
    req = urllib.request.Request(url, headers=headers, method=method)
    time.sleep(1.5)  # 串行限速
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()

def join_app(app_id):
    tok = token()
    st, body = call("GET", f"{API}/user/info", tok)
    if st != 200:
        raise SystemExit(f"user/info failed: {st} {body}")
    dev_id = str(json.loads(body)["id"])

    st, body = call("GET", f"{API}/app/{app_id}", tok)
    if st != 200:
        raise SystemExit(f"app detail failed: {st} {body}")
    app = json.loads(body)
    ids = [x.strip() for x in (app.get("developer_ids") or "").split(",") if x.strip()]
    if dev_id in ids:
        print("already collaborator")
        return

    st, body = call("POST", f"{API}/app/{app_id}/collaborator/create", tok)
    if st != 200:
        if st == 403 and "already a developer" in body:
            print("already developer")
            return
        raise SystemExit(f"create failed: {st} {body}")
    print("joined:", app.get("package"), body)
```
