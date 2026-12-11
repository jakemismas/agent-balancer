import Core
import SwiftUI

/// The setup the menu and the Manage accounts window both show while no account is registered:
/// its header, what to do, and the command with its Copy button. An account not yet registered is
/// no error, so it draws no status mark and no warning or error color.
struct SetupChecklistView: View {
    let model: SetupChecklist
    let palette: Palette
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: SetupChecklist.title)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.step).font(.ui(MenuMetrics.rowSize)).foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(model.command.shown).font(.ui(11, mono: true))
                        .foregroundStyle(palette.text1).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    CopyChip(
                        text: model.command.copied, what: "command", copy: copy, outlined: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
