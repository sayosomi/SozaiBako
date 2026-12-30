import Foundation

/// 本体単位の付属条件。件数も検索式も同じ判定を使う。
public enum CompanionFilter: String, Codable, CaseIterable, Sendable {
    case txt, lab, xml, drt, none, review

    var role: CompanionRole? { CompanionRole(rawValue: rawValue) }

    public func available(in library: Library) -> Bool {
        if let role { return role.available(in: library) }
        return self != .review || library != .materials
    }

    public func label(in library: Library) -> String {
        if let role { return role.label + " あり" }
        return self == .review ? "要確認" : library == .works ? "動画のみ" : "付属なし"
    }

    var token: String { role == nil ? "companion:" + rawValue : "has:" + rawValue }

    func matches(_ item: Asset, preferredVersion: Int64?) -> Bool {
        guard available(in: item.library) else { return false }
        // 素材の「付属なし」は音声に限定。再利用用 DRT や画像は付属条件の対象外。
        guard item.library != .materials || item.media == .audio else { return false }
        let relations = item.relatedCompanions(preferredVersion: preferredVersion)
        let confirmed = item.confirmedCompanions(preferredVersion: preferredVersion)
        if let role { return confirmed.contains { $0.role == role } }
        let review = relations.contains(where: \.needsReview)
        if item.library == .works {
            // 版ごとの組は未接続・受領証不一致も既に要確認として保持。
            let known = item.workFileGroup(for: item.activeVersion(preferred: preferredVersion)?.video ?? item.file) != nil
            if self == .review { return review || !known }
            return known && !review && confirmed.isEmpty
        }
        let policy = CompanionPolicy(library: item.library)
        let complete = policy?.acceptsBody(item.file) != true || Set(relations.map(\.role)) == Set(policy?.roles ?? [])
        let known = item.companionInventoryReady && complete
        if self == .review {
            // 未接続でも保存済み確定 XML は保持する。付属がないか不明な組は要確認にする。
            return review || (!known && confirmed.isEmpty)
        }
        return known && !review && confirmed.isEmpty
    }
}
