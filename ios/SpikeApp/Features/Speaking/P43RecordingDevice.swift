import AVFoundation
import Foundation
import Darwin

/// Capability for this recorder's one temporary file. Never infers ownership
/// from an arbitrary path, checks inode/device/link count again before unlink,
/// and never lists the temporary directory. A killed live capture is not swept.
struct P43CaptureScratch {
    private let name:String
    private let device:dev_t, inode:ino_t
    private enum Issue:Error {case unavailable}
    private static func directory()throws -> Int32 {
        let fd=Darwin.open(FileManager.default.temporaryDirectory.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard fd>=0 else {throw Issue.unavailable};return fd
    }
    private static func regular(_ st:stat)->Bool {
        UInt32(st.st_mode)&UInt32(S_IFMT)==UInt32(S_IFREG) && st.st_nlink==1
    }
    init(id:UUID,url:URL)throws {
        let leaf="p43-"+id.uuidString.lowercased()+".m4a"
        let expected=FileManager.default.temporaryDirectory.appendingPathComponent(leaf)
        guard url.isFileURL,url.standardizedFileURL.path==expected.standardizedFileURL.path else{throw Issue.unavailable}
        let fd=try Self.directory();defer{_ = Darwin.close(fd)}
        var st=stat()
        guard fstatat(fd,leaf,&st,AT_SYMLINK_NOFOLLOW)==0,Self.regular(st) else {throw Issue.unavailable}
        name=leaf;device=st.st_dev;inode=st.st_ino
    }
    func read()throws -> Data {
        let dir=try Self.directory();defer{_ = Darwin.close(dir)}
        let fd=openat(dir,name,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK)
        guard fd>=0 else{throw Issue.unavailable}
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true);defer{try? handle.close()}
        var a=stat();guard fstat(fd,&a)==0,Self.regular(a),a.st_dev==device,a.st_ino==inode,(1...8388608).contains(a.st_size) else{throw Issue.unavailable}
        let count=Int(a.st_size);var data=Data()
        while data.count<count {guard let b=try handle.read(upToCount:min(65536,count-data.count)),!b.isEmpty else{throw Issue.unavailable};data.append(b)}
        var b=stat()
        guard fstat(fd,&b)==0,Self.regular(b),a.st_size==b.st_size,a.st_mtimespec.tv_sec==b.st_mtimespec.tv_sec,a.st_mtimespec.tv_nsec==b.st_mtimespec.tv_nsec else{throw Issue.unavailable}
        return data
    }
    func removeOwned()throws {
        let fd=try Self.directory();defer{_ = Darwin.close(fd)}
        var st=stat()
        if fstatat(fd,name,&st,AT_SYMLINK_NOFOLLOW) != 0 {guard errno==ENOENT else{throw Issue.unavailable};return}
        // If no longer ours, leave the occupant alone. We can still save our
        // already validated in-memory bytes or abandon without unlinking it.
        guard Self.regular(st),st.st_dev==device,st.st_ino==inode else{return}
        guard unlinkat(fd,name,0)==0 else{throw Issue.unavailable}
    }
}



enum P43MicStatus { case unknown,granted,denied }
@MainActor protocol P43RecordingDevice:AnyObject {
    var permission:P43MicStatus { get }
    func request(_ completion:@escaping (Bool)->Void)
    func start(at url:URL,done:@escaping (Bool)->Void)throws
    func stopRecording()
    func play(_ data:Data,rate:Float,done:@escaping (Bool)->Void)throws
    func stopOutput()
    func deactivate()
}

@MainActor final class P43AppleRecordingDevice:NSObject,P43RecordingDevice,AVAudioRecorderDelegate,AVAudioPlayerDelegate {
    private var recorder:AVAudioRecorder?,player:AVAudioPlayer?
    private var recDone:((Bool)->Void)?,playDone:((Bool)->Void)?
    var permission:P43MicStatus {
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted:return .granted
        case .denied:return .denied
        default:return .unknown
        }
    }
    func request(_ completion:@escaping (Bool)->Void){
        AVAudioSession.sharedInstance().requestRecordPermission { allowed in Task {@MainActor in completion(allowed)} }
    }
    func start(at url:URL,done:@escaping (Bool)->Void)throws {
        guard permission == .granted,recorder==nil,player==nil,!FileManager.default.fileExists(atPath:url.path) else {throw Failure.unavailable}
        let av=AVAudioSession.sharedInstance()
        do {
            try av.setCategory(.playAndRecord,mode:.default,options:[.defaultToSpeaker])
            try av.setActive(true)
            let settings:[String:Any]=[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:24000,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:64000]
            let r=try AVAudioRecorder(url:url,settings:settings);r.delegate=self;recorder=r;recDone=done
            guard r.prepareToRecord() else {throw Failure.unavailable}
            try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:url.path)
            guard r.record(forDuration:60),r.isRecording else {throw Failure.unavailable}
        } catch {stopRecording();deactivate();throw error}
    }
    func stopRecording(){recDone=nil;let r=recorder;recorder=nil;r?.delegate=nil;r?.stop()}
    func play(_ data:Data,rate:Float,done:@escaping (Bool)->Void)throws {
        guard recorder==nil && player==nil && (rate==1 || rate==0.8) else {throw Failure.unavailable}
        let av=AVAudioSession.sharedInstance()
        do {
            try av.setCategory(.playback,mode:.spokenAudio);try av.setActive(true)
            let p=try AVAudioPlayer(data:data);p.delegate=self;p.enableRate=true;p.rate=rate;player=p;playDone=done
            guard p.prepareToPlay(),p.play() else {throw Failure.unavailable}
        } catch {stopOutput();deactivate();throw error}
    }
    func stopOutput(){playDone=nil;let p=player;player=nil;p?.delegate=nil;p?.stop()}
    func deactivate(){try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}
    nonisolated func audioRecorderDidFinishRecording(_ recorder:AVAudioRecorder,successfully flag:Bool){
        Task {@MainActor [weak self,weak recorder] in guard let self,let recorder,self.recorder===recorder else{return};self.recDone?(flag)}
    }
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder:AVAudioRecorder,error:Error?){audioRecorderDidFinishRecording(recorder,successfully:false)}
    nonisolated func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool){
        Task {@MainActor [weak self,weak player] in
            guard let self,let player,self.player===player else{return}
            let callback=self.playDone;self.stopOutput();callback?(flag)
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player:AVAudioPlayer,error:Error?){audioPlayerDidFinishPlaying(player,successfully:false)}
    private enum Failure:Error {case unavailable}
}
