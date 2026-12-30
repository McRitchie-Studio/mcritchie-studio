"""Builds supplier_form.xls, the SYNTHETIC legacy-Excel fixture of the form-fill tests.

Every word in it is invented. Never rebuild this from a real form, and never
put a real company fact in it: this repository is public.

    python3 -m venv /tmp/ff-venv && /tmp/ff-venv/bin/pip install xlwt
    /tmp/ff-venv/bin/python test/fixtures/files/form_fill/make_supplier_form.py

The layout copies the SHAPES a real vendor form uses, not its content: labels
in merged ranges, a write-on line that is a merged range with a bottom border,
a checkbox drawn as an empty boxed cell left of its label, captions above and
below their lines, and a one-cell line that only carries another line on.
"""
import os
import xlwt

LINE = xlwt.easyxf("borders: bottom thin")
BOX = xlwt.easyxf("borders: left thin, right thin, top thin, bottom thin")
HEAD = xlwt.easyxf("font: bold on; borders: bottom thin")
BOLD = xlwt.easyxf("font: bold on")

book = xlwt.Workbook()
form = book.add_sheet("Form")


def label(row, c1, c2, text, style=BOLD):
    form.write_merge(row, row, c1, c2, text, style) if c2 > c1 else form.write(row, c1, text, style)


def line(row, c1, c2):
    form.write_merge(row, row, c1, c2, "", LINE) if c2 > c1 else form.write(row, c1, "", LINE)


def box(row, col, text):
    form.write(row, col, "", BOX)
    form.write(row, col + 1, text)


label(0, 0, 5, "Example Supplier Set-Up Form")
label(2, 0, 1, "Supplier legal name:")
line(2, 2, 5)
label(3, 0, 1, "Doing business as:")
line(3, 2, 5)
label(5, 0, 1, "Organization (check one):")
box(5, 2, "Corporation")
box(5, 4, "Partnership")
label(7, 0, 3, "Do you require a 1099?")
box(7, 4, "Yes")
box(7, 6, "No")
label(8, 0, 3, "Is your business woman owned?")
box(8, 4, "Yes")
box(8, 6, "No")
label(10, 0, 3, "Remit-To Address", HEAD)
label(10, 5, 7, "Billing Contact", HEAD)
form.write(11, 0, "Street Address")
form.write(11, 5, "Name")
line(12, 0, 3)
line(12, 5, 7)
form.write(13, 0, "City")
form.write(13, 2, "State")
form.write(13, 3, "Zip")
line(14, 0, 1)
line(14, 2, 2)
line(14, 3, 3)
line(14, 4, 4)  # carries the line on; no words point at it
label(16, 5, 6, "Email:")
line(16, 7, 9)  # the answer goes in H17, the range's top-left, not G17
label(18, 0, 1, "Tax ID:")
line(18, 2, 3)
line(22, 0, 3)
line(22, 5, 7)
form.write(23, 0, "Authorized Signature")
form.write(23, 5, "Date")

terms = book.add_sheet("Terms")
terms.write(0, 0, "Payment terms:", BOLD)
terms.write(0, 1, "", LINE)

book.save(os.path.join(os.path.dirname(os.path.abspath(__file__)), "supplier_form.xls"))
