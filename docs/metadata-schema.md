# Import package format (version 1)

This JSON format describes scores in an import package: a folder of PDFs plus a `metadata.json`. Import the folder and the app matches each entry to its PDF, then shows a review screen.

```json
{
  "schema": "music-library-metadata",
  "version": 1,
  "exportedAt": "2026-11-15T20:00:00Z",
  "generator": "Quire 1.0",
  "scores": [
    {
      "id": "2F1C…-UUID",
      "file": "scan0042.pdf",
      "sha256": "9f86d081884c7d65…",
      "pageCount": 6,
      "text": "Text from the first pages (exports only)",
      "metadata": {
        "title": "Hear my prayer",
        "composer": "Purcell, Henry",
        "catalogueNumber": "Z 15",
        "scoring": "SSATB",
        "key": "C minor",
        "genre": "Anthem",
        "tags": ["Lent", "Evensong"],
        "notes": "",
        "extra": { "Publisher": "Novello" }
      },
      "confidence": { "title": 0.95, "composer": 0.9, "key": 0.5 },
      "flags": ["Key unclear from first page"],
      "suggestedFileName": "Purcell – Hear my prayer (Z 15).pdf"
    }
  ]
}
```

## Fields

| Field | Required | Meaning |
| --- | --- | --- |
| `schema` | no | Always `music-library-metadata`. |
| `version` | no (assumed 1) | Format version. The app refuses files with a newer version than it knows. |
| `scores[].sha256` | one of these three | SHA-256 of the PDF. Tried first when matching. |
| `scores[].id` | ↑ | The app's id for the score. Tried second. |
| `scores[].file` | ↑ | Original file name. Used only when exactly one score has that name. In a folder package, it also says which PDF the entry describes. |
| `scores[].metadata.*` | no | **Omitted or `null` = leave unchanged. `""` = clear.** `tags` replaces the tag list. `extra` is merged key by key. |
| `scores[].metadata.contents` | no | For a collection PDF (a carol book, a service booklet): the pieces inside, as a list of `{ "title", "composer", "arranger", "catalogueNumber", "genre", "scoring", "page" }`. Only `title` is needed; `page` is the PDF page the piece starts on, counting from 1. Replaces the existing contents; `[]` clears them. Each piece can then be found by searching, under its composer, and added to setlists on its own. |
| `scores[].confidence` | no | 0–1 per field name, or one number for all fields. Below 0.7 is highlighted for review. `"high"/"medium"/"low"` and percentages are also accepted. |
| `scores[].flags` | no | Notes for the reviewer; any flag highlights the score. |
| `text`, `pdfTitle`, `pageCount`, `suggestedFileName`, `generator`, `exportedAt`, `instructionsForAI` | no | Informational; ignored on import. Exports for labelling with an AI assistant include page text, useful built-in PDF titles and `instructionsForAI` (older files may say `instructionsForClaude`). |

### Collections
A PDF holding several pieces stays one score. Give it a title for the whole book and list the pieces:

```json
"metadata": {
  "title": "Carols in the Park",
  "composer": "Various",
  "scoring": "Choir",
  "genre": "Carol",
  "contents": [
    { "title": "Away in a manger", "composer": "Traditional", "arranger": "Jacques, Reginald", "page": 3 },
    { "title": "In dulci jubilo", "composer": "Pearsall, Robert Lucas", "page": 13 }
  ]
}
```

The composer of a collection is the one composer of every piece, the editor (`"Willcocks, David (ed.)"`), or `"Various"`. Apple Intelligence fills in `"Arranger"` and `"Part of"` (the larger work, such as an opera) as custom fields.

## Leniency
To cope with hand-written JSON, the importer also accepts:
- JSON surrounded by other text, e.g. a reply containing a ```` ```json ```` code block;
- a bare array of score entries without the wrapper object;
- metadata fields placed directly on the entry instead of under `metadata`;
- `catalogue`/`catalog` for `catalogueNumber`, and `voicing`/`instrumentation` for `scoring`;
- `tags` and `flags` as comma-separated strings.

## Packages
A folder containing PDFs plus a `metadata.json` is an import package. **Import a Folder or Package…** imports the PDFs (skipping duplicates), then shows the metadata review.

## Changing the format
Additive, optional fields keep `version: 1`. Anything that changes the meaning of existing fields bumps the version. The importer then needs a migration, `MetadataExchangeFile.currentVersion` must be updated, and this document must say what changed.
