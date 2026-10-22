import SwiftUI

/// Register once for the application. Focused actions choose the active
/// writing window; adding these commands to another scene duplicates menus.
struct WritingCommands: Commands {
    var body: some Commands {
        WorkspaceCommands()
        ScreenplayCommands()
    }
}
