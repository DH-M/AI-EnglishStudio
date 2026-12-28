import Foundation

/// All course transitions are synchronous. Audio and persistence are returned effects.
/// A callback is accepted only for the issued operation at the still-current scope.
struct P43Lesson {
    let mode: P43Mode, source: String, available: Set<String>
    private(set) var pageID = UUID(), sessionID = UUID(), attemptID = UUID()
    private(set) var node: P43Node = .landing, layout: P43LayoutID, layoutRevision = 0
    private(set) var strength: P43Strength = .trySpeaking, style: P43FreeStyle = .solo, length: P43Length = .word
    private(set) var topicID: String?, exerciseID: String?, objectID: String?, startIndex = 0
    private(set) var found = false, helpOpen = false, listenOnly = false, slow = false
    private(set) var pendingIntent: P43Intent?, display: P43Display?, active: P43Play?
    private(set) var lastLineID: String?, heardQuestion: String?, directionText: String?, notice: String?
    private(set) var facts: [P43Fact] = [], direction = -1, ended = false
    private var presentedDisplay: UUID?, begunAudio: UUID?, intentScope: P43Scope?
    private var beforePreview: (display: P43Display, presented: UUID?)?
    private var currentCue: Cue?, queue: [Cue] = [], lastCue: Cue?, demoAct = 0
    private var effects: [P43Effect] = [], sealed = false
    private var carryAttempt: UUID?
    private var linkedAudioID:UUID?, linkedAudioLine:String?, linkedSeen=Set<UUID>()
    private let clock: () -> Date
    private struct Cue {
        let line: String, role: String, help: P43Help?, reveals: Bool, purpose: String
        init(_ line:String,_ role:String = "Sam",_ help:P43Help? = nil,_ reveals:Bool = false,_ purpose:String = "prompt") {
            self.line=line;self.role=role;self.help=help;self.reveals=reveals;self.purpose=purpose
        }
    }
    init(mode:P43Mode,layout:P43LayoutID = .morning,source:String,available:Set<String>,clock:@escaping ()->Date = Date.init){
        self.mode=mode;self.layout=layout;self.source=source;self.available=available;self.clock=clock
    }
    var visibleLineID:String? {display?.lineID}
    var exercise:P43Exercise? {exerciseID.flatMap(P43Content.exercise)}
    var topic:P43Topic? {P43Content.topic(topicID)}
    var scope:P43Scope {P43Scope(pageID:pageID,sessionID:sessionID,attemptID:attemptID,taskID:taskID,layout:layout,layoutRevision:layoutRevision)}
    var taskID:String {
        let identity:String
        if let g=exercise, node == .exercise {identity=g.key}
        else if node == .free {identity="my-room.speaking.free."+(topic?.key ?? "open")+".start."+String(startIndex+1)}
        else {identity="my-room.speaking.story."+node.rawValue}
        return identity+"."+layout.rawValue+"."+(objectID ?? "none")
    }
    var activityID:String { "my-room.speaking."+mode.rawValue }
    var availableObjects:[String] {P43Content.objects(in:layout)}
    var performable:Bool {node != .landing && node != .recap && !ended}
    var alreadyRevealed:Bool {facts.contains{$0.scope.taskID==taskID && $0.revealed}}
    var mayRehearse:Bool {node == .free && topic?.canRehearse==true}
    var questionID:String? {
        if listenOnly{return nil}
        switch node {
        case .s06a:return "P01";case .s06b:return "E01";case .s06Transfer:return "Q01";case .s07a:return "Q03";case .s07d:return "Q05";case .s07c:return "Q04";case .s07f:return "Q06";case .s08a:return "Q08";case .exercise:
            if exerciseID=="G13" {return ["book":"Q13","cup":"Q03","notebook":"E21"][objectID ?? ""]}
            if exerciseID=="G14" && objectID != "book" {return "Q05"}
            return exercise?.promptLine;default:return nil
        }
    }
    var publicTitle:String {
        if node == .exercise {
            if ["G10","G11","G12","G14","G15"].contains(exerciseID ?? ""),let o=objectID{return "说说"+P43Content.name(o)+"在哪里"}
            if exerciseID=="G13",let o=objectID{return "帮忙找"+P43Content.name(o)}
            return exercise?.title ?? "自选练习"
        }
        if node == .free {return topic?.title ?? "直接开口"}
        switch node {
        case .s06a,.s06b,.s06Transfer:return "我看见了什么"
        case .s07a:return "听听 Sam 在找什么"
        case .s07d:return "说说物品的位置"
        case .s07c,.s07f:return "故事接下来怎样了"
        case .s08a,.s08b,.s08Thanks:return "换你问 Sam"
        case .landing:return "My Room 离线口语"
        case .recap:return "当次回顾"
        default:return "说一句"
        }
    }
    var publicPrompt:String {
        if node == .exercise {
            if ["G10","G11","G12","G14","G15"].contains(exerciseID ?? ""),let o=objectID{return "这次说的是"+P43Content.name(o)+"。看看眼前的图，它在哪儿？一个词也可以。"}
            if exerciseID=="G13",let o=objectID{return "指一指"+P43Content.name(o)+"，也可以说说它在哪儿。"}
            return exercise?.prompt ?? "试着说一句。"
        }
        if node == .free {return (topic.map{$0.starts[startIndex]} ?? "看着图，想说什么就说什么。")+" 用自己的话说，想停就停。"}
        switch node {
        case .s06a:return "看看 Sam 指着的东西。你可以跟着说，也可以只听。"
        case .s06b:return "先听一个词块，再把它连成一句。"
        case .s06Transfer:return "Sam 指着另外一样东西。你看到了什么？"
        case .s07a:return "听一听，再指给 Sam 看。"
        case .s07d:return "Sam 想知道杯子的位置。一个词也可以。"
        case .s07c:return "听听 Sam 找到后怎么说。"
        case .s07f:return "Sam 向你道谢。想回应就说，也可以继续。"
        case .s08a:return "你的书找不到了。先自己问，准备好再确认。"
        case .s08b:return "你问过书的位置。可以再听 Sam 的回答，也可以指一指书。"
        case .s08Thanks:return "想谢谢 Sam 吗？也可以直接结束。"
        default:return ""
        }
    }
    func mayShowWordUsage(_ o:String)->Bool {
        guard availableObjects.contains(o),let card=P43Content.wordCard(o) else{return false}
        let sensitive = node == .s08a || (node == .free && style == .rehearsal) || ["G17","G18","G20","G21","G23"].contains(exerciseID ?? "")
        if sensitive,card.exampleID==P43Content.subject(o,in:layout),card.exampleID != nil {
            return facts.contains{$0.kind=="intentConfirmed" && $0.scope.layoutRevision==layoutRevision && $0.scope.attemptID==attemptID && $0.objectID==o}
        }
        return true
    }
    var confirmedLocationReply:String? {
        guard node == .s08b, objectID=="book",
              facts.contains(where:{ $0.confirmsBook(in:layout, revision:layoutRevision, session:sessionID) })
        else{return nil}
        return P43Content.answer("book",in:layout).flatMap{available.contains($0) ? $0:nil}
    }
    var canReplay:Bool {lastLineID != nil || questionID != nil || confirmedLocationReply != nil}
    var helpUtteranceID:String? {
        if let c=lastCue,c.role=="Sam",["reply","question","questionReplay","storyBeat","replay"].contains(c.purpose) {return c.line}
        return heardQuestion ?? confirmedLocationReply ?? questionID
    }
    var phraseID:String? {
        if positionHelpApplies {return positionIDs.first}
        if node == .free && topicID=="F02", let o=objectID {
            return ["cup":"P01","book":"P02","desk":"P03","chair":"P04","pen":"P11","notebook":"P12"][o]
        }
        return rawDemoIDs.first{ $0.hasPrefix("P") && !["P09","P10"].contains($0)}
    }
    var exampleID:String? {
        if positionHelpApplies,let o=objectID {return P43Content.answer(o,in:layout) ?? P43Content.subject(o,in:layout)}
        return rawDemoIDs.last{["Q","D","E"].contains(String($0.prefix(1)))}
    }
    var starterID:String? {
        if positionHelpApplies {return "P10"}
        if [.s06a,.s06b,.s06Transfer].contains(node) || ["G01","G02","G03","G07"].contains(exerciseID ?? "") {return "P09"}
        return nil // My book? or a complete answer is NOT an unfinished starter.
    }
    var pairObjects:[String] {
        guard exerciseID=="G07",node == .exercise else{return []}
        var pair=[String]()
        for f in facts where f.scope.attemptID==attemptID {
            guard let o=f.objectID else{continue}
            if f.kind=="pairPicked",!pair.contains(o),pair.count<2 {pair.append(o)}
            if f.kind=="pairRemoved"{pair.removeAll{$0==o}}
        }
        return pair
    }
    var modelLineIDs:[String] {demoIDs}
    var demoIDs:[String] { rawDemoIDs.filter{available.contains($0)} }
    private var rawDemoIDs:[String] {
        let ids:[String]
        switch node {
        case .s06a:ids=["W01","P01"];case .s06b:ids=["P09","P01","E01"];case .s06Transfer:ids=["Q02","P02","E02"]
        case .s07a:ids=["Q14"];case .s07d:ids=positionIDs
        case .s07c:ids=["Q04"];case .s07f:ids=["Q07","E16"];case .s08a:ids=["P14","Q09"]
        case .s08b:ids=confirmedLocationReply.map{[$0]} ?? [];case .s08Thanks:ids=["Q06","E22"]
        case .exercise:
            if exerciseID=="G07" && Set(pairObjects) != Set(["cup","book"]){ids=[]}
            else {ids=P43Content.audioIDs(for:exerciseID ?? "",layout:layout,object:objectID)}
        case .free:ids=P43Content.audioIDs(for:topicID ?? "",layout:layout,object:objectID,start:startIndex)
        default:ids=[]
        }
        return ids
    }
    private var positionHelpApplies:Bool {node == .s07d || ["G10","G11","G12","G13","G14","G15"].contains(exerciseID ?? "") || topicID=="F03"}
    private var positionIDs:[String] {
        guard let o=objectID else{return []}
        return [P43Content.short(o,in:layout),P43Content.answer(o,in:layout),P43Content.subject(o,in:layout)].compactMap{$0}
    }
    var recap:[String] {
        var lines:[String]=[]
        func count(_ k:String)->Int {facts.filter{$0.kind==k}.count}
        if facts.contains(where:{$0.kind=="foundObject" && $0.objectID=="cup"}) {lines.append("你帮 Sam 找到了杯子。")}
        if facts.contains(where:{$0.kind=="intentConfirmed" && $0.objectID=="book" && $0.phase=="location"}){lines.append("你选择了问书的位置。")}
        if facts.contains(where:{$0.kind=="conversationQuestion"}) {lines.append("你和 Sam 聊到了书的位置。")}
        let questionReplays=facts.filter{$0.phase=="completed" && ($0.kind=="questionReplay" || ($0.kind=="help" && $0.helpKind=="question"))}.count
        if questionReplays>0 {lines.append("你完整重听了 "+String(questionReplays)+" 次问题。")}
        let examples=facts.filter{$0.phase=="completed" && (["example","exampleSequence","linkedExample"].contains($0.kind) || ($0.kind=="help" && ["example","phrase","starter"].contains($0.helpKind ?? "")))}.count
        if examples>0 {lines.append("你听完了 "+String(examples)+" 次表达示范。")}
        if mode == .free {
            let keys=facts.filter{["sessionBegan","topicChanged"].contains($0.kind)}.map{$0.scope.taskID}
            let titles=P43Content.topics.filter{ t in keys.contains{$0.hasPrefix("my-room.speaking.free."+t.key+".")} }.map(\.title)
            if !titles.isEmpty {lines.append("你选过的话题："+titles.joined(separator:"、")+"。")}
        }
        if count("selfReport")>0 {lines.append("你标记了自己开口说过（"+String(count("selfReport"))+" 次）。")}
        let demos=facts.filter{$0.kind=="performance" && $0.phase=="completed"}.count
        if demos>0{lines.append("你听完了 "+String(demos)+" 句角色示范。")}
        let looked=facts.filter{$0.kind=="helpPresented" && $0.helpKind=="word"}.compactMap(\.objectID)
        if let o=looked.last{lines.append("你查看过 "+o+" 的整词帮助。")}
        if count("clipSaved")>0{lines.append("本次曾保存 "+String(count("clipSaved"))+" 段录音。")}
        if count("clipHeard")>0{lines.append("你回听了 "+String(count("clipHeard"))+" 次。")}
        if node == .recap && lines.isEmpty {lines.append(mode == .free ? "本次自练已结束。" : "这次浏览了故事。")}
        return lines
    }
    var recommendation:String? {
        guard ended,let f=facts.last(where:{$0.kind=="helpPresented" && $0.revealed}) else{return nil}
        return f.helpKind == "word" ? "想再试一次吗？藏起词卡，自己说说看。" : "想再试一次吗？藏起示范，用自己的话说一遍。"
    }
    /// Replace the media subset from the host's verified, profile-isolated store.
    /// Rows for deleted/missing clips retain history but have no usable file reference.
    /// A failed query should never call this method; it does not emit persistence effects.
    @discardableResult mutating func reconcileMediaFacts(_ receipts:[P43Fact])->Bool {
        guard !sealed,Set(receipts.map(\.id)).count==receipts.count,
              receipts.allSatisfy({$0.scope.sessionID==sessionID && ["clipSaved","clipHeard"].contains($0.kind) && $0.phase=="completed"}) else{return false}
        let other=facts.filter{!["clipSaved","clipHeard"].contains($0.kind)}
        let otherIDs=Set(other.map(\.id))
        guard !receipts.contains(where:{otherIDs.contains($0.id)}) else{return false}
        // Keep learner actions in original causal order, including equal wall-clock
        // timestamps. Rehydrating media must not reorder a pick followed by an undo.
        facts=other+receipts
        return true
    }
    private func dateDay(_ date:Date)->String {
        var cal=Calendar(identifier:.gregorian);cal.timeZone = .current
        let c=cal.dateComponents([.year,.month,.day],from:date)
        return String(format:"%04d-%02d-%02d",c.year ?? 0,c.month ?? 0,c.day ?? 0)
    }
    private mutating func fact(_ kind:String,_ phase:String = "completed",_ help:P43Help?=nil,_ reveal:Bool=false,_ line:String?=nil,object:String?=nil,clip:UUID?=nil,at givenScope:P43Scope?=nil) {
        let date=clock()
        // An observed word card has an existing stable KnowledgeItem. Mere visibility,
        // recordings or an open free topic do not imply a target or assessed dimension.
        let item:String?
        if let gs=givenScope,listenOnly,node != .exercise,node != .free {
            item=gs.taskID.components(separatedBy:".").last
        } else {item=object ?? objectID}
        let oldWords=["book","cup","desk","chair","window","picture"]
        var kids=[String](),dimensions=[String]()
        // These tags describe the exercise/known material, never an assessment of the learner.
        // Only identifiers present in my-room-listening v3's seven verified KnowledgeItem links.
        if kind=="helpPresented" && help == .word,let o=item,oldWords.contains(o) {
            kids=["word-"+o];if phase=="shown"{dimensions=["readingComprehension"]}
        } else if kind=="foundObject",let o=item,oldWords.contains(o) {
            kids=["word-"+o];dimensions=["visualComprehension"]
        } else if kind=="selfReport",mode == .guided && objectID != nil {
            dimensions=["speaking"] // target of this attempt, not proof of what was said
        } else if ["help","example","exampleSequence","linkedExample","performance","question","questionReplay","reply","storyBeat","replay"].contains(kind),phase=="completed",let line {
            dimensions=["listeningComprehension"]
            if let o=P43Content.words.first(where:{$0.value==line})?.key,oldWords.contains(o){kids=["word-"+o]}
            else if line=="P05"{kids=["phrase-on-the-desk"]}
        }
        let f=P43Fact(id:UUID(),scope:givenScope ?? scope,activityID:activityID,source:source,kind:kind,phase:phase,objectID:item,lineID:line,helpKind:help?.rawValue,clipRef:clip,revealed:reveal,knowledgeIDs:kids,dimensions:dimensions,occurredAtUTC:date,learningDay:dateDay(date))
        facts.append(f);effects.append(.event(f))
    }
    private mutating func clearVoice(clearLast:Bool=true) {
        if let c=currentCue,active != nil,begunAudio != nil {fact(c.purpose,"interrupted",c.help,false,c.line)}
        effects.append(.stop);active=nil;currentCue=nil;queue=[];begunAudio=nil;inFlightIntent=nil;linkedAudioID=nil;linkedAudioLine=nil
        if clearLast {lastLineID=nil;lastCue=nil;heardQuestion=nil}
    }
    private mutating func clearView() {display=nil;presentedDisplay=nil;helpObject=nil;beforePreview=nil}
    private mutating func invalidate() {clearVoice();clearView();pendingIntent=nil;intentScope=nil;helpOpen=false;notice=nil;directionText=nil}
    private mutating func show(_ c:Cue) {display=P43Display(id:UUID(),scope:scope,lineID:c.line,role:c.role,help:c.help,reveals:c.reveals);presentedDisplay=nil}
    private mutating func issue(_ c:Cue,showText:Bool=false) {
        guard available.contains(c.line),P43Content.clips[c.line] != nil else {notice="这一句的离线声音不可用。可以看示范、自己说或返回。";queue=[];return}
        let v=P43Play(id:UUID(),scope:scope,lineID:c.line,role:c.role,rate:slow ? 0.8:1)
        active=v;currentCue=c;begunAudio=nil
        if showText {show(c)}
        effects.append(.play(v))
    }
    private mutating func play(_ cues:[Cue],showFirst:Bool=false) {
        clearVoice(clearLast:false);guard !cues.isEmpty else{return}
        guard cues.allSatisfy({available.contains($0.line)}) else{notice="这组声音尚未齐备，可以自己说或选别的练习。";return}
        queue=Array(cues.dropFirst());issue(cues[0],showText:showFirst)
    }
    private mutating func stable() {
        if mode == .guided && !ended && performable && !listenOnly {effects.append(.checkpoint(snapshot))}
    }
    var snapshot:P43Snapshot? {
        guard mode == .guided,performable else{return nil}
        return P43Snapshot(edition:P43Content.edition,sessionID:sessionID,attemptID:attemptID,node:node,exerciseID:exerciseID,layout:layout,layoutRevision:layoutRevision,objectID:objectID,found:found,strength:strength,source:source,facts:facts)
    }
    private mutating func move(_ target:P43Node,auto:Bool=true, completedExample:String?=nil) {
        invalidate();attemptID=UUID();node=target;listenOnly=false
        switch target {
        case .s06a,.s06b,.s07a,.s07d,.s07c,.s07f:objectID="cup"
        case .s06Transfer,.s08a,.s08b,.s08Thanks:objectID="book"
        default:break
        }
        if auto, let line=questionID, strength != .independent || [.s06a,.s06b,.s07c,.s07f,.s08a].contains(target) {
            issue(Cue(line,"Sam",nil,false,(target == .s07c || target == .s07f) ? "storyBeat":"question"))
        } else if target == .s07c && auto {issue(Cue("Q04","Sam",nil,false,"storyBeat"))}
        if strength == .follow && target == .s07d,let short=P43Content.short("cup",in:layout){show(Cue(short,"示范 · 学习者",.phrase,true,"example"))}
        if let line = completedExample, target == .s06b, line == "E01" {
            fact("example","completed",.example,true,line)
        }
        stable()
    }
    private mutating func begin() {let closing=performable && !sealed;invalidate();if closing {fact("sessionEnded","restarted");if mode == .guided {effects.append(.checkpoint(nil))}};carryAttempt=nil;sessionID=UUID();attemptID=UUID();pageID=UUID();ended=false;sealed=false;found=false;facts=[];exerciseID=nil;topicID=nil;startIndex=0;objectID=nil;style = .solo;length = .word;direction = -1;listenOnly=false}
    private mutating func finish() {
        guard !ended else{return}
        invalidate();fact("sessionEnded");if mode == .guided {effects.append(.checkpoint(nil))};ended=true;node = .recap;listenOnly=false
    }
    private mutating func advance() {
        switch node {
        case .s06a:move(.s06b)
        case .s06b:move(.s06Transfer)
        case .s06Transfer:move(.s07a)
        case .s07a:notice="先指一指物品，也可以选跳过寻找。"
        case .s07d:move(found ? .s07c:.s08a)
        case .s07c:if found {play([Cue("Q04","Sam",nil,false,"storyBeat")])}
        case .s07f:move(.s08a)
        case .s08a:notice="先选要问的物品并确认，也可跳过。"
        case .s08b:move(.s08Thanks,auto:false)
        case .s08Thanks,.exercise:finish()
        case .free:nextDirection()
        default:break
        }
    }
    private mutating func nextDirection() {
        let options=P43Content.directions(topic:topicID,object:objectID,layout:layout)
        direction=(direction+1)%options.count
        if options[direction]==directionText && options.count>1 {direction=(direction+1)%options.count}
        directionText=options[direction]
    }
    private mutating func help(_ h:P43Help,_ chosen:String?) {
        guard performable,helpOpen,!listenOnly else{return}
        var line:String?,reveals=false;let role="本地帮助"
        let obj = chosen ?? objectID
        switch h {
        case .word:
            if let o=obj,availableObjects.contains(o) {line=P43Content.words[o];reveals = (o==objectID && [.s06a,.s06Transfer,.s07a].contains(node))}
        case .starter:line=starterID
        case .question,.translation:line=helpUtteranceID
        case .phrase:line=phraseID;reveals=line != nil
        case .example:line=exampleID;reveals=line != nil
        case .usage:line=positionHelpApplies ? positionIDs.first:nil;reveals=line != nil
        }
        guard let l=line, P43Content.clips[l] != nil else {notice="当前情境没有这项示范，你可以继续自己说。";return}
        if h == .usage, node == .s08a || (exerciseID != nil && ["G17","G18","G20","G21","G23"].contains(exerciseID!)) {
            notice="可以先听问法，确认后 Sam 才回答位置。";return
        }
        let c=Cue(l,role,h,reveals,"help")
        clearVoice(clearLast:false);show(c);helpObject=obj
        if h != .translation && h != .usage {issue(c)}
        else if h == .usage,let o=obj,let pos=P43Content.place(of:o,in:layout) {notice="图里的"+P43Content.name(o)+"在"+P43Content.locationName(pos)+"，可以听与图一致的短语。"}
    }
    private var helpObject:String?, inFlightIntent:P43Intent?
    private func performedScope(line:String)->P43Scope {
        guard listenOnly,node != .free,node != .exercise else{return scope}
        let n:P43Node,o:String
        switch demoAct {
        case 0:n=line=="E02" || line=="Q01" ? .s06Transfer:(line=="E01" ? .s06b:.s06a);o=n == .s06Transfer ? "book":"cup"
        case 1:n=line=="Q03" ? .s07a:(line=="Q04" ? .s07c:(line=="Q06" || line=="Q07" ? .s07f:.s07d));o="cup"
        default:n=line=="Q09" || line=="Q08" ? .s08a:(line=="Q06" || line=="Q07" ? .s08Thanks:.s08b);o="book"
        }
        return .init(pageID:pageID,sessionID:sessionID,attemptID:attemptID,taskID:"my-room.speaking.story."+n.rawValue+"."+layout.rawValue+"."+o,layout:layout,layoutRevision:layoutRevision)
    }
    private mutating func markDisplay(_ id:UUID) {
        guard let d=display,d.id==id,d.scope==scope,presentedDisplay != id else{return}
        presentedDisplay=id
        if let h=d.help { fact("helpPresented","shown",h,d.reveals,d.lineID,object:helpObject) }
        else if d.reveals {fact("examplePresented","shown",nil,true,d.lineID,at:performedScope(line:d.lineID))}
    }
    private func validIntent(_ i:P43Intent)->Bool {
        if listenOnly || !performable || helpOpen{return false}
        let freeRehearse = mayRehearse && style == .rehearsal
        switch i {
        case .location(let o):
            guard availableObjects.contains(o),P43Content.answer(o,in:layout) != nil else{return false}
            if freeRehearse {return topicID=="F03" || topicID=="F04" || topicID=="F05"}
            if node == .s08a {return o=="book"}
            guard node == .exercise else{return false}
            return (exerciseID=="G17" && o=="book") || (exerciseID=="G18" && o=="cup") || (exerciseID=="G23" && o=="notebook") || (exerciseID=="G19" && facts.contains{$0.scope.sessionID==sessionID && $0.scope.layoutRevision==layoutRevision && $0.kind=="intentConfirmed" && $0.phase=="requestHelp"})
        case .confirmLocation(let o,let p):
            guard availableObjects.contains(o),P43Content.answer(o,in:layout) != nil,["on-desk","on-chair","under-desk"].contains(p) else{return false}
            return (freeRehearse && ["F03","F04"].contains(topicID ?? "")) || (node == .exercise && ((exerciseID=="G20" && o=="book" && p=="on-chair") || (exerciseID=="G21" && o=="cup" && p=="on-desk")))
        case .requestHelp:return (freeRehearse && topicID=="F05") || (node == .exercise && exerciseID=="G19")
        case .thank:return freeRehearse || node == .s08Thanks || (node == .exercise && exerciseID=="G24")
        }
    }
    private mutating func confirmIntent() {
        guard let i=pendingIntent,intentScope==scope,validIntent(i) else{return}
        pendingIntent=nil;intentScope=nil
        var ids:[String]=[], k:String, o=objectID
        switch i {
        case .location(let target):k="location";o=target;ids=[P43Content.answer(target,in:layout)].compactMap{$0}
        case .confirmLocation(let target,let p):k="verifyLocation";o=target
            ids=P43Content.place(of:target,in:layout)==p ? ["Q16"]:["Q17"]+[P43Content.answer(target,in:layout)].compactMap{$0}
        case .requestHelp:k="requestHelp";ids=["Q15"]
        case .thank:k="thank";ids=["Q07"]
        }
        guard !ids.isEmpty,ids.allSatisfy({available.contains($0)}) else{notice="这张图暂时没有配套回答。可以自己讲、查词或结束。";return}
        fact("intentConfirmed",k,nil,false,nil,object:o)
        if node == .s08a {move(.s08b,auto:false)}
        if node == .free,let o,o != objectID {invalidate();objectID=o;attemptID=UUID()}
        play(ids.map{Cue($0,"Sam",nil,false,"reply")},showFirst:true);inFlightIntent=i;stable()
    }
    private func actForNode()->Int {
        switch node {case .s06a,.s06b,.s06Transfer:return 0;case .s07a,.s07d,.s07c,.s07f:return 1;case .s08a,.s08b,.s08Thanks:return 2;default:return 0}
    }
    private func performance()->[Cue] {
        func sam(_ l:String,_ reveals:Bool=false)->Cue { Cue(l,"示范 · Sam",nil,reveals,"performance") }
        func learner(_ l:String,_ reveals:Bool=true)->Cue { Cue(l,"示范 · 学习者",nil,reveals,"performance") }
        if node == .exercise || node == .free {
            let ids=demoIDs;return ids.map{learner($0)}
        }
        switch demoAct {
        case 0:return [sam("P01",true),learner("E01"),sam("Q01"),learner("E02")]
        case 1:
            guard let ans=P43Content.short("cup",in:layout) else{return []}
            return [sam("Q03"),sam("Q05"),learner(ans),sam("Q04"),sam("Q06"),learner("Q07")]
        default:
            guard let ans=P43Content.answer("book",in:layout) else{return []}
            return [sam("Q08"),learner("Q09"),sam(ans,true),learner("Q06"),sam("Q07")]
        }
    }
    @discardableResult mutating func send(_ action:P43Action)->[P43Effect] {
        effects=[]
        if ended || sealed {
            if ended && !sealed,case let .clipHeard(clip,issued)=action,issued==scope,
               let owner=facts.last(where:{$0.kind=="clipSaved" && $0.clipRef==clip && $0.scope.sessionID==sessionID}) {
                fact("clipHeard",object:owner.objectID,clip:clip,at:owner.scope);return effects
            }
            if ended && !sealed && mode == .free {
                if case .saveBookmark = action,topicID != nil {
                    return [.bookmark(.init(edition:P43Content.edition,topicID:topicID,startIndex:startIndex,objectID:objectID,layout:layout,direction:direction))]
                }
                if case .clearBookmark = action {return [.bookmark(nil)]}
            }
            switch action {case .startStory,.startFree,.startExercise,.restoreStory,.restoreBookmark:break;default:return []}
        }
        switch action {
        case .enterVoice:
            guard performable, !listenOnly else { return [] }
            invalidate()
            style = .solo
        case .voice(let event, let issued):
            guard scope == issued, performable, !listenOnly, !helpOpen, active == nil, pendingIntent == nil else { return [] }
            switch event {
            case .named(let item):
                guard item == objectID, [.s06a,.s06b,.s06Transfer].contains(node) else { return [] }
                let next: P43Node = node == .s06a ? .s06b : node == .s06b ? .s06Transfer : .s07a
                move(next, auto:false, completedExample:next == .s06b ? "E01" : nil)
            case .located(let item, let place):
                guard node == .s07d, item == objectID, P43Content.place(of:item,in:layout) == place else { return [] }
                // Discovery and thanks were part of the finished reply, never reissue them.
                move(found ? .s07f : .s08a, auto:false)
            case .acknowledged:
                guard node == .s07f, found else { return [] }
                move(.s08a, auto:false)
            case .asked:
                guard node == .s08a, objectID == "book", P43Content.answer("book",in:layout) != nil else { return [] }
                fact("conversationQuestion","location",object:"book")
                move(.s08b, auto:false)
            case .hint(let help, let item, let line):
                guard item.map(availableObjects.contains) ?? true, line.map({P43Content.clips[$0] != nil}) ?? true else { return [] }
                let reveals = help == .example || help == .phrase || (help == .word && item == objectID && [.s06a,.s06Transfer,.s07a].contains(node))
                fact("helpPresented","shown",help,reveals,line,object:item)
                stable()
            }
        case .selectPair(let items, let issued):
            guard scope == issued, node == .exercise, exerciseID == "G07", !listenOnly, !helpOpen,
                  active == nil, items.count == 2, Set(items).count == 2,
                  items.allSatisfy(availableObjects.contains), items != pairObjects else { return [] }
            clearView()
            for item in pairObjects { fact("pairRemoved",object:item) }
            for item in items { fact("pairPicked",object:item) }
            stable()
        case .previewWord(let item, let issued):
            guard issued == scope, performable, !listenOnly, active == nil || helpOpen, availableObjects.contains(item),
                  let id = P43Content.words[item] else { return [] }
            if active != nil { clearVoice(clearLast:false) }
            if !helpOpen, let display { beforePreview = (display,presentedDisplay) }
            helpOpen = true
            helpObject = item
            let reveal = item == objectID && [.s06a,.s06Transfer,.s07a].contains(node)
            show(Cue(id,"本地帮助",.word,reveal,"help"))
        case .startStory(let n):
            guard mode == .guided,[.s06a,.s07a,.s07d,.s08a].contains(n), [.morning,.afternoon,.underDesk].contains(layout) else{notice="请选择可用的练习房间。";return []}
            var required=["Q08","Q07"]+[P43Content.answer("book",in:layout)].compactMap{$0}
            if n != .s08a {required.append("Q05")}
            if [.s06a,.s07a].contains(n){required += ["Q03","Q04","Q06"]}
            if n == .s06a {required += ["P01","E01","Q01"]}
            guard required.allSatisfy({available.contains($0)}) else{notice="这一幕的离线题面或回答尚未齐备，请选可用练习。";return []}
            begin();move(n);fact("sessionBegan","story")
        case .startExercise(let code):
            guard mode == .guided, let g=P43Content.exercise(code) else{return []}
            let selected:P43LayoutID = ["G10","G13","G17","G18","G20"].contains(code) && [.morning,.afternoon,.underDesk].contains(layout) ? layout:g.initialLayout
            let needed:[String] = [g.promptLine,(["G17","G18","G23"].contains(code) ? g.objectID.flatMap{P43Content.answer($0,in:selected)}:nil)].compactMap{$0}
            guard needed.allSatisfy({available.contains($0)}) else{notice="这项练习的离线题面或回答尚未齐备，请另选练习。";return []}
            begin();layout=selected;exerciseID=g.id;objectID=g.objectID;move(.exercise);fact("sessionBegan","exercise")
        case .startFree(let id,let start):
            guard mode == .free,(0..<3).contains(start),id == nil || P43Content.topic(id) != nil else{return []}
            if node == .free && !ended && !sealed {
                invalidate();attemptID=UUID();topicID=id;startIndex=start;style = .solo;direction = -1;carryAttempt=nil
                fact("topicChanged");directionText=topic?.starts[start]
            } else {
                begin();topicID=id;startIndex=start;move(.free,auto:false);fact("sessionBegan","free");directionText=topic?.starts[start]
            }
        case .setStrength(let value):
            guard performable,!listenOnly,mode == .guided else{return []}
            clearVoice();clearView();strength=value
            if value == .follow,let l=(node == .s07d ? positionIDs.first:demoIDs.first) {show(Cue(l,"示范 · 学习者",.example,true,"example"))}
            stable()
        case .setStyle(let value):
            guard node == .free,!listenOnly,value != .rehearsal || mayRehearse else{return []}
            invalidate();style=value;direction = -1
            if value == .inspiration{nextDirection()}
        case .setLength(let value):guard node == .free else{return []};length=value
        case .selectObject(let o):
            guard performable,availableObjects.contains(o),!listenOnly else{return []}
            if helpOpen {help(.word,o);break}
            if node == .exercise && exerciseID=="G07" {
                clearVoice();clearView()
                if pairObjects.contains(o) {fact("pairRemoved",object:o)}
                else if pairObjects.count<2 {fact("pairPicked",object:o)}
                else {notice="已选两样。先点一下要换掉的物品，再选另一样。"}
                stable();break
            }
            if node == .free || (node == .exercise && ["G08","G10","G13","G14","G15","G19"].contains(exerciseID ?? "")) {
                guard o != objectID else{return []}
                if node == .exercise {
                    if ["G10","G13","G14","G15","G19"].contains(exerciseID ?? "") && P43Content.answer(o,in:layout)==nil {notice="这里只能选择本图中有配套位置回答的物品。";break}
                    if exerciseID=="G08",!["pen","notebook"].contains(o) {notice="这段只练书写角的圆珠笔和笔记本。";break}
                }
                invalidate();objectID=o;attemptID=UUID();direction = -1;fact("objectSelected")
                if source=="card",facts.filter({$0.kind=="objectSelected"}).count==1 {carryAttempt=attemptID;fact("entryWordVisible","shown",.word,true,P43Content.words[o])}
                if style == .inspiration{nextDirection()}
                stable()
            }
        case .carryRevealedLine(let l):
            guard source=="card",node == .free,carryAttempt==attemptID,
                  demoIDs.contains(l),!facts.contains(where:{$0.kind=="entryExposure" && $0.lineID==l && $0.scope==scope}) else{return []}
            fact("entryExposure","shown",.example,true,l)
        case .find(let o):
            guard performable,availableObjects.contains(o),!listenOnly else{return []}
            if helpOpen {help(.word,o);break}
            let target=node == .s07a ? "cup":node == .s08b ? "book":node == .exercise && ["G09","G13"].contains(exerciseID ?? "") ? objectID:nil
            guard let target else{return []}
            if o != target {fact("pointedElsewhere",object:o);notice="再听一次，或找个词。";break}
            if node == .exercise, facts.contains(where:{$0.scope == scope && $0.kind == "foundObject" && $0.objectID == o}) {
                notice="已经找到了。可以说说看，也可以结束。";break
            }
            fact("foundObject",object:o)
            if node == .s07a {found=true;move(.s07d)}
            else if node == .s08b {move(.s08Thanks,auto:false)}
            else {notice="找到了。你可以说说看，也可以结束。";stable()}
        case .changeLayout(let new):
            guard performable,new != layout,!listenOnly else{return []}
            // Story facts or a prescribed single-variable practice must not silently move.
            guard node == .free || (node == .exercise && ["G10","G13","G17","G18","G20","G21"].contains(exerciseID ?? "") && [.morning,.afternoon,.underDesk].contains(new)) else{return []}
            invalidate();layout=new;layoutRevision+=1;attemptID=UUID();found=false;direction = -1
            if let o=objectID,!availableObjects.contains(o) {objectID=nil};if topicID=="F03" && objectID==nil {notice="先选眼前的物品，再试着说位置。"}
            fact("layoutChanged");stable()
        case .openHelp:guard performable,!listenOnly else{return []};clearVoice(clearLast:false);clearView();helpOpen=true
        case .help(let kind,let o):help(kind,o)
        case .closeHelp:
            guard helpOpen else { return [] }
            let saved = beforePreview
            clearVoice(clearLast:false)
            clearView()
            helpOpen = false
            if let saved, saved.display.scope == scope {
                display = saved.display
                presentedDisplay = saved.presented
            }
            stable()
        case .hideExample:clearVoice(clearLast:false);clearView();stable()
        case .retry:
            guard performable,!listenOnly else{return []};invalidate();attemptID=UUID();fact("retried");stable()
        case .continueStep:
            guard performable,!listenOnly,!helpOpen else{return []}
            if node == .s07c,active != nil {notice="请先听完或选择跳过。";break}
            advance()
        case .selfReport:
            guard performable,!listenOnly,!helpOpen else{return []}
            if !facts.contains(where:{$0.kind=="selfReport" && $0.scope.attemptID==attemptID}) {fact("selfReport")}
            if node == .exercise && ["G17","G18","G19","G20","G21","G23","G24"].contains(exerciseID ?? "") {stable()}
            else if node != .s08a && node != .s08Thanks && node != .free {advance()} else {stable()}
        case .skippedLine:
            guard performable,!listenOnly else{return []};fact("skipped","line")
            switch node{case .s07a:found=false;move(.s07d);case .s08a:finish();case .s07c:move(.s08a);case .s07f:move(.s08a);default:advance()}
        case .skippedAct:
            guard performable,!listenOnly else{return []};fact("skipped","act")
            switch actForNode(){case 0 where exerciseID==nil && node != .free:move(.s07a);case 1:found=false;move(.s08a);default:finish()}
        case .finish:guard performable else{return []};finish()
        case .propose(let intent):
            pendingIntent=nil;intentScope=nil
            guard !(active != nil && inFlightIntent==intent) else{break}
            guard validIntent(intent) else {notice="选择当前图中有配套回答的物品，或继续自己讲。";break}
            let target:String?
            switch intent {case .location(let o),.confirmLocation(let o,_):target=o;default:target=nil}
            if node == .free,let o=target,o != objectID {
                invalidate();objectID=o;attemptID=UUID();fact("objectSelected")
            } else {clearVoice(clearLast:false)}
            pendingIntent=intent;intentScope=scope
        case .confirm:confirmIntent()
        case .repeatLast:
            guard performable,!listenOnly else{return []}
            if let cue=lastCue {
                let question=["question","questionReplay"].contains(cue.purpose)
                play([Cue(cue.line,cue.role,cue.help,cue.reveals,question ? "questionReplay":"replay")])
            } else if let l=confirmedLocationReply {play([Cue(l,"Sam",nil,false,"replay")])}
            else if let l=questionID {play([Cue(l,"Sam",nil,false,"questionReplay")])}
        case .playDemo(let l):
            guard performable,!listenOnly,demoIDs.contains(l),P43Content.clips[l] != nil else{return []}
            let c=Cue(l,"示范 · 学习者",.example,true,"example");play([c],showFirst:true)
        case .stop:clearVoice(clearLast:false)
        case .setSlow(let v):clearVoice(clearLast:false);slow=v
        case .beginListenOnly:
            guard performable,!listenOnly else{return []}
            clearVoice();clearView();helpOpen=false;listenOnly=true;demoAct=actForNode()
        case .playPerformance:
            guard listenOnly else{return []};let list=performance()
            if list.isEmpty {notice="当前没有这段可听示范。"} else{play(list,showFirst:false)}
        case .nextPerformance:
            guard listenOnly else{return []};clearVoice();clearView()
            if node == .exercise || node == .free || demoAct==2 {finish()}else{demoAct+=1}
        case .endListenOnly:
            guard listenOnly else{return []};clearVoice();clearView();listenOnly=false;stable()
        case .inspire:
            guard node == .free,!helpOpen,!listenOnly else{return []}
            invalidate();style = .inspiration;nextDirection()
        case .nextSentence:guard node == .free,!listenOnly else{return []};nextDirection()
        case .saveBookmark:
            guard node == .free,topicID != nil else{return []}
            effects.append(.bookmark(.init(edition:P43Content.edition,topicID:topicID,startIndex:startIndex,objectID:objectID,layout:layout,direction:direction)))
        case .clearBookmark:effects.append(.bookmark(nil))
        case .linkedExample(let line,let origin,let phase,let operation):
            guard scope==origin,performable,!listenOnly,demoIDs.contains(line) else{return []}
            if phase=="started" && linkedSeen.insert(operation).inserted {
                linkedAudioID=operation;linkedAudioLine=line;fact("linkedExample","started",.example,true,line)
            } else if phase=="completed" && linkedAudioID==operation && linkedAudioLine==line {
                linkedAudioID=nil;linkedAudioLine=nil;fact("linkedExample","completed",.example,true,line);stable()
            }
        case .presentedWordUsage(let o,let issued):
            guard issued==scope,helpOpen,helpObject==o,mayShowWordUsage(o),let card=P43Content.wordCard(o),let d=display,
                  d.lineID==P43Content.words[o],!facts.contains(where:{$0.scope==scope && $0.kind=="wordUsagePresented" && $0.objectID==o}) else{return []}
            let reveal=o==objectID && card.exampleID.map { demoIDs.contains($0) || (positionHelpApplies && $0 == P43Content.subject(o,in:layout)) } == true
            fact("wordUsagePresented","shown",.usage,reveal,card.exampleID,object:o)
        case .playModelSequence:
            guard node == .free,!listenOnly,!helpOpen,!rawDemoIDs.isEmpty,rawDemoIDs.allSatisfy({available.contains($0)}) else{return []}
            play(rawDemoIDs.map{Cue($0,"示范 · 学习者",.example,true,"exampleSequence")})
        case .presented(let id):markDisplay(id)
        case .playbackStarted(let id):
            guard let p=active,p.id==id,p.scope==scope,begunAudio==nil,let c=currentCue else{return []}
            begunAudio=id
            if ["reply","question","questionReplay","storyBeat","replay"].contains(c.purpose){lastLineID=c.line;lastCue=c}
            if c.purpose=="question" || c.purpose=="questionReplay" {heardQuestion=c.line}
            if ["performance","question","questionReplay","storyBeat","reply","exampleSequence"].contains(c.purpose) {show(c)}
            if let h=c.help {fact("helpPresented","heardStart",h,c.reveals,c.line,object:helpObject)}
            fact(c.purpose,"started",c.help,c.reveals,c.line,object:helpObject,at:c.purpose=="performance" ? performedScope(line:c.line):nil)
        case .playbackCompleted(let id):
            guard let p=active,p.id==id,p.scope==scope,begunAudio==id,let c=currentCue else{return []}
            active=nil;begunAudio=nil;currentCue=nil;fact(c.purpose,"completed",c.help,c.reveals,c.line,object:helpObject,at:c.purpose=="performance" ? performedScope(line:c.line):nil)
            if !queue.isEmpty {let next=queue.removeFirst();issue(next);break}
            if c.purpose=="storyBeat",node == .s07c,found {move(.s07f)}
            stable()
        case .playbackFailed(let id):
            guard active?.id==id,active?.scope==scope else{return []}
            let c=currentCue;clearVoice(clearLast:false);fact(c?.purpose ?? "audio","failed",nil,false,c?.line);notice="未能播放。可以手动重听或继续练习。";stable()
        case .clipSaved(let clip,let issued),.clipHeard(let clip,let issued):
            guard performable,!listenOnly,issued==scope else{return []}
            let k:String
            if case .clipSaved = action {k="clipSaved";if facts.contains(where:{$0.kind==k && $0.clipRef==clip}) {return []}}else {
                guard let owner=facts.last(where:{$0.kind=="clipSaved" && $0.clipRef==clip && $0.scope.sessionID==issued.sessionID}) else{return []}
                fact("clipHeard",object:owner.objectID,clip:clip,at:owner.scope);stable();break
            }
            fact(k,clip:clip);stable()
        case .interrupt:
            invalidate();listenOnly=false;notice="声音已停止，准备好后再继续。";stable()
        case .leave:
            guard !sealed else{return []}
            invalidate();listenOnly=false;stable();sealed=true;pageID=UUID()
        case .restoreStory(let s):
            guard P43Content.canRestore(s),mode == .guided,s.edition==P43Content.edition,![.landing,.recap,.free].contains(s.node),
                  [.morning,.afternoon,.underDesk].contains(s.layout) || s.node == .exercise,
                  s.objectID.map({P43Content.objects(in:s.layout).contains($0)}) ?? true,
                  s.node != .exercise || P43Content.exercise(s.exerciseID ?? "") != nil,
                  s.facts.allSatisfy({$0.scope.sessionID==s.sessionID}) else{notice="之前的练习不适用于这版内容，请重新选择。";return []}
            begin();sessionID=s.sessionID;attemptID=s.attemptID;layout=s.layout;layoutRevision=s.layoutRevision;exerciseID=s.exerciseID;objectID=s.objectID;found=s.found;strength=s.strength;facts=s.facts;node=s.node
            // Silent stable point only; never restore pending confirmation, media or capture.
        case .restoreBookmark(let b):
            guard P43Content.canRestore(b),mode == .free,b.edition==P43Content.edition,let t=P43Content.topic(b.topicID),(0..<3).contains(b.startIndex),
                  b.objectID.map({P43Content.objects(in:b.layout).contains($0)}) ?? true else{notice="书签已不适用，请重新选择话题。";return []}
            begin();node = .free;topicID=t.id;layout=b.layout;objectID=b.objectID;startIndex=b.startIndex;direction=b.direction
            let options=P43Content.directions(topic:b.topicID,object:b.objectID,layout:b.layout)
            directionText=options.indices.contains(b.direction) ? options[b.direction]:t.starts[b.startIndex]
        }
        return effects
    }
}
