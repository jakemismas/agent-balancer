import Core
import SwiftUI

/// What the Manage accounts views can ask for. The window root fills these from the view model.
struct ManageActions {
    var copy: (String) -> Void = { _ in }
    var select: (String) -> Void = { _ in }
    var openAdd: () -> Void = {}
    var openRemove: () -> Void = {}
    var signIn: () -> Void = {}
    var changeEnds: (EndChoice) -> Void = { _ in }
    /// Each date the end date picker reports while it is edited; nothing runs yet.
    var stepEndDate: (String) -> Void = { _ in }
    /// The end of that edit, which runs one command for the last date.
    var finishEndDate: () -> Void = {}
    /// Opens claude.ai's usage page in the browser, given the account whose heading asked.
    var openUsagePage: (String) -> Void = { _ in }
    /// Adds the main role to the selected pool account; other main accounts keep theirs.
    var addMainRole: () -> Void = {}
    /// Asks, in a sheet, whether the selected folder account starts (true) or stops sharing its
    /// sessions.
    var openSharing: (Bool) -> Void = { _ in }
    /// Lists what sharing the default folder's settings would do for the selected folder account,
    /// and asks.
    var openLink: () -> Void = {}
    /// Asks whether to accept the plan the selected account's last sign-in check saw.
    var openPlan: () -> Void = {}
    /// Tells the model the panel has brought the Sign-in group into view.
    var revealedSignIn: () -> Void = {}
}

enum ChromeStyle { case normal, primary, danger }

/// A push button. The primary one is flat copper under white text; a danger one is outlined text in
/// the system red with the destructive role; the others are the system's own bordered buttons.
struct ChromeButton: View {
    let title: String
    var style: ChromeStyle = .normal
    var small = false
    var enabled = true
    var accessibility: String?
    var outlined = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat

    private var palette: Palette { Palette.of(scheme) }

    var body: some View {
        if style == .primary {
            Button(action: action) {
                // An off button drops the copper: dimming white on copper left under 1.2 to 1.
                label.foregroundStyle(enabled ? palette.onAccent : palette.text1)
                    .padding(.horizontal, small ? 8 : 11).padding(.vertical, small ? 1 : 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6).fill(
                            enabled ? palette.accentFill : .clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(enabled ? .clear : palette.separator, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!enabled).accessibilityLabel(accessibility ?? title)
        } else if outlined || flat || style == .danger {
            // Outlined text: the menu's height never depends on a system control, and a danger
            // button keeps its red because the bordered bezel on macOS 14 draws none and is grey in dark.
            Button(role: role, action: action) {
                label.foregroundStyle(ink)
                    .padding(.horizontal, small ? 8 : 11).frame(height: small ? 19 : 22)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6).stroke(palette.separator, lineWidth: 1)
                    )
                    .opacity(enabled ? 1 : 0.45)
                    .contentShape(Rectangle())
                    .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(OutlinedButtonStyle()).focusEffectDisabled(false).disabled(!enabled)
            .accessibilityLabel(accessibility ?? title)
        } else {
            Button(role: role, action: action) { label }
                .buttonStyle(.bordered).controlSize(small ? .small : .regular)
                .disabled(!enabled).accessibilityLabel(accessibility ?? title)
        }
    }

    private var label: some View { Text(title).font(.ui(small ? 11 : 12)) }

    private var role: ButtonRole? { style == .danger ? .destructive : nil }

    /// The outlined button has no system chrome to draw the role, so a danger one takes the red.
    private var ink: Color { style == .danger ? Self.dangerInk(scheme) : palette.text1 }

    /// The increased-contrast light red in Apple's Human Interface Guidelines color table (macOS 26
    /// and later), because the plain red reads barely 3:1 on the window background.
    static let dangerRedLight = Color(.sRGB, red: 233.0 / 255, green: 21.0 / 255, blue: 45.0 / 255)

    /// A danger button's label ink: the light red above, and in dark the system red.
    static func dangerInk(_ scheme: ColorScheme) -> Color {
        scheme == .light ? dangerRedLight : Color(nsColor: .systemRed)
    }
}

/// The outlined button's style: the label and outline dim while the button is pressed, as a system
/// button reacts. The system focus ring comes with the button when Keyboard navigation is on.
struct OutlinedButtonStyle: ButtonStyle {
    static let pressedOpacity = 0.6

