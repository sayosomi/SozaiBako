import Foundation
@testable import SozaiCore
import Testing

private func additions(_ rule: FilenameTagRule, _ name: String, existing: [String] = []) throws -> [String] {
    var budget = FilenameTagMatcher.operationBudget
    return try FilenameTagMatcher([rule]).additions(name, existing: existing, budget: &budget)
}

@Test("キャプチャは左端・選択順・貪欲を優先し、元の表記とタグ境界を保持する")
func filenameCapturePriority() throws {
    func check(_ pattern: String, _ name: String, tags: [String] = ["$1"]) throws -> [String] {
        try additions(.init(pattern: pattern, regex: true, tags: tags), name)
    }
    #expect(try check("(a|ab)", "xab") == ["a"])
    #expect(try check("(ab|a)", "xaba") == ["ab"])
    #expect(try check("(abc|b)", "abc") == ["abc"])
    #expect(try check("(abc|b)", "abz") == ["b"])
    #expect(try check("(.+)_(.+)", "a_b_c", tags: ["$1", "$2"]) == ["a_b", "c"])
    #expect(try check("^(?:x)((a|b)+)(c)?$", "xAba", tags: ["$1", "末尾-$2", "$3", "$$1"]) == ["Aba", "末尾-a", "$1"])
    #expect(try check("^(.){2,3}", "abcd") == ["c"])
    #expect(try check("(a?)*b", "aab") == ["a"])
    #expect(try check("(a*)b", "b", tags: ["prefix$1", "固定"]) == ["固定"])
    #expect(try check("(.+)", "夏 空_$1") == ["夏 空_$1"])
    #expect(try check("(.+)", "Ａ", tags: ["$1", "a"]) == ["Ａ"])
    for name in ["a,b", "a、b", "a，b", " ", "a\0b"] {
        #expect(try check("(.+)", name, tags: ["$1", "固定"]) == ["固定"])
    }
    #expect(try check("(.+)", String(repeating: "a", count: 600), tags: ["$1$1", "固定"]) == ["固定"])
    let matcher = try FilenameTagMatcher([.init(pattern: "(a+)+$", regex: true, tags: ["$1"])])
    var budget = 20
    #expect(throws: FilenameTagError.complex) { try matcher.additions("aaaaaa!", budget: &budget) }
}

@Test("従来の保存形式と部分一致では $1 を文字のまま使い、無効な参照は拒否")
func filenameCaptureCompatibility() throws {
    let old = #"{"id":"00000000-0000-0000-0000-000000000001","enabled":true,"pattern":"(a)","regex":true,"caseSensitive":false,"tags":["$1"]}"#
    var rule = try JSONDecoder().decode(FilenameTagRule.self, from: Data(old.utf8))
    #expect(try additions(rule, "A") == ["$1"])
    rule.expandCaptures = true
    #expect(try additions(rule, "A") == ["A"])
    #expect(try additions(rule, "A", existing: ["ａ"]) == [])
    #expect(try additions(.init(pattern: "a", tags: ["$1"]), "A") == ["$1"])
    for tag in ["$0", "$2", "$", "$x", "$01", "$999999999999999999999999"] {
        #expect(throws: FilenameTagError.invalidCapture) {
            try FilenameTagMatcher([.init(pattern: "(?:a)(b)", regex: true, tags: [tag])])
        }
    }
}

@Test("AI依頼文の例、コードブロック、JSON配列、型・件数・容量・各ルールの検証")
func filenameImportValidation() throws {
    let example = FilenameTagImport.example
    #expect(FilenameTagImport.prompt.contains(example))
    let json = #"[\#(example),{"pattern":"BGM","tags":["音 楽"],"regex":false,"caseSensitive":true,"enabled":false}]"#
    let rules = try FilenameTagImport.parse("```json\r\n\(json)\r\n```", existingCount: 30)
    #expect(rules.count == 2 && rules[0].id != rules[1].id)
    #expect(try additions(rules[0], "音声_Sweet_01.wav") == ["音声", "Sweet"])
    #expect(!rules[1].regex && rules[1].caseSensitive && !rules[1].enabled && rules[1].tags == ["音 楽"])
    #expect(throws: FilenameTagImport.Failure.capacity) { try FilenameTagImport.parse(json, existingCount: 31) }
    #expect(throws: FilenameTagImport.Failure.tooLarge) { try FilenameTagImport.parse(String(repeating:" ", count:65537), existingCount:0) }
    for invalid in ["{}", "[]", "not json", #"{"pattern": "a", "tags":"one"}"#,
                    #"{"pattern":"a","tags":["one"],"enabled":1}"#, #"{"pattern":"a","tags":["one"],"caseSensitve":true}"#,
                    #"{"pattern":"a","tags":["two, tags"]}"#, #"{"pattern":"(?=a)","tags":["a"]}"#] {
        #expect(throws: FilenameTagImport.Failure.self) { try FilenameTagImport.parse(invalid, existingCount: 0) }
    }
}

@Test("1ルールで8スタイルを判別し、保存後の新規登録・既存プレビュー・確定・取り消しに反映")
func filenameVoiceStyleImport() async throws {
    let tmp = TestStorage(); defer { try? tmp.remove() }
    let file = try tmp.file("media/話者A_Sweet_200001011234_Sample text.wav")
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(file.deletingLastPathComponent(), for: .materials)
    try await db.save(folders)
    let id = try #require(try await db.scan(.materials).items.first?.id)
    try await db.edit([id], changes: [.tags: "既存"])
    let json = #"{"pattern":"^話者A_(Neutral|Sweet|Snippy|Sexy|Whispering|Murmuring|Exhausted|Sobbing)_\\d{12}_.*\\.wav$","tags":["話者A","$1","Voiceger"]}"#
    let rules = try FilenameTagImport.parse(json, existingCount: 0)
    for style in ["Neutral","Sweet","Snippy","Sexy","Whispering","Murmuring","Exhausted","Sobbing"] {
        #expect(try await db.tryFilenameTagRule(rules[0], filename: "話者A_\(style)_200001011234_音声_01.wav") == ["話者A", style, "Voiceger"])
    }
    for name in ["話者A_Other_200001011234_音声.wav", "話者A_Sweet_2000_音声.wav", "話者A_Sweet_200001011234_音声.lab"] {
        #expect(try additions(rules[0], name).isEmpty)
    }
    let settings = try await db.saveFilenameTagRules(rules, replacing: .empty)
    #expect(try await db.filenameTagRules() == settings)
    _ = try tmp.file("media/話者A_Neutral_200001011234_例.wav")
    let items = try await db.scan(.materials).items
    #expect(items.first { $0.id != id }?.tagList == ["話者A", "Neutral", "Voiceger"])
    #expect(items.first { $0.id == id }?.tagList == ["既存"])
    let plan = try await db.previewFilenameTags()
    #expect(plan.entries.map(\.additions) == [["話者A", "Sweet", "Voiceger"]])
    let receipt = try #require(try await db.applyFilenameTags(plan))
    #expect(try await db.assets(in: .materials).first { $0.id == id }?.tagList == ["既存", "話者A", "Sweet", "Voiceger"])
    try await db.undoEdit(receipt)
    #expect(try await db.assets(in: .materials).first { $0.id == id }?.tagList == ["既存"])
}
