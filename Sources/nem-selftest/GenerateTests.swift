import Foundation
import NemCore
import NemScript
import NemAssist

// 同梱の tetris.js（S-68）: nem.win と同じバイトのファイルが nem.mac のコアで動く（台本 30-doctor は doctor.js を見る）
func bundledTetrisTests() {
    let e = Editor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledModesDirectory { js.loadDirectory(d) }
    Assistant.install(on: e)
    check(js.loadErrors.isEmpty, "bundled JS loads without errors (\(js.loadErrors))")
    for c in ["tetris", "tetris-quit", "doctor", "doctor-send", "doctor-cancel"] { check(e.commands[c] != nil, "bundled command \(c)") }
    _ = try? e.call("tetris")
    check(e.currentBuffer.name == "*Tetris*" && e.currentBuffer.majorMode == "tetris-mode" && e.currentBuffer.readOnly,
          "M-x tetris opens *Tetris* in tetris-mode (\(e.currentBuffer.name) \(e.currentBuffer.majorMode))")
    let first = e.currentBuffer.string
    check(first.hasPrefix("  Tetris - Level: 1 Score: 0 Lines: 0\n") && first.contains("Next:"), "tetris draws the board")
    e.feedKeys("SPC")   // 落とす
    let end = Date().addingTimeInterval(1.0)
    while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    check(e.currentBuffer.string != first, "tetris moves (keys and timer)")
    e.feedKeys("p")
    check(e.currentBuffer.string.contains("--- PAUSED ---"), "tetris p pauses")
    e.feedKeys("q")
    check(e.currentBuffer.name == "*scratch*", "tetris q returns to the previous buffer (\(e.currentBuffer.name))")
}

