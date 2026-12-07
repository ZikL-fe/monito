import WidgetKit
import SwiftUI

@main
struct ServerMonitoWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ServerStatusWidget()
        KomariNetworkWidget()
        TerminalSessionLiveActivityWidget()
    }
}
