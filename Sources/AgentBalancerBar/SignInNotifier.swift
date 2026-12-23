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

/// Posts a notice as a macOS notification and says whether macOS took it. It asks for permission
/// when the first notice is due, never at launch, and a notice the person has not allowed is not
/// taken. It is the center's delegate, since macOS shows no notice while the app is in front
/// unless the delegate says to.
@MainActor
final class SystemSignInNotifier: NSObject, SignInNotifier, UNUserNotificationCenterDelegate {
    private let gate = AuthorizationGate()

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func deliver(_ notice: SignInNotice) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .denied: return false
        case .notDetermined:
            let granted = await gate.ask {
                (try? await center.requestAuthorization(options: [.alert, .sound])) == true
            }
            guard granted else { return false }
        default: break
        }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        let request = UNNotificationRequest(
            identifier: "signin.\(notice.account)", content: content, trigger: nil)
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
