import Core
import Foundation
import SwiftUI

/// Fixed data for the render tool. The labels main, personal, lab, spare-a and spare-b and
/// example.com addresses only, because the README scenes reuse this file. The first scene is
/// the mock of design/render.html.
enum RenderScenes {
    static let now = ISO8601DateFormatter().date(from: "2026-11-09T21:13:00Z") ?? Date()

    static let sample = """
        {
          "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          "settings": { "showFable": false },
          "next": {
            "all": { "label": "personal", "reason": "Soonest weekly reset with room: Tue 9:00 AM, 48% room." },
            "fable": { "label": "lab", "reason": "personal: Fable 93% used; lab resets next." }
          },
          "accounts": [
            { "label": "main", "email": "main@example.com", "role": "main", "kind": "login", "state": "ok",
              "fiveHour": { "usedPercent": 18.0, "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" },
              "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "fable": { "usedPercent": 12.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "readingsAge": 120, "inUse": { "count": 1, "sessions": [] }, "stateSince": "2026-11-09T20:40:00Z",
              "reserve": { "linePercent": 65.7, "marginPercent": 5, "launchAllowed": true, "daysLeft": 3.8 } },
            { "label": "personal", "email": "personal@example.com", "role": "pool", "kind": "token", "state": "ok",
              "stateSince": "2026-11-09T20:40:00Z",
              "loginExpiresAt": "2027-11-09T21:11:00Z", "loginExpiresSource": "estimate",
              "signIn": { "level": "ok", "endsAt": "2027-11-09T21:11:00Z", "endsSource": "token-estimate" },
              "fiveHour": { "usedPercent": 87.0, "resetsAt": "2026-11-10T00:00:00Z", "source": "probe" },
              "weekly": { "usedPercent": 47.0, "resetsAt": "2026-11-10T17:00:00Z", "source": "probe" },
              "fable": { "usedPercent": 93.0, "resetsAt": "2026-11-10T17:00:00Z", "source": "probe" },
              "readingsAge": 480, "inUse": { "count": 0, "sessions": [] } },
            { "label": "lab", "email": "lab@example.com", "role": "pool", "kind": "folder", "state": "ok",
              "fullLogin": true, "configDir": "~/.agent-balancer/accounts/lab/.claude",
              "linked": true, "signInCheck": "signed_in", "stateSince": "2026-11-09T20:40:00Z",
              "fiveHour": { "usedPercent": 6.0, "resetsAt": "2026-11-10T02:00:00Z", "source": "probe" },
              "weekly": { "usedPercent": 22.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "fable": { "usedPercent": 8.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 60, "inUse": { "count": 2, "sessions": [] } },
            { "label": "spare-a", "email": "spare-a@example.com", "role": "pool", "kind": "token", "state": "ok",
              "endsAt": "2026-11-16", "noLimit": ["five_hour"], "stateSince": "2026-11-09T20:40:00Z",
              "loginExpiresAt": "2027-11-09T21:11:00Z", "loginExpiresSource": "estimate",
              "signIn": { "level": "ok", "endsAt": "2027-11-09T21:11:00Z", "endsSource": "token-estimate" },
              "weekly": { "usedPercent": 61.0, "resetsAt": "2026-11-12T22:00:00Z", "source": "probe" },
              "fable": { "usedPercent": null, "guaranteedLeftPercentOfCap": 0.0, "possibleLeftPercentOfCap": 100.0, "source": "estimate" },
              "readingsAge": 900, "inUse": { "count": 0, "sessions": [] } },
            { "label": "spare-b", "email": "spare-b@example.com", "role": "pool", "kind": "folder", "state": "error",
              "endingSoon": true,
              "fullLogin": true, "configDir": "~/.agent-balancer/accounts/spare-b/.claude",
              "linked": true, "signInCheck": "signed_out", "stateSince": "2026-11-09T20:40:00Z",
              "error": { "code": "login_rejected", "text": "Login rejected. Sign in again in Terminal; if it will not sign in, the plan has ended." },
              "signIn": { "level": "error", "command": "agent-balancer login spare-b" },
              "weekly": { "usedPercent": null, "resetsAt": null, "source": "none" },
              "fable": null, "inUse": { "count": 0, "sessions": [] } }
          ]
        }
        """

