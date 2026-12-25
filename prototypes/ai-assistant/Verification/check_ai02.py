"""Offline Windows preflight. These guards and the SSE fixture oracle are NOT a Swift run."""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "Sources" / "AI08Core"
def source(name): return (CORE / (name + ".swift")).read_text(encoding="utf-8")

class AI02Preflight(unittest.TestCase):
    def test_endpoints_and_resource_policy(self):
        adapter, transport = source("AI08DeepSeekProvider"), source("AI08DeepSeekTransport")
        self.assertEqual(set(re.findall(r'https?://[^"]+',adapter)), {
            "https://api.deepseek.com/models", "https://api.deepseek.com/chat/completions"})
        for policy in ["URLSessionConfiguration.ephemeral","urlCache = nil","urlCredentialStorage = nil",
                       "httpCookieStorage = nil","httpShouldSetCookies = false","completionHandler(nil)",
                       "waitsForConnectivity = false","timeoutIntervalForResource = 45","session.invalidateAndCancel()"]:
            self.assertIn(policy, transport)
        for unsafe in ["URLSession.shared","UserDefaults","print(","NSLog(","UIPasteboard","DispatchQueue","retry("]:
            self.assertNotIn(unsafe, adapter+transport)
        self.assertIn("req.setValue(\"Bearer \\(credential)\", forHTTPHeaderField: \"Authorization\")",adapter)
        self.assertIn("response.url == route.url",adapter)

    def test_local_metadata_and_keychain_separation(self):
        config, vault = source("AI08ConfigStore"), source("AI08Credentials")
        schema = config.split("private struct Disk: Codable {",1)[1].split("private var disk",1)[0]
        self.assertEqual(set(re.findall(r"\bvar (\w+)",schema)),{"schema","enabled","defaultID","configs","retired"})
        fields = config.split("public struct AI08Config:",1)[1].split("public var binding:",1)[0]
        self.assertEqual(set(re.findall(r"public (?:internal\(set\) )?(?:let|var) (\w+)",fields)),
                         {"id","alias","modelID","credentialRef","revision","enabled","verification","lastVerified"})
        self.assertIn("WhenUnlockedThisDeviceOnly",vault)
        self.assertIn("kSecAttrSynchronizable as String: false",vault)
        self.assertIn("SecItemDelete",vault)
        self.assertNotIn("String(key",config)
        self.assertIn("journal.retired.append(ref); try commit(journal)",config)

    def test_two_taps_not_a_model_listing_receipt(self):
        adapter, ui = source("AI08DeepSeekProvider"), source("AI08ConfigPanel")
        listing = adapter.split("public func listModels(",1)[1].split("public func stream(",1)[0]
        self.assertNotIn("store.record",listing)
        probe = adapter.split("public func testMinimalQuestion(",1)[1].split("private func send(",1)[0]
        self.assertIn("Self.testQuestion",probe)
        self.assertIn("try await send",probe)
        self.assertIn("markVerified: true",probe)
        self.assertIn("if markVerified { try store.record(b, verified: true",adapter)
        self.assertIn("guard checked == b",ui)
        self.assertIn(".alert(item: $confirmation)",ui)
        self.assertNotIn(".onAppear",ui)
        self.assertIn("SecureField(",ui)
        self.assertIn("Text(verbatim: reply)",ui)

    def test_receipt_requires_live_request_owner_and_cancellation_checks(self):
        adapter, store = source("AI08DeepSeekProvider"), source("AI08ConfigStore")
        guard = adapter.split("private func guarded<",1)[1].split("public func listModels",1)[0]
        failure = guard.split("} catch {",1)[1]
        mutate = failure.index("try store.record(b, verified: false")
        for gate in ["if Task.isCancelled", "guard store.ownsRequest(requestID, binding: b)", "guard !worker.isCancelled"]:
            self.assertLess(failure.index(gate),mutate)
        self.assertIn("if requestOwner[binding.configID]?.id == id",store)
        self.assertIn("requestOwner[binding.configID]?.id == id && current(binding)",store)
        self.assertIn("cleanupAfterCommit()",store)
        ui = source("AI08ConfigPanel")
        self.assertIn("try store.delete(id); select(nil)",ui)
        self.assertGreaterEqual(ui.count("store.cleanupPending ?"),2)

    def test_diagnostic_refusal_precedes_credential_or_transport(self):
        store, adapter = source("AI08ConfigStore"), source("AI08DeepSeekProvider")
        acquire = store.split("func beginRequest(",1)[1].split("func ownsRequest",1)[0]
        for condition in ["inFlight.binding == b", "inFlight.purpose != purpose", "throw AI08ProviderError.busy"]:
            self.assertLess(acquire.index(condition), acquire.index("requestOwner[b.configID] = RequestOwner"))
        guard = adapter.split("private func guarded<",1)[1].split("public func listModels",1)[0]
        self.assertLess(guard.index("store.beginRequest(b, purpose: purpose)"),guard.index("let worker = Task"))
        self.assertIn("guarded(binding, purpose: .diagnostic",adapter)
        self.assertIn("purpose: markVerified ? .diagnostic : .learning",adapter)

    def test_partial_transport_and_visible_receipts(self):
        import unicodedata
        adapter, sse = source("AI08DeepSeekProvider"), source("AI08DeepSeekSSE")
        self.assertIn("sse.receivedText && (safe == .offline || safe == .timeout)", adapter)
        self.assertIn("s.properties.isDefaultIgnorableCodePoint",sse)
        self.assertIn("content.unicodeScalars.contains(where: Self.isVisible)",sse)
        def oracle(t):
            return any(unicodedata.category(ch)[0] not in {"C","M","Z"} and ord(ch) != 0x2800 for ch in t)
        self.assertFalse(oracle("\u200b\u200d\ufe0f\u0001\n \u0301"))
        for printable in ["A","桌","🙂"]:
            self.assertTrue(oracle(printable))

    def test_wire_oracle_split_multibyte_not_swift_execution(self):
        # Independent check of the synthetic test's framing expectations, no network or model.
        def event(obj):
            return ("data: "+json.dumps(obj,ensure_ascii=False)+"\r\n\r\n").encode()
        parts = [event({"choices":[{"index":0,"delta":{"content":seg}}]}) for seg in ["你","好"]]
        stop = event({"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]})
        terminal = b"data: [DONE]\r\n\r\n"
        def consume(chunks):
            buf = bytearray(); text = ""; stopped = done = False
            for piece in chunks:
                buf.extend(piece)
                while b"\r\n\r\n" in buf:
                    i = buf.index(b"\r\n\r\n")
                    data = bytes(buf[:i]); del buf[:i+4]
                    value = data.decode("utf-8").removeprefix("data: ")
                    if value == "[DONE]":
                        done = bool(stopped and text.strip()); continue
                    choice = json.loads(value)["choices"][0]
                    text += choice["delta"].get("content","")
                    stopped = choice.get("finish_reason")=="stop"
            return text, done
        data=b"".join(parts)+stop+terminal
        for split in range(len(data)+1):
            self.assertEqual(consume([data[:split], data[split:]]),("你好",True))
        self.assertEqual(consume([bytes([b]) for b in data]),("你好",True))
        for bad in [b"".join(parts)+stop,terminal,b"".join(parts)+terminal]:
            self.assertFalse(consume([bad])[1])
        sse=source("AI08DeepSeekSSE")
        for gate in ["guard stopped && readable", "guard let reason = raw as? String, reason == \"stop\"",
                     "String(data: line, encoding: .utf8)", "guard processed <= 256 * 1024","if !done { throw"]:
            self.assertIn(gate,sse)
if __name__ == "__main__": unittest.main(verbosity=2)
