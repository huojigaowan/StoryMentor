import SwiftUI

struct WorkshopAddMenu: View {
    let action: (WorkshopArea) -> Void
    var body: some View {
        Menu {
            ForEach(WorkshopInfluenceLevel.allCases) { level in
                Menu("\(level.rawValue + 1) · \(level.title)") {
                    ForEach(WorkshopInfluencePolicy.orderedAreas(in: level)) { area in
                        Button(area.title, systemImage: area.icon) { action(area) }
                    }
                }
            }
        } label: { Label("节拍模板", systemImage: "square.on.square") }
        .accessibilityLabel("节拍模板")
    }
}
