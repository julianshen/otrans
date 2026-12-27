import Foundation

/// Recover a paragraph detected as isolated, non-adjacent vertical strips.
/// Propose a replacement only. The caller retains every original region
/// until the entire proposed grid passes decoding and confidence checks.
enum FragmentedColumns {
    struct Proposal {
        let indices: Set<Int>
        let box: MangaRect
        let grid: DenseColumns.Grid
    }

    static func find(_ blocks: [MangaDetector.Block], page: MangaImage) -> Proposal? {
        let thin = blocks.indices.filter {
            let r = blocks[$0].box
            return blocks[$0].vertical && (10...50).contains(r.w) && r.h >= r.w * 4
                && r.x >= 0 && r.y >= 0 && r.right <= page.width && r.bottom <= page.height
        }
        guard thin.count >= 4 else { return nil }
        for seed in thin.prefix(48) {
            let ref = blocks[seed].box
            let ids = thin.filter {
                let r = blocks[$0].box
                return abs(r.y - ref.y) <= max(3, ref.w/3) && abs(r.w - ref.w) <= ref.w/3
                    && abs(r.x - ref.x) <= ref.w * 35
            }
            guard ids.count >= 4, seed == ids.first else { continue }
            let set = Set(ids)
            let group = ids.map { blocks[$0].box }
            let unit = ref.w
            let top = group.map(\.y).min()!
            let origin = group.map(\.x).min()!
            let end = group.map(\.right).max()!
            let base = group.map(\.bottom).max()!
            guard end-origin >= unit*6, base-top >= unit*7 else { continue }
            // Demand a continuous band of ink between the detected fragments.
            // Extend through equally spaced columns until a real gutter.
            let h = min(unit*4,base-top)
            func occupied(_ x: Int) -> Bool {
                var n = 0
                for y in top..<(top+h) where page.gray[y*page.width+x] < 105 { n += 1 }
                return n >= h/10
            }
            func limit(from start: Int, step: Int) -> Int {
                var edge = start, x = start
                while x >= 0 && x < page.width && abs(x-edge) <= unit/2 && abs(x-start)<1600 {
                    if occupied(x) { edge = x }
                    x += step
                }
                return edge
            }
            let middle = origin + group.first(where: { $0.x == origin })!.w/2
            let right = min(page.width, limit(from: middle, step: 1) + 1 + unit/8)
            guard right >= end-unit/2 else { continue }
            let left = max(0, limit(from: middle, step: -1) - unit/8)
            // Bottom-most partial lines can extend beyond all thin boxes.
            var bottom = base
            for y in base..<min(page.height, base+unit*5) {
                let i = y*page.width + left
                let amount = page.gray[i..<(i+right-left)].filter { $0 < 105 }.count
                if amount >= (right-left)*3/4 || y-bottom > unit/3 { break }
                if amount >= max(3, unit/4) { bottom = y+1 }
            }
            let box = MangaRect(x: left, y: top, w: right-left, h: min(page.height,bottom+2)-top)
            guard let grid = DenseColumns.grid(in: box, page: page),
                grid.centers.count > ids.count, grid.pitch >= Double(unit)*0.5,
                grid.pitch <= Double(unit)*1.6,
                !blocks.indices.contains(where: { i in
                    if set.contains(i) { return false }
                    let b = blocks[i].box
                    return min(box.right,b.right) - max(box.x,b.x) > unit/3
                        && min(box.bottom,b.bottom) - max(box.y,b.y) > unit/2
                })
            else { continue }
            return Proposal(indices: set, box: box, grid: grid)
        }
        return nil
    }
}
