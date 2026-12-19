import SwiftUI
import WebKit

struct RootView: View {
    @EnvironmentObject private var refresher: UpgradeRefresher
    @StateObject private var site = SiteController()

    var body: some View {
        SiteWebView(webView: site.webView)
            .ignoresSafeArea()
            .onAppear { site.attach(refresher) }
            .sheet(isPresented: $refresher.showSignIn, onDismiss: { refresher.signInDismissed() }) {
                SeatsSignInView(webView: refresher.webView)
            }
            .alert("Signed out of seats.aero", isPresented: $refresher.showSignedOutAlert) {
                Button("Sign in") { refresher.showSignIn = true }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("The app can't refresh the upgrade data until you sign in to seats.aero again.")
            }
    }
}

/// The site itself, full screen. The page handles the safe areas through
/// viewport-fit=cover and env(safe-area-inset-*).
struct SiteWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// The refresher's own web view, shown so you can sign in to seats.aero or get
/// past a Cloudflare check. Tapping Done tries the refresh again.
struct SeatsSignInView: View {
    let webView: WKWebView
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("Sign in with the code seats.aero emails you, or finish its security check, then tap Done.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                HostedWebView(webView: webView)
            }
            .navigationTitle("seats.aero")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        webView.load(URLRequest(url: Config.seatsPageURL))
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .onAppear {
            if webView.url?.host?.hasSuffix("seats.aero") != true {
                webView.load(URLRequest(url: Config.seatsPageURL))
            }
        }
    }
}

/// Shows a web view that lives elsewhere (the refresher's), moving it into this
/// view while the sheet is up. The refresher parks it again afterwards.
struct HostedWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.alpha = 1
        webView.isUserInteractionEnabled = true
        container.addSubview(webView)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
