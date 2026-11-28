import Foundation
#if canImport(JavaScriptCore)
import JavaScriptCore
#elseif canImport(CJavaScriptCore)
// Linux, for the command-line tests: the same JavaScriptCore, from WebKitGTK (see Tools/CJavaScriptCore).
import CJavaScriptCore
#endif

/// Runs the JavaScript in `ClipEngineBundle` (Obsidian Web Clipper's template engine) and
/// passes requests to it. Everything crosses as JSON text, so this file knows nothing about
/// templates: it starts the script once, hands it a request and reads back the answer.
///
/// The engine can't reach the network, the page or any file. It is given text and gives text back.
final class ClipScriptEngine {

    /// One engine for the app, started the first time a template is rendered. Nil if the
    /// script could not be started, in which case templates fall back to plain substitution.
    static let shared = ClipScriptEngine()

    private let context: JSGlobalContextRef
    private let lock = NSLock()

    init?() {
        guard let context = JSGlobalContextCreate(nil) else { return nil }
        self.context = context
        // Loading the bundle defines `BelloClip`. (On failure `deinit` lets the context go.)
        guard evaluate(ClipEngineBundle.source + "\n;typeof BelloClip.start") == "function" else { return nil }
    }

    deinit {
        JSGlobalContextRelease(context)
    }

    /// Asks the script to do one of its jobs ("render", "selectors", "formatDate"). Nil if the
    /// request couldn't be put into words, or the script failed or gave no answer.
    func ask<Request: Encodable, Answer: Decodable>(_ job: String, _ request: Request, expecting: Answer.Type = Answer.self) -> Answer? {
        guard let data = try? JSONEncoder().encode(request), let text = String(data: data, encoding: .utf8),
              let reply = call(job, text), let replyData = reply.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(Envelope<Answer>.self, from: replyData) else { return nil }
        return envelope.ok
    }

    private struct Envelope<Answer: Decodable>: Decodable {
        var ok: Answer?
    }

    /// The script's answer to one request, as JSON text.
    ///
    /// The engine works with promises, which only settle once a call into the script has
    /// returned. So the request is made in one call and its answer collected in a second.
    private func call(_ job: String, _ request: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        setGlobal("belloClipJob", to: job)
        setGlobal("belloClipRequest", to: request)
        guard evaluate("BelloClip.start(belloClipJob, belloClipRequest); belloClipRequest = null; 'started'") == "started" else { return nil }
        return evaluate("BelloClip.take()")
    }

    private func setGlobal(_ name: String, to text: String) {
        let key = Self.makeString(name)
        let value = Self.makeString(text)
        defer { JSStringRelease(key); JSStringRelease(value) }
        JSObjectSetProperty(context, JSContextGetGlobalObject(context), key, JSValueMakeString(context, value), 0, nil)
    }

    /// Runs a script and gives its value if that is a string, or nil (also when the script threw).
    private func evaluate(_ script: String) -> String? {
        let source = Self.makeString(script)
        defer { JSStringRelease(source) }
        var exception: JSValueRef?
        guard let value = JSEvaluateScript(context, source, nil, nil, 0, &exception), exception == nil,
              JSValueIsString(context, value), let copied = JSValueToStringCopy(context, value, nil) else { return nil }
        defer { JSStringRelease(copied) }
        let size = JSStringGetMaximumUTF8CStringSize(copied)
        var buffer = [CChar](repeating: 0, count: size)
        let written = JSStringGetUTF8CString(copied, &buffer, size)
        guard written > 0 else { return nil }
        // `written` counts the closing zero; text that itself holds a zero byte stays whole.
        return String(decoding: buffer[..<(written - 1)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func makeString(_ text: String) -> JSStringRef {
        let units = Array(text.utf16)
        return units.withUnsafeBufferPointer { JSStringCreateWithCharacters($0.baseAddress, $0.count) }
    }
}
