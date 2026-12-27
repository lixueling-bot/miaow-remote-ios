#!/usr/bin/env python3
"""把 1.0.0 这样的草稿交给苹果审核：选最新构建 → 设成审核通过后手动发布（加 --auto：通过后自动上架）→ 提交。
不带 --go 只检查、不改任何东西。--withdraw：把还在排队等审的那次撤下来（已经开始审或已通过就不动），好换成新版本。缺审核联系人或内容版权就停下，不提交（这两样由账号本人在网页上填）。
App 隐私没发布时苹果会拒绝提交，原因会印出来。不打印联系人内容（日志是公开的）。
要 ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_P8 三个环境变量，和 pip install pyjwt cryptography requests。"""
import os
import sys
import time

import jwt
import requests

BUNDLE = "com.miaow.remote"
GO = "--go" in sys.argv
WITHDRAW = "--withdraw" in sys.argv
AUTO = "--auto" in sys.argv
now = int(time.time())
H = {"Authorization": "Bearer " + jwt.encode(
    {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
    os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})}


def call(method, path, body=None, **params):
    r = requests.request(method, "https://api.appstoreconnect.apple.com/v1/" + path, headers=H, params=params, json=body, timeout=60)
    if not r.ok:
        for e in r.json().get("errors", []):
            print("提交: 苹果拒绝", path.split("/")[0], r.status_code, e.get("code"), e.get("detail"))
            for where, more in ((e.get("meta") or {}).get("associatedErrors") or {}).items():
                print("提交:  ", where.split("/")[2] if where.count("/") > 1 else where, [(m.get("code"), m.get("detail")) for m in more])
        sys.exit(1)
    return r.json() if r.content else {}


app = call("GET", "apps", **{"filter[bundleId]": BUNDLE})["data"][0]
ver = call("GET", f"apps/{app['id']}/appStoreVersions", limit=1)["data"][0]
name, state = ver["attributes"]["versionString"], ver["attributes"]["appStoreState"]
if WITHDRAW:
    subs = call("GET", "reviewSubmissions", **{"filter[app]": app["id"], "filter[platform]": "IOS", "filter[state]": "WAITING_FOR_REVIEW"})["data"]
    if state != "WAITING_FOR_REVIEW" or len(subs) != 1:
        print("提交: 没有撤，版本", name, state, "，排队中的提交单", len(subs), "个")
        sys.exit(1)
    call("PATCH", "reviewSubmissions/" + subs[0]["id"], {"data": {"type": "reviewSubmissions", "id": subs[0]["id"], "attributes": {"canceled": True}}})
    for _ in range(12):       # 撤下来要等苹果处理一会儿
        time.sleep(5)
        state = call("GET", "appStoreVersions/" + ver["id"])["data"]["attributes"]["appStoreState"]
        if state != "WAITING_FOR_REVIEW":
            break
    print("提交: 已撤下", name, "，现在是", state)
    sys.exit()

builds = call("GET", "builds", **{"filter[app]": app["id"], "filter[preReleaseVersion.version]": name, "sort": "-uploadedDate", "limit": 1})["data"]
build = builds[0] if builds else None
contact = (call("GET", f"appStoreVersions/{ver['id']}/appStoreReviewDetail").get("data") or {}).get("attributes") or {}

missing = []
if state not in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED"):
    missing.append(f"版本状态是 {state}，不能提交")
if not build or build["attributes"]["processingState"] != "VALID" or build["attributes"]["expired"]:
    missing.append("最新构建还没处理好")
if not all(contact.get(k) for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")):
    missing.append("审核联系人没填齐")
if not contact.get("notes"):
    missing.append("没有审核说明")
if not app["attributes"].get("contentRightsDeclaration"):
    missing.append("内容版权没选")
print("提交: 版本", name, state, "最新构建:", build and (build["attributes"]["version"], build["attributes"]["processingState"]), "还缺:", missing or "没有")
if missing:
    sys.exit(1 if GO else 0)
if not GO:
    sys.exit()

call("PATCH", "appStoreVersions/" + ver["id"], {"data": {"type": "appStoreVersions", "id": ver["id"],
     "attributes": {"releaseType": "AFTER_APPROVAL" if AUTO else "MANUAL"},
     "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
print("提交: 选好构建", build["attributes"]["version"], "，审核通过后自动上架" if AUTO else "，审核通过后手动发布")

# 上次没交成的会留下一个空的提交单，接着用
subs = call("GET", "reviewSubmissions", **{"filter[app]": app["id"], "filter[platform]": "IOS", "filter[state]": "READY_FOR_REVIEW"})["data"]
sub = subs[0] if subs else call("POST", "reviewSubmissions", {"data": {
    "type": "reviewSubmissions", "attributes": {"platform": "IOS"},
    "relationships": {"app": {"data": {"type": "apps", "id": app["id"]}}}}})["data"]
if not call("GET", f"reviewSubmissions/{sub['id']}/items")["data"]:
    call("POST", "reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
        "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub["id"]}},
        "appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver["id"]}}}}})
done = call("PATCH", "reviewSubmissions/" + sub["id"], {"data": {"type": "reviewSubmissions", "id": sub["id"], "attributes": {"submitted": True}}})
print("提交: 已提交，状态", done["data"]["attributes"]["state"])
