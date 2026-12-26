import Foundation
import CourseAssistantKit

/// Resolve from the trusted local course and the stored *original* displayed excerpt.
enum StudioCourseSourceResolver {
    static func resolve(_ card:AI08KnowledgeCard,course:P42FormalCourse?) -> KnowledgeSourceV1? {
        guard let s=card.source else{return nil}
        func locator(_ id:String?)->KnowledgeSourceV1 {
            .init(courseID:s.courseID,courseVersion:s.courseVersion,sceneID:s.sceneID,knowledgeID:id)
        }
        if s.courseID=="p41-room",s.courseVersion=="1",
           ["welcome","observe","explore","finished"].contains(where:{s.sceneID=="p41-room."+$0}){
            if let evidence=s.knowledgeID {
                guard let line=RoomLine(rawValue:evidence),card.courseExcerpt==line.text else{return nil}
                return locator(line.rawValue)
            }
            let matches=RoomLine.allCases.filter{$0.text==card.courseExcerpt}
            return locator(matches.count==1 ? matches[0].rawValue:nil)
        }
        guard let c=course,s.courseID==c.courseID,s.courseVersion==String(c.version),s.sceneID=="my-room" else{return nil}
        if let id=s.knowledgeID {return c.cards.contains{$0.knowledgeID==id} ? s:nil}
        guard let excerpt=card.courseExcerpt,!excerpt.isEmpty else{return locator(nil)}
        let cards=c.cards.filter { authored in
            if authored.word==excerpt || authored.example==excerpt || c.clip(authored.wordAudioID)?.text==excerpt ||
                c.clip(authored.exampleAudioID)?.text==excerpt {return true}
            return authored.chunkIDs.contains { id in c.chunk(id)?.text==excerpt }
        }
        if cards.count==1 {return locator(cards[0].knowledgeID)}
        let clips=c.audio.filter{$0.text==excerpt}
        if clips.count==1 {return locator("clip:"+clips[0].id)}
        return locator(nil) // known scene, never invent a semantic identity or guess an item
    }
}
