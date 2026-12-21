import Foundation
import Combine
import UserNotifications

@MainActor
final class SubscriptionReminders: ObservableObject {
    static let shared = SubscriptionReminders()
    private static let key = "DRStore.subscriptionReminders"
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: SubscriptionReminders.key)
    @Published private(set) var requesting = false
    @Published private(set) var denied = false
    @Published private(set) var schedulingFailed = false
    private let center = UNUserNotificationCenter.current()
    private var generation = 0

    func setEnabled(_ value: Bool) async {
        guard !requesting else { return }
        if value {
            requesting = true
            defer { requesting = false }
            do {
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                denied = !allowed
                guard !denied else { return }
            } catch {
                schedulingFailed = true
                return
            }
        }
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.key)
        if value { synchronize() } else { clear() }
    }

    func checkPermission() async {
        let settings = await center.notificationSettings()
        denied = settings.authorizationStatus == .denied
        if denied && enabled && !requesting { await setEnabled(false) }
    }

    private func identifier(_ day: Int) -> String { "drstore.expiry.\(day)" }

    private func clear() {
        generation += 1
        schedulingFailed = false
        let ids = SubscriptionReminderPlan.days.map { identifier($0) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func synchronize() {
        guard enabled else { return }
        let access = FeatherAccessManager.shared
        let now = Date()
        guard let plan = SubscriptionReminderPlan.schedule(state: access.state, expiry: access.expiresAt, now: now) else { return }
        clear()
        let revision = generation
        guard let expiry = access.expiresAt else { return }
        for (day, date) in plan {
            let content = UNMutableNotificationContent()
            content.title = "Подписка DR Store скоро закончится"
            content.body = "Срок доступа до \(SubscriptionPresentation.expiry(expiry)). Проверить подписку можно в настройках DR Store."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSince(now), repeats: false)
            let request = UNNotificationRequest(identifier: identifier(day), content: content, trigger: trigger)
            center.add(request) { error in
                guard error != nil else { return }
                Task { @MainActor in
                    if self.generation == revision { self.schedulingFailed = true }
                }
            }
        }
    }
}
