# Quire

**Sheet music library, reader and shared groups for iPad and iPhone.**

Quire keeps a musician's PDF scores in one place, ready for rehearsal and performance, and lets a director share music, lists and markings with a choir, band or orchestra.

This repository contains the source code of the Quire app, published for reference.

## Features
- **Library:** import PDFs from Files, other apps, drag and drop, or whole folders. Duplicate files are detected automatically. Search, sort and browse by composer, genre, category and tag.
- **Automatic details:** titles, composers, arrangers, catalogue numbers, categories (choir, organ, solo voice…), voicing, keys and genres are filled in with Apple Intelligence, on the device, helped by staff labels, the PDF's built-in title and a built-in list of composers and works. Every suggestion can be reviewed.
- **Collections:** a carol book or service booklet stays one PDF with a contents list. Each piece inside can be found by searching or under its composer, opened directly and added to setlists on its own.
- **Reader:** pages fill the screen (white margins trimmed), a quick page-turn animation, tap, swipe, keyboard or Bluetooth pedal page turns, optional half-page turns, face-gesture page turns (a separate gesture for each way, from head turns and tilts to winks, mouth movements and more, with adjustable sensitivity and a try-it page), two pages side by side in landscape, Normal, Warm, Dim and Night page colours, bookmarks, jump links for repeats and codas, a page scrubber, a performance mode and resume where you left off.
- **Annotation:** on iPad, pick up Apple Pencil and write straight away; pens, pencil, highlighter, eraser, lasso and ruler, music stamps (dynamics, fermatas, breath marks, bowings and more), text, and layers that can be shown or hidden. Pencil double-tap or squeeze switches to the eraser. Markings are stored separately from the original PDF.
- **Page editing:** reorder, delete, turn and crop pages; markings, bookmarks and setlists follow their pages.
- **Setlists:** ordered lists for services and concerts, played straight through.
- **Share and print:** share a score, a folder or a setlist as PDFs (one combined file or one per score), with or without markings, through AirDrop, Mail, Files or Print.
- **iCloud sync:** the library, setlists and annotations stay in step across a person's devices, stored in their own iCloud and available offline.
- **Shared groups:** a director shares music and lists with a group by link. Members keep full offline copies, see the director's markings, and keep their own markings private. See the [group guide](docs/group-guide.md).
- **Find Duplicates:** identifies copies by file, title, page text or the look of the first page.

The library, reader, annotation, setlists, sync and joining a group are free. **Pro** adds Apple Intelligence labelling, hosting shared groups and Find Duplicates.

## Privacy
Quire collects no data. There are no accounts, analytics, advertising or tracking. Music and annotations are stored on the device and in the user's own iCloud. See the [privacy policy](docs/privacy-policy.md).

## Support
For help or to report a problem, email **hello@quiremusic.app**.

## Source code
| Path | Contents |
|---|---|
| `MusicLibrary.swiftpm/` | The app (SwiftUI, SwiftData, PDFKit, PencilKit, CloudKit) as a Swift Playgrounds package |
| `MusicLibraryTests/` | Unit tests |
| `project.yml` | XcodeGen project specification used by CI and release builds |
| `Config/` | App identity, version and privacy manifest |
| `CloudKit/` | CloudKit schema |
| `docs/` | [Group guide](docs/group-guide.md), [privacy policy](docs/privacy-policy.md), [import package format](docs/metadata-schema.md), [maintainer guide](docs/maintainers.md) |

Requires iOS/iPadOS 17 or later; Apple Intelligence labelling requires a device that supports it.

## Copyright
© 2026 Alex Hall. All rights reserved. This source code is published for reference only and is **not open source**. It may not be copied, modified, redistributed or used to build other apps without written permission. See [LICENSE](LICENSE).
