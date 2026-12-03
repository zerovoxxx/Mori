import SwiftUI

struct SidebarNavigationLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let systemImage: String
    let isSelected: Bool
    var badgeText: String? = nil
    var badgeTone: MoriTone? = nil

    @State private var isHovered = false

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)

        HStack(alignment: .center, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: 2)

            if let badgeText, let badgeTone {
                Text(badgeText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .foregroundStyle(palette.foreground(for: badgeTone))
                    .background(palette.background(for: badgeTone), in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(isSelected ? palette.brand : (isHovered ? palette.ink : palette.ink2))
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(isSelected ? palette.navActiveBg : (isHovered ? palette.hoverTint : Color.clear))
                .shadow(
                    color: isSelected ? palette.navActiveShadow : .clear,
                    radius: isSelected ? 2.5 : 0,
                    y: isSelected ? 1 : 0
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(isSelected ? palette.navActiveStroke : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering in isHovered = hovering }
        .accessibilityElement(children: .combine)
    }
}
