#!/usr/bin/env python3
"""查 App Store Connect 上的情况：各版本处理状态、测试组。默认只读；--reinvite 给还没接受的内部测试员重发邀请。不打印任何人的姓名和邮箱（仓库是公开的）。
要 ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_P8 三个环境变量，和 pip install pyjwt cryptography requests。"""
import os
import sys
import time

import jwt
import requests

BUNDLE = "com.miaow.remote"
now = int(time.time())
token = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
                   os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})


def get(path, **params):
    r = requests.get("https://api.appstoreconnect.apple.com/v1/" + path, params=params,
                     headers={"Authorization": "Bearer " + token}, timeout=30)
    if not r.ok:
        print(path, r.status_code, [(e.get("code"), e.get("detail")) for e in r.json().get("errors", [])])
        return {"data": []}
    return r.json()


app = get("apps", **{"filter[bundleId]": BUNDLE})["data"][0]
print("App:", app["attributes"]["name"], app["attributes"]["primaryLocale"])
print("商店版本 链接: https://apps.apple.com/app/id" + app["id"])

for b in get("builds", **{"filter[app]": app["id"], "sort": "-uploadedDate", "limit": 12})["data"]:
    a = b["attributes"]
    d = get(f"builds/{b['id']}/buildBetaDetail")["data"] or {"attributes": {}}
    print("版本", a["version"], "上传", a["uploadedDate"], "处理:", a["processingState"], "加密声明:", a["usesNonExemptEncryption"],
          "内部:", d["attributes"].get("internalBuildState"), "外部:", d["attributes"].get("externalBuildState"))
    # 用哪个 SDK 编的：27.1 以下的包在 iPhone Duo 上进兼容模式（整个放大、旁边多出系统的旋转按钮）
    for x in get(f"builds/{b['id']}", include="buildBundles").get("included", []):
        print("版本", a["version"], "SDK:", x["attributes"].get("sdkBuild"), "Xcode/平台:", x["attributes"].get("platformBuild"))

for g in get("betaGroups", **{"filter[app]": app["id"]})["data"]:
    a = g["attributes"]
    testers = get(f"betaGroups/{g['id']}/betaTesters", limit=200)["data"]
    builds = get(f"betaGroups/{g['id']}/builds", limit=20)["data"]
    print("测试组", a["name"], "内部" if a["isInternalGroup"] else "外部", "自动分发:", a.get("hasAccessToAllBuilds"),
          "人数:", len(testers), [t["attributes"].get("state") for t in testers], "版本:", [x["attributes"]["version"] for x in builds])

    # 只印邮箱 @ 后面的部分，看邀请发到哪种邮箱；和后台用户是不是同一个人
    accounts = get("users", limit=100)["data"]
    users = {(u["attributes"].get("username") or "").lower(): u["attributes"].get("roles") for u in accounts}
    for t in testers:
        mail = (t["attributes"].get("email") or "").lower()
        print("测试组 成员邮箱 @" + mail.split("@")[-1], "后台用户:", users.get(mail), "邀请方式:", t["attributes"].get("inviteType"))
    print("测试组 后台用户:", [("@" + m.split("@")[-1], r) for m, r in users.items()])
    # --add-domain me.com：把后台用户里邮箱是这个域名的人加进内部测试组（邮箱不写进公开仓库和日志）
    if "--add-domain" in sys.argv and a["isInternalGroup"]:
        want = "@" + sys.argv[sys.argv.index("--add-domain") + 1]
        # 苹果只让这几种职能参加内部测试；都不是的话改成其中权限最小的“营销”
        for u in accounts:
            if (u["attributes"].get("username") or "").lower().endswith(want) and not set(u["attributes"].get("roles") or []) & {
                    "ACCOUNT_HOLDER", "ADMIN", "APP_MANAGER", "DEVELOPER", "MARKETING"}:
                r = requests.patch("https://api.appstoreconnect.apple.com/v1/users/" + u["id"], timeout=30,
                                   headers={"Authorization": "Bearer " + token},
                                   json={"data": {"type": "users", "id": u["id"], "attributes": {"roles": ["MARKETING"]}}})
                print("测试组 职能改成营销", want, r.status_code, "" if r.ok else [(e.get("code"), e.get("detail")) for e in r.json().get("errors", [])])
        have = {(t["attributes"].get("email") or "").lower() for t in testers}
        for mail in users:
            if not mail.endswith(want) or mail in have:
                continue
            r = requests.post("https://api.appstoreconnect.apple.com/v1/betaTesters", timeout=30,
                              headers={"Authorization": "Bearer " + token},
                              json={"data": {"type": "betaTesters", "attributes": {"email": mail},
                                             "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": g["id"]}]}}}})
            print("测试组 加入", want, r.status_code, "" if r.ok else [(e.get("code"), e.get("title")) for e in r.json().get("errors", [])])
    if "--reinvite" in sys.argv and a["isInternalGroup"]:
        for t in testers:
            if t["attributes"].get("state") in ("INVITED", "NOT_INVITED"):
                r = requests.post("https://api.appstoreconnect.apple.com/v1/betaTesterInvitations", timeout=30,
                                  headers={"Authorization": "Bearer " + token},
                                  json={"data": {"type": "betaTesterInvitations", "relationships": {
                                      "app": {"data": {"type": "apps", "id": app["id"]}},
                                      "betaTester": {"data": {"type": "betaTesters", "id": t["id"]}}}}})
                print("测试组 重发邀请:", r.status_code, "" if r.ok else [(e.get("code"), e.get("detail")) for e in r.json().get("errors", [])])

