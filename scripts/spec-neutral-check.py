#!/usr/bin/env python3
"""共通仕様が OS ニュートラルかを検査する。

対象: docs/spec/*.md・docs/architecture.md・docs/design-principles.md・docs/survival.md
      docs/spec/generated/*.md と registry.json の説明文（doc・returns・lighter）・
      docs/spec/conformance/*.json の `_why`（台本の説明）
      除外（理由つき）: registry.json の `implementation`（registry.json を出した実装の名前。conformance.md の
      形で「実装の名前」と決めてある識別子で、仕様の本文ではない）・conformance の `setup`/`steps` の値
      （台本のデータ。OS の差を確かめる内容そのもの）
検出するもの: OS 名・OS の API・製品名（実装名）・OS 流の表記・実装のソースへの参照。
OS ごとの具体は各実装の docs/osdepend/ に書く（この検査の対象外）。
使い方: python3 scripts/spec-neutral-check.py [リポジトリの根]   （違反があれば終了コード 1）
nem.win など別のリポジトリからは、共通仕様のある根（external/nem.mac）を引数に渡す。
"""
import glob
import json
import os
import re
import sys

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")

root = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

RULES = [
    ("OS 名・実装名", r"\b(?:win|mac)\b[,、)）]|Windows|macOS|\bMacs?\b|\bWin\b|\bnem\.(?:mac|win)\b|MacMCP|\bApple\b|\bmacOS\b|\bLinux\b"),
    ("OS の API・技術", r"Win32|WinUI|Swift|AppKit|Cocoa|CoreText|DirectWrite|Direct2D|ConPTY|WebView2|JavaScriptCore|WebKit|\bV8\b|\bTSF\b|(?<![A-Za-z])NS[A-Z][A-Za-z]+|\bCF[A-Z][A-Za-z]+|UserDefaults|AppleScript|App Intents|FoundationModels|\bopenpty\b|\bforkpty\b|PowerShell|\bpwsh\b|\bzsh\b|findstr|CreatePseudoConsole|MultiByteToWideChar|CF_UNICODETEXT|StrCmpLogicalW|UISettings|HKCU|HKLM"),
    ("OS の機能名", r"Keychain|キーチェーン|資格情報マネージャー|Spotlight|Siri|Finder|エクスプローラー|\bDock\b|ジャンプリスト|VoiceOver|Credential"),
    ("Windows の決定番号", r"\bW-\d+"),
    ("OS 流の表記", r"%[A-Za-z_]+%|(?<![\w/])~/|(?<![\w~])~(?=[`\s/)。、])|\b[A-Za-z]:\\|(?<![\\\w])\\\\[A-Za-z][\w.-]*\\[A-Za-z]|⌘|\bCmd\b|\bUNC\b|ドライブ|\\\\\.\\pipe|名前付きパイプ|Unix ソケット|\$SHELL|/bin/(?:zsh|sh|bash)|/Users/|\.exe\b|\.plist\b|\.sdef\b|\.appex\b|\.app\b|\.bat\b|\.ps1\b|\.sh\b"),
    ("実装のソースへの参照", r"\b\w+\.(?:cpp|hpp|mm|swift|py|ps1):\d+|Sources/|\.swift\b|nem-selftest|nem-spec|swift run|根拠[:：]"),
]
# 仕様の語として許す語（最小）
ALLOW = [
    r"Multiple Windows",  # GNU Emacs の refcard の見出し
    r"ESC \[[ 0-9;nm]*~",
    r"`~` で終わるキー",  # 端末の制御列（VT の仕様）
    r"SPC \.\. ~",        # ASCII の印字できる文字の範囲（U+0020 〜 U+007E）
]

files = sorted(glob.glob(os.path.join(root, "docs", "spec", "*.md")))
for name in ("architecture.md", "design-principles.md", "survival.md"):
    p = os.path.join(root, "docs", name)
    if os.path.exists(p):
        files.append(p)

# generated/*.md は registry.json から出る表（説明文を含む）。registry.json と conformance は JSON の該当の値だけを検査する
files += sorted(glob.glob(os.path.join(root, "docs", "spec", "generated", "*.md")))

bad = 0


# generated/ の表だけで許す語: 言語モード `swift-mode` の名前（Swift は編集する言語の名前。実装の技術ではない）と、
# 設定項目の既定値の文字列 "~/.nem/scripts"（値そのもの。説明文には書かない）・言語モードのファイル名の規則 `\.swift$`（データ）
GEN_ALLOW = [r"\bSwift\b", r'"~/\.nem/scripts"', r"`\\\.swift\$`"]


def check_text(rel, no, line, text=None):
    """1 行（または JSON の 1 つの文字列）を検査する。違反を数えて表示する。"""
    global bad
    probe = text if text is not None else line
    for a in ALLOW + (GEN_ALLOW if "/generated/" in rel else []):
        probe = re.sub(a, "", probe)
    for label, pat in RULES:
        m = re.search(pat, probe)
        if m:
            bad += 1
            print(f"{rel}:{no}: [{label}] {m.group(0)}  | {(text if text is not None else line).strip()[:100]}")
            return


def walk(rel, node, path, skip_keys, only_keys):
    """JSON の文字列の値を検査する。only_keys があればその鍵の値だけ。"""
    if isinstance(node, dict):
        for k, v in node.items():
            if k in skip_keys:
                continue
            walk(rel, v, f"{path}.{k}", skip_keys, only_keys)
    elif isinstance(node, list):
        for i, v in enumerate(node):
            walk(rel, v, f"{path}[{i}]", skip_keys, only_keys)
    elif isinstance(node, str):
        key = path.rsplit(".", 1)[-1].split("[")[0]
        if only_keys is None or key in only_keys:
            check_text(rel, path, "", node)


json_checked = 0
reg = os.path.join(root, "docs", "spec", "generated", "registry.json")
if os.path.exists(reg):
    with open(reg, encoding="utf-8") as f:
        walk("docs/spec/generated/registry.json", json.load(f), "$", {"implementation"}, {"doc", "returns", "lighter"})
    json_checked += 1
for path in sorted(glob.glob(os.path.join(root, "docs", "spec", "conformance", "*.json"))):
    rel = os.path.relpath(path, root).replace(os.sep, "/")
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    if isinstance(data, dict) and isinstance(data.get("_why"), str):
        check_text(rel, "_why", "", data["_why"])
    json_checked += 1
files_count = len(files) + json_checked

for path in files:
    rel = os.path.relpath(path, root).replace(os.sep, "/")
    with open(path, encoding="utf-8") as f:
        for no, line in enumerate(f, 1):
            check_text(rel, no, line)
print(f"spec-neutral-check: {files_count} files, {bad} violations")
sys.exit(1 if bad else 0)
