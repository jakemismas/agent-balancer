import Foundation
import Testing

@testable import Core

/// An end of an end date edit that comes while another command runs, as when the window closes
/// during a sign-in, is saved as soon as that command is done. A command that ends with no end
/// waiting leaves the edit open.
extension ManageViewModelTests {
    /// Waits until `condition` holds, for at most `seconds`.
    @MainActor static func waitUntil(seconds: Double = 30, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The commands the fake tool ran, without the version check a newer tool lookup makes.
    static func commands(_ fake: Fake) -> [String] {
        fake.calls().filter { $0 != "--version" }
    }

    @Test @MainActor func aCommandThatEndsWithNoEndWaitingLeavesTheEditOpen() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "tok-ok"
        vm.stepEndDate(label: "tok-ok", to: "2027-01-25")
        #expect(await vm.run(.setEndingSoon(label: "tok-ok", on: true)))
        await Self.waitUntil(seconds: 1) { Self.commands(fake).count > 1 || vm.busy }
        #expect(Self.commands(fake) == ["config set tok-ok ending-soon true"])
        #expect(vm.endDateEdit == EndDateEdit(label: "tok-ok", date: "2027-01-25"))
        // A later command finds no end waiting either.
        #expect(await vm.run(.setEndingSoon(label: "tok-ok", on: false)))
        await Self.waitUntil(seconds: 1) { Self.commands(fake).count > 2 || vm.busy }
        #expect(Self.commands(fake).count == 2 && !vm.busy)
    }
}
