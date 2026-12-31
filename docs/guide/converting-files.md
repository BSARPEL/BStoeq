# Converting files

[← User guide](../GUIDE.md) · **English** / [Türkçe](converting-files.tr.md)

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-ring-en-dark.webp">
    <img src="../images/guide-ring-en-light.webp" alt="The conversion ring that opens at the pointer while three HEIC photos are dragged: JPG is highlighted, with PNG, PDF, Merge, Half size, Compress and More around it." width="100%">
  </picture>
</p>

Press **Option** after you start dragging files in Finder: a ring of formats opens at the pointer. Drop the files on a slice and the converted copies are saved next to the originals, or wherever **Save to** in the output settings of the **Converter** page points. Scroll, or rest on **More**, to turn the ring to its other side with more formats and tools: for photos, background removal, text recognition (OCR), WebP, AVIF and TIFF. Drop in the middle to cancel. You can switch the ring off, use Shift instead or allow drags from every app under **Settings → Converter**; the menu you get by right-clicking BStoeq’s icon also has **Convert while dragging**.

The **Converter** page takes files by drag and drop or **Choose files…**, lists every target that fits them, and shows running and recent conversions. A conversion can be undone: its results go to the Trash as long as you have not changed them. In Finder, right-click files and choose **Services → Convert with BStoeq…** to open them on this page. **Watched folders** convert every new file that lands in a folder; the results are saved in a “Converted” folder inside it.

- **Images:** JPG, PNG, HEIC, AVIF, TIFF, GIF, BMP, JPEG 2000, ICO and ICNS, and PDF. WebP needs `cwebp` (`brew install webp`).
- **PDF:** pages to images or text, split, merge (bookmarks, internal links and filled-in forms are kept), compress, and OCR for scans. Pages without a text layer are also read with OCR when a PDF becomes text or Word.
- **Documents:** Word, RTF, ODT, HTML, Markdown and text to PDF, DOCX, RTF, ODT, HTML or TXT. Word documents carry styled text only; pictures, tables, footnotes, headers and footers are not carried over. Pictures in HTML pages and RTFD documents are carried over only to PDF results.
- **Spreadsheets and data:** CSV, TSV, XLSX, JSON and property lists. Dates in Excel files come out as dates.
- **Video and audio:** MP4, MOV, GIF, M4A, ALAC, WAV, AIFF, FLAC and iPhone ringtones without extra software. MP3, Opus, WebM and MKV need `ffmpeg`. HDR video from an iPhone is converted to standard range for H.264 and kept as HDR for HEVC.
- **Subtitles:** SRT and WebVTT.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-converter-en-dark.webp">
    <img src="../images/guide-converter-en-light.webp" alt="The Converter page in BStoeq’s settings: a drop zone, two waiting files set to be merged into one PDF, and the recent conversions with buttons to show and undo them." width="100%">
  </picture>
</p>

Nothing is uploaded and an existing file is never replaced: a result whose name is taken gets a number. Originals stay where they are unless you turn on **Move the original to the Trash after format conversions**. Even then, an original stays when its result is not complete, for example because pictures were left out.

Next page: [Archives](archives.md)
