import SwiftUI

extension View {
    /// A screen that can open either as a page (pushed or in the split view's
    /// detail column, which already has a navigation stack) or as a sheet with
    /// its own navigation stack and a Done button.
    func pageOrSheet(_ isPage: Bool) -> some View {
        modifier(PageOrSheet(isPage: isPage))
    }
}

private struct PageOrSheet: ViewModifier {
    let isPage: Bool
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        if isPage {
            content
        } else {
            NavigationStack {
                content.toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }
}
