import SwiftUI

// MARK: - Toast

/// One short message at the top, above everything.
@MainActor
@Observable
final class Toast {
    static let shared = Toast()
    struct Message: Equatable { let text: String; let icon: String; let id = UUID() }
    private(set) var message: Message?
    @ObservationIgnored private var task: Task<Void, Never>?

    static func show(_ text: String, icon: String) {
        shared.message = Message(text: text, icon: icon)
        shared.task?.cancel()
        shared.task = Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled { shared.message = nil }
        }
    }
}

struct ToastView: View {
    var body: some View {
        let m = Toast.shared.message
        ZStack(alignment: .top) {
            Color.clear
            if let m {
                Label { Text(m.text).lineLimit(2) } icon: { Image(systemName: m.icon).foregroundStyle(Appearance.shared.brandStyle) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glass(Capsule(), shadow: true, surface: .banners)
                    .padding(.horizontal, 24)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(m.id)
            }
        }
        .padding(.top, 6)
        .animation(.spring(duration: 0.4, bounce: 0.25), value: m)
        .allowsHitTesting(false)
    }
}
