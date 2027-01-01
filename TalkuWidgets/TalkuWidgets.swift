import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TalkuWidgets: WidgetBundle {
    var body: some Widget { StatusActivityWidget() }
}

struct StatusActivityWidget: Widget {
    private static let brand = Color(red: 0x2F / 255, green: 0x7B / 255, blue: 0x5F / 255)
    private static let light = Color(red: 0x7F / 255, green: 0xD1 / 255, blue: 0xB0 / 255)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StatusAttributes.self) { context in
            HStack(spacing: 14) {
                icon(context.attributes, size: 26)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Self.brand, in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.title).font(.headline).lineLimit(1)
                    Text(context.attributes.start, style: .timer)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                endButton(context.attributes)
            }
            .padding(16)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 10) {
                        icon(context.attributes, size: 24).foregroundStyle(Self.light)
                        Text(context.attributes.title).font(.headline).lineLimit(1)
                    }
                    .padding(.leading, 6)
                    .frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.start, style: .timer)
                        .font(.headline.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 84, alignment: .trailing)
                        .padding(.trailing, 6)
                        .frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.bottom) { endButton(context.attributes).padding(.top, 4) }
            } compactLeading: {
                icon(context.attributes, size: 20).foregroundStyle(Self.light)
            } compactTrailing: {
                Text(context.attributes.start, style: .timer)
                    .font(.caption.monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(width: 44)
            } minimal: {
                icon(context.attributes, size: 18).foregroundStyle(Self.light)
            }
            .keylineTint(Self.brand)
        }
    }

    private func icon(_ status: StatusAttributes, size: CGFloat) -> some View {
        Image("q-\(status.kind.icon)-fill").resizable().scaledToFit().frame(width: size, height: size)
    }

    private func endButton(_ status: StatusAttributes) -> some View {
        Button(intent: EndStatusIntent(id: status.id)) {
            Text("終了").font(.subheadline.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 2)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(Self.brand)
    }
}
