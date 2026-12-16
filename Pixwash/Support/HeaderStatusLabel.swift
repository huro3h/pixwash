import SwiftUI

struct HeaderStatusLabel: View {
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    var body: some View {
        VStack(spacing: 0) {
            ProvisioningExpiryLabel()
            if let version = Self.version {
                Text("v\(version)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("アプリのバージョン \(version)")
            }
        }
    }
}