    static let moreStates = """
        {
          "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z",
          "banner": { "code": "settings_changed", "text": "Settings changed. Run `agent-balancer link --accept-source-change` in Terminal." },
          "next": {
            "all": { "label": null, "reason": "No account has room." },
            "fable": { "label": null, "reason": "No account has room." }
          },
          "accounts": [
            { "label": "main", "email": "main@example.com", "role": "main", "kind": "login", "state": "error",
              "stateSince": "2026-11-09T20:40:00Z",
              "error": { "code": "settings_changed", "text": "Settings changed. Run `agent-balancer link --accept-source-change` in Terminal." },
              "weekly": { "usedPercent": 96.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "fable": { "usedPercent": 40.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "readingsAge": 20000, "warnings": [ { "code": "stale", "text": "Last read." } ] },
            { "label": "spare-a", "email": "spare-a@example.com", "role": "pool", "kind": "token", "state": "error",
              "stateSince": "2026-11-09T20:40:00Z",
              "error": { "code": "settings_changed", "text": "Settings changed. Run `agent-balancer link --accept-source-change` in Terminal." },
              "loginExpiresAt": "2027-11-09T21:11:00Z", "loginExpiresSource": "estimate",
              "signIn": { "level": "ok", "endsAt": "2027-11-09T21:11:00Z", "endsSource": "token-estimate" },
              "weekly": { "usedPercent": 82.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "fable": { "usedPercent": 10.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "readingsAge": 90, "warnings": [ { "code": "possible_duplicate", "text": "Same reset times as main. If this is the same account, remove one." } ] },
            { "label": "spare-b", "email": "spare-b@example.com", "role": "pool", "kind": "folder", "state": "error",
              "fullLogin": true, "configDir": "~/.agent-balancer/accounts/spare-b/.claude",
              "linked": false, "signInCheck": null, "stateSince": "2026-11-09T20:40:00Z",
              "error": { "code": "not_linked", "text": "Settings not shared. Press Share settings in Manage accounts, or run `agent-balancer link spare-b` in Terminal." },
              "weekly": { "usedPercent": null, "source": "none" } }
          ]
        }
        """

    static let mainAlone = """
        {
          "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          "settings": { "showFable": false },
          "next": {
            "all": { "label": "main", "reason": "Soonest weekly reset with room: Tue 9:00 AM, 48% room." },
            "fable": { "label": "main", "reason": "Soonest weekly reset with room: Tue 9:00 AM, 48% room." }
          },
          "accounts": [
            { "label": "main", "email": "main@example.com", "role": "main", "kind": "login", "state": "ok",
              "fiveHour": { "usedPercent": 18.0, "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" },
              "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "readingsAge": 120, "inUse": { "count": 1, "sessions": [] } }
          ]
        }
        """

    /// The menu by engine: three Claude accounts and one Codex account, two of them expiring soon.
    static let engines = """
        {
          "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          "settings": { "showFable": false },
          "next": {
            "all": { "label": "personal", "reason": "Soonest weekly reset with room: Tue 9:00 AM, 48% room." },
            "fable": { "label": "lab", "reason": "personal: Fable 93% used; lab resets next." }
          },
          "accounts": [
            { "label": "main", "email": "main@example.com", "role": "main", "kind": "login", "state": "ok",
              "fiveHour": { "usedPercent": 18.0, "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" },
              "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "readingsAge": 120, "inUse": { "count": 1, "sessions": [] } },
            { "label": "personal", "email": "personal@example.com", "role": "pool", "kind": "token", "state": "ok",
              "fiveHour": { "usedPercent": 9.0, "resetsAt": "2026-11-10T00:00:00Z", "source": "probe" },
              "weekly": { "usedPercent": 47.0, "resetsAt": "2026-11-10T17:00:00Z", "source": "probe" },
              "readingsAge": 480, "inUse": { "count": 0, "sessions": [] } },
            { "label": "lab", "email": "lab@example.com", "role": "pool", "kind": "folder", "state": "ok",
              "fiveHour": { "usedPercent": 6.0, "resetsAt": "2026-11-10T02:00:00Z", "source": "probe" },
              "weekly": { "usedPercent": 22.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 60, "inUse": { "count": 2, "sessions": [] } }
          ],
          "engines": { "codex": { "accounts": [
            { "label": "spare-a", "kind": "login", "signIn": "ok",
              "windows": [
                { "name": "five_hour", "usedPercent": 12.0, "resetsAt": "2026-11-10T01:00:00Z", "readAt": "2026-11-09T20:31:00Z", "source": "app_server" },
                { "name": "seven_day", "usedPercent": 40.0, "resetsAt": "2026-11-10T02:00:00Z", "readAt": "2026-11-09T20:31:00Z", "source": "app_server" } ],
              "allowed": true, "plan": null, "vendorVersion": "0.177.4", "unavailable": null } ] } },
          "tasks": {}
        }
        """

