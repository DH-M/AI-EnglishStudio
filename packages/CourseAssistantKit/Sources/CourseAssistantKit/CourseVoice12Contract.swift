import Foundation

public enum CourseVoicePhase12: String, Equatable {
    case idle, authorizing, listening, confirming, requesting, speaking, paused, ended, failed
}
public enum CourseInputMode12: String, Equatable { case text, voice }

/// An input segment and a model turn never share a cancellation token. Audio bytes
/// live only in the system recognizer buffer. Only approved text can reach the engine.
enum VoiceInput12 {
    case partial(String)
    case voiceActivity
    case final(String, confident: Bool)
    case failure(VoiceProblem12)
}
enum VoiceProblem12: Error, Equatable {
    case microphone, speechPermission, locale, unavailable, noSpeech, input, lost, output, cancelled
    var caption: String {
        switch self {
        case .microphone: return "未获麦克风许可。可到系统设置开启，或改用文字。"
        case .speechPermission: return "未获语音识别许可。可到系统设置开启，或改用文字。"
        case .locale: return "此语言的设备端听写不可用。可换语言或用文字；不会上传音频。"
        case .unavailable: return "设备端听写暂不可用。可稍后重说或改用文字。"
        case .noSpeech: return "未取得可靠语音，没有发送。可继续说或改用文字。"
        case .input: return "录音输入不可用。请检查麦克风或耳机，再点继续说。"
        case .lost: return "音频已中断或设备已切换。确认后点继续说。"
        case .output: return "本机朗读不可用。回复已保留，可读文字或继续说。"
        case .cancelled: return "已暂停收音。"
        }
    }
}
@MainActor protocol CourseVoiceIO12: AnyObject {
    func authorize(locale: String, stillAllowed: @escaping @MainActor () -> Bool) async throws
    func listen(locale: String, receive: @escaping @MainActor (VoiceInput12) -> Void) throws
    /// Stop input now; allow the local recognizer to deliver its final result.
    func finishInput()
    func speak(_ text: String, locale: String, started: @escaping @MainActor () -> Void,
               finished: @escaping @MainActor (Bool) -> Void) throws
    func stop()
    /// A real post-stop observation, not an instruction to stop later.
    var offlinePracticeQuiescent: Bool { get }
}

enum VoiceIntent12: Equatable { case end, wait, confirmEnd, question }
enum CourseVoiceIntents12 {
    private static func words(_ s:String)->String {
        // Deliberately keep all punctuation except innocuous pauses, and do not
        // strip quoted commands or turn non-commands into control phrases.
        s.lowercased().filter { !$0.isWhitespace && !"，,。.!！、;；".contains($0) }
    }
    static func classify(_ s: String) -> VoiceIntent12 {
        let v=words(s)
        if ["好明白了你先退下","明白了你先退下","好你先退下","你先退下","先这样结束对话","结束对话","结束本次对话","请结束对话","endthisconversation","endtheconversation","goodbyefornow"].contains(v) { return .end }
        if ["等一下","等一等","让我想想","等一下让我想想","waitamoment","letmethink"].contains(v) { return .wait }
        if ["先退下","退下","先这样","先结束","就聊到这里","endconversation"].contains(v) { return .confirmEnd }
        return .question
    }
    static func needsSelection(_ s:String) -> Bool {
        ["解释这句话","请解释这句话","这句话是什么意思","为什么这里用这个","这个是什么意思","这里是什么意思","这里呢","这个呢","这个","这里","这句呢","whataboutthis","whatdoesthissentencemean","explainthissentence","explainthis"].contains(words(s).trimmingCharacters(in:CharacterSet(charactersIn:"?？")))
    }
}
