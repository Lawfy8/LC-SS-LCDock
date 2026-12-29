import SwiftUI

@available(iOS 16.0, *)
struct LCDPEntryButton: View {
    @ObservedObject var controller: LCDPController

    var body: some View {
        Button {
            controller.openSettings()
        } label: {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                Circle()
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(.accentColor)
            }
            .frame(width: 44, height: 44)
            .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 3)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel("Dock 与星点设置")
        .accessibilityIdentifier("lcdock.plugin.entry")
    }
}
