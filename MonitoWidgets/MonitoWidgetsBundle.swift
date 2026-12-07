import WidgetKit
import SwiftUI

@main
struct MonitoWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ServerStatusWidget()
        KomariNetworkWidget()
        TerminalSessionLiveActivityWidget()
    }
}
