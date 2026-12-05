#!/usr/bin/env python3
"""AD-1 / AD-2 再発防止の機械検査（docs/spec/ad1-commands.md §3・追跡表 S-86）。

規則:
  R1 keylit     キー名・修飾接頭辞リテラルの直接比較／表（鍵の翻訳層のみ免除）
  R2 onkey      キーを直接横取りする入口関数（isearchHandle / queryReplaceHandle / onKey 等）
  R3 handlekey  handleKey(...) の不正な呼び出し（リテラル引数は全面禁止、許可呼び元以外禁止）
  R4 registry   registry.json の全コマンド・keymaps の整合
  R5 shelledit  窓・OS・JS ホスト層からのバッファ/キルリング直接変更
  R6 eventedit  窓・OS 層からコマンドを経ない直接操作（findFile / deleteFrame / selectWindow 等）
  R7 keytable   コア（Swift）へのキー名→コマンド名割り当て表の直書き

使い方:
  python3 scripts/ad1-check.py [--root <repo>] [--baseline <file>] [--registry <json>]
  python3 scripts/ad1-check.py --update-baseline --reason "<理由>"
"""

import argparse
import collections
import json
import os
import re
import sys

BINARY_EXTS = {
    ".png", ".jpg", ".jpeg", ".gif", ".icns", ".ico", ".pdf", ".zip", ".gz",
    ".tar", ".o", ".a", ".dylib", ".so", ".exe", ".bin", ".ttf", ".otf",
}

# R1（キー名リテラル）のみ免除する鍵の翻訳層ファイル
R1_EXEMPT_FILES = {
    "Sources/NemCore/Keymap.swift",
    "Sources/NemCore/KeyState.swift",
    "Sources/NemCore/TerminalCommands.swift",
    "Sources/NemCore/TerminalSession.swift",
    "Sources/nem/KeyTranslator.swift",
    "Sources/nem/FrameView.swift",
}

# R3（非リテラル handleKey(x) のみ許可する呼び元）
R3_ALLOWED_NONLITERAL_FILES = {
    "Sources/NemCore/Editor.swift",
    "Sources/NemScript/Scripting.swift",
    "Sources/nem/FrameView.swift",
    "Sources/nem-spec/Conformance.swift",
}

# R5（窓・OS・JS ホスト層）の対象プレフィックス
SHELL_PREFIXES = ("Sources/nem/", "Sources/NemScript/")
# R6（OS 入口・窓層）の対象プレフィックス／ファイル
EVENT_PREFIXES = ("Sources/nem/",)
EVENT_EXTRA_FILES = {"Sources/NemCore/ExternalOpen.swift"}

# R1: キー名リテラル（単体名・修飾付き・キー列）
KEY_NAME_PAT = (
    r'"(?:(?:[CMSs]-)+(?:[^\s"\\]|<[a-zA-Z0-9_-]+>|RET|DEL|SPC|TAB|ESC|LFD)'
    r'(?:\s+(?:(?:[CMSs]-)*[^\s"\\]|<[a-zA-Z0-9_-]+>|RET|DEL|SPC|TAB|ESC|LFD))*'
    r'|RET|DEL|SPC|TAB|ESC|LFD|<f\d+>|S-<insert>)"'
)
KEY_PREFIX_PAT = r'"(?:C-|M-|S-|C-M-)"'

R1_COMPARE_RE = re.compile(
    rf'(?:(?:==|!=)\s*{KEY_NAME_PAT}|{KEY_NAME_PAT}\s*(?:==|!=)'
    rf'|\.(?:hasPrefix|hasSuffix|contains)\s*\(\s*(?:{KEY_NAME_PAT}|{KEY_PREFIX_PAT})\s*\))',
    re.DOTALL,
)
R1_TABLE_RE = re.compile(
    rf'\[(?:\s*{KEY_NAME_PAT}\s*,){{2,}}',
    re.DOTALL,
)

# R2: キーを直接横取りする入口
R2_RE = re.compile(r'\bfunc\s+(?:isearchHandle|queryReplaceHandle|onKey|onText|handleKeyDirect)\s*\(')

# R3: handleKey(...) 呼び出し
R3_CALL_RE = re.compile(r'(?<!func\s)\bhandleKey\s*\(([^)]*)\)', re.DOTALL)
R3_LITERAL_ARG_RE = re.compile(r'^\s*"[^"]*"\s*$')

