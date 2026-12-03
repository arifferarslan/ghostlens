import AppKit
import SwiftUI

/// Logodaki renkler: gece mavisi-mor zemin üstünde camgöbeği ışık.
enum Theme {
    static let cyan = Color(red: 0.38, green: 0.86, blue: 0.96)
    static let violet = Color(red: 0.56, green: 0.43, blue: 0.98)
    static let gradient = LinearGradient(colors: [violet, cyan], startPoint: .topLeading, endPoint: .bottomTrailing)

    static let nsCyan = NSColor(red: 0.38, green: 0.86, blue: 0.96, alpha: 1)
    static let nsViolet = NSColor(red: 0.56, green: 0.43, blue: 0.98, alpha: 1)
}

/// Öğeleri yan yana dizer, satır dolunca alta geçer.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let last = rows.count - 1
            rows[last].width += rows[last].indices.isEmpty ? size.width : size.width + spacing
            rows[last].height = max(rows[last].height, size.height)
            rows[last].indices.append(index)
        }
        return rows
    }
}

/// Klavye tuşu görünümünde küçük etiket (⌘, ⇧, 2 …).
struct KeyCaps: View {
    let keys: [String]
    var size: CGFloat = 10

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: size, weight: .medium, design: .rounded))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .frame(minWidth: 18)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.10)))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.14)))
            }
        }
    }
}
