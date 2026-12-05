#!/usr/bin/env python3
"""ad1-check.py 自体の変異試験（docs/spec/ad1-commands.md §3・S-86）。

違反を仕込んだ一時リポジトリで各規則（R1〜R7・基線・理由なし更新拒否）が確実に FAIL し、
良い例が PASS することを確かめる。
"""

import json
import os
import subprocess
import sys
import tempfile

CHECK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ad1-check.py")


def run_check(root: str, *extra: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, CHECK, "--root", root, *extra],
        capture_output=True, text=True,
    )


def write(path: str, content: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)


def make_valid_registry(root: str) -> str:
    p = os.path.join(root, "docs", "spec", "generated", "registry.json")
    reg = {
        "commands": [
            {
                "name": "forward-char",
                "doc": "1 文字進む",
                "remote": "write",
                "recordable": True,
                "interactive": False,
                "returnType": "null",
                "returns": "",
                "params": [{"name": "count", "type": "integer", "doc": "回数"}],
            }
        ],
        "keymaps": {"global": [{"key": "C-f", "command": "forward-char"}]},
        "majorModes": [],
        "minorModes": [],
    }
    write(p, json.dumps(reg, ensure_ascii=False))
    return p


def main() -> int:
    passed = 0
    failed = 0

    def expect(cond: bool, msg: str, detail: str = ""):
        nonlocal passed, failed
        if cond:
            passed += 1
        else:
            failed += 1
            print(f"FAIL: {msg}" + (f" ({detail})" if detail else ""))

    with tempfile.TemporaryDirectory(prefix="ad1-mut-") as tmp:
        # 1. クリーンな良い例（コメント内キー名・通常比較・許可呼び元での非リテラル handleKey）
        r1 = os.path.join(tmp, "good")
        make_valid_registry(r1)
        write(os.path.join(r1, "scripts", "ad1-baseline.txt"), "# empty\n")
        write(os.path.join(r1, "Sources", "NemCore", "Foo.swift"), """
        // C-s == "C-s" はコメントなので無視
        /* ブロックコメント "RET" == key */
        let name = "hello"
        if name == "world" { print(name) }
        """)
        write(os.path.join(r1, "Sources", "nem", "FrameView.swift"), """
        func keyDown(k: String) { editor.handleKey(k) }
        """)
        res = run_check(r1)
        expect(res.returncode == 0, "good example passes", res.stdout + res.stderr)

        # 2. 変異ケース群（すべて FAIL すべき）
        mutations = [
            ("R1 single-line key compare", "Sources/NemCore/Bad.swift", 'if k == "C-s" {}', "NEW R1"),
            ("R1 two-line key compare", "Sources/NemCore/Bad.swift", 'if k ==\n  "C-x C-f" {}', "NEW R1"),
            ("R1 block-comment then compare", "Sources/NemCore/Bad.swift", '/* ok */ if k.hasPrefix("C-") {}', "NEW R1"),
            ("R1 key table array", "Sources/NemCore/Bad.swift", 'let ks = ["RET", "DEL", "TAB"]', "NEW R1"),
            ("R2 direct key handler", "Sources/NemCore/Bad.swift", 'func isearchHandle(_ k: String) {}', "NEW R2"),
            ("R3 literal handleKey in allowed file", "Sources/nem/FrameView.swift", 'editor.handleKey("C-u")', "NEW R3"),
            ("R3 non-literal handleKey in disallowed file", "Sources/NemCore/Bad.swift", 'handleKey(k)', "NEW R3"),
            ("R5 shell direct buffer edit", "Sources/nem/AppDelegate.swift", 'editor.currentBuffer.insert("x", at: 0)', "NEW R5"),
            ("R6 event direct findFile", "Sources/nem/AppDelegate.swift", '_ = try? editor.findFile(p)', "NEW R6"),
            ("R7 core key table", "Sources/NemCore/Bad.swift", 'globalMap.bind("C-x C-s", "save-buffer")', "NEW R7"),
        ]
        for label, rel, snippet, token in mutations:
            d = os.path.join(tmp, label.replace(" ", "_"))
            make_valid_registry(d)
            write(os.path.join(d, "scripts", "ad1-baseline.txt"), "# empty\n")
            write(os.path.join(d, rel), snippet + "\n")
            res = run_check(d)
            expect(res.returncode != 0 and token in res.stdout, f"mutation detected: {label}", res.stdout.strip())

        # 3. R4 壊れた registry.json
        r4 = os.path.join(tmp, "bad_reg")
        write(os.path.join(r4, "scripts", "ad1-baseline.txt"), "# empty\n")
        write(os.path.join(r4, "docs", "spec", "generated", "registry.json"), json.dumps({
            "commands": [{"name": "x", "doc": "", "remote": "bad", "recordable": "no", "interactive": False, "returnType": "string", "returns": "", "params": []}],
            "keymaps": {"global": [{"key": "C-z", "command": "no-such-cmd"}]},
            "majorModes": [], "minorModes": [],
        }))
        res = run_check(r4)
        expect(res.returncode != 0 and "R4:" in res.stdout, "R4 broken registry fails", res.stdout.strip())

        # 4. 基線の挙動: 理由なし拒否・理由付き更新・余剰基線（STALE）検出
        rb = os.path.join(tmp, "baseline_ops")
        make_valid_registry(rb)
        write(os.path.join(rb, "scripts", "ad1-baseline.txt"), "# empty\n")
        write(os.path.join(rb, "Sources", "NemCore", "Bad.swift"), 'if k == "C-s" {}\n')
        res = run_check(rb, "--update-baseline")
        expect(res.returncode != 0, "update-baseline without reason is rejected", res.stdout.strip())
        res = run_check(rb, "--update-baseline", "--reason", "段1で是正予定")
        expect(res.returncode == 0, "update-baseline with reason succeeds", res.stdout.strip())
        res = run_check(rb)
        expect(res.returncode == 0, "check passes with matching baseline", res.stdout.strip())
        # 直したのに基線に残っていたら STALE で FAIL
        write(os.path.join(rb, "Sources", "NemCore", "Bad.swift"), "let ok = 1\n")
        res = run_check(rb)
        expect(res.returncode != 0 and "STALE" in res.stdout, "stale baseline entry fails", res.stdout.strip())
        # 理由が空の基線は FAIL
        write(os.path.join(rb, "scripts", "ad1-baseline.txt"), 'Sources/NemCore/Bad.swift\tR1\t== "C-s"\t未記入\n')
        res = run_check(rb)
        expect(res.returncode != 0, "unfilled reason in baseline fails", res.stdout.strip())

    print(f"ad1-check-test: {passed} passed, {failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
