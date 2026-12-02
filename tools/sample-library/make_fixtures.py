"""Generates edge-case EPUBs and CBZs for the sample library.

Usage: python3 -I make_fixtures.py DEST

Writes into DEST/Books and DEST/Comics:
  epub2-ncx-only.epub     EPUB 2 with only an NCX table of contents
  rtl-arabic.epub         EPUB 3, right-to-left page progression
  no-cover.epub           EPUB 3 without any cover image
  sections-one-file.epub  contents entries pointing at #sections inside one chapter file
  corrupt.epub            truncated zip (scanner must record an error, not crash)
  Comics/Sample Series/Sample Series 001.cbz   ComicInfo.xml, mixed jpg/png/webp, a double-page spread
  Comics/Sample Series/Sample Series 002.cbz   nested folders, natural sort (2 < 10), __MACOSX junk, no ComicInfo
  Comics/manga-rtl.cbz    ComicInfo Manga=YesAndRightToLeft

Requires Pillow (`python3 -m pip install pillow`) to draw comic pages.
"""

import io
import os
import shutil
import sys
import zipfile
import zlib
from datetime import datetime, timezone

try:
    from PIL import Image, ImageDraw, ImageFont  # type: ignore
except ImportError:  # pragma: no cover
    sys.exit("make_fixtures.py needs Pillow: python3 -m pip install pillow")

PAGE_COLORS = ["#F5EEE1", "#E6D2AE", "#C98A5C", "#7D8A5A", "#2F4A52", "#8C2F2A", "#4A3A5A", "#D78A4F"]


# ---------------------------------------------------------------------------
# EPUB helpers


def _write_epub(path, files, *, mimetype_first=True):
    """files: list of (name, bytes|str). Writes mimetype uncompressed first, per OCF."""
    with zipfile.ZipFile(path, "w") as z:
        if mimetype_first:
            z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip", compress_type=zipfile.ZIP_STORED)
        for name, data in files:
            z.writestr(name, data, compress_type=zipfile.ZIP_DEFLATED)


CONTAINER = """<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>"""


def _chapter(title, paragraphs, lang="en", dir_attr=""):
    body = "\n".join(f"<p>{p}</p>" for p in paragraphs)
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="{lang}" lang="{lang}"{dir_attr}>
<head><title>{title}</title></head>
<body><section><h1>{title}</h1>
{body}
</section></body></html>"""


LOREM = (
    "This is a generated fixture paragraph used to exercise pagination, progress and "
    "position restoring across devices. It has enough words to wrap over several lines "
    "at typical reading sizes, so that each chapter spans more than one page."
)


def epub2_ncx_only(dest):
    chapters = [(f"ch{i}.xhtml", f"Chapter {i}") for i in range(1, 4)]
    manifest = "\n".join(
        f'<item id="c{i}" href="{href}" media-type="application/xhtml+xml"/>' for i, (href, _) in enumerate(chapters, 1)
    )
    spine = "\n".join(f'<itemref idref="c{i}"/>' for i in range(1, len(chapters) + 1))
    opf = f"""<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="uid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
    <dc:title>An EPUB 2 Fixture</dc:title>
    <dc:creator opf:role="aut" opf:file-as="Fixture, Ada">Ada Fixture</dc:creator>
    <dc:language>en</dc:language>
    <dc:identifier id="uid">urn:uuid:7d1d9a6e-0000-4000-8000-000000000002</dc:identifier>
    <dc:date>1899</dc:date>
    <dc:description>An EPUB 2 book whose only table of contents is an NCX file.</dc:description>
    <meta name="calibre:series" content="Fixtures"/>
    <meta name="calibre:series_index" content="2"/>
  </metadata>
  <manifest>
    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
    {manifest}
  </manifest>
  <spine toc="ncx">{spine}</spine>
</package>"""
    navpoints = "\n".join(
        f'<navPoint id="n{i}" playOrder="{i}"><navLabel><text>{t}</text></navLabel><content src="{h}"/></navPoint>'
        for i, (h, t) in enumerate(chapters, 1)
    )
    ncx = f"""<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <head><meta name="dtb:uid" content="urn:uuid:7d1d9a6e-0000-4000-8000-000000000002"/></head>
  <docTitle><text>An EPUB 2 Fixture</text></docTitle>
  <navMap>{navpoints}</navMap>
