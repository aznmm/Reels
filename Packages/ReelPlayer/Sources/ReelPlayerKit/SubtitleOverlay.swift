import SwiftUI

/// One subtitle cue for engines that hand cues to the host.
public enum OverlayCue: Identifiable, Sendable {
    case text(id: Int, String)
    case image(id: Int, CGImage, sourceWidth: CGFloat)
    public var id: Int { switch self { case let .text(id, _), let .image(id, _, _): id } }
}

/// White text with a black outline, 46 pt, bottom-centred; bitmap cues at native aspect, bottom-centred.
public struct SubtitleOverlay: View {
    let cues: [OverlayCue]
    public init(cues: [OverlayCue]) { self.cues = cues }

    public var body: some View {
        GeometryReader { geo in
            VStack(spacing: 6) {
                Spacer()
                ForEach(cues) { cue in
                    switch cue {
                    case let .text(_, text):
                        OutlinedText(text: text)
                    case let .image(_, image, sourceWidth):
                        let scale = sourceWidth > 0 ? geo.size.width / sourceWidth : 1
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .frame(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 120)
            .padding(.bottom, 70)
        }
        .allowsHitTesting(false)
    }
}

struct OutlinedText: View {
    let text: String
    var body: some View {
        let label = Text(text).font(.system(size: 46, weight: .semibold)).multilineTextAlignment(.center)
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                let angle = Double(i) * .pi / 4
                label.foregroundStyle(.black).offset(x: cos(angle) * 2.5, y: sin(angle) * 2.5)
            }
            label.foregroundStyle(.white)
        }
    }
}
