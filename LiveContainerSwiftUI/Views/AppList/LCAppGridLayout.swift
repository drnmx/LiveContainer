import Foundation
import UIKit

struct LCAppGridLayout {
    static let horizontalInset: CGFloat = 16
    static let minimumCaptionAndSpacing: CGFloat = 54
    let columns: Int
    let iconSide: CGFloat
    let captionAndSpacing: CGFloat
    var rowHeight: CGFloat { iconSide + captionAndSpacing }

    init(columns: Int, width: CGFloat, isPad: Bool, traitCollection: UITraitCollection) {
        let available = max(1, width - 2 * Self.horizontalInset)
        self.columns = max(1, min(columns, Int(available / 48)))
        let cellWidth = available / CGFloat(self.columns)
        iconSide = floor(min(isPad ? 88 : 76, cellWidth * 0.88))
        captionAndSpacing = Self.captionAndSpacing(for: traitCollection)
    }

    static func captionAndSpacing(for traitCollection: UITraitCollection) -> CGFloat {
        let nameHeight = UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: .systemFont(ofSize: 14, weight: .medium), compatibleWith: traitCollection)
            .lineHeight
        let timestampHeight = UIFontMetrics(forTextStyle: .caption1)
            .scaledFont(for: .systemFont(ofSize: 11.5), compatibleWith: traitCollection)
            .lineHeight
        return max(minimumCaptionAndSpacing, ceil(nameHeight + timestampHeight + 18))
    }
}
