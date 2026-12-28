import Foundation
import XCTest
@testable import EnglishStudioSpike

@MainActor final class P43RecordingTests:XCTestCase {
    private final class Device:P43RecordingDevice {
        var permission:P43MicStatus = .unknown,asking:((Bool)->Void)?,recordDone:((Bool)->Void)?,playDone:((Bool)->Void)?
        var starts=0,stops=0,played:[Float]=[]
        func request(_ completion:@escaping (Bool)->Void){asking=completion}
        func start(at url:URL,done:@escaping (Bool)->Void)throws{starts+=1;recordDone=done;try Self.wav().write(to:url,options:.withoutOverwriting)}
        func stopRecording(){stops+=1;recordDone=nil}
        func play(_ data:Data,rate:Float,done:@escaping (Bool)->Void)throws{played.append(rate);playDone=done}
        func stopOutput(){playDone=nil}
        func deactivate(){}
        // Known synthetic PCM; never opens a microphone or reads any personal file.
        static func wav()->Data{
            var d=Data()
            func text(_ s:String){d.append(contentsOf:s.utf8)}
            func u16(_ n:UInt16){d.append(UInt8(n&255));d.append(UInt8(n>>8))}
            func u32(_ n:UInt32){u16(UInt16(n&65535));u16(UInt16(n>>16))}
            let size:UInt32=16000
            text("RIFF");u32(36+size);text("WAVEfmt ");u32(16);u16(1);u16(1);u32(16000);u32(32000);u16(2);u16(16);text("data");u32(size);d.append(Data(repeating:0,count:Int(size)));return d
        }
    }
    @MainActor private final class Fixture {
        var device=Device(),time=1.0,lease:UUID?,failSave=false
        var clips:[UUID:(P43MediaScope,Data)]=[:],saved:[UUID]=[],heard:[UUID]=[]
        func controller()->P43MediaController {
            let io=P43MediaStorage(prepare:{},save:{id,scope,data,_,_ in
                let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("p43-"+id.uuidString.lowercased()+".m4a")
                XCTAssertFalse(FileManager.default.fileExists(atPath:tmp.path),"Verified bytes must not leave a duplicate capture during save/retry")
                self.saved.append(id);if self.failSave{throw NSError(domain:"fixture",code:1)};self.clips[id]=(scope,data)
            },list:{session in self.clips.compactMap{$0.value.0.sessionID==session ? P43MediaClip(id:$0.key,state:"available",durationMs:500):nil}},
              read:{id in guard let b=self.clips[id]?.1 else{throw NSError(domain:"missing",code:2)};return b},
              delete:{id in self.clips.removeValue(forKey:id)},abandon:{_ in})
            return P43MediaController(storage:io,device:device,acquire:{id,_ in guard self.lease==nil else{return false};self.lease=id;return true},release:{if self.lease==$0{self.lease=nil}},now:{self.time},observe:false)
        }
        func scope(_ sid:UUID=UUID())->P43MediaScope{P43MediaScope(sessionID:sid,attemptID:UUID(),mode:"guided",node:"s07d",layoutID:"morning",revision:0,objectID:"cup",source:"hub",pageID:UUID())}
    }
    private func settle(_ check:@MainActor ()->Bool) async -> Bool{
        for _ in 0..<100{if check(){return true};try? await Task.sleep(nanoseconds:5_000_000)}
        return check()
    }
    func testPermissionRequiresFreshTapAndRejectsLateOrInactiveScope() async {
        let f=Fixture(),c=f.controller(),scope=f.scope()
        c.bind(scope);XCTAssertEqual(f.device.starts,0)
        c.recordTap();XCTAssertEqual(c.phase,.askingPermission)
        f.device.permission = .granted;f.device.asking?(true)
        XCTAssertEqual(c.phase,.idle);XCTAssertEqual(f.device.starts,0)
        c.recordTap();let ready=await settle{c.phase == .recording};XCTAssertTrue(ready)
        c.discard();let idle=await settle{c.phase == .idle};XCTAssertTrue(idle);XCTAssertTrue(f.clips.isEmpty)
        f.device.permission = .unknown;c.recordTap();let late=f.device.asking
        c.bind(f.scope());late?(true);XCTAssertEqual(c.phase,.idle);XCTAssertEqual(f.device.starts,1)
        c.recordTap();let background=f.device.asking;c.interrupt();background?(true)
        XCTAssertEqual(c.phase,.idle);XCTAssertEqual(f.device.starts,1)
        f.device.permission = .denied;c.recordTap();XCTAssertEqual(c.phase,.idle);XCTAssertEqual(f.device.starts,1)
    }
    func testCaptureClockManualHelpAndFailedSaveRetry() async{
        let f=Fixture(),c=f.controller();f.device.permission = .granted;c.bind(f.scope())
        c.recordTap();let started=await settle{c.phase == .recording};XCTAssertTrue(started)
        f.time+=8;c.tick();XCTAssertEqual(c.phase,.recording);XCTAssertEqual(c.seconds,8)
        f.time+=42;c.tick();XCTAssertEqual(c.seconds,50);XCTAssertTrue(c.notice?.contains("10") == true)
        var shown=false;f.failSave=true
        c.stopAndSave(onSaved:{shown=true});c.stopAndSave(onSaved:{XCTFail("duplicate stop")})
        let failed=await settle{c.phase == .saveFailed};XCTAssertTrue(failed);XCTAssertFalse(shown);XCTAssertTrue(f.clips.isEmpty)
        f.failSave=false;c.retrySave();c.retrySave();let retried=await settle{c.phase == .idle && shown};XCTAssertTrue(retried)
        XCTAssertEqual(f.saved.count,2);XCTAssertEqual(Set(f.saved).count,1);XCTAssertEqual(f.clips.count,1)
        c.recordTap();let next=await settle{c.phase == .recording};XCTAssertTrue(next)
        f.time += 60;c.tick();let auto=await settle{c.phase == .idle};XCTAssertTrue(auto)
        XCTAssertEqual(f.clips.count,2);XCTAssertEqual(f.device.starts,2);XCTAssertNil(f.lease)
    }
    func testInterruptAndCompareCallbacksCannotResumeCapture() async throws{
        let f=Fixture(),c=f.controller(),scope=f.scope(),id=UUID()
        f.device.permission = .granted;f.clips[id]=(scope,Device.wav());c.bind(scope);let loaded=await settle{c.clips.count==1};XCTAssertTrue(loaded)
        let example=FileManager.default.temporaryDirectory.appendingPathComponent("p43-example-"+UUID().uuidString+".wav")
        try Device.wav().write(to:example);defer{try? FileManager.default.removeItem(at:example)}
        c.onHeard={v,_ in f.heard.append(v)}
        c.compare(id,example:example,rate:0.8);let first=await settle{f.device.played.count==1};XCTAssertTrue(first)
        f.device.playDone?(true);XCTAssertEqual(f.device.played,[0.8,1]);let late=f.device.playDone
        c.interrupt();late?(true);XCTAssertEqual(c.phase,.idle);XCTAssertTrue(f.heard.isEmpty);XCTAssertNil(f.lease)
        c.compare(id,example:example,rate:0.8);let began=await settle{f.device.played.count==3};XCTAssertTrue(began)
        f.device.playDone?(true);f.device.playDone?(true);f.device.playDone?(true)
        let receipt=await settle{f.heard==[id]};XCTAssertTrue(receipt);XCTAssertEqual(Array(f.device.played.suffix(3)),[0.8,1,0.8]);XCTAssertEqual(f.heard,[id]);XCTAssertEqual(c.phase,.idle)
        c.playClip(id);let playing=await settle{f.device.played.count==6};XCTAssertTrue(playing)
        let old=f.device.playDone;c.deleteClip(id);old?(true);let gone=await settle{f.clips.isEmpty && c.clips.isEmpty};XCTAssertTrue(gone)
        XCTAssertEqual(f.heard,[id]);XCTAssertEqual(f.device.starts,0)
        // Real synthetic clip save may settle after interrupt/route change.
        // Its original storage identity remains, but a new page receives no false action.
        var currentPageActions=0;c.onSaved={_,_ in currentPageActions+=1}
        c.recordTap();let recording=await settle{c.phase == .recording};XCTAssertTrue(recording)
        let lateCapture=f.device.recordDone
        c.interrupt();c.bind(f.scope());lateCapture?(true)
        let saved=await settle{c.phase == .idle && f.clips.count==1};XCTAssertTrue(saved)
        XCTAssertEqual(f.clips.values.first?.0,scope);XCTAssertEqual(currentPageActions,0)
        XCTAssertEqual(f.device.starts,1);XCTAssertNil(f.lease)
    }
}
