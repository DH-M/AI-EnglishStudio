import Foundation

struct P43Exercise: Identifiable, Equatable {
    let id: String, key: String, title: String, prompt: String
    let objectID: String?, initialLayout: P43LayoutID
    let promptLine: String?, examples: [String]
}
struct P43Topic: Identifiable, Equatable {
    let id: String, key: String, title: String, starts: [String], directions: [String]
    var canRehearse: Bool { ["F03","F04","F05"].contains(id) }
}
struct P43IndexItem {
    let english: String, chinese: String, listen: String, lineID: String?
}
enum P43Content {
    static let edition = "my-room-offline-speaking.1"
    static let packageID = "my-room-speaking"
    static let courseID = "my-room-offline-speaking"
    static let lessonID = "my-room.speaking"
    static let names = ["cup":"杯子", "book":"书", "desk":"书桌", "chair":"椅子", "window":"窗户","picture":"画", "pen":"圆珠笔","notebook":"笔记本","bag":"书包","pencil":"铅笔","lamp":"台灯","clock":"挂钟"]
    static let words = ["cup":"W01","book":"W02","desk":"W03","chair":"W04","window":"W05","picture":"W06","pen":"W07","notebook":"W08","bag":"W09","pencil":"W10","lamp":"W11","clock":"W12"]
    static func name(_ objectID: String) -> String { names[objectID] ?? "物品" }
    static func objects(in layout:P43LayoutID)->[String] {
        switch layout {
        case .morning,.afternoon,.underDesk:return ["cup","book","desk","chair","window","picture"]
        case .writing:return ["pen","notebook","desk","chair"]
        case .school:return ["pencil","bag","desk","chair"]
        case .evening:return ["lamp","clock","desk"]
        }
    }
    static func place(of object:String,in layout:P43LayoutID)->String? {
        switch (layout,object) {
        case (.morning,"cup"),(.writing,"pen"),(.school,"pencil"),(.evening,"lamp"):return "on-desk"
        case (.afternoon,"cup"),(.morning,"book"),(.underDesk,"book"),(.writing,"notebook"),(.school,"bag"):return "on-chair"
        case (.underDesk,"cup"),(.afternoon,"book"):return "under-desk"
        case (.evening,"clock"),(.morning,"picture"),(.afternoon,"picture"),(.underDesk,"picture"):return "on-wall"
        default:return nil
        }
    }
    static func short(_ object:String,in layout:P43LayoutID)->String? {
        guard let location=place(of:object,in:layout) else {return nil}
        return ["on-desk":"P05","on-chair":"P06","under-desk":"P07","on-wall":"P08"][location]
    }
    static func answer(_ object:String,in layout:P43LayoutID)->String? {
        guard let location=place(of:object,in:layout) else {return nil}
        return ["on-desk":"Q11","on-chair":"Q10","under-desk":"Q12"][location]
    }
    static func subject(_ object:String,in layout:P43LayoutID)->String? {
        guard let location=place(of:object,in:layout) else{return nil}
        switch(object,location) {
        case ("cup","on-desk"):return "E10";case ("cup","on-chair"):return "E09";case ("cup","under-desk"):return "E11"
        case ("book","on-desk"):return "E14";case ("book","on-chair"):return "E12";case ("book","under-desk"):return "E13"
        case ("pen","on-desk"):return "E15";case ("bag","on-chair"):return "D13";case ("clock","on-wall"):return "D16";case ("lamp","on-desk"):return "D15"
        case ("picture","on-wall"):return "E06";default:return nil
        }
    }
    static func locationName(_ p:String)->String { ["on-desk":"书桌上","on-chair":"椅子上","under-desk":"书桌下","on-wall":"墙上"][p] ?? "另一处" }
    static let exercises:[P43Exercise] = {
        func g(_ id:String,_ key:String,_ title:String,_ prompt:String,_ obj:String?,_ layout:P43LayoutID = .morning,_ q:String? = nil,_ lines:[String] = [])->P43Exercise {
            P43Exercise(id:id,key:"my-room.speaking."+key,title:title,prompt:prompt,objectID:obj,initialLayout:layout,promptLine:q,examples:lines)
        }
        return [
            g("G01","see.cup","先认识杯子","跟 Sam 认识手边的杯子。","cup",.morning,"P01",["P09","P01","E01"]),
            g("G02","see.book","你看到了什么？","看看 Sam 指的物品。一个词也行。","book",.morning,"Q01",["Q02","P02","E02"]),
            g("G03","see.desk","介绍书桌","看看房间里的书桌，说一句。","desk",.morning,nil,["P03","E03"]),
            g("G04","use.chair","你坐在哪里？","介绍椅子。你平时坐在哪里？","chair",.morning,nil,["P06","E04"]),
            g("G05","see.light","窗边的光","看看窗边，说说光从哪里来。","window",.morning,nil,["W05","E05"]),
            g("G06","see.picture","房间里的画","介绍画和它所在的地方。","picture",.morning,nil,["W06","P08","E06"]),
            g("G07","see.pair","给朋友看两样东西","选两样东西，一起介绍给朋友。",nil,.morning,nil,["P16","E07"]),
            g("G08","use.writing","书写角","介绍写字用的物品。","pen",.writing,nil,["W07","P11","E08"]),
            g("G09","find.cup","帮 Sam 找杯子","听听 Sam 要找什么，再指给他看。","cup",.morning,"Q03",["Q14"]),
            g("G10","tell.cup","说说杯子的位置","Sam 想知道杯子在哪里。","cup",.morning,"Q05"),
            g("G11","tell.cup.afternoon","换一幅图说位置","看看午后的房间，告诉 Sam 杯子在哪里。","cup",.afternoon,"Q05"),
            g("G12","tell.cup.moved","只移动杯子","书没有移动。现在杯子在哪里？","cup",.underDesk,"Q05"),
            g("G13","find.book","帮忙找书","指一指书，也可以说说它在哪儿。","book",.morning,"Q13"),
            g("G14","tell.book.afternoon","午后的书","只按照眼前的图告诉 Sam。","book",.afternoon,"Q13"),
            g("G15","tell.pen","书写角找笔","你能说说圆珠笔在哪里吗？","pen",.writing,nil,["W07","P05","E15"]),
            g("G16","reply.thanks","回应感谢","试着回应别人的感谢。这是单独练习，不代表已经找到物品。",nil,.morning,nil,["Q07","E16"]),
            g("G17","ask.book","换你找书","你的书找不到了，试着问问 Sam。","book",.morning,"Q08",["P14","Q09"]),
            g("G18","ask.cup","这次问杯子","先自己问，再确认要问的物品。","cup",.morning,nil,["P13","Q03"]),
            g("G19","ask.help","请 Sam 帮忙","先试着开口求助，再选择把意思告诉 Sam。",nil,.morning,nil,["P17","E17"]),
            g("G20","verify.book","确认书的位置","你想知道书是不是在椅子上。试着问问。","book",.morning,nil,["E18"]),
            g("G21","verify.cup","确认杯子的位置","你猜杯子会不会在书桌上？","cup",.afternoon,nil,["E19"]),
            g("G22","ask.repeat","没听清，再问一次","试着请对方再说一次。没有上一句时可只练问法。",nil,.morning,nil,["P18","E20"]),
            g("G23","ask.notebook","我的笔记本呢？","在书写角，试着问笔记本在哪里。","notebook",.writing,nil,["P15","E21"]),
            g("G24","reply.polite","礼貌收尾","想谢谢 Sam 吗？也可以直接结束。",nil,.morning,nil,["Q06","E22"])
        ]
    }()
    static func exercise(_ id:String)->P43Exercise? {exercises.first{$0.id==id}}
    static let topics:[P43Topic] = [
        .init(id:"F01",key:"tour",title:"带朋友参观",starts:["先欢迎朋友","介绍眼前的东西","邀请朋友看一处"],directions:["先欢迎朋友","想让他先看哪里？","你喜欢房间的哪一点？"]),
        .init(id:"F02",key:"things",title:"我身边的东西",starts:["介绍一样东西","说说用途","介绍两样东西"],directions:["这是什么？","你用它做什么？","再加一样东西"]),
        .init(id:"F03",key:"places",title:"它在哪里",starts:["说一个位置","加上物品名","对比两样东西"],directions:["它在哪儿？","怎样加上物品名？","另一件放在哪里？"]),
        .init(id:"F04",key:"questions",title:"我来问",starts:["我在找什么？","自己问位置","确认一个位置"],directions:["找不到它怎么问？","怎样确认一个位置？","没听清怎样再问？"]),
        .init(id:"F05",key:"help",title:"请人帮忙",starts:["开口求助","说明要找什么","选择怎样道谢"],directions:["怎样开口求助？","说明你要找什么","想怎样道谢？"]),
        .init(id:"F06",key:"story",title:"我的房间小故事",starts:["先说场景","再说发生了什么","讲一个结尾"],directions:["说说在哪里","发生了什么？","最后怎样了？"])
    ]
    static func topic(_ id:String?)->P43Topic? {topics.first{$0.id==id}}
    static func audioIDs(for id:String,layout:P43LayoutID,object:String?,start:Int=0)->[String] {
        let o=object ?? exercise(id)?.objectID
        let facts:[String] = o.map{[short($0,in:layout),answer($0,in:layout),subject($0,in:layout)].compactMap{$0}} ?? []
        if let g=exercise(id) {
            if let o, !objects(in:layout).contains(o) {return []}
            if ["G10","G11","G12","G13","G14","G15"].contains(id) {return facts}
            if id=="G08", o=="notebook" {return ["W08","P12","D12"]}
            return g.examples
        }
        switch id {
        case "F01":
            if start==0{return ["D01"]}
            if start==1 {let pick=o ?? "desk";return pick=="desk" ? ["D02"]:[subject(pick,in:layout) ?? words[pick]].compactMap{$0}}
            if o=="window" || (o==nil && objects(in:layout).contains("window")){return ["D03","D04"]}
            return o.flatMap{subject($0,in:layout)}.map{[$0]} ?? ["D18"]
        case "F02":
            let pick=o ?? (layout == .writing ? "pen" : (layout == .school ? "pencil" : (layout == .evening ? "lamp":"cup")))
            guard objects(in:layout).contains(pick) else{return []}
            if start==0 {
                let names=["cup":"E01","book":"E02","desk":"E03","chair":"P04","window":"W05","picture":"W06","pen":"P11","notebook":"P12","pencil":"W10","bag":"W09","lamp":"W11","clock":"W12"]
                return names[pick].map{[$0]} ?? []
            }
            if start==1 {
                let uses=["cup":"D05","desk":"D17","chair":"E04","window":"E05","pen":"E08","notebook":"D12","pencil":"D14"]
                return uses[pick].map{[$0]} ?? []
            }
            if ["cup","book"].contains(pick),objects(in:layout).contains("cup"),objects(in:layout).contains("book"){return ["E07"]}
            if layout == .writing,["pen","notebook"].contains(pick){return ["D06"]}
            if layout == .school,["bag","pencil"].contains(pick){return ["D13","D14"]}
            if layout == .evening,["lamp","clock"].contains(pick){return ["D15","D16"]}
            return []
        case "F03":
            guard let pick=o,objects(in:layout).contains(pick) else{return []}
            if start==0{return short(pick,in:layout).map{[$0]} ?? []}
            if start==1{return subject(pick,in:layout).map{[$0]} ?? []}
            let pair:[String]
            switch layout {
            case .morning,.afternoon,.underDesk:pair=["cup","book"]
            case .writing:pair=["pen","notebook"]
            case .school:pair=["bag","pencil"]
            case .evening:pair=["lamp","clock"]
            }
            guard pair.contains(pick) else{return []}
            let ordered=[pick]+pair.filter{$0 != pick}
            return ordered.flatMap{ (id:String)->[String] in
                if let sentence=subject(id,in:layout){return [sentence]}
                if let word=words[id],let pos=answer(id,in:layout){return [word,pos]};return []
            }
        case "F04":return o=="book" ? ["P14","Q09","E18"] : o=="cup" ? ["P13","Q03","D07"] : o=="notebook" ? ["P15","E21"] : []
        case "F05":return ["P17"]+(objects(in:layout).contains("book") ? ["D08"] : [])+(layout == .writing ? ["E21"] : [])+["Q18","D09"]
        case "F06":return ["D10"]+(objects(in:layout).contains("book") ? ["D11","Q04"]+[answer("book",in:layout)].compactMap{$0} : [])+["D18"]
        default:return []
        }
    }
    static func directions(topic id:String?,object:String?,layout:P43LayoutID)->[String] {
        guard let o=object,objects(in:layout).contains(o) else {
            guard let t=topic(id) else{return ["先挑一样你现在看得到的东西，也可以直接说。","想从房间的哪里讲起？","说说你还看见什么。"]}
            return ["先看看这幅图，想讲哪一样？"]+t.directions
        }
        if o=="cup" {return ["这是什么？","它在哪儿？","你用它做什么？","你喜欢它什么？","找不到时怎么问？","试着把两句连起来。"]}
        return topic(id)?.directions ?? ["先介绍"+name(o)+"。","再补一点你想说的。","想换个说法吗？"]
    }
    static let expressions:[P43IndexItem] = ([
        ("on the desk","在桌上","独立可听","P05"),("under the desk","在桌下","独立可听","P07"),("on the chair","在椅上","独立可听","P06"),("on the wall","在墙上","独立可听","P08"),("at my desk","在我的书桌前","在句中可听","D17"),("look at","看一看","在句中可听","D03"),("find","寻找","在句中可听","D08"),("show me","给我看","只读",nil),("sit on","坐在……上","在句中可听","E04"),("write with","用……写","在句中可听","E08"),("draw with","用……画","在句中可听","D14"),("drink from","用……喝","在句中可听","D05")
    ] as [(String,String,String,String?)]).map{P43IndexItem(english:$0.0,chinese:$0.1,listen:$0.2,lineID:$0.3)}
    static let patterns:[P43IndexItem] = ([
        ("This is …","这是……","D10"),("I see …","我看见……","P09"),("I have …","我有……","D06"),("I like …","我喜欢……","D18"),("Look at …","看看……","D03"),("What can you see?","你看到了什么？","Q01"),("Where’s my …?","我的……在哪儿？","Q09"),("Where is it?","它在哪儿？","Q05"),("It’s on …","它在……上面","Q11"),("It’s under …","它在……下面","Q12"),("The … is on …","……在……上","E12"),("Is my … on …?","我的……在……上吗？","E18"),("Can you help me find …?","你能帮我找……吗？","D08"),("Can you say that again?","可以再说一遍吗？","E20"),("I can’t find …","我找不到……","D11"),("I … with …","我用……做……","E08")
    ] as [(String,String,String)]).map{P43IndexItem(english:$0.0,chinese:$0.1,listen:["P09","Q01","Q05","E20"].contains($0.2) ? "独立可听":"在句中可听",lineID:$0.2)}
}