</ncx>"""
    files = [("META-INF/container.xml", CONTAINER), ("OEBPS/content.opf", opf), ("OEBPS/toc.ncx", ncx)]
    files += [(f"OEBPS/{h}", _chapter(t, [LOREM] * 12)) for h, t in chapters]
    _write_epub(os.path.join(dest, "epub2-ncx-only.epub"), files)


def epub3(dest, filename, *, title, author, lang="en", rtl=False, paragraphs=None, cover_png=None):
    paragraphs = paragraphs or [LOREM] * 12
    chapters = [(f"ch{i}.xhtml", f"{'الفصل' if rtl else 'Chapter'} {i}") for i in range(1, 4)]
    dir_attr = ' dir="rtl"' if rtl else ""
    manifest = [
        '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
        *[f'<item id="c{i}" href="{h}" media-type="application/xhtml+xml"/>' for i, (h, _) in enumerate(chapters, 1)],
    ]
    if cover_png:
        manifest.append('<item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>')
    spine_attr = ' page-progression-direction="rtl"' if rtl else ""
    modified = datetime(2026, 1, 1, tzinfo=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    opf = f"""<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid" xml:lang="{lang}"{dir_attr}>
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title id="t1">{title}</dc:title>
    <meta refines="#t1" property="title-type">main</meta>
    <dc:title id="t2">A Generated Fixture</dc:title>
    <meta refines="#t2" property="title-type">subtitle</meta>
    <dc:creator id="a1">{author}</dc:creator>
    <dc:language>{lang}</dc:language>
    <dc:identifier id="uid">urn:uuid:7d1d9a6e-0000-4000-8000-{zlib.crc32(filename.encode()):012d}</dc:identifier>
    <meta property="dcterms:modified">{modified}</meta>
  </metadata>
  <manifest>
    {chr(10).join(manifest)}
  </manifest>
  <spine{spine_attr}>{''.join(f'<itemref idref="c{i}"/>' for i in range(1, len(chapters) + 1))}</spine>
</package>"""
    nav_items = "".join(f'<li><a href="{h}">{t}</a></li>' for h, t in chapters)
    nav = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="{lang}"{dir_attr}>
<head><title>Contents</title></head>
<body><nav epub:type="toc"><ol>{nav_items}</ol></nav></body></html>"""
    files = [("META-INF/container.xml", CONTAINER), ("OEBPS/content.opf", opf), ("OEBPS/nav.xhtml", nav)]
    files += [(f"OEBPS/{h}", _chapter(t, paragraphs, lang, dir_attr)) for h, t in chapters]
    if cover_png:
        files.append(("OEBPS/cover.png", cover_png))
    _write_epub(os.path.join(dest, filename), files)


