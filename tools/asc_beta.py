#!/usr/bin/env python3
"""TestFlight 外部测试：把朋友加进外部测试组，把最新构建送去苹果的测试版审核。可以重复跑。
仓库、输入和日志都是公开的，所以邮箱先加密再传进来：
  asc_beta.py key          印出加密用的公钥
  asc_beta.py team:<密文>  请进后台当“营销”（只看得到这个 App），对方接受后再跑一次就加进内部测试组，不用等审核
  asc_beta.py <密文>       解开邮箱，加进外部测试组。密文用 seal() 做：python3 -c 'import asc_beta; ...'
联系人从商店版本的审核联系人抄过来，不打印。
要 ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_P8 三个环境变量，和 pip install pyjwt cryptography requests。"""
import base64
import os
import sys
import time

from cryptography.hazmat.primitives import hashes, serialization as ser
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

BUNDLE = "com.miaow.remote"
GROUP = "MIAOW Friends"
POINT = (ser.Encoding.X962, ser.PublicFormat.CompressedPoint)
ABOUT = {
    "en-US": "MIAOW turns your iPhone or iPad into a remote control for the MIAOW music player on your Mac or PC. No player yet? Tap the small word \"Demo\" at the very bottom of the first screen.",
    "zh-Hans": "MIAOW 把 iPhone 和 iPad 变成电脑上 MIAOW 播放器的遥控器。还没有播放器？点第一页最底下的小字“演示”。",
    "zh-Hant": "MIAOW 把 iPhone 和 iPad 變成電腦上 MIAOW 播放器的遙控器。還沒有播放器？點第一頁最底下的小字「演示」。",
}


def box(shared, first):
    return AESGCM(HKDF(hashes.SHA256(), 32, None, b"miaow-tester" + first).derive(shared))


def seal(public, text):
    """在自己电脑上用：public = key 那步印出来的公钥"""
    me = ec.generate_private_key(ec.SECP256R1())
    first = me.public_key().public_bytes(*POINT)
    them = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), base64.urlsafe_b64decode(public))
    return base64.urlsafe_b64encode(first + box(me.exchange(ec.ECDH(), them), first).encrypt(bytes(12), text.encode(), None)).decode()


def unseal(private, sealed):
    raw = base64.urlsafe_b64decode(sealed)
    them = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), raw[:33])
    return box(private.exchange(ec.ECDH(), them), raw[:33]).decrypt(bytes(12), raw[33:], None).decode()


