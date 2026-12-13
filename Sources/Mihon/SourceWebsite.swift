import SwiftUI
import WebKit

struct SourceWebsite: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var browser = WKWebView()
    @State private var currentURL: URL?
    @State private var canGoBack = false
    @State private var loading = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { browser.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!canGoBack).help("Back")
                Button { browser.reload() } label: { Image(systemName: "arrow.clockwise") }.help("Reload")
                if loading { ProgressView().controlSize(.small) }
                Spacer()
                Text((currentURL ?? url).host ?? "").lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                Link(destination: currentURL ?? url) { Image(systemName: "safari") }.help("Open in default browser")
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(12)
            Divider()
            WebsiteContent(browser: browser, failure: $failure)
                .overlay {
                    if let failure {
                        ContentUnavailableView {
                            Label("Cannot open website", systemImage: "globe")
                        } description: { Text(failure) } actions: {
                            Link("Open in Browser", destination: url)
                        }
                    }
                }
        }
        .frame(minWidth: 580, idealWidth: 900, minHeight: 400, idealHeight: 700)
        .onReceive(browser.publisher(for: \.url)) { currentURL = $0 }
        .onReceive(browser.publisher(for: \.canGoBack)) { canGoBack = $0 }
        .onReceive(browser.publisher(for: \.isLoading)) { loading = $0 }
        .onAppear { browser.load(URLRequest(url: url)) }
        .onDisappear { browser.stopLoading() }
    }
}

private struct WebsiteContent: NSViewRepresentable {
    let browser: WKWebView
    @Binding var failure: String?

    func makeCoordinator() -> Coordinator { Coordinator(failure: $failure) }

    func makeNSView(context: Context) -> WKWebView {
        browser.navigationDelegate = context.coordinator
        browser.allowsBackForwardNavigationGestures = true
        return browser
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var failure: String?

        init(failure: Binding<String?>) { _failure = failure }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.scheme == "https" ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            failure = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failure = error.localizedDescription }
        }
    }
}
