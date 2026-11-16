import SwiftUI

struct SidebarNavigationLabel: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let accent: Color

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 15))
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 42, maxHeight: 42, alignment: .leading)
        .foregroundStyle(isSelected ? accent : Color.primary)
        .background(isSelected ? accent.opacity(0.10) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