    /// The menu by engine, with one Codex account unavailable.
    static let enginesUnread = """
        {
          "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          "settings": { "showFable": false },
          "next": {
            "all": { "label": "main", "reason": "Soonest weekly reset with room: Tue 9:00 AM, 48% room." },
            "fable": { "label": "main", "reason": "Soonest weekly reset with room: Tue 9:00 AM, 48% room." }
          },
          "accounts": [
            { "label": "main", "email": "main@example.com", "role": "main", "kind": "login", "state": "ok",
              "fiveHour": { "usedPercent": 18.0, "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" },
              "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "readingsAge": 120, "inUse": { "count": 1, "sessions": [] } }
          ],
          "engines": { "codex": { "accounts": [
            { "label": "spare-b", "kind": "login", "signIn": "unknown", "windows": [],
              "allowed": null, "plan": null, "vendorVersion": null,
              "unavailable": { "code": "no_reading", "command": "agent-balancer refresh" } } ] } },
          "tasks": {}
        }
        """

    @MainActor static func screen(
        _ json: String, cli: Bool = true, config: Bool = true, refreshFailedAt: Date? = nil
    ) -> MenuScreen {
        MenuBuilder.screen(
            MenuInputs(
                configExists: config, cliFound: cli,
                cliTried: ["/opt/homebrew/bin/agent-balancer", "/usr/local/bin/agent-balancer"],
                status: StatusSnapshot.parse(Data(json.utf8)), now: now, backgroundMinutes: 60,
                refreshFailedAt: refreshFailedAt))
    }

    @MainActor static func inputs(
        status: StatusLoad, cli: Bool = true, config: Bool = true
    ) -> MenuScreen {
        MenuBuilder.screen(
            MenuInputs(
                configExists: config, cliFound: cli,
                cliTried: ["/opt/homebrew/bin/agent-balancer", "/usr/local/bin/agent-balancer"],
                status: status, now: now, backgroundMinutes: 60))
    }

    @MainActor
    static func panel(
        _ screen: MenuScreen, refresh: RefreshState = .idle, steps: Set<String> = []
    ) -> AnyView {
        AnyView(
            PanelView(
                screen: screen, refreshState: refresh, actions: PanelActions(), stepsOpen: steps,
                visibleHeight: { _ in 2000 }))
    }

    @MainActor static func all() -> [(String, AnyView)] {
        [
            ("menu", panel(screen(sample))),
            ("menu-steps", panel(screen(sample), steps: ["spare-b"])),
            (
                "menu-states",
                panel(
                    screen(moreStates, refreshFailedAt: now.addingTimeInterval(-120)),
                    refresh: .failed("Refresh failed: a probe timed out."), steps: ["spare-b"])
            ),
            ("menu-engines", panel(screen(engines))),
            ("menu-engines-states", panel(screen(enginesUnread), steps: ["spare-b"])),
            ("empty-first-run", panel(inputs(status: .missing, config: false))),
            ("setup-partial", panel(screen(mainAlone))),
            ("empty-reading", panel(inputs(status: .missing))),
            ("empty-cli-missing", panel(inputs(status: .missing, cli: false))),
            ("empty-update", panel(inputs(status: .newerSchema(2)))),
        ] + ManageScenes.all() + ReadmeScenes.all()
    }
}