// nem.generate（js-api §3.11・S-69）の検査。偽の提供元（FakeLLM）で、本体が提供元へ送った形を見る
// （nem.win の tests/generate/fake/check_requests.py と同じ確かめ）。JS から見える応答は台本 25-js-generate が見る。
func generateTests() {
    let savedKey = LLMSettings.keyOverride, savedTransport = Generate.transport, savedDefaults = LLMSettings.defaults
    let suite = "nem-selftest-generate-\(getpid())"
    LLMSettings.defaults = UserDefaults(suiteName: suite)!
    defer {
        LLMSettings.keyOverride = savedKey; Generate.transport = savedTransport; LLMSettings.defaults = savedDefaults
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
    LLMSettings.keyOverride = { $0.needsKey ? "test-key" : nil }
    func pump(_ sec: Double = 0.3) {
        let end = Date().addingTimeInterval(sec)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
    let ok: [String: Any] = ["body": ["model": "fake-model", "message": ["role": "assistant", "content": "done"], "done": true, "done_reason": "stop"]]
    let fake = FakeLLM(replies: [
        "/localhost/api/chat": [
            ["body": ["model": "fake-model", "message": ["role": "assistant", "content": "",
                                                         "tool_calls": [["function": ["name": "pwd", "arguments": ["x": 1.5]]]]],
                      "done": true, "done_reason": "stop", "prompt_eval_count": 10, "eval_count": 5]],
            ok, ok, ok,
        ],
        "/api.anthropic.com/v1/messages": [
            ["body": ["content": [["type": "tool_use", "id": "toolu_1", "name": "pwd", "input": ["a": 2.5]],
                                  ["type": "tool_use", "id": "toolu_2", "name": "point", "input": [:] as [String: Any]]],
                      "stop_reason": "tool_use"]],
            ["body": ["content": [["type": "text", "text": "fin"]], "stop_reason": "end_turn"]],
        ],
        "/api.openai.com/v1/chat/completions": [
            ["body": ["choices": [["message": ["role": "assistant", "content": "hi"], "finish_reason": "stop"]]]],
            ["body": ["choices": [["message": ["role": "assistant", "content": "hi"], "finish_reason": "stop"]]]],
        ],
        "/api.x.ai/v1/chat/completions": [["body": ["choices": [["message": ["role": "assistant", "content": "grok"], "finish_reason": "stop"]]]]],
        "/generativelanguage.googleapis.com/v1beta/models/gem-1:generateContent": [
            ["body": ["candidates": [["content": ["parts": [["text": "gem"]]], "finishReason": "STOP"]]]],
        ],
    ])
    Generate.transport = fake.transport
    let e = Editor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledModesDirectory { js.loadDirectory(d) }
    Assistant.install(on: e)
    _ = js.evaluate("globalThis.R=[];globalThis.rec=function(l,p){return p.then(function(r){R.push(l+'='+r.text+'|'+r.stopReason);return r},function(e){R.push(l+'!'+e.message)})};1")

    // ollama: 2 往復（tool_calls・tool_name・id を送らない）・tools は never と無い名前を落とす
    _ = js.evaluate("""
    rec('O1',nem.generate({provider:'ollama',model:'fake-model',system:'sys',tools:['pwd','llm-set-api-key','no-such'],messages:[{role:'user',content:'where'}]}))
      .then(function(r){return rec('O2',nem.generate({provider:'ollama',model:'fake-model',tools:['pwd'],messages:[{role:'user',content:'where'},{role:'assistant',content:r.text,toolCalls:r.toolCalls},{role:'tool',toolCallId:r.toolCalls[0].id,name:'pwd',content:'/w'}]}))});1
    """)
    check(e.echo == "generate: ollama:fake-model に送信（8 文字）", "generate echoes in the call (\(e.echo))")
    pump()
    _ = js.evaluate("rec('O3',nem.generate({provider:'ollama',model:'fake-model',maxTokens:50,messages:[{role:'user',content:'u'}]}));1")
    pump()
    let chat = fake.requests.filter { $0.path == "/localhost/api/chat" }
    check(chat.count == 3, "ollama: 3 requests (\(chat.count))")
    if chat.count == 3 {
        let o1 = chat[0].body ?? [:], o2 = chat[1].body ?? [:], o3 = chat[2].body ?? [:]
        let m1 = o1["messages"] as? [[String: Any]] ?? []
        check(o1["stream"] as? Bool == false && o1["model"] as? String == "fake-model"
              && m1.first?["role"] as? String == "system" && m1.first?["content"] as? String == "sys", "ollama O1: stream false, system first")
        let names = (o1["tools"] as? [[String: Any]] ?? []).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(names == ["pwd"], "ollama O1: tools only pwd (\(names))")
        check(o1["options"] == nil, "ollama O1: no options without maxTokens")
        let m2 = o2["messages"] as? [[String: Any]] ?? []
        let tc = (m2.count > 1 ? m2[1]["tool_calls"] as? [[String: Any]] : nil)?.first
        check(tc?["id"] == nil && ((tc?["function"] as? [String: Any])?["arguments"] as? [String: Any])?["x"] as? Double == 1.5,
              "ollama O2: tool_calls without id, arguments object with 1.5")
        check(m2.count > 2 && m2[2]["tool_name"] as? String == "pwd" && m2[2]["role"] as? String == "tool", "ollama O2: tool message has tool_name")
        check((o3["options"] as? [String: Any])?["num_predict"] as? Int == 50, "ollama O3: maxTokens is options.num_predict")
    }

    // anthropic: 連続する tool は 1 つの user 発言・max_tokens の省略は 16000・anthropic-beta なし
    _ = js.evaluate("""
    rec('A1',nem.generate({provider:'anthropic',model:'claude-x',system:'s',tools:['pwd','point'],messages:[{role:'user',content:'u'}]}))
      .then(function(r){return rec('A2',nem.generate({provider:'anthropic',model:'claude-x',messages:[{role:'user',content:'u'},{role:'assistant',content:'t',toolCalls:r.toolCalls},{role:'tool',toolCallId:'toolu_1',name:'pwd',content:'p1'},{role:'tool',toolCallId:'toolu_2',name:'point',content:'p2',isError:true}]}))});1
    """)
    pump()
    let ant = fake.requests.filter { $0.path == "/api.anthropic.com/v1/messages" }
    check(ant.count == 2, "anthropic: 2 requests (\(ant.count))")
    if ant.count == 2 {
        let a1 = ant[0].body ?? [:]
        check(ant[0].headers.contains("x-api-key") && !ant[0].headers.contains("anthropic-beta") && a1["fallbacks"] == nil,
              "anthropic: x-api-key, no anthropic-beta, no fallbacks (\(ant[0].headers))")
        check(a1["max_tokens"] as? Int == 16000 && a1["system"] as? String == "s", "anthropic: max_tokens 16000 and system")
        check((a1["tools"] as? [[String: Any]] ?? []).allSatisfy { $0["input_schema"] != nil }, "anthropic: tools use input_schema")
        let m = ant[1].body?["messages"] as? [[String: Any]] ?? []
        let blocks = m.count == 3 ? m[2]["content"] as? [[String: Any]] ?? [] : []
        check(m.count == 3 && m[2]["role"] as? String == "user" && blocks.count == 2, "anthropic A2: consecutive tool → one user message")
        check(blocks.first?["tool_use_id"] as? String == "toolu_1" && blocks.first?["is_error"] as? Bool == false
              && blocks.last?["is_error"] as? Bool == true, "anthropic A2: tool_result and is_error")
        let ab = m.count == 3 ? (m[1]["content"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String } : []
        check(ab == ["text", "tool_use", "tool_use"], "anthropic A2: assistant blocks text+tool_use (\(ab))")
        check(!String(data: try! JSONSerialization.data(withJSONObject: a1), encoding: .utf8)!.contains("test-key"), "anthropic: key not in body")
    }

    // openai・grok・gemini: arguments は JSON の文字列・max の欄の名前・gemini の役
    _ = js.evaluate("""
    rec('P1',nem.generate({provider:'openai',model:'gpt-x',tools:['pwd'],maxTokens:30,messages:[{role:'user',content:'u'}]}));
    rec('P2',nem.generate({provider:'openai',model:'gpt-x',messages:[{role:'user',content:'u'},{role:'assistant',content:'',toolCalls:[{id:'call_a',name:'pwd',arguments:{x:1.5}}]},{role:'tool',toolCallId:'call_a',name:'pwd',content:'r'}]}));
    rec('G1',nem.generate({provider:'grok',model:'grok-x',maxTokens:40,messages:[{role:'user',content:'u'}]}));
    rec('M1',nem.generate({provider:'gemini',model:'gem-1',system:'sys',maxTokens:10,messages:[{role:'user',content:'u'},{role:'assistant',content:'a'},{role:'user',content:'u'}]}));1
    """)
    pump()
    let oa = fake.requests.filter { $0.path == "/api.openai.com/v1/chat/completions" }
    if oa.count == 2 {
        check(oa[0].body?["max_completion_tokens"] as? Int == 30 && oa[0].headers.contains("authorization"), "openai: max_completion_tokens and Authorization")
        let m = oa[1].body?["messages"] as? [[String: Any]] ?? []
        let f = ((m.count > 1 ? m[1]["tool_calls"] as? [[String: Any]] : nil)?.first?["function"] as? [String: Any])
        check(f?["arguments"] as? String == #"{"x":1.5}"#, "openai P2: arguments is a JSON string (\(f?["arguments"] ?? "nil"))")
        check(m.count > 2 && m[2]["tool_call_id"] as? String == "call_a" && m[2]["tool_name"] == nil, "openai P2: tool has tool_call_id")
    } else { check(false, "openai: 2 requests (\(oa.count))") }
    let gk = fake.requests.filter { $0.path == "/api.x.ai/v1/chat/completions" }
    check(gk.count == 1 && gk[0].body?["max_tokens"] as? Int == 40, "grok: max_tokens")
    let gm = fake.requests.filter { $0.path.hasSuffix("gem-1:generateContent") }
    let roles = (gm.first?.body?["contents"] as? [[String: Any]] ?? []).compactMap { $0["role"] as? String }
    check(gm.count == 1 && roles == ["user", "model", "user"]
          && (gm[0].body?["generationConfig"] as? [String: Any])?["maxOutputTokens"] as? Int == 10
          && gm[0].headers.contains("x-goog-api-key"), "gemini: roles, maxOutputTokens, key header (\(roles))")

    // 応答の値・*Generate* の記録・取り消し
    check(js.evaluate("R.join(',')") == "O1=|tool_use,O2=done|end,O3=done|end,A1=|tool_use,A2=fin|end,P1=hi|end,P2=hi|end,G1=grok|end,M1=gem|end",
          "generate results (\(js.evaluate("R.join(',')")))")
    let log = e.buffer(named: "*Generate*")
    check(log?.readOnly == true && log?.string.contains("ollama:fake-model 送信 8 文字") == true && log?.string.contains("完了 in=10 out=5") == true,
          "*Generate* records sends and completions")
    fake.replies["/localhost/api/chat"] = [["hold": true], ["hold": true]]
    _ = js.evaluate("R=[];rec('h1',nem.generate({provider:'ollama',model:'fake-model',tag:'t',messages:[{role:'user',content:'u'}]}));rec('h2',nem.generate({provider:'ollama',model:'fake-model',messages:[{role:'user',content:'u'}]}));1")
    check(js.evaluate("nem.cancelGenerate('t')") == "1", "cancelGenerate returns the count")
    e.feedKeys("C-g")   // C-g は残りを全部取り消す
    pump(0.1)
    check(js.evaluate("R.sort().join(',')") == "h1!ollama:fake-model: 取り消されました,h2!ollama:fake-model: 取り消されました", "cancel by tag and C-g (\(js.evaluate("R.join(',')")))")
    check(log?.string.contains("取り消し") == true, "*Generate* records cancel")
    // 別名 ne も同じ物
    check(js.evaluate("typeof ne.generate+typeof ne.cancelGenerate+(ne.generate===nem.generate)") == "functionfunctiontrue", "ne.generate is nem.generate")
}
