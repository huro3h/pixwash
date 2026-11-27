import SwiftUI

enum ProvisioningExpiry {
    static let date: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil
              ) as? [String: Any] else { return nil }
        return plist["ExpirationDate"] as? Date
    }()
}

struct ProvisioningExpiryLabel: View {
    var body: some View {
        if let date = ProvisioningExpiry.date {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let remaining = date.timeIntervalSince(context.date)
                VStack(spacing: 0) {
                    Text(Self.dateFormatter.string(from: date))
                    Text(Self.remainingText(remaining))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(remaining < 86_400 ? AnyShapeStyle(.red)
                                 : remaining < 2 * 86_400 ? AnyShapeStyle(.orange)
                                 : AnyShapeStyle(.secondary))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("アプリの署名の期限")
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "M/d HH:mm"
        return formatter
    }()

    private static func remainingText(_ remaining: TimeInterval) -> String {
        if remaining <= 0 { return "期限切れ" }
        let hours = Int(remaining / 3600)
        if hours < 24 { return "\(max(1, hours))時間" }
        return "\(hours / 24)日\(hours % 24)時間"
    }
}
