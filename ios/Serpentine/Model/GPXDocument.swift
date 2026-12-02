import SwiftUI
import UniformTypeIdentifiers

/// The planned ride's GPX, as a document the Mac save panel can write (ADR-049).
///
/// This exists because Mac Catalyst has no "Save to Files". That row in the iOS share sheet is an
/// extension of Files.app, and macOS's share sheet lists *sharing services* — Mail, Messages,
/// AirDrop, Notes — none of which writes a file into a folder. So on the Mac the share sheet could
/// do everything except the one thing a rider wants: a .gpx on the Desktop to open in Beeline.
///
/// Copying the path instead cannot be made to work. The file sits in
/// `~/Library/Containers/net.phfactor.serpentine/Data/tmp`, and the system refuses another sandboxed
/// app — Beeline is one — that path however correct it looks. Only the rider can grant a location
/// outside our container, and the save panel is exactly the thing that asks them to.
struct GPXDocument: FileDocument {
    /// `com.topografix.gpx` is declared in our own Info.plist, so this resolves even on a Mac where
    /// no other app has registered GPX. The `.xml` fallback is belt and braces: GPX *is* XML, so a
    /// file written under that type is still read by every device that matters.
    static let gpx = UTType(filenameExtension: "gpx", conformingTo: .xml) ?? .xml
    static var readableContentTypes: [UTType] { [gpx] }

    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
