import PhotosUI
import SwiftUI

struct RootView: View {
    @State private var model = EditorModel()
    @State private var selection: PhotosPickerItem?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            EditorView(model: model, selection: $selection)
                .overlay {
                    if isLoading {
                        ProgressView()
                            .controlSize(.large)
                            .padding(24)
                            .background(.regularMaterial, in: .rect(cornerRadius: 16))
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        ProvisioningExpiryLabel()
                    }
                    if model.photo != nil {
                        ToolbarItem(placement: .topBarLeading) {
                            PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                                Image(systemName: "photo.on.rectangle")
                            }
                        }
                    }
                }
        }
        .onChange(of: selection) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
        .alert("エラー", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .task {
            ImageExporter.clearExportDirectory()
            #if DEBUG
            if let path = ProcessInfo.processInfo.environment["PIXWASH_OPEN"],
               let data = FileManager.default.contents(atPath: path),
               let photo = try? await ImageDecoder.decode(data) {
                model.open(photo)
                if let demo = ProcessInfo.processInfo.environment["PIXWASH_DEMO_STROKES"] {
                    model.strokes = demo.split(separator: ";").compactMap { item in
                        let v = item.split(separator: ",").compactMap { Double($0) }
                        guard v.count == 5 else { return nil }
                        return MosaicStroke(points: [CGPoint(x: v[0], y: v[1]), CGPoint(x: v[2], y: v[3])],
                                            width: v[4], effect: model.effect)
                    }
                }
            }
            #endif
        }
    }

    private func load(_ item: PhotosPickerItem) async {
        isLoading = true
        defer {
            isLoading = false
            selection = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw ImageDecoder.Failure.unreadable
            }
            model.open(try await ImageDecoder.decode(data))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