    func makeBody(configuration: Configuration) -> some View {
        Self.look(configuration.label, pressed: configuration.isPressed)
    }

    static func look<Content: View>(_ content: Content, pressed: Bool) -> some View {
        content.opacity(pressed ? pressedOpacity : 1)
    }
}

struct RadioDot: View {
    let on: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette.of(scheme)
        ZStack {
            Circle().stroke(on ? palette.accent : palette.text2, lineWidth: 1.5)
            if on { Circle().fill(palette.accent).frame(width: 6, height: 6) }
        }
        .frame(width: 13, height: 13)
    }
}

/// One radio choice: a dot and a label, a button for the keyboard and VoiceOver.
struct RadioRow<Trailing: View>: View {
    let title: String
    let on: Bool
    var enabled = true
    let action: () -> Void
    @ViewBuilder var trailing: Trailing
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 7) {
            Button(action: action) {
                HStack(spacing: 7) {
                    RadioDot(on: on)
                    Text(title).font(.ui(13)).foregroundStyle(Palette.of(scheme).text1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!enabled)
            .accessibilityLabel(title)
            .accessibilityAddTraits(on ? .isSelected : [])
            trailing
        }
        .padding(.vertical, 2)
    }
}

extension RadioRow where Trailing == EmptyView {
    init(title: String, on: Bool, enabled: Bool = true, action: @escaping () -> Void) {
        self.init(title: title, on: on, enabled: enabled, action: action) { EmptyView() }
    }
}

/// A command in mono type with a Copy button. With `fill` the line takes the width.
struct CommandField: View {
    let command: String
    var fill = false
    let copy: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette.of(scheme)
        HStack(spacing: 8) {
            Text(command).font(.ui(11, mono: true)).foregroundStyle(palette.text1)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .frame(maxWidth: fill ? .infinity : nil, alignment: .leading)
            CopyChip(text: command, what: "command", copy: copy)
        }
    }
}

/// A small Copy button that says "Copied" for a moment. VoiceOver hears what it copies.
struct CopyChip: View {
    let text: String
    /// What the chip copies, such as "command" or "folder path".
    let what: String
    let copy: (String) -> Void
    var outlined = false
    @State private var copied = false

    /// What VoiceOver hears: for a command, what the command does.
    var spoken: String { what == "command" ? CopyLabel.command(text) : "Copy \(what)" }

    var body: some View {
        ChromeButton(
            title: copied ? "Copied" : "Copy", small: true, accessibility: spoken,
            outlined: outlined
        ) {
            copy(text)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
    }
}

/// A text field's stand-in in the render tool, which cannot draw the system field: the text with
/// the field's outline.
struct FieldBox<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette.of(scheme)
        content
            .font(.ui(12)).foregroundStyle(palette.text1)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.separator, lineWidth: 1))
    }
}

/// MAIN in the account list and on the panel's heading, by `BadgeStyle`.
struct SmallBadge: View {
    let text: String
    let main: Bool
    var selected = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette.of(scheme)
        let filled = BadgeStyle.current == .filled
        HStack(spacing: 3) {
            if main && !filled {
                Circle().fill(selected ? palette.onAccent : palette.accent).frame(
                    width: 6, height: 6)
            }
            Text(text.uppercased()).font(.ui(10, .semibold)).tracking(0.2)
        }
        .foregroundStyle(
            selected
                ? palette.onAccent : (main && filled ? palette.badgeMainInk : palette.text2)
        )
        .padding(.horizontal, filled ? 6 : 0).padding(.vertical, filled ? 1 : 0)
        .background(
            RoundedRectangle(cornerRadius: 5).fill(
                !filled
                    ? .clear
                    : (selected
                        ? palette.onAccent.opacity(0.08)
                        : (main ? palette.badgeMainBg : palette.badgeBg))
            ))
    }
}
