import Foundation

/// Rows grouped by area, built once per load instead of filtering every row on every redraw.
/// Home asks each card for its area's items, logs and metrics several times per frame; with
/// 400 days of Health metrics that was tens of thousands of comparisons per redraw. Pure value type.
struct LifeIndex<Row>: Sendable where Row: Sendable {
    private(set) var byArea: [UUID: [Row]] = [:]

    init() {}

    /// Groups `rows` by `key`, keeping their order within each area.
    init(_ rows: [Row], key: (Row) -> UUID?) {
        var out: [UUID: [Row]] = [:]
        for row in rows {
            guard let id = key(row) else { continue }
            out[id, default: []].append(row)
        }
        byArea = out
    }

    subscript(_ area: UUID) -> [Row] { byArea[area] ?? [] }
}
