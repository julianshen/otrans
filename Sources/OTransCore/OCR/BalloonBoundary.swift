import Foundation

/// Reconsider a detector box spanning two lobes. An empty text row alone
/// is insufficient: look for the outline on both sides of the gutter.
enum BalloonBoundary {
    static func split(_ box: MangaRect, in page: MangaImage) -> [MangaRect]? {
        guard box.w >= 16, box.h >= max(90, 2 * box.w), box.w * box.h <= 360_000 else { return nil }
        let inset = max(2, box.w / 4)
        let left = box.x + inset, right = box.right - inset
        func ink(_ x: Int, _ y: Int) -> Bool { page.gray[y * page.width + x] < 175 }
        var counts = [Int]()
        for y in box.y..<box.bottom {
            var n = 0
            for x in left..<right where ink(x, y) { n += 1 }
            counts.append(n)
        }
        let blank = max(0, (right - left) / 50)
        let minGap = max(14, min(box.w / 3, box.h / 9))
        let minBody = max(24, box.h / 6)
        var start = 0
        var gaps = [Range<Int>]()
        for i in counts.indices where counts[i] > blank {
            if i - start >= minGap, start >= minBody, counts.count - i >= minBody {
                gaps.append(start..<i)
            }
            start = i + 1
        }
        for gap in gaps.sorted(by: { $0.count > $1.count }).prefix(3) {
            let mid = box.x + box.w / 2
            // A narrow waist between lobes has ink close to both sides of
            // the text, then opens out again above and below the join.
            func radius(_ row: Int, _ dir: Int) -> Int {
                let reach = min(box.w * 2, dir < 0 ? mid : page.width - mid - 1)
                for dx in 0...reach where ink(mid + dir * dx, box.y + row) { return dx }
                return reach
            }
            func waist(_ dir: Int) -> Int? {
                let profile = gap.map { radius($0, dir) }
                let edge = max(2, gap.count / 5)
                let head = profile.prefix(edge).max()!
                let tail = profile.suffix(edge).max()!
                let center = (profile.count / 3)..<(profile.count - profile.count / 3)
                let peak = center.min { profile[$0] < profile[$1] }!
                guard profile[peak] <= box.w, min(head, tail) - profile[peak] >= max(3, box.w / 14)
                else { return nil }
                return peak
            }
            guard let l = waist(-1), let r = waist(1), abs(l - r) <= gap.count / 2 else { continue }
            let join = gap.lowerBound + (l + r) / 2
            let margin = max(2, min(gap.count / 6, box.w / 12))
            let topEnd = join - margin, bottomStart = join + margin
            let upper = MangaRect(x: box.x, y: box.y, w: box.w, h: topEnd)
            let lower = MangaRect(x: box.x, y: box.y + bottomStart, w: box.w, h: box.h - bottomStart)
            guard page.visible(upper), page.visible(lower),
                counts[..<gap.lowerBound].filter({ $0 > blank }).count > topEnd / 3,
                counts[gap.upperBound...].filter({ $0 > blank }).count > lower.h / 3
            else { continue }
            return [upper, lower]
        }
        return nil
    }
}
