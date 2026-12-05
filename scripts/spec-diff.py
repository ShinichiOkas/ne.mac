#!/usr/bin/env python3
"""二つの nem の登録簿（registry.json）を突き合わせる。docs/spec/conformance.md の「機械の突き合わせ」。

  python3 scripts/spec-diff.py <基準の registry.json> <比べる registry.json> [--allow allow.json]

基準（ふつうは nem.mac の docs/spec/generated/registry.json）と、比べる側（nem.win が同じ形で出したもの）の
「名前・形」の食い違いを数える。説明文（doc）・戻り値の説明・表示名は比べない（言い回しは揃えなくてよい）。

  必須の食い違い（終了コード 1）:
    コマンドの欠け・引数の名前／型／必須／既定値・recordable・remote の区分・戻り値の型（returnType）
    設定項目の欠け・型・既定値・範囲
    メジャーモードの欠け・親・読み取り専用・字下げ/色付け/プレビューの有無・optionDefaults・electricChars・ファイル名の規則
    マイナーモードの欠け・global・derived
    キー割り当ての違い（全体・ミニバッファ・端末・各モード）・顔の欠けと見た目・フックの欠け
    外から呼べる集合（read・never。never は登録されたものだけ）
  報告だけ（終了コード 0）:
    比べる側にだけあるもの（拡張は許す）・未実装のコマンド

--allow には、意図して違えるものを {"commands": ["siri"], "keys": ["global:s-x"], ...} の形で書く
（OS 固有のもの。docs/spec/platform.md の「固有」）。
"""
import json
import sys


def load(p):
    with open(p, encoding="utf-8") as f:
        return json.load(f)


def by_name(items):
    return {x["name"]: x for x in items}


def main(argv):
    allow = {}
    skip = set()
    if "--allow" in argv:
        idx = argv.index("--allow")
        if idx + 1 >= len(argv):
            print(__doc__)
            return 2
        allow = load(argv[idx + 1])
        skip = {idx, idx + 1}
    args = [a for i, a in enumerate(argv[1:], start=1) if i not in skip and not a.startswith("--")]
    if len(args) != 2:
        print(__doc__)
        return 2
    base, other = load(args[0]), load(args[1])
    must, info = [], []

    def allowed(kind, name):
        return name in allow.get(kind, [])

    # コマンド
    bc, oc = by_name(base["commands"]), by_name(other["commands"])
    for n, c in sorted(bc.items()):
        if allowed("commands", n):
            continue
        if not c.get("implemented", True):
            continue  # 基準でも未実装のものは比べない
        o = oc.get(n)
        if o is None:
            must.append(f"command missing: {n}")
            continue
        if not o.get("implemented", True):
            info.append(f"command unimplemented: {n}")
            continue
        bp, op = by_name(c["params"]), by_name(o["params"])
        for pn, p in bp.items():
            q = op.get(pn)
            if q is None:
                must.append(f"command {n}: param missing: {pn}")
                continue
            for k in ("type", "required", "default"):
                if p.get(k) != q.get(k):
                    must.append(f"command {n}: param {pn}.{k}: {p.get(k)!r} != {q.get(k)!r}")
        for pn in op.keys() - bp.keys():
            if op[pn].get("required"):
                must.append(f"command {n}: extra required param: {pn}")
            else:
                info.append(f"command {n}: extra optional param: {pn}")
        for k in ("recordable", "remote", "returnType"):
            if c.get(k) != o.get(k):
                must.append(f"command {n}: {k}: {c.get(k)!r} != {o.get(k)!r}")
    for n in sorted(oc.keys() - bc.keys()):
        info.append(f"command extra: {n}")

    # 設定項目
    bo, oo = by_name(base["options"]), by_name(other["options"])
    for n, x in sorted(bo.items()):
        if allowed("options", n):
            continue
        y = oo.get(n)
        if y is None:
            must.append(f"option missing: {n}")
            continue
        for k in ("type", "default", "scope"):
            if x.get(k) != y.get(k):
                must.append(f"option {n}.{k}: {x.get(k)!r} != {y.get(k)!r}")
    for n in sorted(oo.keys() - bo.keys()):
        info.append(f"option extra: {n}")

    # モード
    bm, om = by_name(base["majorModes"]), by_name(other["majorModes"])
    for n, x in sorted(bm.items()):
        if allowed("modes", n):
            continue
        y = om.get(n)
        if y is None:
            must.append(f"major mode missing: {n}")
            continue
        for k in ("parent", "readOnly", "indent", "syntax", "preview", "optionDefaults"):
            if x.get(k) != y.get(k):
                must.append(f"major mode {n}.{k}: {x.get(k)!r} != {y.get(k)!r}")
        if sorted(x.get("electricChars", [])) != sorted(y.get("electricChars", [])):
            must.append(f"major mode {n}.electricChars differ")
        if sorted(x.get("filePatterns", [])) != sorted(y.get("filePatterns", [])):
            must.append(f"major mode {n}.filePatterns differ")
    bn, on = by_name(base["minorModes"]), by_name(other["minorModes"])
    for n, x in sorted(bn.items()):
        if allowed("modes", n):
            continue
        y = on.get(n)
        if y is None:
            must.append(f"minor mode missing: {n}")
        else:
            for k in ("global", "derived"):
                if x.get(k) != y.get(k):
                    must.append(f"minor mode {n}.{k} differ")

    # キー割り当て
    def keymaps(r):
        out = {}
        for ctx, rows in r["keymaps"].items():
            for row in rows:
                out[f"{ctx}:{row['key']}"] = row["command"]
        for m in r["majorModes"] + r["minorModes"]:
            for row in m.get("keymap", []):
                out[f"{m['name']}:{row['key']}"] = row["command"]
        return out

    bk, ok = keymaps(base), keymaps(other)
    for k, cmd in sorted(bk.items()):
        if allowed("keys", k):
            continue
        if k not in ok or ok[k] != cmd:
            must.append(f"key {k}: {cmd} != {ok.get(k, '<missing>')}")
    for k in sorted(ok.keys() - bk.keys()):
        info.append(f"key extra: {k} -> {ok[k]}")

    # 顔・遠隔
    bf = {f["name"]: f.get("style") for f in base["faces"]}
    of = {f["name"]: f.get("style") for f in other["faces"]}
    for n in sorted(bf):
        if n not in of:
            must.append(f"face missing: {n}")
        elif bf[n] != of[n]:
            must.append(f"face {n}.style: {bf[n]!r} != {of[n]!r}")
    for h in sorted(set(base.get("hooks", [])) - set(other.get("hooks", []))):
        must.append(f"hook missing: {h}")
    for k in ("read", "never"):
        b, o = set(base["remote"][k]), set(other["remote"][k])
        if b != o:
            must.append(f"remote.{k} differ: -{sorted(b - o)} +{sorted(o - b)}")

    for line in info:
        print("info:", line)
    for line in must:
        print("MUST:", line)
    print(f"--- {len(must)} must, {len(info)} info "
          f"({base.get('implementation')} vs {other.get('implementation')})")
    return 1 if must else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
