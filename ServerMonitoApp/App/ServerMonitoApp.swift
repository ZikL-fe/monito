import SwiftUI

@main
struct ServerMonitoApp: App {
    @StateObject private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootDashboardView()
                .environmentObject(appState)
                .preferredColorScheme(appState.appearance.themeMode.colorScheme)
                .modifier(OptionalLocaleModifier(locale: appState.appearance.appLanguage.locale))
                .onChange(of: scenePhase) { _, newPhase in
                    appState.handleScenePhase(newPhase)
                }
                .alert(
                    appState.pendingHostKeyChallenge?.isChangedKey == true
                        ? "SSH 主机密钥已变更（安全警告）"
                        : "确认 SSH 主机指纹",
                    isPresented: Binding(
                        get: { appState.pendingHostKeyChallenge != nil },
                        set: { if !$0 { appState.resolveHostKeyChallenge(accepted: false) } }
                    ),
                    presenting: appState.pendingHostKeyChallenge
                ) { _ in
                    Button("信任并继续", role: .destructive) {
                        appState.resolveHostKeyChallenge(accepted: true)
                    }
                    Button("取消连接", role: .cancel) {
                        appState.resolveHostKeyChallenge(accepted: false)
                    }
                } message: { challenge in
                    if challenge.isChangedKey {
                        Text("主机 \(challenge.host):\(challenge.port) 的公钥指纹已变化！\n旧指纹: \(challenge.previousFingerprintSHA256 ?? "-")\n新指纹: \(challenge.newFingerprintSHA256)\n请核对后决定是否继续。")
                    } else {
                        Text("首次连接 \(challenge.host):\(challenge.port)\n指纹: \(challenge.newFingerprintSHA256)")
                    }
                }
        }
    }
}

private struct OptionalLocaleModifier: ViewModifier {
    let locale: Locale?

    func body(content: Content) -> some View {
        if let locale {
            content.environment(\.locale, locale)
        } else {
            content
        }
    }
}