# R5: 窓・OS・JS ホスト層でのバッファ直接変更
R5_RE = re.compile(
    r'\b(?:currentBuffer|workingBuffer|buffer)\s*\.\s*(?:insert|delete|setText)\s*\('
    r'|\b(?:currentBuffer|workingBuffer|buffer)\s*\.\s*(?:mark|markActive|readOnly)\s*='
    r'|\beditor\s*\.\s*killRing\s*\.'
)

# R6: 窓・OS 入口でのコマンド非経由の直接操作
R6_RE = re.compile(
    r'\b(?:editor\s*\.\s*)?(?:findFile|deleteFrame|scrollWindow|killBuffer|save)\s*\('
)

# R7: コア Swift ソース内のキー→コマンド割り当て表 / bind("C-x ...", "cmd")
R7_RE = re.compile(
    rf'(?:\b(?:bind|bindKey)\s*\(\s*{KEY_NAME_PAT}\s*,\s*"[a-z][a-z0-9-]*"'
    rf'|{KEY_NAME_PAT}\s*:\s*"[a-z][a-z0-9-]*(?:-[a-z0-9]+)+")',
    re.DOTALL,
)


def strip_comments(src: str) -> str:
    """Swift/C 形式のコメントを行番号を保ったまま空白へ置換する（文字列リテラル内の // や /* は保持）。"""
    out = []
    i = 0
    n = len(src)
    while i < n:
        c = src[i]
        # 文字列リテラル
        if c == '"':
            # 複数行文字列 """
            if src[i:i + 3] == '"""':
                out.append('"""')
                i += 3
                while i < n and src[i:i + 3] != '"""':
                    if src[i] == '\\' and i + 1 < n:
                        out.append(src[i:i + 2]); i += 2
                    else:
                        out.append(src[i]); i += 1
                if i < n:
                    out.append('"""'); i += 3
                continue
            out.append('"')
            i += 1
            while i < n and src[i] != '"':
                if src[i] == '\\' and i + 1 < n:
                    out.append(src[i:i + 2]); i += 2
                elif src[i] == '\n':
                    out.append('\n'); i += 1; break
                else:
                    out.append(src[i]); i += 1
            if i < n and src[i] == '"':
                out.append('"'); i += 1
            continue
        # 行コメント
        if c == '/' and i + 1 < n and src[i + 1] == '/':
            while i < n and src[i] != '\n':
                out.append(' '); i += 1
            continue
        # ブロックコメント（Swift は入れ子可）
        if c == '/' and i + 1 < n and src[i + 1] == '*':
            depth = 1
            out.append('  '); i += 2
            while i < n and depth > 0:
                if src[i:i + 2] == '/*':
                    depth += 1; out.append('  '); i += 2
                elif src[i:i + 2] == '*/':
                    depth -= 1; out.append('  '); i += 2
                elif src[i] == '\n':
                    out.append('\n'); i += 1
                else:
                    out.append(' '); i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def summarize(text: str) -> str:
    s = re.sub(r'\s+', ' ', text.strip())
    return s[:96]


def line_no(src: str, pos: int) -> int:
    return src.count('\n', 0, pos) + 1


