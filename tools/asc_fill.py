#!/usr/bin/env python3
"""把 App Store 草稿里不涉及个人信息的几项填好：年龄分级、免费、上架地区、版权。不提交审核，可以重复跑。
要 ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_P8 三个环境变量，和 pip install pyjwt cryptography requests。"""
import os
import sys
import time

import jwt
import requests

BUNDLE = "com.miaow.remote"
SKIP = {"CHN"}      # 中国大陆要先有 ICP 备案号，有了再开
now = int(time.time())
H = {"Authorization": "Bearer " + jwt.encode(
    {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
    os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})}
failed = False


def call(method, path, body=None, what="", **params):
    global failed
    r = requests.request(method, "https://api.appstoreconnect.apple.com/" + path, headers=H, params=params, json=body, timeout=60)
    if method != "GET" or not r.ok:
        errs = [] if r.ok else [(e.get("code"), e.get("detail")) for e in r.json().get("errors", [])]
        print(what or path, r.status_code, errs or "")
        failed |= not r.ok and method != "GET"
    return r.json() if r.ok and r.content else {}


app = call("GET", "v1/apps", **{"filter[bundleId]": BUNDLE})["data"][0]["id"]

# ---------- 年龄分级：遥控器，什么都没有 ----------
FREQ = ["alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons", "medicalOrTreatmentInformation",
        "profanityOrCrudeHumor", "sexualContentGraphicAndNudity", "sexualContentOrNudity", "horrorOrFearThemes",
        "matureOrSuggestiveThemes", "violenceCartoonOrFantasy", "violenceRealistic", "violenceRealisticProlongedGraphicOrSadistic"]
for info in call("GET", f"v1/apps/{app}/appInfos")["data"]:
    if (info["attributes"].get("state") or info["attributes"].get("appStoreState")) in ("READY_FOR_DISTRIBUTION", "READY_FOR_SALE"):
        continue
    d = call("GET", f"v1/appInfos/{info['id']}/ageRatingDeclaration")["data"]
    fields = d["attributes"]
    # 这几项不是“有没有”的问题，不动：儿童类别、另外指定的分级、说明网址、韩国分级编号
    other = [k for k in fields if "verride" in k or "Url" in k or "Number" in k or k == "kidsAgeBand"]
    want = {k: ("NONE" if k in FREQ else False) for k in fields if k not in other}
    print("年龄分级 要填的:", want, "不动:", other)
    call("PATCH", "v1/ageRatingDeclarations/" + d["id"], {"data": {"type": "ageRatingDeclarations", "id": d["id"], "attributes": want}}, "年龄分级")

# ---------- 免费 ----------
free = [p for p in call("GET", f"v1/apps/{app}/appPricePoints", **{"filter[territory]": "USA", "limit": 200})["data"]
        if float(p["attributes"]["customerPrice"]) == 0]
call("POST", "v1/appPriceSchedules", {
    "data": {"type": "appPriceSchedules", "relationships": {
        "app": {"data": {"type": "apps", "id": app}},
        "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
        "manualPrices": {"data": [{"type": "appPrices", "id": "${free}"}]}}},
    "included": [{"type": "appPrices", "id": "${free}", "attributes": {"startDate": None},
                  "relationships": {"appPricePoint": {"data": {"type": "appPricePoints", "id": free[0]["id"]}}}}]}, "免费")

# ---------- 上架地区：除了 SKIP 全部 ----------
lands = [t["id"] for t in call("GET", "v1/territories", limit=200)["data"]]
have = call("GET", f"v1/apps/{app}/appAvailabilityV2").get("data")
if have:
    rows = call("GET", f"v2/appAvailabilities/{have['id']}/territoryAvailabilities", include="territory", limit=200)["data"]
    for t in rows:
        land = t["relationships"]["territory"]["data"]["id"]
        on = land not in SKIP
        if t["attributes"]["available"] != on:
            call("PATCH", "v1/territoryAvailabilities/" + t["id"],
                 {"data": {"type": "territoryAvailabilities", "id": t["id"], "attributes": {"available": on}}}, f"地区 {land} → {on}")
    print("地区 已有", len(rows), "个，关着的:", sorted(SKIP))
else:
    call("POST", "v2/appAvailabilities", {
        "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": True}, "relationships": {
            "app": {"data": {"type": "apps", "id": app}},
            "territoryAvailabilities": {"data": [{"type": "territoryAvailabilities", "id": "${%s}" % t} for t in lands]}}},
        "included": [{"type": "territoryAvailabilities", "id": "${%s}" % t, "attributes": {"available": t not in SKIP},
                      "relationships": {"territory": {"data": {"type": "territories", "id": t}}}} for t in lands]},
         f"地区 {len(lands)} 个，关着 {sorted(SKIP)}")

# ---------- 版权 ----------
for v in call("GET", f"v1/apps/{app}/appStoreVersions", limit=1)["data"]:
    call("PATCH", "v1/appStoreVersions/" + v["id"],
         {"data": {"type": "appStoreVersions", "id": v["id"], "attributes": {"copyright": f"{time.gmtime().tm_year} MIAOW"}}}, "版权")
sys.exit(failed)
