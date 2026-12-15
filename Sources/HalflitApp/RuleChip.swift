import SchedulerCore
import SwiftUI

/// A glass chip for one rule on the Day Strip. The sky under it shows through the glass, and its ink is
/// black or white, whichever reads better on that sky.
struct RuleChip: View {
    let chip: StripChip
    let sky: SRGBColor
    let isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        VStack(alignment: .leading, spacing: 1) {
            Text(chip.title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
            Text(chip.label)
                .font(Theme.caption)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .fixedSize()
        .skyGlass(sky, in: shape, interactive: chip.isAdjustable)
        .focusRing(isFocused)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(chip.title) rule")
        .accessibilityValue(chip.label)
        .accessibilityHint(chip.isAdjustable
            ? "Drag along the strip, or use the arrow keys, to move it by 5 minutes."
            : "Uses its fallback time today, so it cannot be moved on the strip.")
    }
}
