#!/usr/bin/env python3
"""共通仕様が OS ニュートラルかを検査する。

対象: docs/spec/*.md（generated/・conformance/ は機械の出力と台本なので対象外）・
      docs/architecture.md・docs/design-principles.md・docs/survival.md
検出するもの: OS 名・OS の API・製品名（実装名）・OS 流の表記・実装のソースへの参照。
OS ごとの具体は各実装の docs/osdepend/ に書く（この検査の対象外）。
使い方: python3 scripts/spec-neutral-check.py [リポジトリの根]   （違反があれば終了コード 1）
nem.win など別のリポジトリからは、共通仕様のある根（external/nem.mac）を引数に渡す。
"""
import glob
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

bad = 0
for path in files:
    rel = os.path.relpath(path, root).replace(os.sep, "/")
    with open(path, encoding="utf-8") as f:
        for no, line in enumerate(f, 1):
            probe = line
            for a in ALLOW:
                probe = re.sub(a, "", probe)
            for label, pat in RULES:
                m = re.search(pat, probe)
                if m:
                    bad += 1
                    print(f"{rel}:{no}: [{label}] {m.group(0)}  | {line.strip()[:100]}")
                    break
print(f"spec-neutral-check: {len(files)} files, {bad} violations")
sys.exit(1 if bad else 0)
