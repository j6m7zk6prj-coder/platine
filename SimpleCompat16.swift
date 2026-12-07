import SwiftUI

/// Un sous-menu avec un titre et une icône (Menu(_:systemImage:) n'existe qu'à partir d'iOS 17).
struct LabeledMenu<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, systemImage: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }

    var body: some View {
        Menu { content() } label: { Label(title, systemImage: systemImage) }
    }
}