for v in get(f"apps/{app['id']}/appStoreVersions", limit=5)["data"]:
    a = v["attributes"]
    print("商店版本", a["versionString"], a.get("appVersionState") or a.get("appStoreState"))
    # 联系人只说填没填，不印内容
    rd = (get(f"appStoreVersions/{v['id']}/appStoreReviewDetail").get("data") or {}).get("attributes") or {}
    print("商店版本 审核联系人:", {k: bool(rd.get(k)) for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")},
          "需要登录:", rd.get("demoAccountRequired"), "审核说明:", len(rd.get("notes") or ""), "字，内容版权:", app["attributes"].get("contentRightsDeclaration"))
    build = get(f"appStoreVersions/{v['id']}/build").get("data")
    print("商店版本 选的构建:", build and build["attributes"]["version"])
    for l in get(f"appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]:
        n = {}
        for st in get(f"appStoreVersionLocalizations/{l['id']}/appScreenshotSets")["data"]:
            shots = get(f"appScreenshotSets/{st['id']}/appScreenshots")["data"]
            n[st["attributes"]["screenshotDisplayType"]] = [f"{x['attributes']['fileName'].split('.')[0]}:{(x['attributes'].get('assetDeliveryState') or {}).get('state')}" for x in shots]
        print("商店版本", l["attributes"]["locale"], "介绍", len(l["attributes"].get("description") or ""), "字，截图", n)

# --try-names "A|B"：英文商店名按顺序试，第一个苹果肯收的就用（草稿，随时能改）
if "--try-names" in sys.argv:
    H = {"Authorization": "Bearer " + token}
    for i in get(f"apps/{app['id']}/appInfos")["data"]:
        for l in get(f"appInfos/{i['id']}/appInfoLocalizations")["data"]:
            print("App: 商店名", l["attributes"]["locale"], l["attributes"]["name"])
            if l["attributes"]["locale"] != "en-US":
                continue
            for name in sys.argv[sys.argv.index("--try-names") + 1].split("|"):
                r = requests.patch("https://api.appstoreconnect.apple.com/v1/appInfoLocalizations/" + l["id"], timeout=30, headers=H,
                                   json={"data": {"type": "appInfoLocalizations", "id": l["id"], "attributes": {"name": name}}})
                print("App: 试英文名", name, r.status_code, "" if r.ok else [e.get("detail") for e in r.json().get("errors", [])])
                if r.ok:
                    break
