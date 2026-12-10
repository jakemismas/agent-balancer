import Core
import SwiftUI

/// What a screen shows where a current tool did not accept a command: that it did not, then the
/// command that checks the setup with its Copy button on that line, then both versions in small
/// type when the tool named its own. One view for the menu's refresh error, the Manage accounts
/// bar and the Fable setting's failure, laid out as the out-of-date tool's notice is; the place it
/// stands in draws any mark beside it.
struct ToolRejectionLines: View {
    let rejection: ToolRejection
    let palette: Palette
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(rejection.lead).font(.ui(11)).foregroundStyle(palette.text1)
                .fixedSize(horizontal: false, vertical: true)
            // The Copy button sits on the line that names the command, at its top, so it adds no
            // height to the two lines it stands beside.
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(rejection.step).font(.ui(11)).foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = rejection.detail {
                        Text(detail).font(.ui(10.5)).foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                CopyChip(text: rejection.command, what: "command", copy: copy, outlined: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
