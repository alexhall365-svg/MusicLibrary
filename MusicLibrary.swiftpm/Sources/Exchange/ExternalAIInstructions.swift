import Foundation

/// Text embedded in exports so an external AI assistant knows what to do with
/// the file. Brand-neutral: any assistant that reads attached files will do.
enum ExternalAIInstructions {
    /// The short message the user sends with the file.
    static let chatMessage = """
    Please label the scores in the attached sheet-music library file. Follow the "instructionsForAI" in the file and reply with only the JSON. If a PDF of page tops is attached too, use it to list the pieces in the book.
    """

    static let labelling = """
    You are helping catalogue a personal sheet-music library (much of it choral and church music, but it can be anything). Each entry in "scores" is one PDF. "file" is its original file name, "pdfTitle" its built-in title if it has a useful one, and "text" is text read from its first page or two; it may contain OCR mistakes, page headers, copyright lines or lyrics. File names often use dashes or underscores instead of spaces ("Ding-dong-merrily-on-high"): give titles in normal written form.

    For every entry, fill in "metadata" as accurately as you can:
    - title: the piece's title as usually catalogued, e.g. "Hear my prayer" or "Magnificat and Nunc dimittis in G". Not the composer, publisher or larger work.
    - composer: "Surname, Forenames", e.g. "Stanford, Charles Villiers", "Vaughan Williams, Ralph" (some surnames have two words). Just the surname if the forenames aren't known. "Traditional" or "Anonymous" where that applies. For an arrangement, the original composer goes here.
    - catalogueNumber: only a composer's catalogue number, e.g. "BWV 147", "K. 618", "HWV 258", "Op. 51 No. 1". Never an IMSLP or CPDL number, nor a publisher, plate or page number. Usually "".
    - scoring: who performs it. Either a broad category (Choir, Solo voice, Organ, Piano, Instrumental, Orchestra & ensemble) or a short voicing, e.g. "SATB", "SATB + organ", "SSA", "Soprano + piano", "Violin + piano". Use what the staff labels show.
    - key: e.g. "G major", only if the title or text names it; otherwise "".
    - genre: one of Anthem, Canticle, Motet, Mass, Psalm, Hymn, Responses, Carol, Introit, Song, Aria, Organ, Instrumental, Other. Every Magnificat, Nunc dimittis, Te Deum and Jubilate is a Canticle; an opera or oratorio solo is an Aria.
    - extra: keep any existing custom fields. Use "Arranger" for an arranger, harmoniser or editor ("Wood, Charles") and "Part of" for a larger work the piece comes from ("Messiah"). Don't invent other fields.
    - contents: only for a PDF holding several separate pieces (a carol book, a service booklet). A list of {"title", "composer", "arranger", "page"}, where "page" is the PDF page the piece starts on, counting from 1. Then the title is the book's title and the composer is the editor followed by " (ed.)", the one composer of every piece, or "Various". Leave contents out for a single piece, even one in several movements.
    - Page images: an entry with "pageImages" is probably a book of several pieces. The PDF of that name, attached with this file, shows the top of every page of the book, each labelled "Page N". Go through every page: wherever a new piece starts (a title, usually with a composer or arranger), add it to contents with that page number. Running headers repeating the title of the piece in progress are not new pieces. Read titles and composers from the images; they are more reliable than "text".
    - tags and notes: leave out. The owner adds those by hand.

    Rules:
    1. Keep "id", "sha256" and "file" exactly as given so the app can match your answers. Leave "text", "pdfTitle", "pageCount" and "pageImages" out of your reply.
    2. Keep the reply short: in "metadata", include only the fields you fill in or change. A field you leave out is kept as it is.
    3. Don't guess wildly. If you're unsure of a field, give your best answer with a lower confidence. If you have no idea, use "".
    4. Add "confidence": an object with a number from 0 to 1 for each field you filled, e.g. {"title": 0.95, "composer": 0.6}.
    5. Add "flags": a list of short notes for anything the owner should check, e.g. "Composer unclear: Tallis or Byrd?". Use [] if there's nothing.
    6. Reply with one JSON object with the same "schema" and "version" as this file and a "scores" array, and nothing else. Leave out "instructionsForAI". Label every score in the file; if your reply would be too long, finish the scores you can and say so in a last line after the JSON.
    """
}
