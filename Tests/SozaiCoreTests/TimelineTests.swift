import Foundation
@testable import SozaiCore
import Testing

func sequenceFixture(_ items: String, audio: String = "", extra: String = "", version: String = "21.2.2.0009") -> String {
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <!--DbAppVer="\(version)" DbPrjVer="17"-->
    <Sm2SequenceContainer><VideoTrackVec>\(items)</VideoTrackVec>
    <AudioTrackVec>\(audio)</AudioTrackVec>\(extra)</Sm2SequenceContainer>
    """
}

func trackFixture(_ clips: String, _ flags: Int = 0) -> String {
    "<Element><Sm2TiTrack><Flags>\(flags)</Flags><Items>\(clips)</Items></Sm2TiTrack></Element>"
}

func clipFixture(_ file: String, _ start: Int, _ length: Int = 12, state: Int = 0,
                 kind: String = "Video", type: String = "") -> String {
    let escaped = file.replacingOccurrences(of: "&", with: "&amp;")
    return """
        <Element><Sm2Ti\(kind)Clip><Flags>\(state)</Flags><PrettyType>\(type)</PrettyType>
        <Start>\(start)</Start><Duration>\(length)</Duration><MediaFilePath>\(escaped)</MediaFilePath>
        </Sm2Ti\(kind)Clip></Element>
        """
}

@Test("プールの項目・無効なトラックとクリップ・範囲外を除外し、入力を書き換えない")
func timelineSelection() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let drt = try tmp.file("比較.drt")
    let first = trackFixture(clipFixture("/絵/水&木::春.png", 20) + clipFixture("/外.mov", 32)
                             + clipFixture("/無効.mov", 20, state: 2), 4)
    let second = trackFixture(clipFixture("/無効トラック.mov", 25), 6)
    let sound = trackFixture(clipFixture("/無効.wav", 20, state: 2, kind: "Audio")) +
                trackFixture(clipFixture("/ミュート.wav", 20, kind: "Audio"), 2)
    let pool = "<ListMgt::Pool>" + clipFixture("/未使用.png", 20) + "</ListMgt::Pool>"
    let xml = sequenceFixture(first + second, audio: sound, extra: pool)
    try archiveFixture(drt, xml: xml)
    let original = try Data(contentsOf: drt)
    let stamp = try ExportStamp(drt)
    let result = try TimelineReader.read(drt, scope: .frames(22..<32))
    #expect(result.disabled == 4)
    #expect(result.outside == 1)
    #expect(result.clips.map(\.path) == ["/絵/水&木::春.png"])
    #expect(result.clips.first?.concern == nil)
    #expect(try Data(contentsOf: drt) == original)
    #expect(try ExportStamp(drt) == stamp)
}

@Test("重なり、複合・Fusion、参照不明と未知の状態は保留し、部分出力は全尺と区別")
func timelineConcerns() throws {
    let first = trackFixture(clipFixture("/下.mov", 10) + clipFixture("/通常.mov", 22) +
                             clipFixture("", 34, type: "Fusion Generator") +
                             clipFixture("/ネスト.mov", 46, type: "Compound Clip"))
    let second = trackFixture(clipFixture("/上.mov", 15, 4))
    let sound = trackFixture(clipFixture("/入力.wav", 10, kind: "Audio") + clipFixture("", 22, kind: "Audio")
                             + clipFixture("/他.wav", 40, state: 99, kind: "Audio"))
    let data = Data(sequenceFixture(first + second, audio: sound).utf8)
    let normal = try TimelineReader.parse(data, scope: .outputFrames(48))
    #expect(normal.clips.map(\.concern) == [.overlap, nil, .effect, .effect, .overlap, nil, .source, .state])
    let partial = try TimelineReader.parse(data, scope: .outputFrames(10))
    #expect(partial.clips.allSatisfy { $0.concern != nil })
    let unsupported = Data(sequenceFixture(first, version: "unknown").utf8)
    #expect(try TimelineReader.parse(unsupported, scope: .whole).clips.allSatisfy { $0.concern == .format })
}

@Test("壊れた ZIP、XML 不整合、外部参照や構造の相違を空の履歴と混同しない")
func unreadableTimeline() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let drt = try tmp.file("失敗.drt")
    #expect(throws: (any Error).self) { try TimelineReader.read(drt) }
    for xml in ["<Other/>", "<Sm2SequenceContainer/>", "<!DOCTYPE doc><doc/>",
                sequenceFixture("<Other/>"), sequenceFixture(trackFixture("<Other/>")),
                sequenceFixture(trackFixture("corrupt")), sequenceFixture(trackFixture(""), version: "unknown"),
                sequenceFixture(trackFixture(clipFixture("/clip.png", 20) + "bad")),
                sequenceFixture(trackFixture("")).replacingOccurrences(of: "</Sm2SequenceContainer>", with: "")] {
        #expect(throws: (any Error).self) { try TimelineReader.parse(Data(xml.utf8), scope: .whole) }
    }
}

@Test("既知形式の空トラックと全無効を読み取り失敗から区別する")
func emptyOrMutedTimeline() throws {
    let empty = sequenceFixture(trackFixture(" <!-- no items --> "))
    let muted = sequenceFixture(trackFixture(clipFixture("/無効.mov", 1), 2))
    let a = try TimelineReader.parse(Data(empty.utf8), scope: .whole)
    let b = try TimelineReader.parse(Data(muted.utf8), scope: .whole)
    #expect(a.clips.isEmpty && a.disabled == 0)
    #expect(b.clips.isEmpty && b.disabled == 1)
}