def scan_sources(root: str) -> list[tuple[str, str, str, int]]:
    """(relpath, rule, summary, line) の一覧を返す。"""
    findings = []
    sources_dir = os.path.join(root, "Sources")
    if not os.path.isdir(sources_dir):
        return findings

    for dirpath, dirnames, filenames in os.walk(sources_dir):
        dirnames.sort()
        # テストスイートは検査対象外（本体・実行器のみ）
        rel_dir = os.path.relpath(dirpath, root).replace(os.sep, "/")
        if rel_dir == "Sources/nem-selftest" or rel_dir.startswith("Sources/nem-selftest/"):
            continue
        for fn in sorted(filenames):
            ext = os.path.splitext(fn)[1].lower()
            if ext in BINARY_EXTS or ext == ".js":
                continue
            full = os.path.join(dirpath, fn)
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            try:
                with open(full, "r", encoding="utf-8") as f:
                    raw = f.read()
            except (OSError, UnicodeDecodeError):
                continue
            code = strip_comments(raw)

            # R1 keylit
            if rel not in R1_EXEMPT_FILES:
                for m in R1_COMPARE_RE.finditer(code):
                    findings.append((rel, "R1", summarize(m.group(0)), line_no(code, m.start())))
                for m in R1_TABLE_RE.finditer(code):
                    findings.append((rel, "R1", summarize(m.group(0)), line_no(code, m.start())))

            # R2 onkey
            for m in R2_RE.finditer(code):
                findings.append((rel, "R2", summarize(m.group(0)), line_no(code, m.start())))

            # R3 handlekey
            for m in R3_CALL_RE.finditer(code):
                arg = m.group(1)
                is_lit = bool(R3_LITERAL_ARG_RE.match(arg))
                if is_lit or rel not in R3_ALLOWED_NONLITERAL_FILES:
                    findings.append((rel, "R3", summarize(m.group(0)), line_no(code, m.start())))

            # R5 shelledit
            if rel.startswith(SHELL_PREFIXES):
                for m in R5_RE.finditer(code):
                    findings.append((rel, "R5", summarize(m.group(0)), line_no(code, m.start())))

            # R6 eventedit
            if rel.startswith(EVENT_PREFIXES) or rel in EVENT_EXTRA_FILES:
                for m in R6_RE.finditer(code):
                    findings.append((rel, "R6", summarize(m.group(0)), line_no(code, m.start())))

            # R7 keytable
            if rel != "Sources/NemCore/Keymap.swift":
                for m in R7_RE.finditer(code):
                    findings.append((rel, "R7", summarize(m.group(0)), line_no(code, m.start())))

    return findings


def check_registry(reg_path: str) -> list[str]:
    """R4: registry.json の全コマンド・keymaps 整合検査。"""
    errs = []
    if not os.path.exists(reg_path):
        return [f"R4: registry がありません: {reg_path}"]
    with open(reg_path, "r", encoding="utf-8") as f:
        reg = json.load(f)

    cmds = {}
    for c in reg.get("commands", []):
        name = c.get("name", "")
        cmds[name] = c
        if not name:
            errs.append("R4: 名前が空のコマンド")
        if not c.get("doc"):
            errs.append(f"R4: {name}: doc が空")
        if c.get("remote") not in ("read", "write", "never"):
            errs.append(f"R4: {name}: remote が不正 ({c.get('remote')!r})")
        if not isinstance(c.get("recordable"), bool):
            errs.append(f"R4: {name}: recordable が真偽でない")
        if not isinstance(c.get("interactive"), bool):
            errs.append(f"R4: {name}: interactive が真偽でない")
        rt = c.get("returnType")
        if not isinstance(rt, str) or not rt:
            errs.append(f"R4: {name}: returnType が無い")
        elif rt != "null" and not c.get("returns"):
            errs.append(f"R4: {name}: returnType={rt} なのに returns 説明が空")
        for p in c.get("params", []):
            if not p.get("name") or not p.get("type") or not p.get("doc"):
                errs.append(f"R4: {name}: param の name/type/doc が欠落 ({p!r})")

    def check_km(ctx: str, rows: list):
        for row in rows:
            cmd = row.get("command")
            if cmd is None:
                continue  # terminal-char の null 透過
            if cmd not in cmds:
                errs.append(f"R4: keymap {ctx} の {row.get('key')} が未定義コマンド {cmd} を指す")
            elif not cmds[cmd].get("doc"):
                errs.append(f"R4: keymap {ctx} の {cmd} に doc が無い")

    for ctx, rows in reg.get("keymaps", {}).items():
        check_km(ctx, rows)
    for m in reg.get("majorModes", []):
        check_km(m.get("name", "?"), m.get("keymap", []))
    for m in reg.get("minorModes", []):
        check_km(m.get("name", "?"), m.get("keymap", []))

    return errs


