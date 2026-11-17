import SwiftUI
import CoreImage.CIFilterBuiltins
import ReelCore

/// Big code + short URL + QR code for a device sign-in (Real-Debrid, Trakt).
struct DeviceCodeView: View {
    let service: String
    let prompt: DeviceCodePrompt

    var body: some View {
        #if os(iOS)
        phone
        #else
        tv
        #endif
    }

    #if os(iOS)
    /// On the phone itself: copy the code, open the page, paste, approve, come back.
    private var phone: some View {
        VStack(spacing: 22) {
            Text("Sign in to \(service)").font(.title2.bold())
            Text("Enter this code on \(shortURL)").foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text(prompt.userCode)
                .font(.system(size: 44, weight: .heavy, design: .monospaced)).kerning(4)
                .textSelection(.enabled)
                .minimumScaleFactor(0.5).lineLimit(1)
            Button {
                UIPasteboard.general.string = prompt.userCode
                UIApplication.shared.open(prompt.directURL ?? prompt.verificationURL)
            } label: {
                Label("Copy Code and Open \(service)", systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).tint(.white).foregroundStyle(.black)
            Text("Waiting for approval…").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(24)
    }
    #endif

    private var tv: some View {
        HStack(spacing: 80) {
            VStack(alignment: .leading, spacing: 30) {
                Text("Sign in to \(service)").font(.title2).bold()
                Text("On your phone or computer, go to").foregroundStyle(.secondary)
                Text(shortURL).font(.title3).bold()
                Text("and enter").foregroundStyle(.secondary)
                Text(prompt.userCode)
                    .font(.system(size: 90, weight: .heavy, design: .monospaced))
                    .kerning(8)
                Text("Waiting for approval…").foregroundStyle(.secondary)
            }
            if let qr = qrImage(for: prompt.directURL ?? prompt.verificationURL) {
                Image(decorative: qr, scale: 1).interpolation(.none).resizable().frame(width: 360, height: 360)
                    .padding(20).background(.white, in: .rect(cornerRadius: 20))
            }
        }
        .padding(80)
    }

    private var shortURL: String {
        let u = prompt.verificationURL
        return (u.host() ?? "") + u.path()
    }

    private func qrImage(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        guard let out = filter.outputImage?.transformed(by: .init(scaleX: 12, y: 12)) else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}

/// Runs a device sign-in full screen and shows its code until approved, expired or cancelled.
struct DeviceSignInSheet: View {
    let service: String
    let start: () async throws -> DeviceCodePrompt
    let wait: () async throws -> Void
    let onDone: (Bool) -> Void
    @State private var prompt: DeviceCodePrompt?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 50) {
            Spacer()
            if let error {
                Text(error).font(.title3).multilineTextAlignment(.center).frame(maxWidth: 1200).padding(.horizontal, 24)
            } else if let prompt {
                DeviceCodeView(service: service, prompt: prompt)
            } else {
                ProgressView("Getting a code…")
            }
            HStack(spacing: 40) {
                if error != nil { Button("Try Again") { error = nil; prompt = nil; attempt += 1 } }
                Button("Cancel") { onDone(false) }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.92).ignoresSafeArea())
        .task(id: attempt) {
            do {
                prompt = try await start()
                try await wait()
                onDone(true)
            } catch is CancellationError {
            } catch AuthError.expired {
                error = "The code expired. Choose Try Again for a new one."
            } catch AuthError.denied {
                error = "Sign-in was declined on \(service)."
            } catch {
                self.error = "Couldn't sign in to \(service). Check the internet connection and try again."
            }
        }
    }
}
