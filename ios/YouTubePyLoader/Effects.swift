import SwiftUI

/// A soft light that runs across a view, over and over: on the progress bar while downloading,
/// and on placeholders while something loads. `.shimmering(active:)`
struct Shimmer: ViewModifier {
    let active: Bool
    var duration: Double = 1.3

    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if active {
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        LinearGradient(
                            colors: [.white.opacity(0), .white.opacity(0.55), .white.opacity(0)],
                            startPoint: .leading, endPoint: .trailing)
                            .frame(width: max(width * 0.35, 40))
                            .offset(x: phase * (width + max(width * 0.35, 40)) - max(width * 0.35, 40))
                            .blendMode(.plusLighter)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                    .onAppear {
                        phase = 0
                        withAnimation(.linear(duration: duration).repeatForever(autoreverses: false)) { phase = 1 }
                    }
                    .onDisappear { phase = -1 }
                }
            }
    }
}

extension View {
    func shimmering(active: Bool = true, duration: Double = 1.3) -> some View {
        modifier(Shimmer(active: active, duration: duration))
    }
}