def corrupt(dest):
    good = io.BytesIO()
    with zipfile.ZipFile(good, "w") as z:
        z.writestr("mimetype", "application/epub+zip")
        z.writestr("META-INF/container.xml", CONTAINER)
        z.writestr("OEBPS/filler.bin", os.urandom(4096))
    data = good.getvalue()
    with open(os.path.join(dest, "corrupt.epub"), "wb") as f:
        f.write(data[: len(data) // 2])  # truncated: central directory missing


# ---------------------------------------------------------------------------
# Images


def page_image(label, size=(1200, 1800), color="#F5EEE1", fmt="JPEG"):
    """Returns encoded image bytes: a flat page with a big label and a frame."""
    img = Image.new("RGB", size, color)
    d = ImageDraw.Draw(img)
    w, h = size
    d.rectangle([40, 40, w - 40, h - 40], outline="#3B2A1E", width=8)
    try:
        font = ImageFont.load_default(size=min(w, h) // 6)
    except TypeError:  # Pillow < 10.1
        font = ImageFont.load_default()
    d.text((w // 2, h // 2), label, fill="#3B2A1E", font=font, anchor="mm")
    out = io.BytesIO()
    img.save(out, fmt)
    return out.getvalue()


COMICINFO = """<?xml version="1.0" encoding="utf-8"?>
<ComicInfo xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
  <Title>{title}</Title>
  <Series>{series}</Series>
  <Number>{number}</Number>
  <Writer>Ada Fixture</Writer>
  <Year>2026</Year>
  <Summary>A generated comic used to test the CBZ pipeline.</Summary>
  <Manga>{manga}</Manga>
  <PageCount>{pages}</PageCount>
  <Pages>
    <Page Image="0" Type="FrontCover" />
  </Pages>
</ComicInfo>"""


def cbz_with_comicinfo(dest):
    path = os.path.join(dest, "Sample Series", "Sample Series 001.cbz")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fmts = ["JPEG", "PNG", "WEBP"]
    with zipfile.ZipFile(path, "w", zipfile.ZIP_STORED) as z:
        n = 8
        for i in range(n):
            fmt = fmts[i % 3]
            ext = {"JPEG": "jpg", "PNG": "png", "WEBP": "webp"}[fmt]
            label = "Cover" if i == 0 else str(i)
            size = (2400, 1800) if i == 4 else (1200, 1800)  # page 4 is a double-page spread
            z.writestr(f"{i:03d}.{ext}", page_image(label, size, PAGE_COLORS[i % len(PAGE_COLORS)], fmt))
        z.writestr("ComicInfo.xml", COMICINFO.format(title="The First One", series="Sample Series", number=1, manga="No", pages=n))


def cbz_nested_natural_sort(dest):
    path = os.path.join(dest, "Sample Series", "Sample Series 002.cbz")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_STORED) as z:
        for i in [1, 2, 10, 11, 3]:  # natural order must be 1,2,3,10,11
            z.writestr(f"Sample Series 002/pages/{i}.jpg", page_image(f"p{i}", color=PAGE_COLORS[i % len(PAGE_COLORS)]))
        z.writestr("__MACOSX/Sample Series 002/pages/._1.jpg", b"\x00junk")
        z.writestr("Sample Series 002/Thumbs.db", b"junk")
        z.writestr("Sample Series 002/readme.txt", "not an image")


def cbz_manga(dest):
    path = os.path.join(dest, "manga-rtl.cbz")
    with zipfile.ZipFile(path, "w", zipfile.ZIP_STORED) as z:
        for i in range(6):
            z.writestr(f"{i + 1:02d}.png", page_image(f"R{i + 1}", color=PAGE_COLORS[i], fmt="PNG"))
        z.writestr("ComicInfo.xml", COMICINFO.format(title="Right to Left", series="Manga Fixture", number=1, manga="YesAndRightToLeft", pages=6))


# ---------------------------------------------------------------------------


def sections_one_file(dest):
    """Chapter 1 is one file holding three sections; the contents link to them by
    #id, as many textbooks do. Each section is long enough to span several
    Readium positions, so each should start at its own position."""
    sections = "\n".join(
        f'<section id="s{i}"><h2>1.{i} Section {i}</h2>\n' + "\n".join(f"<p>{LOREM}</p>" for _ in range(12)) + "</section>"
        for i in range(1, 4)
    )
    ch1 = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en" lang="en">
<head><title>Chapter 1</title></head>
<body><h1>1 Introduction</h1>
{sections}
</body></html>"""
    opf = """<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid" xml:lang="en">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Sections in One File</dc:title>
    <dc:creator>Ada Fixture</dc:creator>
    <dc:language>en</dc:language>
    <dc:identifier id="uid">urn:uuid:7d1d9a6e-0000-4000-8000-000000000105</dc:identifier>
    <meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>"""
    nav = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="en">
<head><title>Contents</title></head>
<body><nav epub:type="toc"><ol>
  <li><a href="ch1.xhtml">1 Introduction</a><ol>
    <li><a href="ch1.xhtml#s1">1.1 Section 1</a></li>
    <li><a href="ch1.xhtml#s2">1.2 Section 2</a></li>
    <li><a href="ch1.xhtml#s3">1.3 Section 3</a></li>
  </ol></li>
  <li><a href="ch2.xhtml">2 Next Chapter</a></li>
</ol></nav></body></html>"""
    files = [
        ("META-INF/container.xml", CONTAINER),
        ("OEBPS/content.opf", opf),
        ("OEBPS/nav.xhtml", nav),
        ("OEBPS/ch1.xhtml", ch1),
        ("OEBPS/ch2.xhtml", _chapter("2 Next Chapter", [LOREM] * 6)),
    ]
    _write_epub(os.path.join(dest, "sections-one-file.epub"), files)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    root = sys.argv[1]
    books = os.path.join(root, "Books", "Fixtures")
    comics = os.path.join(root, "Comics")
    # Generated folders are rebuilt from scratch; downloaded books are left alone.
    for d in (books, comics):
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)

    epub2_ncx_only(books)
    epub3(
        books,
        "rtl-arabic.epub",
        title="كتاب تجريبي",
        author="مؤلف تجريبي",
        lang="ar",
        rtl=True,
        paragraphs=["هذا نص تجريبي لاختبار اتجاه الصفحات من اليمين إلى اليسار وحفظ موضع القراءة بين الأجهزة."] * 20,
    )
    epub3(books, "no-cover.epub", title="A Book Without a Cover", author="Ada Fixture")
    epub3(
        books,
        "with-cover.epub",
        title="A Book With a Cover",
        author="Ada Fixture",
        cover_png=page_image("Cover", (600, 900), "#B4532A", "PNG"),
    )
    corrupt(books)
    sections_one_file(books)

    cbz_with_comicinfo(comics)
    cbz_nested_natural_sort(comics)
    cbz_manga(comics)
    print(f"fixtures written to {books} and {comics}")


if __name__ == "__main__":
    main()
