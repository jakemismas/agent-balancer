import Core
import Foundation
import UserNotifications

/// Lets one authorization request run at a time: a caller that comes while one is open waits for
/// its answer instead of asking again.
@MainActor
final class AuthorizationGate {
    private var open: Task<Bool, Never>?

    func ask(_ request: @escaping @MainActor () async -> Bool) async -> Bool {
        if let open { return await open.value }
        let task = Task { await request() }
        open = task
        let answer = await task.value
        open = nil
        return answer
    }
}

/// Posts a notice as a macOS notification. It asks for permission when the first notice is due,
/// never at launch, and a notice the person has not allowed is dropped.
@MainActor
final class SystemSignInNotifier: SignInNotifier {
    private let gate = AuthorizationGate()

    func deliver(_ notice: SignInNotice) {
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .denied: return
            case .notDetermined:
                let granted = await gate.ask {
                    (try? await center.requestAuthorization(options: [.alert, .sound])) == true
                }
                guard granted else { return }
            default: break
            }
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            let request = UNNotificationRequest(
                identifier: "signin.\(notice.account)", content: content, trigger: nil)
            try? await center.add(request)
        }
    }
}
