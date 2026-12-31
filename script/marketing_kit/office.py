#!/usr/bin/env python3
# Draws a marketing kit's Office files from a JSON payload that lib/marketing_kit/office.rb writes:
#   office.py slides  payload.json  out.pptx   the 12-slide template (16:9), for Drive to convert to Google Slides
#   office.py tracker payload.json  out.xlsx   the tracker workbook, for Drive to convert to a Google Sheet
#   office.py sheet   payload.json  out.xlsx   the Sheet template (lib/marketing_kit/sheet_template.rb), for Drive to convert
#   office.py proposal payload.json out.docx   the Proposal template (lib/marketing_kit/proposal_template.rb), for Drive to convert to a Google Doc
#   office.py document payload.json out.docx   any other Word template, by the payload's kind (SECTIONS): process, general,
#                                              rates, terms, agreement, form
# Every word and colour comes from the payload; this script only lays it out.
import json, os, sys, tempfile

def slides(d, out):
    from PIL import Image
    from pptx import Presentation
    from pptx.util import Inches, Pt
    from pptx.dml.color import RGBColor
    from pptx.enum.shapes import MSO_SHAPE
    from pptx.enum.text import PP_ALIGN, MSO_ANCHOR

    C = lambda h: RGBColor.from_string(h.lstrip("#"))
    col = {k: C(v) for k, v in d["colours"].items()}
    BLUE, ORANGE, EMBER, NAVY, WHITE, GREY, LIGHT = (col[k] for k in ("primary", "accent", "accent_on_dark", "dark", "white", "grey", "light"))
    TITLE = col.get("title", BLUE)  # slide titles; the payload falls back to primary when a brand sets none
    # Dark-first (Alex McRitchie 2026-11-28: "docs and slides prioritize dark mode"): every slide on the dark colour,
    # text light, panels a step lighter than the page. INK is the body text colour in either tone.
    DARK = bool(d.get("dark"))
    INK = C("#DCE3EA") if DARK else NAVY
    CELL = C("#0F1E2E") if DARK else WHITE
    BLUE_TEXT = C("#8FB3D9") if DARK else BLUE  # blue words: the primary on light, a lighter blue on the dark page
    if DARK:
        LIGHT, TITLE = C("#16263A"), WHITE
    FONT, img = d["font"], d["images"]
    W, H = Inches(13.333), Inches(7.5)
    tmp = tempfile.mkdtemp(prefix="kit-slides-")

    def fit(path, w_in, h_in, darken=None):
        """Centre-crop a photo to the slot's shape; optionally lay the dark colour over it."""
        im = Image.open(path).convert("RGB")
        want = w_in / h_in
        iw, ih = im.size
        if iw / ih > want:
            nw = max(1, int(ih * want)); im = im.crop(((iw - nw) // 2, 0, (iw - nw) // 2 + nw, ih))
        else:
            nh = max(1, int(iw / want)); im = im.crop((0, (ih - nh) // 2, iw, (ih - nh) // 2 + nh))
        if darken:
            im = Image.blend(im, Image.new("RGB", im.size, tuple(int(d["colours"]["dark"][i:i + 2], 16) for i in (1, 3, 5))), darken)
        p = os.path.join(tmp, f"{len(os.listdir(tmp))}.jpg"); im.save(p, quality=85)
        return p

    prs = Presentation(); prs.slide_width, prs.slide_height = W, H
    BLANK = prs.slide_layouts[6]

    def rect(s, x, y, w, h, fill, shape=MSO_SHAPE.RECTANGLE):
        r = s.shapes.add_shape(shape, x, y, w, h)
        r.fill.solid(); r.fill.fore_color.rgb = fill; r.line.fill.background(); r.shadow.inherit = False
        return r

    def text(s, x, y, w, h, runs, size=18, color=None, bold=False, align=PP_ALIGN.LEFT, anchor=MSO_ANCHOR.TOP, spacing=None):
        tb = s.shapes.add_textbox(x, y, w, h)
        tf = tb.text_frame; tf.word_wrap = True; tf.vertical_anchor = anchor
        tf.margin_left = tf.margin_right = tf.margin_top = tf.margin_bottom = 0
        for i, para in enumerate(runs if isinstance(runs, list) else [runs]):
            t, o = (para, {}) if isinstance(para, str) else para
            p = tf.paragraphs[0] if i == 0 else tf.add_paragraph()
            p.alignment = align
            if o.get("space"): p.space_before = Pt(o["space"])
            r = p.add_run(); r.text = t
            f = r.font; f.name = FONT; f.size = Pt(o.get("size", size)); f.bold = o.get("bold", bold); f.color.rgb = o.get("color", color or INK)
            if spacing: r._r.get_or_add_rPr().set("spc", str(int(spacing * 100)))
        return tb

    def chrome(s, kicker, n):
        rect(s, 0, 0, W, Inches(.12), BLUE)
        rect(s, Inches(.7), Inches(.12), Inches(1.1), Inches(.07), ORANGE)
        text(s, Inches(.7), Inches(.5), Inches(8), Inches(.3), kicker.upper(), size=11, bold=True, color=ORANGE, spacing=2)
        s.shapes.add_picture(img["logo_horizontal_light"], Inches(.7), Inches(6.95), height=Inches(.22))
        text(s, Inches(11.6), Inches(6.93), Inches(1.03), Inches(.3), f"{n:02d}", size=10, color=GREY, align=PP_ALIGN.RIGHT)

    def title(s, t): text(s, Inches(.7), Inches(.85), Inches(11.9), Inches(1), t, size=36, bold=True, color=TITLE)

    def bullets(s, x, y, w, h, items, size=18):
        return text(s, x, y, w, h, [(f"▪  {t}", {"space": 10 if i else 0}) for i, t in enumerate(items)], size=size)

    def new():
        s = prs.slides.add_slide(BLANK)
        if DARK:
            s.background.fill.solid(); s.background.fill.fore_color.rgb = NAVY
        return s, len(prs.slides._sldIdLst)

    # 1 Title
    s, n = new()
    s.shapes.add_picture(fit(img["cover"], 13.333, 7.5, darken=.62), 0, 0, W, H)
    rect(s, 0, 0, W, Inches(.12), BLUE)
    s.shapes.add_picture(img["logo_full_dark"], Inches(.9), Inches(1.4), height=Inches(2.6))
    rect(s, Inches(.9), Inches(4.45), Inches(1.1), Inches(.07), ORANGE)
    text(s, Inches(.9), Inches(4.7), Inches(9), Inches(1), "[Presentation Title]", size=44, bold=True, color=WHITE)
    text(s, Inches(.9), Inches(5.6), Inches(9), Inches(.5), "[Subtitle or audience]", size=20, color=EMBER, bold=True)
    text(s, Inches(.9), Inches(6.5), Inches(9), Inches(.4), "[Presenter name]  ·  [Month DD, YYYY]", size=13, color=WHITE)

    # 2 Agenda
    s, n = new(); chrome(s, "Agenda", n); title(s, "What we'll cover")
    for i, t in enumerate(d["agenda"][:5]):
        y = Inches(2.15 + i * 1.08)
        rect(s, Inches(.7), y, Inches(.8), Inches(.8), BLUE if i % 2 == 0 else ORANGE)
        text(s, Inches(.7), y, Inches(.8), Inches(.8), f"{i + 1:02d}", size=22, bold=True, color=WHITE, align=PP_ALIGN.CENTER, anchor=MSO_ANCHOR.MIDDLE)
        text(s, Inches(1.8), y, Inches(9), Inches(.8), t, size=24, bold=True, color=INK, anchor=MSO_ANCHOR.MIDDLE)

    # 3 Section divider
    s, n = new(); rect(s, 0, 0, W, H, NAVY)
    rect(s, 0, 0, W, Inches(.12), ORANGE)
    s.shapes.add_picture(img["logo_icon_light"], Inches(8.6), Inches(1.3), height=Inches(4.9))
    text(s, Inches(.9), Inches(2.3), Inches(4), Inches(1.4), "01", size=96, bold=True, color=EMBER)
    text(s, Inches(.9), Inches(3.9), Inches(7.5), Inches(1.2), "[Section Title]", size=44, bold=True, color=WHITE)
    text(s, Inches(.9), Inches(5.0), Inches(7.5), Inches(.8), "[One line on what this section covers]", size=18, color=WHITE)

    # 4 Title and bullets
    s, n = new(); chrome(s, "[Section label]", n); title(s, "[Slide title]")
    bullets(s, Inches(.7), Inches(2.1), Inches(11.5), Inches(4.4), ["[Main point. Keep each bullet to one line where you can]",
            "[Second point: name the detail or the result]", "[Third point]", "[Fourth point]"], size=22)

    # 5 Text and photo
    s, n = new(); chrome(s, "[Section label]", n)
    text(s, Inches(.7), Inches(.85), Inches(6), Inches(1), "[Slide title]", size=36, bold=True, color=TITLE)
    text(s, Inches(.7), Inches(2.1), Inches(5.6), Inches(1.4), "[A short paragraph that tells the story of the photo: the job, the scope and what made it work.]", size=18)
    bullets(s, Inches(.7), Inches(3.7), Inches(5.6), Inches(2.8), ["[Detail one]", "[Detail two]", "[Detail three]"], size=18)
    s.shapes.add_picture(fit(img["half"], 5.63, 5.85), Inches(7.0), Inches(.85), Inches(5.63), Inches(5.85))

    # 6 Full photo with caption
    s, n = new()
    s.shapes.add_picture(fit(img["full"], 13.333, 7.5), 0, 0, W, H)
    rect(s, 0, Inches(5.7), W, Inches(1.8), NAVY)
    rect(s, Inches(.7), Inches(5.7), Inches(1.1), Inches(.07), ORANGE)
    text(s, Inches(.7), Inches(5.95), Inches(11), Inches(.7), "[Big statement or project name]", size=30, bold=True, color=WHITE)
    text(s, Inches(.7), Inches(6.65), Inches(11), Inches(.5), "[Caption: location · scope · year]", size=15, color=EMBER)

    # 7 Three key points
    s, n = new(); chrome(s, "[Section label]", n); title(s, d["points_title"])
    for i, (big, head, body) in enumerate(d["points"][:3]):
        x = Inches(.7 + i * 4.05)
        rect(s, x, Inches(2.1), Inches(3.75), Inches(4.3), LIGHT)
        rect(s, x, Inches(2.1), Inches(3.75), Inches(.09), ORANGE if i == 1 else BLUE)
        text(s, x + Inches(.35), Inches(2.6), Inches(3.1), Inches(1), big, size=34, bold=True, color=BLUE_TEXT)
        text(s, x + Inches(.35), Inches(3.75), Inches(3.1), Inches(.6), head, size=19, bold=True, color=ORANGE)
        text(s, x + Inches(.35), Inches(4.4), Inches(3.1), Inches(1.8), body, size=15)

    # 8 Project spotlight
    s, n = new(); chrome(s, "Project spotlight", n)
    s.shapes.add_picture(fit(img["spot"], 4.7, 5.75), Inches(.7), Inches(.95), Inches(4.7), Inches(5.75))
    text(s, Inches(5.9), Inches(.95), Inches(6.7), Inches(1), "[Project name]", size=34, bold=True, color=TITLE)
    for i, (k, v) in enumerate(d["spotlight"][:5]):
        y = Inches(2.2 + i * .85)
        text(s, Inches(5.9), y, Inches(1.8), Inches(.6), k.upper(), size=12, bold=True, color=ORANGE, spacing=1.5)
        text(s, Inches(7.8), y, Inches(4.8), Inches(.7), v, size=17)
        if i: rect(s, Inches(5.9), y - Inches(.15), Inches(6.73), Inches(.01), col["rule"])

    # 9 Quote
    s, n = new()
    s.shapes.add_picture(fit(img["quote"], 13.333, 7.5, darken=.7), 0, 0, W, H)
    rect(s, 0, 0, W, Inches(.12), ORANGE)
    text(s, Inches(1.2), Inches(1.0), Inches(2), Inches(1.6), "“", size=150, bold=True, color=EMBER)
    text(s, Inches(1.2), Inches(2.6), Inches(10.5), Inches(2.4), "[A short quote from a customer or partner about the work, the team or the schedule.]", size=32, bold=True, color=WHITE)
    text(s, Inches(1.2), Inches(5.4), Inches(10), Inches(.5), "[Name], [Title], [Company]", size=16, color=EMBER, bold=True)

    # 10 Timeline
    s, n = new(); chrome(s, "Schedule", n); title(s, "[Project timeline]")
    rect(s, Inches(.9), Inches(3.35), Inches(11.5), Inches(.06), col["rule"])
    steps = d["timeline"][:4]
    for i, (ph, wk, body) in enumerate(steps):
        x = Inches(.9 + i * 3.05)
        rect(s, x, Inches(3.13), Inches(.5), Inches(.5), ORANGE if i == len(steps) - 1 else BLUE, MSO_SHAPE.OVAL)
        text(s, x, Inches(2.25), Inches(2.8), Inches(.5), wk, size=14, bold=True, color=ORANGE)
        text(s, x, Inches(3.95), Inches(2.8), Inches(.6), ph if ph.startswith("[") else f"[{ph}]", size=21, bold=True, color=BLUE_TEXT)
        text(s, x, Inches(4.6), Inches(2.7), Inches(1.5), body, size=15)

    # 11 Table
    s, n = new(); chrome(s, "[Section label]", n); title(s, "[Scope and pricing]")
    rows = [("Item", "Description", "Amount")] + [(a, b, "[$0]") for a, b in d["pricing"][:6]] + [("Total", "", "[$0]")]
    tbl = s.shapes.add_table(len(rows), 3, Inches(.7), Inches(2.1), Inches(11.93), Inches(.7 * len(rows))).table
    for j, w in enumerate((3.2, 6.43, 2.3)): tbl.columns[j].width = Inches(w)
    for i, row in enumerate(rows):
        for j, v in enumerate(row):
            cell = tbl.cell(i, j); cell.fill.solid()
            cell.fill.fore_color.rgb = BLUE if i == 0 else (LIGHT if i == len(rows) - 1 else CELL)
            cell.margin_left = cell.margin_right = Inches(.18); cell.vertical_anchor = MSO_ANCHOR.MIDDLE
            p = cell.text_frame.paragraphs[0]; p.alignment = PP_ALIGN.RIGHT if j == 2 else PP_ALIGN.LEFT
            r = p.add_run(); r.text = v
            r.font.name = FONT; r.font.size = Pt(16 if i else 14)
            r.font.bold = i == 0 or i == len(rows) - 1 or j == 0
            r.font.color.rgb = WHITE if i == 0 else ((WHITE if DARK else BLUE) if j == 0 or i == len(rows) - 1 else INK)

    # 12 Closing
    s, n = new(); rect(s, 0, 0, W, H, NAVY)
    rect(s, 0, 0, W, Inches(.12), BLUE)
    s.shapes.add_picture(img["logo_full_dark"], Inches(.9), Inches(1.5), height=Inches(2.9))
    text(s, Inches(6.6), Inches(1.7), Inches(6), Inches(1), "Thank you", size=48, bold=True, color=WHITE)
    rect(s, Inches(6.6), Inches(2.75), Inches(1.1), Inches(.07), ORANGE)
    text(s, Inches(6.6), Inches(3.05), Inches(6), Inches(3), [("[Presenter name] · [Title]", {"bold": True, "color": EMBER, "size": 18})] +
         [(c, {"space": 14 if i == 0 else 6}) for i, c in enumerate(d["contact"])], size=17, color=WHITE)

    prs.save(out)
    print(f"wrote {out} ({len(prs.slides._sldIdLst)} slides)")

def tracker(d, out):
    from openpyxl import Workbook
    from openpyxl.styles import Font, PatternFill
    from openpyxl.utils import get_column_letter
    wb = Workbook(); wb.remove(wb.active)
    head_font = Font(name=d["font"], bold=True, color="FFFFFF"); fill = PatternFill("solid", fgColor=d["header_fill"])
    for sh in d["sheets"]:
        ws = wb.create_sheet(sh["title"])
        ws.append(sh["head"])
        for c in ws[1]: c.font = head_font; c.fill = fill
        for r in sh["rows"]: ws.append(r)
        for row in ws.iter_rows(min_row=2):
            for c in row: c.font = Font(name=d["font"], size=10)
        for i, w in enumerate(sh["widths"]): ws.column_dimensions[get_column_letter(i + 1)].width = w
        ws.freeze_panes = "A2"
    wb.save(out)
    print(f"wrote {out} ({len(d['sheets'])} sheets)")

def sheet(d, out):
    """The Sheet template. Never merges a cell; freezes under the lower head and right of the item column.

    Row 1 and column A are margins. A2 is a square holding the brand icon; the title
    sits alone in B2 and Last Updated in B3. Variables are label (row 4) over value
    (row 5): the headline in column B, the rest from D past a narrow gutter in C. The
    table's head is rows 7-8 from column B, the data starts in row 9, and the freeze
    sits at C9: margins, the item column, the headline and the head stay in view.
    """
    import datetime, re
    from openpyxl import Workbook
    from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
    from openpyxl.drawing.image import Image as XImage
    from openpyxl.drawing.spreadsheet_drawing import OneCellAnchor, AnchorMarker
    from openpyxl.drawing.xdr import XDRPositiveSize2D
    from openpyxl.utils import get_column_letter as L
    from openpyxl.utils.units import pixels_to_EMU
    from openpyxl.worksheet.datavalidation import DataValidation
    from openpyxl.formatting.rule import FormulaRule

    def draw_tab(ws, d):
        """One table tab: margins, icon, title, Last Updated, variables, the three-section head, the rows."""
        col = {k: v.lstrip("#") for k, v in d["colours"].items()}
        font = lambda **k: Font(name=d["font"], **k)
        fill = lambda h: PatternFill("solid", fgColor=h.lstrip("#"))
        FORMATS = {"date": "mmm d, yyyy", "money": '"$"#,##0.00', "percent": "0.0%"}
        RIGHT = {"money", "percent", "formula", "date"}

        MARGIN, TITLE, UPDATED, VAR_LABEL, VAR_VALUE, GAP, HEAD_TOP, HEAD_LOW = range(1, 9)
        FIRST = HEAD_LOW + 1
        LAST = FIRST + 990  # the open range totals and dropdowns cover, so added rows count
        X = 2  # the table's first column (B); A is the margin
        cols, n = d["columns"], len(d["columns"])
        # A narrow gutter (C) parts the frozen item column from the rest, so the
        # columns that scroll never butt against it. Table column i sits at C(i).
        GUTTER = X + 1
        C = lambda i: X + i + (1 if i > 0 else 0)

        # A2 is square: column A is as wide as row 2 is tall. Row heights are points
        # (4/3 px); a column width in characters draws at about 7 px each plus 5.
        square = 34
        ws.title = d["sheet_title"]
        ws.sheet_view.showGridLines = False
        ws.column_dimensions["A"].width = round((square - 5) / 7, 2)
        for i, c in enumerate(cols): ws.column_dimensions[L(C(i))].width = c["width"]
        ws.column_dimensions[L(GUTTER)].width = 2.57
        # A variable marked emphasis (the sheet's headline number) draws larger, so row 3 grows to hold it.
        emphasis = any(v.get("emphasis") for v in d["variables"])
        heights = {MARGIN: 15, TITLE: square * 3 / 4, UPDATED: 12, VAR_LABEL: 12, VAR_VALUE: 26 if emphasis else 20, GAP: 12,
                   HEAD_TOP: 24, HEAD_LOW: 22}
        for r, h in heights.items(): ws.row_dimensions[r].height = h

        # The icon fits inside A2, a few pixels in from each edge, at its own
        # proportions (a tall or wide mark is never squashed), centred both ways.
        from PIL import Image
        box = square - 8
        iw, ih = Image.open(d["icon"]).size
        scale = box / max(iw, ih)
        w, h = round(iw * scale), round(ih * scale)
        icon = XImage(d["icon"]); icon.width, icon.height = w, h
        icon.anchor = OneCellAnchor(_from=AnchorMarker(col=0, colOff=pixels_to_EMU((square - w) // 2), row=TITLE - 1,
                                                       rowOff=pixels_to_EMU((square - h) // 2)),
                                    ext=XDRPositiveSize2D(pixels_to_EMU(w), pixels_to_EMU(h)))
        ws.add_image(icon)

        # Row 2 is the title alone, so a long one runs on across the row. Under it in B3,
        # the date an agent last rebuilt the sheet.
        t = ws.cell(TITLE, X, d["title"]); t.font = font(size=16, bold=True, color=col["title"])
        t.alignment = Alignment(vertical=d.get("title_align", "center"))  # centre: level with the icon's middle
        u = ws.cell(UPDATED, X, f"Last Updated: {d['updated']}"); u.font = font(size=6, color=col["grey"])  # small, so it never crowds the headline
        u.alignment = Alignment(vertical="top")

        def fmt(item):  # an item's own format wins over its kind's
            return item.get("format") or FORMATS.get(item["kind"])

        # Variables: label (row 4) over value (row 5). The headline (emphasis) sits in
        # column B, under the title, where the freeze keeps it in view; the rest run
        # on from D, past the gutter.
        var_cell = {}
        rest = 0
        for v in d["variables"]:
            if v.get("emphasis"):
                at = X
            else:
                at = C(1 + rest); rest += 1
            lab = ws.cell(VAR_LABEL, at, v["label"].upper())
            lab.font = font(size=8, bold=True, color=col["headline"] if v.get("emphasis") else col["grey"])
            lab.alignment = Alignment(vertical="bottom")
            value = v["value"]
            if isinstance(value, str):
                value = value.replace("{first}", str(FIRST)).replace("{last}", str(LAST))
                value = re.sub(r"\{col:(\w+)\}", lambda m: L(C(next(j for j, c in enumerate(cols) if c["key"] == m.group(1)))), value)
            cell = ws.cell(VAR_VALUE, at, value)
            big = v.get("emphasis")
            cell.font = font(size=16 if big else 11, bold=True, color=col["headline"] if big else col["ink"]); cell.fill = fill(col["light"])
            cell.alignment = Alignment(horizontal="left", vertical="center")
            if fmt(v): cell.number_format = fmt(v)
            var_cell[v["label"]] = f"${L(at)}${VAR_VALUE}"

        # The table head: three sections, darker on top, white text on both rows.
        # A section's label sits in its first cell; the rest share the fill, unmerged.
        edge = Side(style="medium", color=col["white"])
        for i, c in enumerate(cols):
            sec = d["sections"][c["section"]]
            first = i == 0 or cols[i - 1]["section"] != c["section"]
            top = ws.cell(HEAD_TOP, C(i), sec["label"] if first else None)
            top.fill = fill(sec["top"]); top.font = font(size=10, bold=True, color=col["white"])
            top.alignment = Alignment(vertical="center", indent=1)
            low = ws.cell(HEAD_LOW, C(i), c["head"])
            low.fill = fill(sec["low"]); low.font = font(size=9, bold=True, color=col["white"])
            low.alignment = Alignment(vertical="center", horizontal="right" if c["kind"] in RIGHT else "left", indent=1)
            if first and i:
                top.border = Border(left=edge); low.border = Border(left=edge)
        item_sec = d["sections"][cols[0]["section"]]  # the gutter wears the item column's section
        ws.cell(HEAD_TOP, GUTTER).fill = fill(item_sec["top"]); ws.cell(HEAD_LOW, GUTTER).fill = fill(item_sec["low"])

        # Example rows. In a formula, {r} is the row, {col:key} a table column's letter
        # and {var:Label} that variable's cell, made absolute.
        rule = Side(style="thin", color=col["rule"])
        letter = {c["key"]: L(C(i)) for i, c in enumerate(cols)}
        for r, row in enumerate(d["rows"], start=FIRST):
            ws.row_dimensions[r].height = 20
            ws.cell(r, GUTTER).border = Border(bottom=rule)
            for i, v in enumerate(row):
                c = cols[i]
                # A date column may hold a marker instead (a roster's 💳 for "in use now"): only ISO dates convert.
                if c["kind"] == "date" and isinstance(v, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", v): v = datetime.date.fromisoformat(v)
                if c["kind"] == "formula":
                    v = re.sub(r"\{var:([^}]+)\}", lambda m: var_cell[m.group(1)], c["formula"])
                    v = re.sub(r"\{col:(\w+)\}", lambda m: letter[m.group(1)], v).replace("{r}", str(r))
                cell = ws.cell(r, C(i), v if v != "" else None)
                cell.font = font(size=10, color=col["ink"], bold=c["kind"] == "item")
                cell.border = Border(bottom=rule)
                cell.alignment = Alignment(vertical="center", horizontal="center" if c["kind"] == "stamp"
                                       else "right" if c["kind"] in RIGHT else "left", indent=0 if c["kind"] == "stamp" else 1)
                if c["kind"] == "formula": cell.number_format = c.get("format") or FORMATS["money"]
                elif fmt(c): cell.number_format = fmt(c)

        # A dropdown on every column that has choices; a status column without its own uses the sheet's statuses.
        for i, c in enumerate(cols):
            choices = c.get("choices") or (d["statuses"] if c["kind"] == "status" else [d["archived"]] if c["kind"] == "archive" else None)
            if not choices: continue
            dv = DataValidation(type="list", formula1='"' + ",".join(choices) + '"', allow_blank=True)
            ws.add_data_validation(dv); dv.add(f"{L(C(i))}{FIRST}:{L(C(i))}{LAST}")
        # Conditional formats. Google ranks a row-wide rule above a cell rule on an overlapping range,
        # so a column with its own rules (age_bands) is cut out of the row ranges, never overlapped.
        solid = lambda h: PatternFill("solid", fgColor=h, bgColor=h)
        whole = f"{L(X)}{FIRST}:{L(C(n - 1))}{LAST}"
        aged = [i for i, c in enumerate(cols) if c.get("age_bands")]
        if aged:
            a = C(aged[0])
            row_ranges = " ".join(r for r in (f"{L(X)}{FIRST}:{L(a - 1)}{LAST}" if a > X else "",
                                               f"{L(a + 1)}{FIRST}:{L(C(n - 1))}{LAST}" if a < C(n - 1) else "") if r)
        else:
            row_ranges = whole
        # An archived row greys out across the table; the totals skip it (SUMIFS on the archive column).
        archive = [i for i, c in enumerate(cols) if c["kind"] == "archive"]
        grey = dict(font=Font(color=col["grey"], italic=True), fill=solid(col["light"]), stopIfTrue=True)
        if archive:
            mark = f'${L(C(archive[0]))}{FIRST}="{d["archived"]}"'
            for rng in ([row_ranges, f"{L(C(aged[0]))}{FIRST}:{L(C(aged[0]))}{LAST}"] if aged else [whole]):
                ws.conditional_formatting.add(rng, FormulaRule(formula=[mark], **grey))
        # age_bands: a date column's age colours the row and, louder, the cell itself.
        # {"months": [fresh, neutral, warn], "fresh": ["💳"]}: within months[0] (or a fresh marker) is
        # good, within months[1] neutral, within months[2] warn, older bad.
        if aged:
            bands = cols[aged[0]]["age_bands"]
            m0, m1, m2 = bands["months"]
            v = f"${L(C(aged[0]))}{FIRST}"
            fresh = "".join(f'{v}="{x}",' for x in bands.get("fresh", []))
            dated = lambda op, m: f"AND(ISNUMBER({v}),{v}{op}EDATE(TODAY(),-{m}))"
            good = f"OR({fresh}{dated('>=', m0)})"
            for formula, colour in ((good, "D9EAD3"), (dated(">=", m1), "FFFFFF"), (dated(">=", m2), "FFF2CC"), (dated("<", m2), "F4CCCC")):
                ws.conditional_formatting.add(row_ranges, FormulaRule(formula=[formula], fill=solid(colour), stopIfTrue=True))
            cell = f"{L(C(aged[0]))}{FIRST}:{L(C(aged[0]))}{LAST}"
            for formula, f, fnt in ((dated("<", m2), solid("CC0000"), Font(color="FFFFFF", bold=True)),
                                    (dated("<", m1), solid("F1C232"), Font(bold=True)),
                                    (good, solid("D9EAD3"), None)):
                ws.conditional_formatting.add(cell, FormulaRule(formula=[formula], fill=f, font=fnt, stopIfTrue=True))
        ws.auto_filter.ref = f"{L(X)}{HEAD_LOW}:{L(C(n - 1))}{FIRST + len(d['rows']) - 1}"
        ws.freeze_panes = f"{L(X + 1)}{FIRST}"
        ws.page_setup.orientation = "landscape"
        ws.sheet_properties.pageSetUpPr.fitToPage = True
        ws.page_setup.fitToWidth, ws.page_setup.fitToHeight = 1, 0

        return ws, n

    col = {k: v.lstrip("#") for k, v in d["colours"].items()}
    font = lambda **k: Font(name=d["font"], **k)

    # A payload may carry tabs: several table tabs drawn the same way (an Overview
    # and a Cards roster, say), each with its own title, variables, head and rows
    # over the shared brand. Without tabs it is the one table tab.
    wb = Workbook()
    drawn = []
    for i, tab in enumerate(d.get("tabs") or [{}]):
        drawn.append(draw_tab(wb.active if i == 0 else wb.create_sheet(), {**d, **tab}))
    ws, n = drawn[0]

    notes = wb.create_sheet(d["notes_title"])
    notes.sheet_view.showGridLines = False
    notes.column_dimensions["A"].width = 110
    for r, line in enumerate(d["notes"], start=1):
        c = notes.cell(r, 1, line)
        c.font = font(size=14 if r == 1 else 10, bold=r == 1, color=col["ink"])
        c.alignment = Alignment(wrap_text=True, vertical="top")
    wb.save(out)
    print(f"wrote {out} ({len(drawn)} table tab(s), freeze {ws.freeze_panes}, {n} columns)")

def proposal(d, out):
    """The Proposal template (lib/marketing_kit/proposal_template.rb), as a Word file Drive converts to a Google Doc.

    Letter pages with one section each: cover, about us, details, investment, clients, why choose us, terms, and the
    Client's signature page. The cover, about us and why choose us open on a photo shaded in the dark colour and floated behind
    the text, with the section's label, title and one line over it (`focus` places each crop); a plain payload (`plain`,
    the spec's light_tone: print) sets them on white with no photo. The dark tone (payload `page`) colours every page. Quiet by design: white space, hairline rules, the primary colour for titles and the accent only for
    small marks (section labels, a short rule, fields). Every page after the cover carries the horizontal logo and the
    proposal number in its header, and the motto and page number in its footer. Nothing is positioned absolutely, so
    the Doc stays editable.
    """
    import re
    from PIL import Image
    from docx import Document
    from docx.enum.section import WD_SECTION
    from docx.enum.table import WD_CELL_VERTICAL_ALIGNMENT
    from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_BREAK
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn
    from docx.shared import Inches, Pt, RGBColor

    col, img, FONT, H = d["colours"], d["images"], d["font"], d["headings"]
    if d.get("blue_text"): col = {**col, "ink": col["primary"]}  # light_tone: band: body text in the primary colour
    HAIR = d.get("hair", "#D9DEE5")
    rgb = lambda h: RGBColor.from_string(h.lstrip("#"))
    tmp = tempfile.mkdtemp(prefix="kit-proposal-")
    PAGE_W, MARGIN = 8.5, 1.0
    BODY_W = PAGE_W - 2 * MARGIN

    def crop(path, w_in, h_in, focus=0.5):
        """Crops to the slot's shape. focus is where the kept band sits, 0 the top (or left) and 1 the bottom."""
        im = Image.open(path).convert("RGB"); want = w_in / h_in; iw, ih = im.size
        if iw / ih > want:
            nw = max(1, int(ih * want)); x = int((iw - nw) * focus); im = im.crop((x, 0, x + nw, ih))
        else:
            nh = max(1, int(iw / want)); y = int((ih - nh) * focus); im = im.crop((0, y, iw, y + nh))
        p = os.path.join(tmp, f"{len(os.listdir(tmp))}.jpg"); im.save(p, quality=88)
        return p

    def mark(w_px=180, h_px=10, colour=None):
        """A short solid rule, drawn as an image so Docs keeps its length."""
        im = Image.new("RGB", (w_px, h_px), tuple(int((colour or col["accent"])[i:i + 2], 16) for i in (1, 3, 5)))
        p = os.path.join(tmp, f"mark{w_px}.png"); im.save(p); return p

    def spacing(pt):
        e = OxmlElement("w:spacing"); e.set(qn("w:val"), str(int(pt * 20))); return e

    def run(p, t, size=10, bold=False, colour=None, track=None, italic=False):
        r = p.add_run(t); r.font.name = FONT; r.font.size = Pt(size); r.bold = bold; r.italic = italic
        r.font.color.rgb = rgb(colour or col["ink"])
        if track: r.font._element.get_or_add_rPr().append(spacing(track))
        return r

    def fields(p, t, size=10, colour=None, whole=False, bold=False):
        """Text whose [bracketed] parts are fields, in the accent colour; under blue_text (light_tone: band) a field
        keeps the colour of the words around it, so the page reads blue. whole=True: no brackets means one field."""
        parts = re.split(r"(\[[^\]]*\])", t) if "[" in t or not whole else [f"[{t}]"]
        field = (colour or col["primary"]) if d.get("blue_text") else col["accent"]
        for part in parts:
            if part: run(p, part, size, bold=bold, colour=field if part.startswith("[") else colour)
        return p

    def para(container, t="", size=10, colour=None, bold=False, align=None, before=0, after=6, track=None, line=1.25):
        p = container.add_paragraph(); f = p.paragraph_format
        f.space_before, f.space_after, f.line_spacing = Pt(before), Pt(after), line
        if align: p.alignment = {"center": WD_ALIGN_PARAGRAPH.CENTER, "right": WD_ALIGN_PARAGRAPH.RIGHT}[align]
        if t: run(p, t, size, bold, colour, track)
        return p

    def styled(p, name):
        """Tags p with a named style (Title, Heading 1, ...) so Docs' style menu and outline see it; the drawn
        formatting stays on its runs."""
        p.style = doc.styles[name]
        return p

    def border(el_pr, edges, colour=HAIR, size=4, tag="w:pBdr"):
        b = OxmlElement(tag)
        for edge in edges:
            e = OxmlElement(f"w:{edge}"); e.set(qn("w:val"), "single"); e.set(qn("w:sz"), str(size))
            e.set(qn("w:space"), "4"); e.set(qn("w:color"), colour.lstrip("#")); b.append(e)
        el_pr.append(b)

    def table(rows, cols, inches, rules=True):
        t = doc.add_table(rows=rows, cols=cols); t.autofit = False
        pr = t._tbl.tblPr
        b = OxmlElement("w:tblBorders")
        for edge in ("top", "left", "bottom", "right", "insideH", "insideV"):
            e = OxmlElement(f"w:{edge}")
            on = rules and edge in ("insideH", "bottom", "top")
            e.set(qn("w:val"), "single" if on else "nil")
            if on: e.set(qn("w:sz"), "4"); e.set(qn("w:color"), HAIR.lstrip("#"))
            b.append(e)
        pr.append(b)
        tw = OxmlElement("w:tblW"); tw.set(qn("w:w"), str(int(sum(inches) * 1440))); tw.set(qn("w:type"), "dxa"); pr.append(tw)
        lay = OxmlElement("w:tblLayout"); lay.set(qn("w:type"), "fixed"); pr.append(lay)
        for gc, w in zip(t._tbl.tblGrid.findall(qn("w:gridCol")), inches): gc.set(qn("w:w"), str(int(w * 1440)))
        for row in t.rows:
            for c, w in zip(row.cells, inches): c.width = Inches(w)
        return t

    def cell_pad(cell, tb=0.08, lr=0.0):
        tc = cell._tc.get_or_add_tcPr(); m = OxmlElement("w:tcMar")
        for edge, v in (("top", tb), ("bottom", tb), ("left", lr), ("right", lr)):
            e = OxmlElement(f"w:{edge}"); e.set(qn("w:w"), str(int(v * 1440))); e.set(qn("w:type"), "dxa"); m.append(e)
        tc.append(m)

    def cell_rule(cell, edge, colour, size):
        tc = cell._tc.get_or_add_tcPr(); b = OxmlElement("w:tcBorders"); e = OxmlElement(f"w:{edge}")
        e.set(qn("w:val"), "single"); e.set(qn("w:sz"), str(size)); e.set(qn("w:color"), colour.lstrip("#")); b.append(e); tc.append(b)

    def first(cell):
        p = cell.paragraphs[0]; p.paragraph_format.space_after = Pt(0); return p

    def page_field(p):
        r = p.add_run(); r.font.name = FONT; r.font.size = Pt(8); r.font.color.rgb = rgb(col["grey"])
        for kind, text in (("begin", None), (None, "PAGE"), ("end", None)):
            if kind:
                e = OxmlElement("w:fldChar"); e.set(qn("w:fldCharType"), kind); r._r.append(e)
            else:
                e = OxmlElement("w:instrText"); e.set(qn("xml:space"), "preserve"); e.text = text; r._r.append(e)

    def opener(n, key):
        """A section opens with a small numbered label in the accent, a large title in the primary and a short rule."""
        label, title = H[key][:2]
        para(doc, f"{n:02d}   {label.upper()}" if n else label.upper(), size=8.5, bold=True, colour=col["accent"], track=2.5, after=4)
        para(doc, title, size=26, colour=col["primary"], after=6, line=1.05).style = doc.styles["Heading 1"]
        p = para(doc, after=18); p.add_run().add_picture(mark(), width=Inches(0.6))

    def sign_lines(signers, labels):
        """A signature block per signer, side by side: the signer's name over ruled lines. One signer takes the full width."""
        if len(signers) == 1:
            cells = [table(1, 1, [BODY_W * 0.62], rules=False).rows[0].cells[0]]
        else:
            gap = 0.5; w = (BODY_W - gap * (len(signers) - 1)) / len(signers)
            widths = [w if i % 2 == 0 else gap for i in range(len(signers) * 2 - 1)]
            cells = table(1, len(widths), widths, rules=False).rows[0].cells[::2]
        for cell, who in zip(cells, signers):
            run(first(cell), who.upper(), size=8, bold=True, colour=col["primary"], track=2)
            for label in labels:
                # The signature line stands taller, so a Google Docs eSignature field sits on it.
                p = para(cell, before=40 if label == "Signature" else 26, after=2); border(p._p.get_or_add_pPr(), ["bottom"], colour="#9AA5B1")
                para(cell, label, size=7.5, colour=col["grey"], after=0, track=1)

    def page_break(on=None):
        """A page break in its own paragraph, or at the end of `on` when a full page leaves no room for one more line."""
        p = on or doc.add_paragraph(); p.paragraph_format.space_after = Pt(0); p.add_run().add_break(WD_BREAK.PAGE)

    doc = Document()
    if d.get("page"):
        bg = OxmlElement("w:background"); bg.set(qn("w:color"), d["page"].lstrip("#")); doc.element.insert(0, bg)
        doc.settings.element.append(OxmlElement("w:displayBackgroundShape"))
    normal = doc.styles["Normal"]
    normal.font.name, normal.font.size, normal.font.color.rgb = FONT, Pt(10), rgb(col["ink"])
    for name in ("List Bullet", "List Number"): doc.styles[name].font.color.rgb = rgb(col["ink"])
    normal.element.rPr.rFonts.set(qn("w:eastAsia"), FONT)

    def brand_style(name, size, colour, bold=False, caps=False, track=None, before=0, after=6, line=1.1):
        """Sets a named style (Docs' Title, Subtitle and Heading menu) to the brand: the font, size and colour the
        template draws with, no theme font or colour, no italic. Text a person types in that style then matches."""
        st = doc.styles[name]; f = st.font
        f.name, f.size, f.bold, f.italic, f.all_caps = FONT, Pt(size), bold, False, caps
        f.color.rgb = rgb(colour)
        rpr = st.element.get_or_add_rPr()
        fonts = rpr.find(qn("w:rFonts"))
        for a in ("asciiTheme", "hAnsiTheme", "eastAsiaTheme", "cstheme"):
            if fonts is not None and fonts.get(qn(f"w:{a}")) is not None: del fonts.attrib[qn(f"w:{a}")]
        if fonts is not None: fonts.set(qn("w:eastAsia"), FONT); fonts.set(qn("w:cs"), FONT)
        c = rpr.find(qn("w:color"))
        for a in ("themeColor", "themeShade", "themeTint"):
            if c is not None and c.get(qn(f"w:{a}")) is not None: del c.attrib[qn(f"w:{a}")]
        if track:
            sp = rpr.find(qn("w:spacing"))
            if sp is None: sp = OxmlElement("w:spacing"); rpr.append(sp)
            sp.set(qn("w:val"), str(int(track * 20)))
        pf = st.paragraph_format
        pf.space_before, pf.space_after, pf.line_spacing = Pt(before), Pt(after), line
        ppr = st.element.get_or_add_pPr()
        for b in ppr.findall(qn("w:pBdr")): ppr.remove(b)  # Word's Title draws a rule under itself; the brand's does not
        return st

    # Alex McRitchie 2026-12-02 ("fix the settings for this doc"): Docs reads these as the doc's Normal text, Title,
    # Subtitle and Heading 1-3, so the style menu and the outline match the template.
    brand_style("Title", 34, col["primary"], after=6, line=1.0)
    brand_style("Subtitle", 13, col["primary"] if d.get("blue_text") else col["grey"], after=0)
    brand_style("Heading 1", 26, col["primary"], before=0, after=6, line=1.05)
    brand_style("Heading 2", 16, col["primary"], before=14, after=4)
    brand_style("Heading 3", 8, col["primary"], bold=True, caps=True, track=2, before=12, after=4)
    sec = doc.sections[0]
    sec.page_width, sec.page_height = Inches(PAGE_W), Inches(11)
    sec.left_margin = sec.right_margin = Inches(MARGIN)
    sec.top_margin, sec.bottom_margin = Inches(1.0), Inches(0.9)
    sec.header_distance, sec.footer_distance = Inches(0.45), Inches(0.4)
    sec.different_first_page_header_footer = True

    # Running header: the logo left, the proposal number right, a hairline under. Footer: motto and page number.
    ht = sec.header.add_table(rows=1, cols=2, width=Inches(BODY_W))
    hl, hr = ht.rows[0].cells
    first(hl).add_run().add_picture(img["logo"], height=Inches(0.26))
    p = first(hr); p.alignment = WD_ALIGN_PARAGRAPH.RIGHT; hr.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
    fields(p, d.get("header") or f"PROPOSAL  [{d['cover']['number']}]", size=7.5, colour=col["grey"])
    for c in (hl, hr): cell_pad(c, 0.04); cell_rule(c, "bottom", HAIR, 4)
    sec.header.paragraphs[0].paragraph_format.space_after = Pt(0)
    fp = sec.footer.paragraphs[0]; fp.alignment = WD_ALIGN_PARAGRAPH.CENTER
    if d.get("motto"): run(fp, d["motto"] + "      ", size=7, colour=col["grey"], track=2)
    page_field(fp)

    def shaded(path, w_in, h_in, focus=0.5, shade=True):
        """A photo under the dark colour, deepest at the top where the words sit, easing toward the bottom. shade=False
        (the band cover's strip) keeps the photo as it is."""
        if not shade: return crop(path, w_in, h_in, focus)
        base = Image.open(crop(path, w_in, h_in, focus)).convert("RGB")
        navy = tuple(int(d["colours"].get("dark", "#0B1824")[i:i + 2], 16) for i in (1, 3, 5))
        mask = Image.new("L", base.size); w, h = base.size
        for y in range(h):
            mask.paste(int(255 * (0.88 - 0.5 * (y / h) ** 0.9)), (0, y, w, y + 1))  # 88% at the top, 38% at the foot
        out_p = os.path.join(tmp, f"shaded{len(os.listdir(tmp))}.jpg")
        Image.composite(Image.new("RGB", base.size, navy), base, mask).save(out_p, quality=90)
        return out_p

    def band_strip(path, w_in, h_in, focus, logo):
        """The band cover's strip: the photo cropped to the band and faded to the dark colour from its left edge, with
        the white logo drawn in at the page margin, centred top to bottom. The logo is part of the image, so Docs
        cannot move it off the photo."""
        base = Image.open(crop(path, w_in, h_in, focus)).convert("RGB"); w, h = base.size
        navy = tuple(int(d["colours"].get("dark", "#0B1824")[i:i + 2], 16) for i in (1, 3, 5))
        mask = Image.new("L", base.size)
        for x in range(w):
            t = x / w  # 90% under the logo (to 35% across), easing to none by 80%
            mask.paste(int(255 * 0.9 * (1.0 if t < 0.35 else max(0.0, 1 - (t - 0.35) / 0.45) ** 1.3)), (x, 0, x + 1, h))
        out = Image.composite(Image.new("RGB", base.size, navy), base, mask)
        mark_ = Image.open(logo).convert("RGBA"); px_in = w / w_in
        lh = max(1, int(min(0.42, 0.6 * h_in) * px_in)); lw = max(1, int(mark_.width * lh / mark_.height))
        mark_ = mark_.resize((lw, lh), Image.LANCZOS)
        out.paste(mark_, (int(MARGIN * px_in), (h - lh) // 2), mark_)
        out_p = os.path.join(tmp, f"band{len(os.listdir(tmp))}.jpg"); out.save(out_p, quality=92)
        return out_p

    def hero(path, h_in, words, focus=0.5, bleed=False, shade=True):
        """A shaded photo floated behind the text, with `words` (a function that writes paragraphs) over its upper
        part, inset from its left edge. Returns once the page has moved past the photo's foot. bleed=True runs the
        photo flush to the page's top, left and right edges (the cover), and the words keep the page margin."""
        anchor_p = para(doc, after=0)
        w_in = PAGE_W if bleed else BODY_W
        anchor_p.add_run().add_picture(shaded(path, w_in, h_in, focus, shade), width=Inches(w_in))
        float_behind(anchor_p, bleed)
        if bleed:
            used = words(lambda p: p)
            para(doc, size=10, after=max(12, h_in * 72 - 72 - used))  # the text starts at the 1in top margin
        else:
            used = words(lambda p: (setattr(p.paragraph_format, "left_indent", Inches(0.4)),
                                    setattr(p.paragraph_format, "right_indent", Inches(0.6)), p)[2])
            para(doc, size=10, after=max(12, h_in * 72 - used))

    def float_behind(anchor_p, bleed):
        """Floats the picture in anchor_p behind the text: at the page's top-left corner (bleed), else at its column
        and paragraph."""
        inline = anchor_p._p.xpath(".//wp:inline")[0]
        anchor = OxmlElement("wp:anchor")
        for k, v in (("distT", "0"), ("distB", "0"), ("distL", "0"), ("distR", "0"), ("simplePos", "0"), ("relativeHeight", "0"),
                     ("behindDoc", "1"), ("locked", "0"), ("layoutInCell", "1"), ("allowOverlap", "1")):
            anchor.set(k, v)
        sp = OxmlElement("wp:simplePos"); sp.set("x", "0"); sp.set("y", "0"); anchor.append(sp)
        for axis, rel in ((("H", "page"), ("V", "page")) if bleed else (("H", "column"), ("V", "paragraph"))):
            pos = OxmlElement(f"wp:position{axis}"); pos.set("relativeFrom", rel)
            off = OxmlElement("wp:posOffset"); off.text = "0"; pos.append(off); anchor.append(pos)
        for child in list(inline):
            if child.tag == qn("wp:docPr"): anchor.append(OxmlElement("wp:wrapNone"))
            anchor.append(child)
        inline.getparent().replace(inline, anchor)

    def section_hero(n, key, path, h_in, focus=0.5):
        """A section that opens on a photo: its numbered label, title and one line on what the section is for. A plain
        payload (light_tone: print) sets the same words on white, with no photo."""
        label, title, blurb = (H[key] + [None])[:3]
        if d.get("plain"):
            para(doc, f"{n:02d}   {label.upper()}", size=8.5, bold=True, colour=col["accent"], track=2.5, after=4)
            para(doc, title, size=26, colour=col["primary"], after=6, line=1.05).style = doc.styles["Heading 1"]
            if blurb: para(doc, blurb, size=11, colour=col["grey"], after=8, line=1.35)
            p = para(doc, after=18); p.add_run().add_picture(mark(), width=Inches(0.6))
            return
        def words(over):
            over(para(doc, f"{n:02d}   {label.upper()}", size=8.5, bold=True, colour=col["accent"], track=2.5, before=40, after=4))
            over(styled(para(doc, title, size=26, colour="#FFFFFF", after=6, line=1.05), "Heading 1"))
            if blurb: over(para(doc, blurb, size=11, colour="#DCE3EA", after=0, line=1.35))
            return 40 + 16 + 36 + (18 if blurb else 0) + 20  # the words' height (one line of blurb), in points, and slack
        hero(path, h_in, words, focus)

    # ---- Terms of service: a lead, then each group under a small rule-topped label, its terms numbered straight through
    # and split down two columns, and the closing line centred at the foot.
    def draw_terms(terms, n, new_page=True):
        """The terms page, on a page of its own unless new_page=False (a document that is only terms); returns its closing
        line (None without one) for the next break."""
        if not terms: return None
        if new_page: page_break()
        opener(n, "terms")
        return draw_clauses(terms)

    def draw_clauses(terms, tight=False):
        """A lead, then each group under a small rule-topped label, its terms numbered straight through and split down
        two columns, and the closing line centred under them; returns the closing line, or None."""
        terms_end = None
        for t_ in terms["intro"]: fields(para(doc, after=2, line=1.2), t_, size=8, colour=col["grey"])
        k_ = 0
        half = (BODY_W - 0.3) / 2
        for g in terms["groups"]:
            if g.get("title"):
                p = para(doc, g["title"].upper(), size=7.5, bold=True, colour=col["accent"], track=2, before=3 if tight else 6, after=2)
                p.paragraph_format.keep_with_next = True
                border(p._p.get_or_add_pPr(), ["bottom"], colour=col["line"])
            # Split where the left column holds about half the words, so the two columns end near level.
            items = g["items"]; sizes = [len(k) + len(v) + 90 for k, v in items]; total, run_, cut = sum(sizes), 0, 0
            while cut < len(items) - 1 and run_ + sizes[cut] / 2 < total / 2: run_ += sizes[cut]; cut += 1
            cut = cut or len(items)  # a lone term reads from the left column, not the right
            t = table(1, 3, [half, 0.3, half], rules=False)
            # A group's two columns stay on one page: a row split mid-page leaves both halves unreadable.
            t.rows[0]._tr.get_or_add_trPr().append(OxmlElement("w:cantSplit"))
            for cell, chunk in ((t.rows[0].cells[0], items[:cut]), (t.rows[0].cells[2], items[cut:])):
                for i, (k, v) in enumerate(chunk):
                    k_ += 1
                    p = first(cell) if i == 0 else cell.add_paragraph()
                    f = p.paragraph_format; f.space_before, f.space_after, f.line_spacing = Pt(3 if i else 1), Pt(0), 1.05
                    run(p, f"{k_:02d}  ", size=7.5, bold=True, colour=col["accent"]); run(p, k.upper(), size=7.5, bold=True, colour=col["primary"], track=1)
                    q = cell.add_paragraph(); g_ = q.paragraph_format; g_.space_before, g_.space_after, g_.line_spacing = Pt(1), Pt(0), 1.08
                    fields(q, v, size=7.25, colour=col["ink"])
        if terms.get("closing"):
            p = terms_end = para(doc, terms["closing"], size=8.5, colour=col["primary"], align="center", before=6, track=1)
            border(p._p.get_or_add_pPr(), ["top"])
        return terms_end

    # ---- Cover (a rate sheet has none: its first page is the rates, under the running header)
    if d.get("no_cover"):
        sec.different_first_page_header_footer = False
        if d.get("kind") == "form":  # a form is for boxes: shallower margins than a document's
            sec.top_margin, sec.bottom_margin = Inches(0.8), Inches(0.7)
            sec.header_distance, sec.footer_distance = Inches(0.35), Inches(0.3)
        if d.get("cover_band") and img.get("cover"):
            # light_tone: band (Alex McRitchie 2026-12-02: "the other CW Doc templates" take the photo strip too): page
            # one opens on the strip, with the white logo in it, in place of the running header; later pages keep the
            # logo header. The first page keeps the footer.
            sec.different_first_page_header_footer = True
            ffp = sec.first_page_footer.paragraphs[0]; ffp.alignment = WD_ALIGN_PARAGRAPH.CENTER
            if d.get("motto"): run(ffp, d["motto"] + "      ", size=7, colour=col["grey"], track=2)
            page_field(ffp)
            # The strip floats in the first page's header, inside the top margin, so the body lays out exactly as it did
            # under the running header and every page still fits.
            band = d["cover_band"]
            h_in = min(band.get("page_height", 1.0), sec.top_margin.inches - 0.12)
            strip = band_strip(img["cover"], PAGE_W, h_in, band.get("focus", 0.5), img.get("cover_logo") or img["logo"])
            hp = sec.first_page_header.paragraphs[0]; hp.paragraph_format.space_after = Pt(0)
            hp.add_run().add_picture(strip, width=Inches(PAGE_W))
            float_behind(hp, True)
        SECTIONS[d["kind"]](d, locals())
        doc.save(out)
        print(f"wrote {out} ({d['kind']})")
        return
    cv = d["cover"]
    if not d.get("full_bleed") and not d.get("cover_band"):  # the band cover carries the white logo on its photo
        p = para(doc, after=0); p.add_run().add_picture(img["logo"], height=Inches(0.42))
        para(doc, after=24)
    cover_label = cv.get("label", "PROPOSAL")
    cover_title = cv.get("title", "[Project name]")
    cover_sub = cv.get("subtitle", "Prepared for [Company]")
    def cover_words(over):
        over(para(doc, cover_label, size=9, bold=True, colour=col["accent"], track=4, before=46, after=6))
        over(fields(styled(para(doc, after=4, line=1.0), "Title"), cover_title, size=32, colour="#FFFFFF"))
        over(fields(styled(para(doc, after=0), "Subtitle"), cover_sub, size=13, colour="#DCE3EA"))
        return 96
    if d.get("plain") and d.get("cover_band"):
        # light_tone: band (Alex McRitchie 2026-12-02: "even shorter to save more ink", then "maybe just like this thin
        # part", "add a fade and move the CW logo in the image"): a thin photo strip flush to the page's top, left and
        # right edges, faded dark at its left with the white logo there; the accent rule, label, title and subtitle sit
        # on white below it.
        band = d["cover_band"]
        focus = band.get("focus", d.get("focus", {}).get("cover", 0.5))
        strip = band_strip(img["cover"], PAGE_W, band["height"], focus, img.get("cover_logo") or img["logo"])
        hero(strip, band["height"], lambda over: 0, 0.5, bleed=True, shade=False)
        para(doc, after=30)
        if not cv.get("simple"):  # a simple cover (the band Doc) is the title and subtitle alone
            p = para(doc, after=14); p.add_run().add_picture(mark(), width=Inches(0.8))
            para(doc, cover_label, size=9, bold=True, colour=col["accent"], track=4, after=6)
        fields(styled(para(doc, after=6, line=1.0), "Title"), cover_title, size=34, colour=col["primary"])
        fields(styled(para(doc, after=0), "Subtitle"), cover_sub, size=13, colour=col["primary"])
        para(doc, after=40)
    elif d.get("plain"):
        # White first, for print (light_tone: print; Alex McRitchie 2026-11-30): the colour logo above, then an accent
        # rule, the label, title and subtitle on white, and no photo.
        para(doc, after=120)
        p = para(doc, after=14); p.add_run().add_picture(mark(), width=Inches(0.8))
        para(doc, cover_label, size=9, bold=True, colour=col["accent"], track=4, after=6)
        fields(styled(para(doc, after=6, line=1.0), "Title"), cover_title, size=34, colour=col["primary"])
        fields(styled(para(doc, after=0), "Subtitle"), cover_sub, size=13, colour=col["grey"])
        para(doc, after=40)
    elif d.get("full_bleed"):
        # The photo runs to the page's top, left and right edges; the white logo sits on it, the words lower down.
        def bleed_words(over):
            p = para(doc, after=0); p.add_run().add_picture(img.get("cover_logo") or img["logo"], height=Inches(0.42))
            para(doc, cover_label, size=9, bold=True, colour=col["accent"], track=4, before=150, after=6)
            fields(styled(para(doc, after=4, line=1.0), "Title"), cover_title, size=34, colour="#FFFFFF")
            fields(styled(para(doc, after=0), "Subtitle"), cover_sub, size=13, colour="#DCE3EA")
            return 30 + 150 + 15 + 44 + 18
        hero(img["cover"], 6.6, bleed_words, d.get("focus", {}).get("cover", 0.5), bleed=True)
    else:
        hero(img["cover"], 4.7, cover_words, d.get("focus", {}).get("cover", 0.5))
    if not cv.get("simple"):  # the details row; a simple cover has none
        para(doc, after=10)
        meta_pairs = cv.get("meta") or [["PREPARED FOR", "[Contact name], [Company]"], ["PROPOSAL NO.", f"[{cv['number']}]"],
                                        ["DATE", "[Month D, YYYY]"], ["PREPARED BY", "[Your name]"]]
        labels, values = [m[0] for m in meta_pairs], [m[1] for m in meta_pairs]
        meta = table(2, len(meta_pairs), [BODY_W / len(meta_pairs)] * len(meta_pairs))
        for i, (lab, val) in enumerate(zip(labels, values)):
            top, bottom = meta.rows[0].cells[i], meta.rows[1].cells[i]
            cell_pad(top, 0.1, 0.0); cell_pad(bottom, 0.02, 0.0)
            run(first(top), lab, size=7, bold=True, colour=col["grey"], track=1.5)
            fields(first(bottom), val, size=9.5)

    kind = d.get("kind", "proposal")
    if kind != "proposal":
        SECTIONS[kind](d, locals())
        doc.save(out)
        print(f"wrote {out} ({kind})")
        return

    # ---- 01 About us
    page_break(); section_hero(1, "about", img.get("about"), 3.4, d.get("focus", {}).get("about", 0.5))
    # The credentials (and any ownership certification, confirmed per proposal) lead the about page.
    badges = cv.get("badges") or []
    if badges:
        # Each credential: its body's logo (one tone, when the spec gives one), then a green tick, the credential and who
        # holds it. Without a logo the tick leads.
        def tick():
            """A hollow tick: a green ring and a green check, transparent inside so the logo shows through."""
            from PIL import ImageDraw
            n = 320; im = Image.new("RGBA", (n, n), (0, 0, 0, 0)); dr = ImageDraw.Draw(im)
            green = (46, 168, 96, 255)
            dr.ellipse((14, 14, n - 14, n - 14), outline=green, width=38)
            dr.line([(88, 168), (140, 220), (236, 112)], fill=green, width=42, joint="curve")
            for x, y in ((88, 168), (140, 220), (236, 112)): dr.ellipse((x - 21, y - 21, x + 21, y + 21), fill=green)
            small = im.resize((160, 160), Image.LANCZOS)
            out_p = os.path.join(tmp, "tick.png"); small.save(out_p); return out_p
        tick_p = tick()

        def ticked(path):
            """The logo with the green tick over its bottom-right corner, on a canvas just big enough for both."""
            logo = Image.open(path).convert("RGBA")
            t = Image.open(tick_p).convert("RGBA"); side = int(min(logo.size) * 0.72)
            t = t.resize((side, side), Image.LANCZOS)
            canvas = Image.new("RGBA", (logo.width + side // 3, logo.height + side // 3), (0, 0, 0, 0))
            canvas.alpha_composite(logo, (0, 0))
            canvas.alpha_composite(t, (canvas.width - side, canvas.height - side))
            out_p = os.path.join(tmp, f"ticked{len(os.listdir(tmp))}.png"); canvas.save(out_p); return out_p
        para(doc, size=4, after=8)
        per = BODY_W / len(badges)
        def wide(b): return b.get("logo") and Image.open(b["logo"]).width / Image.open(b["logo"]).height >= 1.6
        logo_ws = [(1.3 if wide(b) else 0.7) if b.get("logo") else 0.05 for b in badges]
        t = table(1, len(badges) * 2, [w for lw in logo_ws for w in (lw, per - lw)], rules=False)
        cells = t.rows[0].cells
        for i, b in enumerate(badges):
            lc, wc = cells[2 * i], cells[2 * i + 1]
            lc.vertical_alignment = wc.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
            cell_pad(lc, 0.0); cell_pad(wc, 0.0, 0.08)
            p = first(wc)
            if b.get("logo"):
                first(lc).add_run().add_picture(ticked(b["logo"]), **({"width": Inches(1.25)} if wide(b) else {"height": Inches(0.6)}))
            else:
                p.add_run().add_picture(tick_p, height=Inches(0.18)); run(p, "  ")
            run(p, b["title"].upper(), size=9.5, bold=True, colour=col["primary"], track=1.5)
            para(wc, b["holder"], size=8.5, colour=col["grey"], after=0)
    elif cv.get("credentials"):
        para(doc, cv["credentials"], size=8.5, bold=True, colour=col["primary"], track=2, before=14, after=2)
    if cv.get("certifications"): fields(para(doc, before=12 if badges else 0, after=0), f"[{cv['certifications']}]", size=7.5)
    para(doc, size=6, after=10)
    para(doc, d["about"]["text"], size=11, colour=col["ink"], after=22, line=1.45)
    cols = d["about"]["columns"]
    if cols:
        t = table(1, 3, [(BODY_W - 0.4) / 2, 0.4, (BODY_W - 0.4) / 2], rules=False)
        for cell, c in zip((t.rows[0].cells[0], t.rows[0].cells[2]), cols):
            run(first(cell), c["title"].upper(), size=8, bold=True, colour=col["primary"], track=2)
            para(cell, c["text"], size=9.5, before=6, line=1.4)

    # ---- 02 Details: every row but the price, which has its own page
    page_break(); opener(2, "details")
    t = table(0, 2, [1.7, BODY_W - 1.7])
    for row in d["details"]:
        cells = t.add_row().cells
        cells[0].width, cells[1].width = Inches(1.7), Inches(BODY_W - 1.7)
        cell_pad(cells[0], 0.12); cell_pad(cells[1], 0.12)
        run(first(cells[0]), row["label"].upper(), size=7.5, bold=True, colour=col["grey"], track=1.5)
        vc = cells[1]
        for i, line in enumerate(row["lines"]):
            p = first(vc) if i == 0 else vc.add_paragraph()
            p.paragraph_format.space_after = Pt(3); p.paragraph_format.line_spacing = 1.3
            if row["bullets"]: p.style = doc.styles["List Bullet"]
            fields(p, line, size=10, whole=not row["bullets"])
        if row.get("pricing"): para(vc, "Priced on the next page.", size=8.5, colour=col["grey"], before=2, after=0)

    # ---- 03 Investment
    priced = next(r for r in d["details"] if r.get("pricing"))["pricing"]
    page_break(); opener(3, "investment")
    widths = [BODY_W - 1.5, 1.5]
    t = table(0, 2, widths)
    def money_row(label, size=10, bold=False, indent=0.0, colour=None, amount_colour=None, last=False):
        cells = t.add_row().cells
        for c, w in zip(cells, widths): c.width = Inches(w)
        cell_pad(cells[0], 0.07); cell_pad(cells[1], 0.07)
        p = first(cells[0]); p.paragraph_format.left_indent = Inches(indent); run(p, label, size, bold, colour)
        p = first(cells[1]); p.alignment = WD_ALIGN_PARAGRAPH.RIGHT
        fields(p, "[$0]", size=size, bold=bold)
        return cells
    for b in priced["breakdown"]:
        money_row(b["category"], size=10.5, bold=True, colour=col["primary"])
        for item in b["items"]: money_row(item, size=9.5, indent=0.25, colour=col["grey"])
    cells = money_row("Total", size=13, bold=True, colour=col["primary"])
    for c in cells: cell_rule(c, "top", col["primary"], 12)
    para(doc, priced["total_label"].rstrip(":") + ".", size=8.5, colour=col["grey"], before=6)

    # ---- 04 Clients
    cl = d["clients"]
    n = 4
    if img.get("clients") or cl["names"]:
        page_break(); opener(n, "clients"); n += 1
        if img.get("clients"):
            p = para(doc, align="center", after=10); p.add_run().add_picture(img["clients"], width=Inches(BODY_W * 0.92))
        else:
            per = 3; names = cl["names"]
            t = table(0, per, [BODY_W / per] * per)
            for i in range(0, len(names), per):
                cells = t.add_row().cells
                for c, nm in zip(cells, names[i:i + per]):
                    cell_pad(c, 0.12); p = first(c); p.alignment = WD_ALIGN_PARAGRAPH.CENTER
                    run(p, nm, size=10, colour=col["primary"])
        if cl.get("note"): fields(para(doc, before=8), f"[{cl['note']}]", size=7.5)

    # ---- Why choose us
    why = d["why"]
    if why["columns"]:
        page_break(); section_hero(n, "why", img.get("why"), 3.6, d.get("focus", {}).get("why", 0.5)); n += 1
        for i, c in enumerate(why["columns"], start=1):
            t = table(1, 2, [0.6, BODY_W - 0.6], rules=False)
            num, body = t.rows[0].cells
            run(first(num), f"{i:02d}", size=18, colour=col["accent"])
            run(first(body), c["title"].upper(), size=8.5, bold=True, colour=col["primary"], track=2)
            para(body, c["text"], size=10, before=5, after=14, line=1.4)
        if why.get("contact"):
            p = para(doc, why["contact"], size=9.5, colour=col["primary"], align="center", before=10, track=1)
            border(p._p.get_or_add_pPr(), ["top"])

    terms_end = draw_terms(d.get("terms"), n)
    if d.get("terms"): n += 1

    # ---- Acceptance
    acc = d["acceptance"]
    page_break(on=terms_end); opener(n, "acceptance")  # the terms fill their page, so the break rides their closing line
    fields(para(doc, after=28, line=1.4), "By signing below, the Client accepts this proposal ([Proposal no.]) for [Project name] in the amount of [$0]"
           + (", and the Terms of Service." if acc["terms"] else "."), size=10.5)
    # The Client signs alone unless the spec names more signers (Alex McRitchie 2026-11-28: "just client signature").
    signers = acc.get("signers") or ["CLIENT"]
    sign_lines(signers, ("Signature", "Printed name", "Title", "Company", "Date") if len(signers) == 1 else ("Signature", "Name", "Title", "Date"))
    if acc.get("email"): para(doc, f"Please return a signed copy to {acc['email']}.", size=9, colour=col["grey"], before=30)

    doc.save(out)
    print(f"wrote {out} (proposal, {len(d['details'])} detail rows)")


def _doc_tools(k):
    """The shared drawing helpers of a document (proposal()'s locals), plus a sub-heading and a ruled grid."""
    doc, col, para, fields, run, table, first, cell_pad = (k[n] for n in ("doc", "col", "para", "fields", "run", "table", "first", "cell_pad"))
    from docx.shared import Pt

    def sub(t, before=12):
        p = para(doc, t.upper(), size=8, bold=True, colour=col["primary"], track=2, before=before, after=4)
        p.style = doc.styles["Heading 3"]
        return p

    def bullets(items, size=10):
        for item in items:
            p = doc.add_paragraph(style="List Bullet"); p.paragraph_format.space_after = Pt(3); p.paragraph_format.line_spacing = 1.3
            fields(p, item, size=size)

    def grid(heads, rows, widths):
        """A ruled table: a small grey caps head row, then rows whose [bracketed] parts are fields."""
        t = table(0, len(heads), widths)
        cells = t.add_row().cells
        for c, h, w in zip(cells, heads, widths):
            c.width = k["Inches"](w); cell_pad(c, 0.06)
            run(first(c), h.upper(), size=7, bold=True, colour=col["grey"], track=1.5)
        for row in rows:
            cells = t.add_row().cells
            for c, v, w in zip(cells, row, widths):
                c.width = k["Inches"](w); cell_pad(c, 0.09)
                fields(first(c), v, size=9.5)
        return t

    return sub, bullets, grid


def _process_sections(d, k):
    """A Process Standard (lib/marketing_kit/process_standard_template.rb): what the process is for, who does what,
    how to stay safe, what it needs, the steps, how it is checked, what is kept, and who approved it."""
    doc, col, para, fields, opener, page_break, sign_lines, BODY_W = (k[n] for n in (
        "doc", "col", "para", "fields", "opener", "page_break", "sign_lines", "BODY_W"))
    sub, bullets, grid = _doc_tools(k)
    P = d["process"]
    W = BODY_W

    page_break(); opener(1, "purpose")
    sub("Purpose", before=0); fields(para(doc, after=6, line=1.4), P["purpose"], size=10.5)
    sub("In scope"); bullets(P["in_scope"])
    sub("Out of scope"); bullets(P["out_of_scope"])
    para(doc, after=14)
    opener(2, "roles")
    grid(["Role", "Who", "Responsibility"], P["roles"], [1.5, 1.6, W - 3.1])

    page_break(); opener(3, "safety")
    sub("Hazards", before=0); bullets(P["hazards"])
    sub("Required PPE"); bullets(["☐  " + x for x in P["ppe"]])
    para(doc, after=14)
    opener(4, "materials")
    grid(["Item", "Specification", "Qty"], P["materials"], [2.2, W - 3.0, 0.8])

    page_break(); opener(5, "procedure")
    grid(["#", "Step", "Who", "✓"], [[str(i), step, who, "☐"] for i, (step, who) in enumerate(P["steps"], start=1)],
         [0.4, W - 2.3, 1.4, 0.5])
    para(doc, P["steps_note"], size=8, colour=col["grey"], before=8)

    page_break(); opener(6, "quality")
    for title, text in P["quality"]:
        sub(title, before=6); fields(para(doc, after=6, line=1.4), text, size=10)
    para(doc, after=14)
    opener(7, "records")
    grid(["Record", "Where it is filed", "Kept for"], P["records"], [2.2, W - 3.4, 1.2])
    sub("References"); bullets(P["references"])

    page_break(); opener(8, "revision")
    grid(["Rev", "Date", "Change", "By"], P["revisions"], [0.5, 1.2, W - 3.0, 1.3])
    sub("Approval", before=20)
    fields(para(doc, after=10, line=1.4), P["approval_line"], size=10)
    sign_lines(P["approvers"], ("Signature", "Name", "Date"))


def _general_sections(d, k):
    """A general document (lib/marketing_kit/general_doc_template.rb): a plain section, a section that opens on a
    photo, and a closing with the contact line; every word a field to replace."""
    doc, col, para, fields, opener, page_break, section_hero, img = (k[n] for n in (
        "doc", "col", "para", "fields", "opener", "page_break", "section_hero", "img"))
    sub, bullets, grid = _doc_tools(k)
    G = d["general"]
    W = k["BODY_W"]

    # A simple cover (the band Doc) is a header, not a page: the first section follows on page one, under the title.
    if not d["cover"].get("simple"): page_break()
    opener(1, "first")
    for t in G["lead"]: fields(para(doc, after=10, line=1.45), t, size=11)
    sub("[Subheading]"); fields(para(doc, after=6, line=1.4), G["body"], size=10)
    bullets(G["points"])

    page_break(); section_hero(2, "second", img.get("about"), 3.2, d.get("focus", {}).get("about", 0.5))
    fields(para(doc, after=10, line=1.45), G["body"], size=10.5)
    sub("[Table title]"); grid(["[Column]", "[Column]", "[Column]"], [["[Item]", "[Detail]", "[Value]"]] * 3, [W / 3] * 3)

    page_break(); opener(3, "third")
    for t in G["lead"]: fields(para(doc, after=10, line=1.45), t, size=11)
    if G.get("contact"):
        p = para(doc, G["contact"], size=9.5, colour=col["primary"], align="center", before=30, track=1)
        k["border"](p._p.get_or_add_pPr(), ["top"])


def _rates_sections(d, k):
    """A rate sheet (lib/marketing_kit/rate_sheet_template.rb): the rates on page one, as titled tables whose rates may
    carry a small second line, with a note line under each; the contact line; then the brand's terms on page two."""
    doc, col, para, fields, run, table, first, cell_pad, opener, border, BODY_W = (k[n] for n in (
        "doc", "col", "para", "fields", "run", "table", "first", "cell_pad", "opener", "border", "BODY_W"))
    from docx.shared import Pt
    from docx.enum.text import WD_ALIGN_PARAGRAPH
    R = d["rates"]
    W = BODY_W

    opener(None, "rates")
    p = fields(para(doc, after=0, line=1.2), R["subtitle"], size=12, colour=col["ink"])
    fields(p, f"      Effective [{R['effective']}]", size=8.5, colour=col["grey"])

    def lines(cell, parts, size, colour, bold=False, align=None, head=False):
        p = first(cell)
        if align: p.alignment = align
        if head: fields(p, parts[0].upper(), size=7, bold=True, colour=col["grey"])  # a [PLACEHOLDER] head reads as a field
        else: fields(p, parts[0], size=size, colour=colour, bold=bold)
        for extra in parts[1:]:
            q = cell.add_paragraph(); q.paragraph_format.space_after = Pt(0)
            if align: q.alignment = align
            fields(q, extra, size=6.5 if head else 7.5, colour=col["grey"])

    for sct in R["sections"]:
        p = para(doc, sct["title"].upper(), size=7.5, bold=True, colour=col["accent"], track=2, before=10, after=1)
        p.paragraph_format.keep_with_next = True
        n = max(len(sct["heads"]), max((len(r) for r in sct["rows"]), default=1))
        rate_w = min(1.75 if n > 2 else 2.0, (W - 2.0) / (n - 1)) if n > 1 else 2.0  # five or more columns: never negative
        widths = [W - rate_w * (n - 1)] + [rate_w] * (n - 1)
        t = table(0, n, widths)
        if sct["heads"]:
            cells = t.add_row().cells
            for i, (c, w) in enumerate(zip(cells, widths)):
                c.width = k["Inches"](w); cell_pad(c, 0.03)
                if i < len(sct["heads"]):
                    lines(c, sct["heads"][i], 7, col["grey"], align=None if i == 0 else WD_ALIGN_PARAGRAPH.CENTER, head=True)
        for row in sct["rows"]:
            cells = t.add_row().cells
            for i, (c, w) in enumerate(zip(cells, widths)):
                c.width = k["Inches"](w); cell_pad(c, 0.045)
                if i < len(row):
                    if i == 0: lines(c, row[i], 9.5, col["ink"])
                    else: lines(c, row[i], 10, col["primary"], bold=True, align=WD_ALIGN_PARAGRAPH.CENTER)
        for note in sct["notes"]:
            fields(para(doc, before=3, after=0, line=1.15), note, size=8, colour=col["grey"])

    if R.get("contact"):
        p = para(doc, R["contact"], size=9, colour=col["primary"], align="center", before=12, track=1)
        border(p._p.get_or_add_pPr(), ["top"])

    k["draw_terms"](d.get("terms"), None)


def _terms_sections(d, k):
    """A Terms of Service document (lib/marketing_kit/terms_template.rb): the brand's terms page, alone."""
    k["draw_terms"](d["terms"], None, new_page=False)


def _agreement_sections(d, k):
    """A services or lease agreement (lib/marketing_kit/agreement_template.rb): its title, the date and the parties, its
    schedule when it has one (the services and their price, or the lease's key terms, with an optional total row), the
    clauses drawn as the terms page draws them, and a signature block for each party."""
    doc, col, para, fields, run, table, first, cell_pad, opener, sign_lines, BODY_W = (k[n] for n in (
        "doc", "col", "para", "fields", "run", "table", "first", "cell_pad", "opener", "sign_lines", "BODY_W"))
    A = d["agreement"]
    opener(None, "agreement")
    fields(para(doc, after=8, line=1.3), A["lead"], size=10)
    t = table(1, len(A["parties"]), [BODY_W / len(A["parties"])] * len(A["parties"]))
    for cell, (role, name, address) in zip(t.rows[0].cells, A["parties"]):
        cell_pad(cell, 0.1)
        run(first(cell), role.upper(), size=7, bold=True, colour=col["grey"], track=1.5)
        fields(para(cell, before=3, after=0), name, size=10.5, colour=col["primary"], bold=True)
        for line in address.split("\n"): fields(para(cell, after=0), line, size=9, colour=col["ink"])
    fields(para(doc, before=8, after=4, line=1.3), A["after"], size=9, colour=col["grey"])
    S = A.get("schedule")
    if S:
        p = para(doc, S["title"].upper(), size=7.5, bold=True, colour=col["accent"], track=2, before=10, after=3)
        p.paragraph_format.keep_with_next = True
        widths = [2.1, BODY_W - 2.1]
        t = table(0, 2, widths)
        rows = ([("head", S["heads"])] if S["heads"] else []) + [("row", r) for r in S["rows"]] + ([("total", S["total"])] if S.get("total") else [])
        for i, (what, pair) in enumerate(rows):
            row = t.add_row(); row._tr.get_or_add_trPr().append(k["OxmlElement"]("w:cantSplit"))
            for cell, w, text, name in zip(row.cells, widths, pair, (True, False)):
                cell.width = k["Inches"](w); cell_pad(cell, 0.03 if what == "head" else 0.07 if what == "row" else 0.1)
                p = first(cell); p.paragraph_format.keep_with_next = i < len(rows) - 1  # the price stays with its services
                if what == "head": run(p, text.upper(), size=7, bold=True, colour=col["grey"], track=1.5)
                elif what == "total": fields(p, text, size=11.5, colour=col["primary"], bold=True)
                else: fields(p, text, size=9.5 if name else 9, colour=col["primary"] if name else col["ink"], bold=name)
        if S.get("note"): fields(para(doc, before=4, after=4, line=1.2), S["note"], size=8, colour=col["grey"])
    k["draw_clauses"](d["clauses"])
    p = fields(para(doc, before=14, after=16, line=1.3), A["closing"], size=9.5)
    p.paragraph_format.keep_with_next = True
    sign_lines(A["signers"], ("Signature", "Printed name", "Title", "Date"))
    # With a schedule, the signature block stays on one page under its closing line; without one, nothing changes.
    if S: doc.tables[-1].rows[0]._tr.get_or_add_trPr().append(k["OxmlElement"]("w:cantSplit"))


def _form_sections(d, k):
    """A form (lib/marketing_kit/form_template.rb): its title, then its blocks top to bottom: labelled boxes to write
    in (two to a row), a tall box, ruled tables of fixed-height lines (numbered, prefilled, checkable, with a total
    row), a total line, a paragraph, signature blocks, a page break, and the brand's terms."""
    doc, col, para, fields, run, table, first, cell_pad, opener, cell_rule, border, sign_lines, page_break, BODY_W = (k[n] for n in (
        "doc", "col", "para", "fields", "run", "table", "first", "cell_pad", "opener", "cell_rule", "border", "sign_lines",
        "page_break", "BODY_W"))
    from docx.shared import Pt, Inches
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn
    from docx.enum.text import WD_ALIGN_PARAGRAPH
    rule = d.get("hair") or col["line"]
    RIGHT, CENTER = WD_ALIGN_PARAGRAPH.RIGHT, WD_ALIGN_PARAGRAPH.CENTER

    def tall(row, inches, exact=False):
        h = OxmlElement("w:trHeight"); h.set(qn("w:val"), str(int(inches * 1440))); h.set(qn("w:hRule"), "exact" if exact else "atLeast")
        row._tr.get_or_add_trPr().append(h)

    def small_mark(p, half_points):
        mark = OxmlElement("w:rPr"); sz = OxmlElement("w:sz"); sz.set(qn("w:val"), str(half_points)); mark.append(sz)
        p._p.get_or_add_pPr().append(mark)

    def gap(points):
        """A spacer exactly `points` tall: an empty paragraph would add a full line between blocks."""
        g = para(doc, after=0); g.paragraph_format.line_spacing = Pt(points)
        from docx.enum.text import WD_LINE_SPACING
        g.paragraph_format.line_spacing_rule = WD_LINE_SPACING.EXACTLY; small_mark(g, 2)
        return g

    def label(p, text):
        run(p, text.upper(), size=7, bold=True, colour=col["grey"], track=1.5)

    def two_lines(cell, parts, size, colour, align=None, head=False):
        p = first(cell); p.paragraph_format.line_spacing = 1.0
        if align: p.alignment = align
        if head: label(p, parts[0])
        else: fields(p, parts[0], size=size, colour=colour)
        if len(parts) > 1: run(p, "  " + parts[1], size=6.5 if head else 7, colour=col["grey"])

    def draw_fields(b):
        half = (BODY_W - 0.3) / 2
        t = table(0, 3, [half, 0.3, half], rules=False)
        if b["heads"]:
            row = t.add_row()
            for cell, h in zip((row.cells[0], row.cells[2]), b["heads"]):
                cell_pad(cell, 0.02); run(first(cell), h.upper(), size=7.5, bold=True, colour=col["accent"], track=2)
        fs = b["fields"]
        for pair in (fs[i:i + 2] for i in range(0, len(fs), 2)):
            row = t.add_row(); tall(row, 0.28, exact=True)  # the label sits on its own line, the answer beside it
            for cell, f in zip((row.cells[0], row.cells[2]), pair):
                cell_pad(cell, 0.02); p = first(cell); p.paragraph_format.line_spacing = 1.0
                if f[0]: label(p, f[0] + "   ")
                if len(f) > 1: fields(p, f[1], size=9.5, colour=col["ink"])
                cell_rule(cell, "bottom", rule, 6)
        gap(8)

    def draw_box(b):
        t = table(1, 1, [BODY_W], rules=False); c = t.rows[0].cells[0]; tall(t.rows[0], b["height"])
        tc = c._tc.get_or_add_tcPr(); bd = OxmlElement("w:tcBorders")
        for edge in ("top", "left", "bottom", "right"):
            e = OxmlElement(f"w:{edge}"); e.set(qn("w:val"), "single"); e.set(qn("w:sz"), "6"); e.set(qn("w:color"), rule.lstrip("#")); bd.append(e)
        tc.append(bd); cell_pad(c, 0.06, 0.08)
        label(first(c), b["title"])
        if b.get("note"): fields(para(doc, before=3, after=4, line=1.15), b["note"], size=8, colour=col["grey"])
        else: gap(8)

    def draw_table(b):
        heads, n = b["heads"], len(b["heads"])
        widths = b.get("widths") or [BODY_W - 1.2 * (n - 1)] + [1.2] * (n - 1)
        fixed = sum(w for w in widths if w); free = [i for i, w in enumerate(widths) if not w]
        widths = [w or (BODY_W - fixed) / len(free) for w in widths]
        check = next((i for i, h in enumerate(heads) if h[0] == b.get("check")), None)
        t = table(0, n, widths)
        row = t.add_row()
        for i, (c, h) in enumerate(zip(row.cells, heads)):
            c.width = Inches(widths[i]); cell_pad(c, 0.05, 0.06)
            if i < n - 1: cell_rule(c, "right", rule, 4)  # column rules, so each box reads as its own
            two_lines(c, h, 7, col["grey"], align=CENTER if (i == check or (i == 0 and b["numbered"])) else (RIGHT if i == n - 1 and b.get("total") else None), head=True)
        prefill = b.get("prefill") or []
        for r in range(b["rows"]):
            row = t.add_row(); tall(row, 0.25, exact=True)  # exact: Google otherwise grows an empty row
            for i, c in enumerate(row.cells):
                c.width = Inches(widths[i]); cell_pad(c, 0.02, 0.06)
                if i < n - 1: cell_rule(c, "right", rule, 4)
                p = first(c); p.paragraph_format.line_spacing = 1.0
                small_mark(p, 14)  # an empty cell's line is as tall as its mark: a small one keeps the rows short
                if i == 0 and b["numbered"]: p.alignment = CENTER; run(p, f"{r + 1}", size=7.5, colour=col["grey"])
                elif i == check: p.alignment = CENTER; run(p, "☐", size=9, colour=col["grey"])
                elif r < len(prefill) and i < len(prefill[r]): two_lines(c, prefill[r][i], 9, col["ink"])
        if b.get("total"):
            row = t.add_row(); tall(row, 0.28, exact=True)
            val = row.cells[n - 1]
            lab = row.cells[0].merge(row.cells[n - 2]) if n > 2 else row.cells[0]  # the label spans the empty columns
            for extra in lab.paragraphs[1:]: extra._p.getparent().remove(extra._p)  # a merge keeps every cell's paragraph
            cell_pad(lab, 0.06, 0.06); cell_pad(val, 0.06, 0.06)
            p = first(lab); p.alignment = RIGHT; run(p, b["total"].upper(), size=7.5, bold=True, colour=col["primary"], track=1.5)
            small_mark(p, 14); small_mark(first(val), 14)
            cell_rule(val, "bottom", col["primary"], 8)
        gap(8)

    def draw_total(b):
        t = table(1, 2, [BODY_W - 2.4, 2.4], rules=False)
        lab, val = t.rows[0].cells
        p = first(lab); p.alignment = RIGHT; run(p, b["label"].upper() + "   ", size=11, bold=True, colour=col["primary"], track=2)
        p = first(val); run(p, " ", size=14); cell_rule(val, "bottom", col["primary"], 12)
        gap(8)

    def end_paragraph():
        # A document cannot end on a table, so its last paragraph is kept one point tall: a full page stays one page.
        end = doc.paragraphs[-1]; f = end.paragraph_format
        f.space_before, f.space_after, f.line_spacing = Pt(0), Pt(0), Pt(1); small_mark(end, 2)

    def draw_sign(b):
        """One line per signer: the signature, then the date beside it, each over its label. With labels, one row of
        those lines instead (Print name, Signature, Date), for the signer named in signers."""
        if b.get("labels"):
            labs = b["labels"]; gap_w = 0.25; w = (BODY_W - gap_w * (len(labs) - 1)) / len(labs)
            widths = [w if i % 2 == 0 else gap_w for i in range(len(labs) * 2 - 1)]
            para(doc, b["signers"][0], size=9.5, colour=col["ink"], before=6, after=0)
            t = table(1, len(widths), widths, rules=False); tall(t.rows[0], 0.42)
            for cell, lab in zip(t.rows[0].cells[::2], labs):
                cell_rule(cell, "bottom", col["grey"], 6)
                p = first(cell); label(p, lab)
            gap(6)
            return
        for who in b["signers"]:
            t = table(1, 3, [BODY_W - 2.3, 0.3, 2.0], rules=False)
            tall(t.rows[0], 0.42)  # one row: the label at the top, room to sign above the line
            for i in (0, 2):
                cell_rule(t.rows[0].cells[i], "bottom", col["grey"], 6)
                label(first(t.rows[0].cells[i]), f"{who} signature" if i == 0 else "Date")
        gap(6)

    def draw_pairs(b):
        t = table(0, 2, [1.9, BODY_W - 1.9], rules=False)
        for lab, values in b["pairs"]:
            row = t.add_row(); cell_pad(row.cells[0], 0.05); cell_pad(row.cells[1], 0.05)
            run(first(row.cells[0]), lab, size=9.5, bold=True, colour=col["primary"])
            for i, v in enumerate(values):
                p = first(row.cells[1]) if i == 0 else para(row.cells[1], after=0)
                p.paragraph_format.line_spacing = 1.2; fields(p, v, size=9.5, colour=col["ink"])
            for c in row.cells: cell_rule(c, "bottom", rule, 4)
        gap(10)

    def draw_checklist(b):
        """A titled list of items, a ☐ before each, split down two columns; a note under the title."""
        p = para(doc, b["title"].upper(), size=7.5, bold=True, colour=col["accent"], track=2, before=8, after=2)
        p.paragraph_format.keep_with_next = True
        border(p._p.get_or_add_pPr(), ["bottom"], colour=col["line"])
        if b.get("note"): fields(para(doc, after=2, line=1.15), b["note"], size=8, colour=col["grey"])
        items = b["items"]; cut = (len(items) + 1) // 2; half = (BODY_W - 0.3) / 2
        t = table(1, 3, [half, 0.3, half], rules=False)
        t.rows[0]._tr.get_or_add_trPr().append(OxmlElement("w:cantSplit"))
        for cell, chunk in ((t.rows[0].cells[0], items[:cut]), (t.rows[0].cells[2], items[cut:])):
            for i, item in enumerate(chunk):
                p = first(cell) if i == 0 else para(cell, after=0)
                p.paragraph_format.space_before = Pt(4); p.paragraph_format.line_spacing = 1.1
                run(p, "☐   ", size=10, colour=col["grey"]); fields(p, item, size=9.5, colour=col["ink"])
        gap(6)

    # A form opens small: its title alone, no rule, so the page is for the boxes. A letter (heading: false) has none.
    if d["form"].get("heading", True):
        para(doc, d["headings"]["form"][1], size=18, colour=col["primary"], after=4, line=1.0)
    for b in d["form"]["blocks"]:
        kind = b["type"]
        if kind == "fields": draw_fields(b)
        elif kind == "box": draw_box(b)
        elif kind == "table": draw_table(b)
        elif kind == "total": draw_total(b)
        elif kind == "text": fields(para(doc, after=4, line=1.15), b["text"], size=7.5, colour=col["grey"])
        elif kind == "sign": draw_sign(b)
        elif kind == "para":
            p = fields(para(doc, after=8, line=1.35), b["text"], size=10, colour=col["ink"])
            if b.get("align") == "right": p.alignment = RIGHT
        elif kind == "address":
            for i, line in enumerate(b["lines"]):
                fields(para(doc, after=8 if i == len(b["lines"]) - 1 else 0, line=1.2), line, size=10, colour=col["ink"])
        elif kind == "pairs": draw_pairs(b)
        elif kind == "checklist": draw_checklist(b)
        elif kind == "page_break": page_break(on=doc.paragraphs[-1])  # rides the last spacer: a full page stays one page
        elif kind == "terms" and d.get("terms"):
            para(doc, d["headings"]["terms"][0].upper(), size=8.5, bold=True, colour=col["accent"], track=2.5, before=4, after=2)
            k["draw_clauses"](d["terms"], tight=True)
    if d["form"]["blocks"] and d["form"]["blocks"][-1]["type"] in ("table", "fields", "total"): end_paragraph()


SECTIONS = {"form": _form_sections, "process": _process_sections, "general": _general_sections, "rates": _rates_sections,
            "terms": _terms_sections, "agreement": _agreement_sections}


if __name__ == "__main__":
    kind, payload, out = sys.argv[1:4]
    {"slides": slides, "tracker": tracker, "sheet": sheet, "proposal": proposal, "document": proposal}[kind](json.load(open(payload)), out)
