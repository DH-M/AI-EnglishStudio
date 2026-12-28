import Foundation

struct P43WordCard:Identifiable {
    let objectID:String, chinese:String, phrases:[String], englishExample:String, exampleID:String?
    var id:String {objectID}
}
extension P43Content {
    static func wordCard(_ id:String)->P43WordCard? {
        let data:([String],String,String)
        switch id {
        case "pen":data=(["一支笔 · a pen","用笔 · with a pen"],"I write with a pen.","E08")
        case "notebook":data=(["我的笔记本 · my notebook","在本子里 · in my notebook"],"I write in my notebook.","D12")
        case "bag":data=(["我的书包 · my bag","在包里 · in my bag"],"My bag is on the chair.","D13")
        case "pencil":data=(["一支铅笔 · a pencil","用铅笔 · with a pencil"],"I draw with a pencil.","D14")
        case "lamp":data=(["一盏灯 · a lamp","我的灯 · my lamp"],"The lamp is on the desk.","D15")
        case "clock":data=(["一只钟 · a clock","在墙上 · on the wall"],"The clock is on the wall.","D16")
        default:return nil
        }
        return .init(objectID:id,chinese:name(id),phrases:data.0,englishExample:data.1,exampleID:data.2)
    }
}
