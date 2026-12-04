import SwiftUI
import WidgetKit

/// The one circle on the Lock Screen and the watch face. These are often drawn in one tint, so the state is read
/// by shape, not color: the agent count while working, an hourglass while waiting for quota, the outlined glyph
/// when idle, "?" without data. The ring around it is the 5-hour quota used.
struct AccessoryView: View {
    let entry: FactoryEntry
    let family: WidgetFamily

    var body: some View {
        Group {
            #if os(macOS)
            ZStack {
                AccessoryWidgetBackground()
                center
            }
            #else
            if let quota = entry.feed?.quota, !entry.state.isNoData {
                SwiftUI.Gauge(value: min(max(quota.fiveHour, 0), 100), in: 0...100) {
                    Text("5h")
                } currentValueLabel: {
                    center
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .widgetAccentable()
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    center
                }
            }
            #endif
        }
        .containerBackground(.clear, for: .widget)
    }

    @ViewBuilder
    private var center: some View {
        switch entry.state {
        case let .working(agents) where agents > 0:
            VStack(spacing: -1) {
                FactoryIcon(state: entry.state, size: 11)
                Text("\(agents)").font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.6)
            }
        case .working:
            FactoryIcon(state: entry.state, size: 18)
        case .waitingQuota:
            Image(systemName: "hourglass").font(.system(size: 18, weight: .semibold))
        case .idle:
            FactoryIcon(state: entry.state, size: 18)
        case .noData:
            Text("?").font(.system(size: 22, weight: .bold, design: .rounded))
        }
    }
}