def load_baseline(path: str) -> tuple[collections.Counter, list[str]]:
    counter = collections.Counter()
    errs = []
    if not os.path.exists(path):
        return counter, errs
    with open(path, "r", encoding="utf-8") as f:
        for lineno, raw in enumerate(f, 1):
            line = raw.rstrip("\r\n")
            if not line or line.startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) < 4:
                errs.append(f"baseline:{lineno}: 列が足りない（ファイル\\t規則\\t要約\\t理由）")
                continue
            rel, rule, summ, reason = parts[0], parts[1], parts[2], parts[3].strip()
            if not reason or reason == "未記入":
                errs.append(f"baseline:{lineno}: 理由が空または未記入 ({rel} {rule})")
                continue
            counter[(rel, rule, summ)] += 1
    return counter, errs


def main() -> int:
    ap = argparse.ArgumentParser(description="AD-1 / AD-2 機械検査（R1〜R7）")
    ap.add_argument("--root", default=".", help="リポジトリのルート")
    ap.add_argument("--baseline", default=None, help="基線ファイル（既定: <root>/scripts/ad1-baseline.txt）")
    ap.add_argument("--registry", default=None, help="registry.json（既定: <root>/docs/spec/generated/registry.json）")
    ap.add_argument("--skip-registry", action="store_true", help="R4（registry.json）を省略")
    ap.add_argument("--update-baseline", action="store_true", help="現在の違反で基線を更新（新規違反には --reason が必須）")
    ap.add_argument("--reason", default="", help="--update-baseline 時の新規違反の理由")
    args = ap.parse_args()

    root = os.path.abspath(args.root)
    baseline_path = args.baseline or os.path.join(root, "scripts", "ad1-baseline.txt")
    reg_path = args.registry or os.path.join(root, "docs", "spec", "generated", "registry.json")

    findings = scan_sources(root)
    actual = collections.Counter((r, k, s) for r, k, s, _ in findings)
    line_map = {}
    for r, k, s, ln in findings:
        line_map.setdefault((r, k, s), []).append(ln)

    base, base_errs = load_baseline(baseline_path)
    if base_errs:
        for e in base_errs:
            print("FAIL:", e)
        return 1

    if args.update_baseline:
        added = actual - base
        if added and (not args.reason.strip() or args.reason.strip() == "未記入"):
            print("FAIL: 新規の違反を基線へ足すには --reason で理由を指定する必要があります（書き換えません）")
            return 1
        # 既存の理由を引き継ぎ、新規には args.reason を付ける
        reasons: dict[tuple[str, str, str], list[str]] = collections.defaultdict(list)
        if os.path.exists(baseline_path):
            with open(baseline_path, "r", encoding="utf-8") as f:
                for raw in f:
                    line = raw.rstrip("\r\n")
                    if not line or line.startswith("#"):
                        continue
                    p = line.split("\t")
                    if len(p) >= 4:
                        reasons[(p[0], p[1], p[2])].append(p[3])
        out_lines = [
            "# AD-1 機械検査の基線（ファイル\\t規則\\t行の要約\\t理由）",
            "# 直した行は必ずここから削る（残っていると失敗）。新規追加は --reason 必須。",
        ]
        for key in sorted(actual.keys()):
            cnt = actual[key]
            existing = reasons.get(key, [])
            for idx in range(cnt):
                why = existing[idx] if idx < len(existing) else args.reason.strip()
                out_lines.append(f"{key[0]}\t{key[1]}\t{key[2]}\t{why}")
        with open(baseline_path, "w", encoding="utf-8") as f:
            f.write("\n".join(out_lines) + "\n")
        print(f"updated baseline: {sum(actual.values())} entries → {baseline_path}")
        return 0

    failures = []
    # 基線に無い新規違反
    for key, cnt in sorted((actual - base).items()):
        lns = line_map.get(key, [])
        failures.append(f"NEW {key[1]} {key[0]}:{lns} {key[2]} (x{cnt})")
    # 基線にあるのに実測から無くなった行（厳格: 基線を減らす必要がある）
    for key, cnt in sorted((base - actual).items()):
        failures.append(f"STALE {key[1]} {key[0]} {key[2]} (x{cnt}) — 修正済みなら基線から削除してください")

    # R4 registry
    if not args.skip_registry:
        failures.extend(check_registry(reg_path))

    if failures:
        for f in failures:
            print("FAIL:", f)
        print(f"ad1-check: {len(failures)} failures (actual={sum(actual.values())}, baseline={sum(base.values())})")
        return 1

    print(f"ad1-check: OK (0 new, 0 stale, baseline={sum(base.values())}, registry=OK)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
