#!/usr/bin/env python3
"""查 App Store Connect 上的情况：各版本处理状态、测试组。只读；不打印任何人的姓名和邮箱（仓库是公开的）。
要 ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_P8 三个环境变量，和 pip install pyjwt cryptography requests。"""
import os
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

for b in get("builds", **{"filter[app]": app["id"], "sort": "-uploadedDate", "limit": 5})["data"]:
    a = b["attributes"]
    d = get(f"builds/{b['id']}/buildBetaDetail")["data"] or {"attributes": {}}
    print("版本", a["version"], "上传", a["uploadedDate"], "处理:", a["processingState"], "加密声明:", a["usesNonExemptEncryption"],
          "内部:", d["attributes"].get("internalBuildState"), "外部:", d["attributes"].get("externalBuildState"))

for g in get("betaGroups", **{"filter[app]": app["id"]})["data"]:
    a = g["attributes"]
    testers = get(f"betaGroups/{g['id']}/betaTesters", limit=200)["data"]
    builds = get(f"betaGroups/{g['id']}/builds", limit=20)["data"]
    print("测试组", a["name"], "内部" if a["isInternalGroup"] else "外部", "自动分发:", a.get("hasAccessToAllBuilds"),
          "人数:", len(testers), [t["attributes"].get("state") for t in testers], "版本:", [x["attributes"]["version"] for x in builds])

for v in get(f"apps/{app['id']}/appStoreVersions", limit=5)["data"]:
    a = v["attributes"]
    print("商店版本", a["versionString"], a.get("appVersionState") or a.get("appStoreState"))
