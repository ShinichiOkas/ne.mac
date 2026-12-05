#!/usr/bin/env python3
"""適合台本によるコマンド確かめカバレッジ検査（docs/spec/conformance.md §2・S-96）。

nem-spec --conformance --coverage <tsv> の出力と docs/spec/generated/registry.json を突き合わせ、
実装済みコマンドのうち「確かめられた」コマンドの件数と未カバー一覧を出す。

使い方:
  python3 scripts/script-coverage.py [--coverage <tsv>] [--nem-spec <bin>] [--strict]
"""

import argparse
import json
import os
import subprocess
import sys
import tempfile


def main() -> int:
    ap = argparse.ArgumentParser(description="適合台本のコマンド確かめカバレッジ検査")
    ap.add_argument("--root", default=".", help="リポジトリのルート")
    ap.add_argument("--coverage", default=None, help="既存の coverage TSV（省略時は nem-spec を実行して生成）")
    ap.add_argument("--nem-spec", default=None, help="nem-spec バイナリのパス")
    ap.add_argument("--strict", action="store_true", help="未確かめのコマンドがあれば終了コード 1")
    args = ap.parse_args()

    root = os.path.abspath(args.root)
    reg_path = os.path.join(root, "docs", "spec", "generated", "registry.json")
    conf_dir = os.path.join(root, "docs", "spec", "conformance")

    with open(reg_path, "r", encoding="utf-8") as f:
        reg = json.load(f)
    implemented = sorted(c["name"] for c in reg["commands"] if c.get("implemented"))

    cov_path = args.coverage
    tmp_file = None
    if cov_path is None:
        bin_path = args.nem_spec
        if bin_path is None:
            for cand in (
                os.path.join(root, ".build", "debug", "nem-spec"),
                os.path.join(root, ".build", "release", "nem-spec"),
            ):
                if os.path.exists(cand):
                    bin_path = cand
                    break
        if not bin_path or not os.path.exists(bin_path):
            print("FAIL: nem-spec バイナリが見つかりません（先に swift build を実行するか --nem-spec を指定してください）")
            return 1
        fd, tmp_file = tempfile.mkstemp(prefix="nem-cov-", suffix=".tsv")
        os.close(fd)
        cov_path = tmp_file
        res = subprocess.run([bin_path, "--conformance", conf_dir, "--coverage", cov_path], text=True)
        if res.returncode != 0:
            if tmp_file and os.path.exists(tmp_file):
                os.unlink(tmp_file)
            return res.returncode

    ran = set()
    verified = set()
    with open(cov_path, "r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) >= 2:
                ran.add(parts[0])
                if parts[1] == "1":
                    verified.add(parts[0])

    if tmp_file and os.path.exists(tmp_file):
        os.unlink(tmp_file)

    impl_set = set(implemented)
    v_impl = impl_set & verified
    r_only = (impl_set & ran) - verified
    untested = sorted(impl_set - ran)
    unverified = sorted(impl_set - verified)

    print(f"script-coverage: verified {len(v_impl)}/{len(impl_set)} implemented commands "
          f"(ran-only={len(r_only)}, never-ran={len(untested)})")
    if r_only:
        print("  ran-only (not verified):", ", ".join(sorted(r_only)))
    if untested:
        print("  never-ran:", ", ".join(untested))

    if args.strict and unverified:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
