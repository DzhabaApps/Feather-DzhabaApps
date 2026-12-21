import SwiftUI

struct FeatherAccessView: View {
    @State private var showHelp = false
    @ObservedObject var access: FeatherAccessManager
    var previewState: FeatherAccessState? = nil
    var previewExpiry: Date? = nil
    private var currentState: FeatherAccessState { previewState ?? access.state }
    private var failed: Bool { previewState == nil && access.lastCheckFailed && currentState == .expired }
    private var waiting: Bool { previewState == nil && (access.isChecking || !access.hasChecked) }
    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(UIColor.systemBackground).ignoresSafeArea())
        .sheet(isPresented: $showHelp) {
            NavigationStack {
                FizerHelpView(subscriptionOnly: true)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Готово") { showHelp = false }
                        }
                    }
            }
        }

    }

    private var content: some View {
        VStack(spacing: 20) {
            Image(systemName: currentState == .expired ? "clock.badge.exclamationmark" : "lock.shield")
                .font(.system(size: 52)).foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            if waiting {
                ProgressView()
                Text("Проверяем подписку…").font(.title2.bold())
            } else {
                Text(title).font(.title2.bold()).multilineTextAlignment(.center)
                Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if !waiting, !failed, let expiry = previewExpiry ?? access.expiresAt {
                Text(currentState == .expired ? "Срок истёк \(SubscriptionPresentation.expiry(expiry))" : "Подписка до \(SubscriptionPresentation.expiry(expiry))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !waiting {
                if currentState == .expired && !failed {
                    Link("Продлить подписку", destination: SubscriptionPresentation.renewalURL)
                        .buttonStyle(.borderedProminent)
                }
                Button(currentState == .expired ? "Проверить продление" : "Повторить проверку") {
                    Task { await access.refresh(force: true) }
                }
                .buttonStyle(.bordered)
                Link("Мой DR Store", destination: SubscriptionPresentation.accountURL)
                Link("Написать в поддержку", destination: SubscriptionPresentation.supportURL)
                Button("Помощь с подпиской") { showHelp = true }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        switch currentState {
        case .expired: return failed ? "Не удалось обновить статус" : "Подписка истекла"
        case .disabled: return "Проверьте доступ"
        default: return "Не удалось проверить подписку"
        }
    }
    private var message: String {
        switch currentState {
        case .expired:
            if failed { return "Проверьте подключение к интернету и повторите проверку. Если деньги уже списались, не платите повторно." }
            return "Уже оплатили? Нажмите «Проверить продление». Если нужна переустановка, откройте «Мой DR Store»."
        case .disabled: return "Откройте «Мой DR Store» на этом iPhone и проверьте, доступна ли новая установка. Если ссылки нет, напишите в поддержку."
        default: return "Для проверки подключитесь к интернету. Если связь не восстановилась, повторите попытку позже."
        }
    }
}
