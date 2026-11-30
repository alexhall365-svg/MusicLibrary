import SwiftUI

/// The pieces inside a collection PDF, editable in the score form.
struct ContentsFields: View {
    @Binding var contents: [ContentsItem]

    var body: some View {
        Section {
            ForEach($contents) { $item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Title", text: $item.title)
                            .font(.body.weight(.medium))
                        TextField("Page", value: $item.page, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 56)
                            .accessibilityLabel("Starts on page")
                    }
                    TextField("Composer", text: $item.composer, prompt: Text("Composer"))
                        .font(.subheadline)
                        .textInputAutocapitalization(.words)
                    TextField("Arranger", text: $item.arranger, prompt: Text("Arranger (optional)"))
                        .font(.subheadline)
                        .textInputAutocapitalization(.words)
                }
                .padding(.vertical, 2)
            }
            .onDelete { contents.remove(atOffsets: $0) }
            .onMove { contents.move(fromOffsets: $0, toOffset: $1) }
            Button(contents.isEmpty ? "This PDF Holds Several Pieces" : "Add Piece", systemImage: "plus") {
                let lastPage = contents.map(\.page).max() ?? 0
                contents.append(ContentsItem(title: "", page: lastPage + 1))
            }
        } header: {
            Text("Contents")
        } footer: {
            Text(contents.isEmpty
                 ? "For a book or booklet of several pieces. Each piece can then be found by searching, under its composer, and added to setlists on its own."
                 : "Each piece can be found by searching and under its composer. Page numbers are the PDF's pages, starting at 1.")
        }
    }
}
