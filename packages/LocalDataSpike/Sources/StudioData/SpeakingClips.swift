import CryptoKit
import Darwin
import Foundation
import GRDB
import StudioDomain

/// Isolated, versioned course-clip namespace. Paths and delete capabilities are
/// derived locally, never accepted from events, bookmarks, or page controls.
public struct SpeakingClipStore: Sendable {
    let db:StudioDatabase
    let root:URL
    let owner:String
    public init(database:StudioDatabase,root:URL){self.init(database:database,root:root,owner:"local-owner")}
    init(database:StudioDatabase,root:URL,owner:String){self.db=database;self.root=root;self.owner=owner}
    enum Step:Sendable {case reserved, published, beforeMark, marked, unlinked, beforeFinish}
    private struct Item:Sendable {
        let id:UUID,session:UUID,attempt:UUID,ms:Int64,duration:Int,size:Int,sum:String,state:String,deletion:String?,example:String?
        let removedDevice:Int64?,removedInode:Int64?,staged:Data?
        init(_ r:Row)throws {
            let a:String=r["clip"],b:String=r["session"],c:String=r["attempt"]
            guard let id=UUID(uuidString:a),id.uuidString==a,let sess=UUID(uuidString:b),sess.uuidString==b,
                  let att=UUID(uuidString:c),att.uuidString==c else {throw StoreError.damaged}
            self.id=id;session=sess;attempt=att;ms=r["createdMs"];duration=r["duration"];size=r["size"];sum=r["checksum"];state=r["state"];deletion=r["deletion"];example=r["exampleLine"];removedDevice=r["removedDevice"];removedInode=r["removedInode"];staged=r["stagingOrigin"]
        }
        func info(_ status:String)->SpeakingClipInfo {SpeakingClipInfo(id:id,sessionID:session,attemptID:attempt,durationMs:duration,createdMs:ms,state:status,exampleLineID:example)}
    }
    static func digest(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    private func lookup(_ id:UUID,_ d:Database)throws -> Item {
        guard let r=try Row.fetchOne(d,sql:"SELECT * FROM speakingClips WHERE clip=? AND owner=?",arguments:[id.uuidString,owner]) else {throw StoreError.notFound}
        return try Item(r)
    }
    private func directory(create:Bool)throws -> Int32? {
        guard root.isFileURL, root.lastPathComponent=="SpeakingMedia",!root.pathComponents.contains("..") && !root.pathComponents.contains(".") else {throw StoreError.invalidInput}
        if create && mkdir(root.path,0o700) != 0 && errno != EEXIST {throw StoreError.unavailable}
        let fd=Darwin.open(root.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        if fd<0 && errno==ENOENT && !create {return nil}
        guard fd>=0 else {throw StoreError.unavailable}
        return fd
    }
    private func leaf(_ i:Item)->String {i.id.uuidString.lowercased()+".m4a"}
    private func raw(_ i:Item,dir:Int32)throws -> (Data,stat)? {
        let fd=openat(dir,leaf(i),O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)
        if fd<0 && errno==ENOENT {return nil}
        guard fd>=0 else {throw StoreError.conflict}
        defer{_ = Darwin.close(fd)}
        var st=stat()
        guard (1...8*1024*1024).contains(i.size),
              fstat(fd,&st)==0,UInt32(st.st_mode)&UInt32(S_IFMT)==UInt32(S_IFREG),st.st_nlink==1,st.st_size==Int64(i.size) else {throw StoreError.damaged}
        // Read from the checked descriptor, including one extra byte to detect growth.
        // POSIX read preserves the SwiftPM package's iOS 13.0 deployment floor.
        var bytes=Data()
        var chunk=[UInt8](repeating:0,count:min(65536,i.size+1))
        while bytes.count<=i.size {
            let limit=min(chunk.count,i.size+1-bytes.count)
            let n=chunk.withUnsafeMutableBufferPointer { buffer in
                Darwin.read(fd,buffer.baseAddress!,limit)
            }
            if n<0 && errno==EINTR {continue}
            guard n>=0 else {throw StoreError.damaged}
            if n==0 {break}
            bytes.append(contentsOf:chunk.prefix(n))
        }
        var after=stat()
        guard fstat(fd,&after)==0,after.st_nlink==1,after.st_size==st.st_size,
              after.st_mtimespec.tv_sec==st.st_mtimespec.tv_sec,after.st_mtimespec.tv_nsec==st.st_mtimespec.tv_nsec,
              bytes.count==i.size,Self.digest(bytes)==i.sum else {throw StoreError.damaged}
        return (bytes,st)
    }
    private func publish(_ i:Item,bytes:Data)throws {
        guard let fd=try directory(create:true) else {throw StoreError.unavailable};defer{_ = Darwin.close(fd)}
        if let prior=try raw(i,dir:fd) {guard prior.0==bytes else {throw StoreError.conflict};return}
        let tmp=".writing-"+UUID().uuidString.lowercased()
        let scratch=openat(fd,tmp,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,mode_t(0o600))
        guard scratch>=0 else {throw StoreError.unavailable}
        var owned=stat();guard fstat(scratch,&owned)==0 else {_ = Darwin.close(scratch);throw StoreError.unavailable}
        defer {
            var current=stat()
            if fstatat(fd,tmp,&current,AT_SYMLINK_NOFOLLOW)==0 && owned.st_ino==current.st_ino && owned.st_dev==current.st_dev {_ = unlinkat(fd,tmp,0)}
            _ = Darwin.close(scratch)
        }
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:root.appendingPathComponent(tmp).path)
        #endif
        try bytes.withUnsafeBytes { (buf:UnsafeRawBufferPointer) throws in
            guard let ptr=buf.baseAddress else {throw StoreError.invalidInput}
            var pos=0
            while pos<buf.count {
                let n=Darwin.write(scratch,ptr.advanced(by:pos),buf.count-pos)
                if n<0 && errno==EINTR {continue}
                guard n>0 else {throw StoreError.insufficientSpace};pos+=n
            }
        }
        guard fsync(scratch)==0 else {throw StoreError.insufficientSpace}
        guard renameatx_np(fd,tmp,fd,leaf(i),UInt32(RENAME_EXCL))==0 else {throw StoreError.conflict}
        guard let reread=try raw(i,dir:fd),reread.0==bytes else {throw StoreError.damaged}
    }
    public func save(id:UUID,session:UUID,attempt:UUID,bytes:Data,durationMs:Int,createdMs:Int64,exampleLineID:String?=nil,saveFact:SpeakingEventWrite)throws {
        try save(id:id,session:session,attempt:attempt,bytes:bytes,durationMs:durationMs,createdMs:createdMs,exampleLineID:exampleLineID,saveFact:saveFact,step:{_ in})
    }
    func save(id:UUID,session:UUID,attempt:UUID,bytes:Data,durationMs:Int,createdMs:Int64,exampleLineID:String?=nil,saveFact:SpeakingEventWrite,step:@Sendable (Step)throws->Void)throws {
        guard (1...8*1024*1024).contains(bytes.count),(1...61000).contains(durationMs),createdMs>=0 else {throw StoreError.invalidInput}
        if let e=exampleLineID {
            let limits:[Character:Int]=["W":12,"P":18,"Q":18,"E":22,"D":18]
            guard e.utf8.count==3,let first=e.first,let bound=limits[first],let index=Int(e.dropFirst()),(1...bound).contains(index),String(format:"%02d",index)==String(e.dropFirst()) else {throw StoreError.invalidInput}
        }
        guard saveFact.id==id,saveFact.clip==id,saveFact.sessionID==session,saveFact.attemptID==attempt,(1...16384).contains(saveFact.metadata.count) else {throw StoreError.invalidInput}
        let digest=Self.digest(bytes)
        try translated {
            try db.queue.write {d in
                try StudioDatabase.speakingEnsure(d);try StudioDatabase.speakingOwner(owner,d,ms:createdMs);try StudioDatabase.speakingSession(owner,session,d)
                try d.execute(sql:"INSERT INTO speakingClips(clip,owner,session,attempt,size,duration,checksum,createdMs,exampleLine,stagingOrigin,state) VALUES(?,?,?,?,?,?,?,?,?,?,'staging') ON CONFLICT(clip) DO NOTHING",arguments:[id.uuidString,owner,session.uuidString,attempt.uuidString,bytes.count,durationMs,digest,createdMs,exampleLineID,saveFact.metadata])
                let i=try lookup(id,d)
                guard i.session==session && i.attempt==attempt && i.size==bytes.count && i.example==exampleLineID && i.duration==durationMs && i.sum==digest && i.ms==createdMs && (i.state=="staging" || i.state=="available") else {throw StoreError.conflict}
            }
            try step(.reserved)
            try db.queue.write {d in
                let i=try lookup(id,d)
                if i.state=="available" {guard let fd=try directory(create:false) else {throw StoreError.notFound};defer{_ = Darwin.close(fd)};guard try raw(i,dir:fd)?.0==bytes else {throw StoreError.damaged};return}
                guard i.state=="staging" else {throw StoreError.conflict}
                try publish(i,bytes:bytes);try step(.published)
                try d.execute(sql:"UPDATE speakingClips SET state='available',stagingOrigin=NULL WHERE clip=? AND owner=? AND state='staging'",arguments:[id.uuidString,owner])
                guard d.changesCount==1 else {throw StoreError.conflict}
                guard saveFact.id==id,saveFact.clip==id,saveFact.sessionID==session,saveFact.attemptID==attempt else {throw StoreError.conflict}
                try recordMediaFact(saveFact,"clipSaved",clip:id,in:d)
            }
        }
    }
    /// This is a user-initiated repair, not an admission that capture succeeded
    /// from an unexplained orphan. Only an existing reservation can be recovered.
    public func stagedOrigin(id:UUID,session:UUID)throws -> Data {
        try translated {try db.queue.read {d in let i=try lookup(id,d);guard i.session==session,i.state=="staging",let data=i.staged else {throw StoreError.conflict};return data}}
    }
    public func recoverStaged(id:UUID,confirmed:SpeakingEventWrite)throws {
        try translated {try db.queue.write {d in
            let i=try lookup(id,d)
            guard i.state=="staging",i.staged != nil,confirmed.id==id,confirmed.clip==id,confirmed.sessionID==i.session,confirmed.attemptID==i.attempt else {throw StoreError.conflict}
            guard let fd=try directory(create:false) else{throw StoreError.notFound};defer{_ = Darwin.close(fd)}
            guard try raw(i,dir:fd) != nil else {throw StoreError.notFound}
            try d.execute(sql:"UPDATE speakingClips SET state='available',stagingOrigin=NULL WHERE clip=? AND owner=? AND state='staging'",arguments:[id.uuidString,owner])
            guard d.changesCount==1 else {throw StoreError.conflict}
            try recordMediaFact(confirmed,"clipSaved",clip:id,in:d)
        }}
    }
    public struct FactRow:Sendable {
        public let metadata:Data,clip:UUID?
    }
    private func recordMediaFact(_ f:SpeakingEventWrite,_ kind:String,clip:UUID,in d:Database)throws {
        guard f.occurredMs>=0,f.learningDay.utf8.count==10,(1...16384).contains(f.metadata.count) else {throw StoreError.invalidInput}
        try d.execute(sql:"INSERT INTO speakingEvents(owner,session,event,attempt,occurredMs,learningDay,mediaKind,payload) VALUES(?,?,?,?,?,?,?,?)",arguments:[owner,f.sessionID.uuidString,f.id.uuidString,f.attemptID.uuidString,f.occurredMs,f.learningDay,kind,f.metadata])
        try d.execute(sql:"INSERT INTO speakingClipLinks(owner,event,clip) VALUES(?,?,?)",arguments:[owner,f.id.uuidString,clip.uuidString])
    }
    public func savedOrigin(id:UUID,session:UUID)throws -> Data {
        try translated {try db.queue.read {d in
            let i=try lookup(id,d)
            guard i.session==session && i.state=="available",let data=try Data.fetchOne(d,sql:"SELECT e.payload FROM speakingEvents e JOIN speakingClipLinks l ON l.owner=e.owner AND l.event=e.event WHERE e.owner=? AND e.session=? AND e.attempt=? AND l.clip=? AND e.mediaKind='clipSaved'",arguments:[owner,session.uuidString,i.attempt.uuidString,id.uuidString]) else {throw StoreError.notFound}
            return data
        }}
    }
    /// Playback receipt only: cannot reopen a session, write a checkpoint or
    /// change its terminal fact, even when listening from a completed review.
    public func heard(_ f:SpeakingEventWrite,clip:UUID)throws {
        try translated {try db.queue.write {d in
            let i=try lookup(clip,d)
            guard f.clip==clip,i.session==f.sessionID && i.attempt==f.attemptID && i.state=="available" else {throw StoreError.conflict}
            guard let fd=try directory(create:false) else {throw StoreError.notFound};defer{_ = Darwin.close(fd)}
            guard try raw(i,dir:fd) != nil else {throw StoreError.notFound}
            if let prior=try Data.fetchOne(d,sql:"SELECT payload FROM speakingEvents WHERE owner=? AND event=? AND mediaKind='clipHeard'",arguments:[owner,f.id.uuidString]) {
                guard prior==f.metadata else {throw StoreError.conflict};return
            }
            try recordMediaFact(f,"clipHeard",clip:clip,in:d)
        }}
    }
    public func mediaFacts(session:UUID)throws -> [FactRow] {
        try translated {try db.queue.read {d in
            let rows=try Row.fetchAll(d,sql:"SELECT e.payload,l.clip FROM speakingEvents e LEFT JOIN speakingClipLinks l ON l.owner=e.owner AND l.event=e.event WHERE e.owner=? AND e.session=? AND e.mediaKind IS NOT NULL ORDER BY e.occurredMs,e.event",arguments:[owner,session.uuidString])
            let fd=try directory(create:false);defer{if let fd {_ = Darwin.close(fd)}}
            var verified:[UUID:Bool]=[:]
            return try rows.map {r in
                let metadata:Data=r["payload"],rawID:String?=r["clip"]
                guard let rawID,let id=UUID(uuidString:rawID),let fd else { return FactRow(metadata:metadata,clip:nil)}
                if verified[id]==nil {
                    let i=try lookup(id,d)
                    if i.session==session && i.state=="available" {do {verified[id]=try raw(i,dir:fd) != nil} catch {verified[id]=false}}
                    else {verified[id]=false}
                }
                return FactRow(metadata:metadata,clip:verified[id]==true ? id:nil)
            }
        }}
    }
    public func bytes(for id:UUID)throws -> Data {
        try translated {try db.queue.read {d in
            let i=try lookup(id,d);guard i.state=="available",let fd=try directory(create:false) else {throw StoreError.notFound}
            defer{_ = Darwin.close(fd)};guard let data=try raw(i,dir:fd)?.0 else {throw StoreError.notFound};return data
        }}
    }
    public func list(session:UUID,includeOlderReservations:Bool=false)throws -> [SpeakingClipInfo] {
        try translated {try db.queue.read {d in
            try StudioDatabase.speakingEnsure(d)
            let fd=try directory(create:false);defer{if let fd {_ = Darwin.close(fd)}}
            return try Row.fetchAll(d,sql:"SELECT * FROM speakingClips WHERE owner=? AND (session=? OR (state='staging' AND ?=1)) ORDER BY createdMs,clip",arguments:[owner,session.uuidString,includeOlderReservations]).map {r in
                let i=try Item(r)
                if i.state=="staging" {
                    guard let fd else{return i.info("unfinished")}
                    do {return i.info(try raw(i,dir:fd)==nil ? "unfinished":"recoverable")} catch {return i.info("unfinished")}
                }
                if i.state=="available" {guard let fd else {return i.info("missing")};do {return i.info(try raw(i,dir:fd)==nil ? "missing":"available")} catch {return i.info("damaged")}}
                return i.info(i.state)
            }
        }}
    }
    private func entryIdentity(_ i:Item)throws -> (Int64,Int64)? {
        guard let fd=try directory(create:false) else{return nil};defer{_ = Darwin.close(fd)}
        var current=stat()
        if fstatat(fd,leaf(i),&current,AT_SYMLINK_NOFOLLOW) != 0 {
            guard errno==ENOENT else {throw StoreError.unavailable};return nil
        }
        guard UInt32(current.st_mode)&UInt32(S_IFMT)==UInt32(S_IFREG) else {throw StoreError.conflict}
        return (Int64(current.st_dev),Int64(bitPattern:UInt64(current.st_ino)))
    }
    private func unlinkOwned(_ i:Item,requireDeletionWitness:Bool=false)throws {
        guard let fd=try directory(create:false) else {return};defer{_ = Darwin.close(fd)}
        guard let pair=try raw(i,dir:fd) else {return}
        if requireDeletionWitness {
            guard i.deletion != nil,let dev=i.removedDevice,let ino=i.removedInode,
                  dev==Int64(pair.1.st_dev),ino==Int64(bitPattern:UInt64(pair.1.st_ino)) else {throw StoreError.conflict}
        }
        var st=stat()
        guard fstatat(fd,leaf(i),&st,AT_SYMLINK_NOFOLLOW)==0 && st.st_dev==pair.1.st_dev && st.st_ino==pair.1.st_ino && st.st_nlink==1 else {throw StoreError.conflict}
        guard unlinkat(fd,leaf(i),0)==0 else {throw StoreError.unavailable}
    }
    public func delete(_ id:UUID)throws {try delete(id,step:{_ in})}
    func delete(_ id:UUID,step:@Sendable (Step)throws->Void)throws {
        try translated {
            let item=try db.queue.write {d -> Item in
                try StudioDatabase.speakingEnsure(d);let i=try lookup(id,d);if i.state=="available" {
                    try step(.beforeMark)
                    let witness=try entryIdentity(i)
                    try d.execute(sql:"UPDATE speakingClips SET state='pending',deletion=?,removedDevice=?,removedInode=? WHERE owner=? AND clip=? AND state='available'",arguments:[UUID().uuidString,witness?.0,witness?.1,owner,id.uuidString])
                } else if !["pending","deleted"].contains(i.state) {throw StoreError.conflict}
                return try lookup(id,d)
            }
            if item.state=="deleted" {
                // The durable delete record can authorize a surviving old inode,
                // never a replacement inode, an unindexed file, or a shared link.
                try db.queue.write {d in let i=try lookup(id,d);guard i.state=="deleted",i.deletion==item.deletion else {throw StoreError.conflict};try unlinkOwned(i,requireDeletionWitness:true)}
                return
            }
            try step(.marked)
            // A committed tombstone, not a missing file, authorizes this unlink.
            try db.queue.write {d in
                let i=try lookup(id,d)
                if i.state=="deleted"{return}
                guard i.state=="pending",i.deletion != nil,i.deletion==item.deletion else {throw StoreError.conflict}
                try unlinkOwned(i,requireDeletionWitness:true);try step(.unlinked)
                try d.execute(sql:"DELETE FROM speakingClipLinks WHERE clip=? AND owner=?",arguments:[id.uuidString,owner])
                try step(.beforeFinish)
                try d.execute(sql:"UPDATE speakingClips SET state='deleted' WHERE clip=? AND owner=? AND state='pending' AND deletion=?",arguments:[id.uuidString,owner,i.deletion]);guard d.changesCount==1 else {throw StoreError.conflict}
            }
        }
    }
    public func recoverPending() throws {
        let ids=try translated {try db.queue.read {d in
            try StudioDatabase.speakingEnsure(d)
            return try String.fetchAll(d,sql:"SELECT clip FROM speakingClips WHERE owner=? AND state='pending'",arguments:[owner])
        }}
        var failure=false
        for key in ids {guard let id=UUID(uuidString:key) else {throw StoreError.damaged};do {try delete(id)} catch {failure=true}}
        if failure {throw StoreError.unavailable}
    }
    /// Explicitly abandon an unpublished reservation. Never remove a saved clip.
    public func abandon(_ id:UUID)throws {
        try translated {try db.queue.write {d in
            guard try Int.fetchOne(d,sql:"SELECT 1 FROM speakingClips WHERE owner=? AND clip=?",arguments:[owner,id.uuidString])==1 else{return}
            let i=try lookup(id,d);guard i.state=="staging" else {throw StoreError.conflict}
            try unlinkOwned(i)
            try d.execute(sql:"DELETE FROM speakingClips WHERE owner=? AND clip=? AND state='staging'",arguments:[owner,id.uuidString])
        }}
    }
}
