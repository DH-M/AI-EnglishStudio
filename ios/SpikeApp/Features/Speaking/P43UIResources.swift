import CryptoKit
import Foundation
import UIKit

/// A media row only becomes available after verifying its bundled path, length, digest
/// and the exact edition's text/voice. Missing optional media disables its own control.
struct P43UIResources {
    struct Audio: Decodable {
        let id, text, voice, path, sha256, sourceID, license: String
        let bytes: Int
    }
    struct Spot: Decodable, Identifiable {
        let id: String
        let placement: String?
        let rect: [Double]
    }
    struct Picture: Decodable, Identifiable {
        let id, path, sha256, license: String
        let bytes, width, height: Int
        let objects: [Spot]
    }
    private struct Manifest: Decodable {let schemaVersion,version:Int;let courseID,locale:String;let audio:[Audio];let images:[Picture]}
    var audio: [String:URL] = [:]
    var pictures: [String:Picture] = [:]
    var images: [String:UIImage] = [:]
    var phonics: [String:P42FormalCourse.Card] = [:]
    var available: Set<String> { Set(audio.keys) }

    static func load(bundle: Bundle = .main) -> Self {
        var result = Self()
        guard let resources = bundle.resourceURL,
              let manifest = bundle.url(forResource:"manifest", withExtension:"json", subdirectory:"Courses/p43-speaking"),
              let data = try? Data(contentsOf:manifest), data.count <= 1024 * 1024,
              let m = try? JSONDecoder().decode(Manifest.self,from:data),
              m.schemaVersion==1,m.version==1,m.courseID==P43Content.packageID,m.locale=="en-US",
              m.audio.count <= 128, m.images.count <= 12 else { return result }
        let courses = resources.appendingPathComponent("Courses",isDirectory:true).standardizedFileURL
        func checked(_ path:String, _ bytes:Int, _ digest:String, ext:String) -> URL? {
            let pieces=path.split(separator:"/",omittingEmptySubsequences:false)
            guard !path.contains("\\"), !path.contains(":"), !pieces.contains(where:{ $0.isEmpty || $0 == ".." || $0 == "." }),
                  bytes>0, bytes<=16*1024*1024, digest.count==64 else {return nil}
            let url = courses.appendingPathComponent(path).standardizedFileURL
            guard url.path.hasPrefix(courses.path+"/"), url.pathExtension.lowercased()==ext,
                  let fileData = try? Data(contentsOf:url,options:.mappedIfSafe), fileData.count==bytes,
                  SHA256.hash(data:fileData).map({String(format:"%02x",$0)}).joined()==digest
            else {return nil}
            return url
        }
        let audioCounts=Dictionary(grouping:m.audio,by:\.id)
        for a in m.audio {
            guard audioCounts[a.id]?.count==1, let line=P43Content.clips[a.id],
                  a.text==line.english, a.voice==line.voice,a.license=="Public-Domain-US",
                  a.sourceID==(line.voice=="Kristin" ? "piper-kristin":"piper-ljspeech"),
                  let url=checked(a.path,a.bytes,a.sha256,ext:"m4a") else {continue}
            result.audio[a.id]=url
        }
        let imageCounts=Dictionary(grouping:m.images,by:\.id)
        for p in m.images {
            guard imageCounts[p.id]?.count==1, let layout=P43LayoutID(rawValue:p.id),
                  p.license=="studio-original",p.width>0,p.height>0, !p.objects.isEmpty,
                  Set(p.objects.map(\.id))==Set(P43Content.objects(in:layout)),
                  Set(p.objects.map(\.id)).count==p.objects.count,
                  p.objects.allSatisfy({ o in
                      let a=o.rect
                      return a.count==4 && a.allSatisfy(\.isFinite) && a[0]>=0 && a[1]>=0 &&
                          a[2]>0 && a[3]>0 && a[0]+a[2]<=1.001 && a[1]+a[3]<=1.001 &&
                          o.placement==P43Content.place(of:o.id,in:layout)
                  }), let url=checked(p.path,p.bytes,p.sha256,ext:"png"),
                  let image=UIImage(contentsOfFile:url.path), let pixel=image.cgImage,
                  pixel.width==p.width,pixel.height==p.height else {continue}
            result.pictures[p.id]=p;result.images[p.id]=image
        }
        if let old=try? P42FormalCourse.load(bundle:bundle) {for card in old.cards{result.phonics[card.objectID]=card}}
        return result
    }
}
