import GRDB
import StudioDomain

extension StudioDatabase {
    /// Only for the explicit internal validation screen, which opens a dedicated
    /// fixture database in a separate directory. Normal startup never calls this.
    public func writeValidationFixture() throws {
        try translated { try queue.write { db in
            if try Int.fetchOne(db,sql:"SELECT 1 FROM profiles WHERE id='fixture-profile'") != nil {
                // Never silently repair, overwrite, or reseed an incomplete fixture.
                let s=try Self.snapshot(db)
                guard s.profiles==1, s.courses==1, s.knowledge==3, s.captures==1,
                      s.events==6, s.assessments==6, s.reviews==1, s.dimensions.count==6 else { throw StoreError.conflict }
                return
            }
            // A developer accidentally supplying a production database must not mix in test data.
            for name in Self.fixtureContentTables {
                guard try Int.fetchOne(db,sql:"SELECT 1 FROM \(name) LIMIT 1")==nil else { throw StoreError.conflict }
            }
            let p="fixture-profile", k="fixture-word", c="fixture-course", cap="fixture-capture"
            let ts:Int64=1_700_000_000_000
            try Self.add(LearningProfile(id:p,displayName:"Synthetic",goal:"fixture",locale:"en-US",createdAt:ts,updatedAt:ts),to:db)
            try Self.add(Course(id:c,title:"Fixture",summary:"Not a course",level:"probe",locale:"en-US",version:1,createdAt:ts,updatedAt:ts),to:db)
            try Self.add(Scene(id:"fixture-scene",courseID:c,title:"Test only",createdAt:ts,updatedAt:ts),to:db)
            try Self.add(CourseUnit(id:"fixture-unit",courseID:c,title:"Fixture unit",position:0,createdAt:ts,updatedAt:ts),to:db)
            try Self.add(Lesson(id:"fixture-lesson",unitID:"fixture-unit",sceneID:"fixture-scene",title:"fixture",goal:"schema only",estimatedMinutes:0,position:0,createdAt:ts,updatedAt:ts),to:db)
            try Self.add(KnowledgeItem(id:k,kind:.word,content:"cup",meaning:"synthetic",difficulty:0,createdAt:ts,updatedAt:ts),to:db)
            try Self.add(KnowledgeItem(id:"fixture-phrase",kind:.phrase,content:"this cup",meaning:"fixture",difficulty:1,createdAt:ts,updatedAt:ts),to:db)
            try Self.add(KnowledgeItem(id:"fixture-pattern",kind:.sentencePattern,content:"This is …",meaning:"fixture",difficulty:1,createdAt:ts,updatedAt:ts),to:db)
            try Self.add(PronunciationEntry(id:"fixture-pron",knowledgeID:k,ipa:"kʌp",accent:"en-US",syllables:"cup",stress:"1",resourceID:nil,createdAt:ts,updatedAt:ts),to:db)
            try Self.add(CaptureRecord(id:cap,profileID:p,inputMode:.mixed,rawText:"Synthetic original",createdAt:ts,updatedAt:ts),to:db)
            try Self.add(CorpusRevision(id:"fixture-rev",captureID:cap,kind:.manual,text:"Synthetic revision",source:"fixture",ordinal:1,createdAt:ts,updatedAt:ts),to:db)
            let dimensions:[AbilityDimension]=[.visualComprehension,.readingComprehension,.listeningComprehension,.speaking,.spelling,.sceneUse]
            for (i,dimension) in dimensions.enumerated() {
                let id="fixture-event-"+dimension.rawValue
                try Self.add(LearningEvent(id:id,profileID:p,knowledgeID:k,lessonID:"fixture-lesson",kind:"synthetic",result:"testing",createdAt:ts,updatedAt:ts),to:db)
                try Self.add(SkillAssessment(id:"fixture-assess-"+dimension.rawValue,profileID:p,knowledgeID:k,dimension:dimension,eventID:id,level:Int64(i),evidence:"Synthetic observation",createdAt:ts,updatedAt:ts),to:db)
            }
            try Self.add(ReviewItem(id:"fixture-review",profileID:p,knowledgeID:k,dimension:.listeningComprehension,state:.due,dueAt:ts,intervalDays:0,createdAt:ts,updatedAt:ts),to:db)
        } }
    }

    static let fixtureContentTables = ["profiles", "courses", "scenes", "courseUnits", "lessons", "contentBlocks", "exercises", "resources", "knowledge", "pronunciations", "knowledgeRelations", "examples", "captures", "revisions", "extractions", "events", "assessments", "reviews", "reviewAttempts", "jobs", "audioAssets"] + Array(OfflineCourseSchema.columns.keys)
    public func validationSnapshot() throws -> ValidationSnapshot {
        try translated { try queue.read(Self.snapshot) }
    }
    private static func snapshot(_ db: Database) throws -> ValidationSnapshot {
        func count(_ literalTable:String) throws -> Int {
            try Int.fetchOne(db,sql:"SELECT COUNT(*) FROM \(literalTable)") ?? 0
        }
        return try ValidationSnapshot(profiles:count("profiles"),courses:count("courses"),knowledge:count("knowledge"),
             captures:count("captures"),events:count("events"),assessments:count("assessments"),reviews:count("reviews"),
             dimensions:Set(String.fetchAll(db,sql:"SELECT DISTINCT dimension FROM assessments")))
    }
}