def main(arg):
    import jwt
    import requests

    private = ser.load_pem_private_key(os.environ["ASC_KEY_P8"].encode(), None)
    if arg == "key":
        print("测试员: 公钥", base64.urlsafe_b64encode(private.public_key().public_bytes(*POINT)).decode())
        return
    team = arg.startswith("team:")
    mail = unseal(private, arg.removeprefix("team:"))
    print("::add-mask::" + mail)   # 万一哪里印出来，日志里也显示成 ***
    now = int(time.time())
    head = {"Authorization": "Bearer " + jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
        os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})}

    def call(method, path, body=None, what="", fine=(), **params):
        r = requests.request(method, "https://api.appstoreconnect.apple.com/v1/" + path, headers=head, params=params, json=body, timeout=60)
        errs = [] if r.ok else [(e.get("code"), e.get("title")) for e in r.json().get("errors", [])]
        if what or errs:
            print("测试员:", what or path.split("/")[0], r.status_code, errs or "")
        if not r.ok and r.status_code not in fine:
            sys.exit(1)
        return r.json() if r.ok and r.content else {}

    def link(kind, ident):
        return {"data": {"type": kind, "id": ident}}

    app = call("GET", "apps", **{"filter[bundleId]": BUNDLE})["data"][0]["id"]
    if team:
        def name(u):
            return (u["attributes"].get("username") or "").lower()

        def add(u, what):
            print("::add-mask::" + u["attributes"]["username"])
            call("POST", "betaTesters", {"data": {"type": "betaTesters", "attributes": {"email": u["attributes"]["username"]},
                 "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": inside}]}}}}, what, fine=(409,))

        users = call("GET", "users", limit=200)["data"]
        asked = call("GET", "userInvitations", limit=200)["data"]
        inside = [g for g in call("GET", "betaGroups", **{"filter[app]": app})["data"] if g["attributes"]["isInternalGroup"]][0]["id"]
        tested = {(p["attributes"].get("email") or "").lower() for p in call("GET", f"betaGroups/{inside}/betaTesters", limit=200)["data"]}
        print("测试员: 后台", len(users), "人，内部测试组", len(tested), "人，还没接受的邀请", len(asked), "份")
        mine = [u for u in users if name(u) == mail.lower()]
        # 接受邀请时可以登录别的 Apple ID，那样后台里的账号名就不是当初邀请的邮箱，按邮箱找不到。
        # 只看得到这个 App 的“营销”、又不在内部测试组里的人，只会是这样来的：一并加进去
        late = [u for u in users if name(u) and name(u) not in tested and name(u) != mail.lower()
                and u["attributes"].get("roles") == ["MARKETING"] and not u["attributes"].get("allAppsVisible")]
        waiting = [i for i in asked if (i["attributes"].get("email") or "").lower() == mail.lower()]
        for u in mine:
            if name(u) in tested:
                print("测试员: 已经在内部测试组里了")
            else:
                add(u, "加进内部测试组")
        for u in late:
            add(u, "加进内部测试组（对方用另一个 Apple ID 接受的）")
        if mine or late:
            pass
        elif waiting:
            print("测试员: 后台邀请早就发了，对方还没接受，到期", waiting[0]["attributes"].get("expirationDate"))
        else:
            # 名字是必填的，不知道就先用邮箱前半截，对方接受时可以改
            call("POST", "userInvitations", {"data": {"type": "userInvitations", "attributes": {
                "email": mail, "firstName": mail.split("@")[0], "lastName": "MIAOW", "roles": ["MARKETING"],
                "allAppsVisible": False, "provisioningAllowed": False},
                "relationships": {"visibleApps": {"data": [{"type": "apps", "id": app}]}}}}, "请进后台当营销")
        return

    builds = call("GET", "builds", **{"filter[app]": app, "filter[processingState]": "VALID", "filter[expired]": "false",
                                      "sort": "-uploadedDate", "limit": 1})["data"]
    if not builds:
        sys.exit("测试员: 还没有能用的构建")
    build = builds[0]

    # ---------- 测试版审核要的资料 ----------
    ver = call("GET", f"apps/{app}/appStoreVersions", limit=1)["data"][0]["id"]
    who = call("GET", f"appStoreVersions/{ver}/appStoreReviewDetail")["data"]["attributes"]
    call("PATCH", "betaAppReviewDetails/" + app, {"data": {"type": "betaAppReviewDetails", "id": app, "attributes": {
        **{k: who[k] for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail", "notes")},
        "demoAccountRequired": False}}}, "测试版审核资料")
    have = {x["attributes"]["locale"]: x["id"] for x in call("GET", f"apps/{app}/betaAppLocalizations")["data"]}
    for lang, text in ABOUT.items():
        attrs = {"description": text, "feedbackEmail": who["contactEmail"]}
        if lang in have:
            call("PATCH", "betaAppLocalizations/" + have[lang], {"data": {"type": "betaAppLocalizations", "id": have[lang], "attributes": attrs}}, "测试说明 " + lang)
        else:
            call("POST", "betaAppLocalizations", {"data": {"type": "betaAppLocalizations", "attributes": {"locale": lang, **attrs},
                 "relationships": {"app": link("apps", app)}}}, "测试说明 " + lang)

    # ---------- 外部测试组 ----------
    groups = [g for g in call("GET", "betaGroups", **{"filter[app]": app})["data"] if not g["attributes"]["isInternalGroup"]]
    group = groups[0] if groups else call("POST", "betaGroups", {"data": {"type": "betaGroups", "attributes": {"name": GROUP},
                                          "relationships": {"app": link("apps", app)}}}, "建外部测试组")["data"]
    call("POST", f"betaGroups/{group['id']}/relationships/builds", {"data": [{"type": "builds", "id": build["id"]}]},
         "构建 " + build["attributes"]["version"] + " 放进测试组")
    known = call("GET", "betaTesters", **{"filter[email]": mail, "filter[apps]": app})["data"]
    if known:
        call("POST", f"betaGroups/{group['id']}/relationships/betaTesters", {"data": [{"type": "betaTesters", "id": known[0]["id"]}]}, "加进测试组")
    else:
        call("POST", "betaTesters", {"data": {"type": "betaTesters", "attributes": {"email": mail},
             "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group["id"]}]}}}}, "加进测试组")
    # 已经送审过的构建再送会报 409/422，不算错
    call("POST", "betaAppReviewSubmissions", {"data": {"type": "betaAppReviewSubmissions",
         "relationships": {"build": link("builds", build["id"])}}}, "送测试版审核", fine=(409, 422))
    state = call("GET", f"builds/{build['id']}/buildBetaDetail")["data"]["attributes"].get("externalBuildState")
    people = call("GET", f"betaGroups/{group['id']}/betaTesters", limit=200)["data"]
    print("测试员: 外部测试状态", state, "组里人数", len(people), [p["attributes"].get("state") for p in people])


if __name__ == "__main__":
    main(sys.argv[1])
