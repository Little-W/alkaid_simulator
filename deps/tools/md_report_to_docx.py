#!/usr/bin/env python3
"""Convert the design Markdown report into a styled Word document."""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import zipfile
from dataclasses import dataclass
from pathlib import Path

from bs4 import BeautifulSoup
from docx import Document
from docx.enum.section import WD_SECTION_START
from docx.enum.table import WD_ALIGN_VERTICAL, WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_BREAK, WD_LINE_SPACING
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt, RGBColor


CN_BODY = "宋体"
CN_HEADING = "黑体"
EN_BODY = "Times New Roman"
CODE_FONT = "Consolas"
TABLE_BORDER = "58595B"
VS_CODE_LIGHT_THEME = {
    "text-color": "#000000",
    "background-color": None,
    "line-number-color": "#237893",
    "line-number-background-color": None,
    "text-styles": {
        "Alert": {"text-color": "#cd3131", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Annotation": {"text-color": "#795e26", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Attribute": {"text-color": "#001080", "background-color": None, "bold": False, "italic": False, "underline": False},
        "BaseN": {"text-color": "#098658", "background-color": None, "bold": False, "italic": False, "underline": False},
        "BuiltIn": {"text-color": "#267f99", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Char": {"text-color": "#a31515", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Comment": {"text-color": "#008000", "background-color": None, "bold": False, "italic": False, "underline": False},
        "CommentVar": {"text-color": "#008000", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Constant": {"text-color": "#0070c1", "background-color": None, "bold": False, "italic": False, "underline": False},
        "ControlFlow": {"text-color": "#0000ff", "background-color": None, "bold": False, "italic": False, "underline": False},
        "DataType": {"text-color": "#267f99", "background-color": None, "bold": False, "italic": False, "underline": False},
        "DecVal": {"text-color": "#098658", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Documentation": {"text-color": "#008000", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Error": {"text-color": "#cd3131", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Extension": {"text-color": "#000000", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Float": {"text-color": "#098658", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Function": {"text-color": "#795e26", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Import": {"text-color": "#af00db", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Information": {"text-color": "#008000", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Keyword": {"text-color": "#0000ff", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Operator": {"text-color": "#000000", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Other": {"text-color": "#001080", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Preprocessor": {"text-color": "#af00db", "background-color": None, "bold": False, "italic": False, "underline": False},
        "SpecialChar": {"text-color": "#a31515", "background-color": None, "bold": False, "italic": False, "underline": False},
        "SpecialString": {"text-color": "#a31515", "background-color": None, "bold": False, "italic": False, "underline": False},
        "String": {"text-color": "#a31515", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Variable": {"text-color": "#001080", "background-color": None, "bold": False, "italic": False, "underline": False},
        "VerbatimString": {"text-color": "#a31515", "background-color": None, "bold": False, "italic": False, "underline": False},
        "Warning": {"text-color": "#bf8803", "background-color": None, "bold": False, "italic": False, "underline": False},
    },
}


@dataclass
class CoverInfo:
    logo: str | None
    title_lines: list[str]
    fields: list[tuple[str, str]]


def set_run_font(
    run,
    east_asia: str,
    ascii_font: str = EN_BODY,
    size: Pt | None = None,
    bold: bool | None = None,
    italic: bool | None = None,
    color: RGBColor | None = RGBColor(0, 0, 0),
):
    run.font.name = ascii_font
    if color is not None:
        run.font.color.rgb = color
    if size is not None:
        run.font.size = size
    if bold is not None:
        run.bold = bold
    if italic is not None:
        run.italic = italic
    rpr = run._element.get_or_add_rPr()
    rfonts = rpr.rFonts
    if rfonts is None:
        rfonts = OxmlElement("w:rFonts")
        rpr.append(rfonts)
    rfonts.set(qn("w:ascii"), ascii_font)
    rfonts.set(qn("w:hAnsi"), ascii_font)
    rfonts.set(qn("w:eastAsia"), east_asia)


def set_style_font(
    style,
    east_asia: str,
    ascii_font: str = EN_BODY,
    size: Pt | None = None,
    bold: bool | None = None,
    italic: bool | None = None,
):
    style.font.name = ascii_font
    style.font.color.rgb = RGBColor(0, 0, 0)
    if size is not None:
        style.font.size = size
    if bold is not None:
        style.font.bold = bold
    if italic is not None:
        style.font.italic = italic
    rpr = style._element.get_or_add_rPr()
    rfonts = rpr.rFonts
    if rfonts is None:
        rfonts = OxmlElement("w:rFonts")
        rpr.append(rfonts)
    rfonts.set(qn("w:ascii"), ascii_font)
    rfonts.set(qn("w:hAnsi"), ascii_font)
    rfonts.set(qn("w:eastAsia"), east_asia)


def set_ppr_keep_next(style):
    ppr = style._element.get_or_add_pPr()
    if ppr.find(qn("w:keepNext")) is None:
        ppr.append(OxmlElement("w:keepNext"))


def set_ppr_page_break_before(style):
    ppr = style._element.get_or_add_pPr()
    if ppr.find(qn("w:pageBreakBefore")) is None:
        ppr.append(OxmlElement("w:pageBreakBefore"))


def set_paragraph_spacing(paragraph_format, before=0, after=0, line=1.25, first_line=None):
    paragraph_format.space_before = Pt(before)
    paragraph_format.space_after = Pt(after)
    paragraph_format.line_spacing_rule = WD_LINE_SPACING.MULTIPLE
    paragraph_format.line_spacing = line
    if first_line is not None:
        paragraph_format.first_line_indent = Pt(first_line)


def create_reference_docx(path: Path):
    default_ref = subprocess.check_output(["pandoc", "--print-default-data-file", "reference.docx"])
    path.write_bytes(default_ref)
    doc = Document(str(path))

    section = doc.sections[0]
    setup_section(section)

    styles = doc.styles
    normal = styles["Normal"]
    set_style_font(normal, CN_BODY, EN_BODY, Pt(12), False)
    normal.paragraph_format.alignment = WD_ALIGN_PARAGRAPH.LEFT
    set_paragraph_spacing(normal.paragraph_format, after=7, line=1.25, first_line=22)

    for name in ["Body Text", "First Paragraph"]:
        if name in styles:
            set_style_font(styles[name], CN_BODY, EN_BODY, Pt(12), False)
            styles[name].paragraph_format.alignment = WD_ALIGN_PARAGRAPH.LEFT
            set_paragraph_spacing(styles[name].paragraph_format, after=7, line=1.25, first_line=22)

    h1 = styles["Heading 1"]
    set_style_font(h1, CN_HEADING, EN_BODY, Pt(18), True, False)
    h1.paragraph_format.alignment = WD_ALIGN_PARAGRAPH.CENTER
    set_paragraph_spacing(h1.paragraph_format, before=4, after=8, line=1.15, first_line=0)
    set_ppr_keep_next(h1)
    set_ppr_page_break_before(h1)

    h2 = styles["Heading 2"]
    set_style_font(h2, CN_HEADING, EN_BODY, Pt(14), True, False)
    h2.paragraph_format.alignment = WD_ALIGN_PARAGRAPH.LEFT
    set_paragraph_spacing(h2.paragraph_format, before=6, after=6, line=1.7, first_line=0)
    set_ppr_keep_next(h2)

    h3 = styles["Heading 3"]
    set_style_font(h3, CN_HEADING, EN_BODY, Pt(13.5), True, False)
    h3.paragraph_format.alignment = WD_ALIGN_PARAGRAPH.LEFT
    set_paragraph_spacing(h3.paragraph_format, before=7, after=7, line=1.25, first_line=0)
    set_ppr_keep_next(h3)

    h4 = styles["Heading 4"]
    set_style_font(h4, CN_HEADING, EN_BODY, Pt(12), True, False)
    h4.paragraph_format.alignment = WD_ALIGN_PARAGRAPH.LEFT
    set_paragraph_spacing(h4.paragraph_format, before=6, after=6, line=1.25, first_line=0)
    set_ppr_keep_next(h4)

    if "Caption" in styles:
        cap = styles["Caption"]
        set_style_font(cap, CN_BODY, EN_BODY, Pt(10.5), False, False)
        cap.paragraph_format.alignment = WD_ALIGN_PARAGRAPH.CENTER
        set_paragraph_spacing(cap.paragraph_format, after=6, line=1.05, first_line=0)

    if "TOC Heading" in styles:
        toc_heading = styles["TOC Heading"]
        set_style_font(toc_heading, CN_HEADING, EN_BODY, Pt(16), True, False)
        toc_heading.paragraph_format.alignment = WD_ALIGN_PARAGRAPH.CENTER
        set_paragraph_spacing(toc_heading.paragraph_format, before=6, after=14, line=1.15, first_line=0)

    for name in ["TOC 1", "TOC 2", "TOC 3"]:
        if name in styles:
            set_style_font(styles[name], CN_BODY, EN_BODY, Pt(12), False)
            set_paragraph_spacing(styles[name].paragraph_format, after=0, line=1.15, first_line=0)

    if "Source Code" in styles:
        code = styles["Source Code"]
    else:
        code = styles.add_style("Source Code", 1)
    set_style_font(code, CN_BODY, CODE_FONT, Pt(9.5), False, False)
    code.paragraph_format.alignment = WD_ALIGN_PARAGRAPH.LEFT
    set_paragraph_spacing(code.paragraph_format, before=4, after=4, line=1.0, first_line=0)
    code.paragraph_format.left_indent = Pt(22)
    add_paragraph_shading(code, "F7F7F7")

    if "Verbatim Char" in styles:
        inline_code = styles["Verbatim Char"]
    else:
        inline_code = styles.add_style("Verbatim Char", 2)
    set_style_font(inline_code, CN_BODY, CODE_FONT, Pt(10.5), False, False)

    doc.save(str(path))


def add_paragraph_shading(style, color: str):
    ppr = style._element.get_or_add_pPr()
    shd = ppr.find(qn("w:shd"))
    if shd is None:
        shd = OxmlElement("w:shd")
        ppr.append(shd)
    shd.set(qn("w:fill"), color)


def setup_section(section):
    section.start_type = WD_SECTION_START.NEW_PAGE
    section.page_width = Cm(21.0)
    section.page_height = Cm(29.7)
    section.top_margin = Cm(2.54)
    section.bottom_margin = Cm(2.54)
    section.left_margin = Cm(3.175)
    section.right_margin = Cm(3.175)
    section.header_distance = Cm(1.50)
    section.footer_distance = Cm(1.75)


def parse_cover_and_body(markdown: str) -> tuple[CoverInfo, str]:
    lines = markdown.splitlines()
    h1_index = next((i for i, line in enumerate(lines) if line.startswith("# ")), None)
    if h1_index is None:
        raise ValueError("No first-level heading found in Markdown")

    cover_lines = lines[:h1_index]
    logo = None
    title_lines: list[str] = []
    fields: list[tuple[str, str]] = []

    for raw in cover_lines:
        line = raw.strip()
        if not line:
            continue
        img = re.search(r'<img\s+[^>]*src="([^"]+)"', line)
        if img:
            logo = img.group(1)
            continue
        field = re.match(r"([^：:]+)[：:]\s*<u>(.*?)</u>", line)
        if field:
            fields.append((field.group(1).strip() + "：", re.sub(r"<.*?>", "", field.group(2)).strip()))
            continue
        if line.startswith("## 目录") or line.startswith("- [") or line.startswith("  - ["):
            continue
        title_lines.append(line)

    return CoverInfo(logo=logo, title_lines=title_lines, fields=fields), "\n".join(lines[h1_index:]) + "\n"


def write_body_markdown(source: Path, output: Path) -> CoverInfo:
    markdown = source.read_text(encoding="utf-8")
    cover, body = parse_cover_and_body(markdown)
    body = convert_html_tables(body)
    body = convert_html_images(body)
    output.write_text(body, encoding="utf-8")
    return cover


def markdown_escape_cell(text: str) -> str:
    text = re.sub(r"\s+", " ", text).strip()
    return text.replace("|", "\\|") or " "


def convert_html_tables(markdown: str) -> str:
    def repl(match: re.Match[str]) -> str:
        soup = BeautifulSoup(match.group(0), "html.parser")
        table = soup.find("table")
        if table is None:
            return match.group(0)

        headers = [markdown_escape_cell(cell.get_text(" / ", strip=True)) for cell in table.find_all("th")]
        rows: list[list[str]] = []
        for tr in table.find_all("tr"):
            cells = tr.find_all("td")
            if not cells:
                continue
            rows.append([markdown_escape_cell(cell.get_text(" / ", strip=True)) for cell in cells])
        if not headers and rows:
            headers = [f"列 {i + 1}" for i in range(len(rows[0]))]
        if not headers:
            return ""

        col_count = len(headers)
        normalized_rows = []
        for row in rows:
            normalized_rows.append((row + [""] * col_count)[:col_count])

        out = [
            "| " + " | ".join(headers) + " |",
            "| " + " | ".join(["---"] * col_count) + " |",
        ]
        out.extend("| " + " | ".join(row) + " |" for row in normalized_rows)
        return "\n".join(out) + "\n"

    return re.sub(r"<table\b.*?</table>", repl, markdown, flags=re.DOTALL | re.IGNORECASE)


def convert_html_images(markdown: str) -> str:
    def repl(match: re.Match[str]) -> str:
        tag = match.group(0)
        src = re.search(r'src="([^"]+)"', tag)
        if not src:
            return tag
        alt = re.search(r'alt="([^"]*)"', tag)
        style = re.search(r'style="([^"]*)"', tag)
        attrs: list[str] = []
        if style:
            width = re.search(r"width\s*:\s*([0-9.]+)(in|cm|mm|px)", style.group(1))
            height = re.search(r"height\s*:\s*([0-9.]+)(in|cm|mm|px)", style.group(1))
            if width:
                attrs.append(f"width={width.group(1)}{width.group(2)}")
            if height:
                attrs.append(f"height={height.group(1)}{height.group(2)}")
        attr_text = "{" + " ".join(attrs) + "}" if attrs else ""
        return f"![{alt.group(1) if alt else ''}]({src.group(1)}){attr_text}"

    return re.sub(r"<img\b[^>]*>", repl, markdown)


def write_vscode_highlight_style(path: Path):
    path.write_text(json.dumps(VS_CODE_LIGHT_THEME, indent=2) + "\n", encoding="utf-8")


def run_pandoc(body_md: Path, ref_docx: Path, output_docx: Path, resource_root: Path, highlight_style: Path):
    subprocess.run(
        [
            "pandoc",
            str(body_md),
            "--from",
            "markdown+pipe_tables+raw_html+link_attributes+fenced_code_blocks+backtick_code_blocks+auto_identifiers",
            "--toc",
            "--toc-depth=3",
            "--metadata",
            "toc-title=目录",
            "--reference-doc",
            str(ref_docx),
            "--resource-path",
            str(resource_root),
            "--wrap=none",
            "--syntax-highlighting",
            str(highlight_style),
            "-o",
            str(output_docx),
        ],
        check=True,
    )


def clear_paragraph(paragraph):
    p = paragraph._p
    for child in list(p):
        p.remove(child)


def add_page_field(paragraph):
    paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
    run = paragraph.add_run()
    set_run_font(run, CN_BODY, EN_BODY, Pt(12))
    fld_begin = OxmlElement("w:fldChar")
    fld_begin.set(qn("w:fldCharType"), "begin")
    instr = OxmlElement("w:instrText")
    instr.set(qn("xml:space"), "preserve")
    instr.text = "PAGE"
    fld_sep = OxmlElement("w:fldChar")
    fld_sep.set(qn("w:fldCharType"), "separate")
    text = OxmlElement("w:t")
    text.text = "1"
    fld_end = OxmlElement("w:fldChar")
    fld_end.set(qn("w:fldCharType"), "end")
    run._r.extend([fld_begin, instr, fld_sep, text, fld_end])


def setup_headers_footers(doc: Document):
    for section in doc.sections:
        setup_section(section)
        section.different_first_page_header_footer = False
        header = section.header
        for p in header.paragraphs:
            clear_paragraph(p)
        footer = section.footer
        for p in footer.paragraphs:
            clear_paragraph(p)
        p = footer.paragraphs[0] if footer.paragraphs else footer.add_paragraph()
        add_page_field(p)


def add_borderless_table(table):
    tbl = table._tbl
    tbl_pr = tbl.tblPr
    borders = tbl_pr.first_child_found_in("w:tblBorders")
    if borders is None:
        borders = OxmlElement("w:tblBorders")
        tbl_pr.append(borders)
    for edge in ["top", "left", "bottom", "right", "insideH", "insideV"]:
        tag = f"w:{edge}"
        element = borders.find(qn(tag))
        if element is None:
            element = OxmlElement(tag)
            borders.append(element)
        element.set(qn("w:val"), "nil")


def add_table_borders(table):
    tbl = table._tbl
    tbl_pr = tbl.tblPr
    borders = tbl_pr.first_child_found_in("w:tblBorders")
    if borders is None:
        borders = OxmlElement("w:tblBorders")
        tbl_pr.append(borders)
    for edge in ["top", "left", "bottom", "right", "insideH", "insideV"]:
        tag = f"w:{edge}"
        element = borders.find(qn(tag))
        if element is None:
            element = OxmlElement(tag)
            borders.append(element)
        element.set(qn("w:val"), "single")
        element.set(qn("w:sz"), "4")
        element.set(qn("w:space"), "0")
        element.set(qn("w:color"), TABLE_BORDER)


def set_table_width(table, width_cm: float):
    tbl = table._tbl
    tbl_pr = tbl.tblPr
    tbl_w = tbl_pr.first_child_found_in("w:tblW")
    if tbl_w is None:
        tbl_w = OxmlElement("w:tblW")
        tbl_pr.append(tbl_w)
    tbl_w.set(qn("w:type"), "dxa")
    tbl_w.set(qn("w:w"), str(int(width_cm * 567)))


def set_table_grid(table, widths_cm: list[float]):
    grid = table._tbl.tblGrid
    for child in list(grid):
        grid.remove(child)
    for width in widths_cm:
        col = OxmlElement("w:gridCol")
        col.set(qn("w:w"), str(int(width * 567)))
        grid.append(col)


def set_cell_width(cell, width_cm: float):
    tc_pr = cell._tc.get_or_add_tcPr()
    tc_w = tc_pr.find(qn("w:tcW"))
    if tc_w is None:
        tc_w = OxmlElement("w:tcW")
        tc_pr.append(tc_w)
    tc_w.set(qn("w:type"), "dxa")
    tc_w.set(qn("w:w"), str(int(width_cm * 567)))


def mark_repeat_header(row):
    tr_pr = row._tr.get_or_add_trPr()
    if tr_pr.find(qn("w:tblHeader")) is None:
        tr_pr.append(OxmlElement("w:tblHeader"))


def mark_cant_split(row):
    tr_pr = row._tr.get_or_add_trPr()
    if tr_pr.find(qn("w:cantSplit")) is None:
        tr_pr.append(OxmlElement("w:cantSplit"))


def insert_cover(doc: Document, cover: CoverInfo, markdown_dir: Path):
    body = doc._body._element
    original_end = len(body) - 1 if body[-1].tag == qn("w:sectPr") else len(body)

    spacer = doc.add_paragraph()
    spacer.paragraph_format.space_after = Pt(28)

    if cover.logo:
        logo_path = (markdown_dir / cover.logo).resolve()
        p = doc.add_paragraph()
        p.alignment = WD_ALIGN_PARAGRAPH.CENTER
        run = p.add_run()
        run.add_picture(str(logo_path), width=Cm(7.16), height=Cm(4.64))
        p.paragraph_format.space_after = Pt(20)

    for idx, title in enumerate(cover.title_lines[:2]):
        p = doc.add_paragraph()
        p.alignment = WD_ALIGN_PARAGRAPH.CENTER
        p.paragraph_format.first_line_indent = Pt(0)
        p.paragraph_format.space_after = Pt(6 if idx == 0 else 34)
        run = p.add_run(title)
        set_run_font(run, CN_HEADING, EN_BODY, Pt(22), False, False)

    if cover.fields:
        table = doc.add_table(rows=len(cover.fields), cols=2)
        table.alignment = WD_TABLE_ALIGNMENT.CENTER
        set_table_width(table, 14.3)
        set_table_grid(table, [4.0, 10.3])
        add_borderless_table(table)
        for row, (label, value) in zip(table.rows, cover.fields):
            row.height = Cm(1.0)
            label_cell, value_cell = row.cells
            label_cell.width = Cm(4.0)
            value_cell.width = Cm(10.3)
            set_cell_width(label_cell, 4.0)
            set_cell_width(value_cell, 10.3)
            for cell in row.cells:
                cell.vertical_alignment = WD_ALIGN_VERTICAL.CENTER
                for p in cell.paragraphs:
                    p.paragraph_format.first_line_indent = Pt(0)
                    p.paragraph_format.space_after = Pt(0)
                    p.paragraph_format.line_spacing = 1.4
            lp = label_cell.paragraphs[0]
            lp.alignment = WD_ALIGN_PARAGRAPH.LEFT
            lr = lp.add_run(label)
            set_run_font(lr, CN_BODY, EN_BODY, Pt(16), False)
            vp = value_cell.paragraphs[0]
            vp.alignment = WD_ALIGN_PARAGRAPH.LEFT
            vr = vp.add_run(value)
            set_run_font(vr, CN_BODY, EN_BODY, Pt(15), False)
            vr.underline = True

    end = doc.add_paragraph()
    end.paragraph_format.first_line_indent = Pt(0)
    end.add_run().add_break(WD_BREAK.PAGE)

    current_end = len(body) - 1 if body[-1].tag == qn("w:sectPr") else len(body)
    cover_elements = list(body)[original_end:current_end]
    for element in cover_elements:
        body.remove(element)
    for element in reversed(cover_elements):
        body.insert(0, element)


def style_toc_and_paragraphs(doc: Document):
    caption_re = re.compile(r"^(图\s*\d+|表\s*\d+|Table\s+\d+)\b")
    for paragraph in doc.paragraphs:
        text = paragraph.text.strip()
        style_name = paragraph.style.name if paragraph.style else ""
        if text == "Table of Contents":
            paragraph.clear()
            run = paragraph.add_run("目录")
            set_run_font(run, CN_HEADING, EN_BODY, Pt(16), True, False)
            paragraph.style = get_style(doc, "TOC Heading")
            paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
            set_paragraph_spacing(paragraph.paragraph_format, before=6, after=14, line=1.15, first_line=0)
        elif text == "目录":
            paragraph.style = get_style(doc, "TOC Heading")
            paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
            set_paragraph_spacing(paragraph.paragraph_format, before=6, after=14, line=1.15, first_line=0)
        elif caption_re.match(text):
            paragraph.style = get_style(doc, "Caption")
            paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
            set_paragraph_spacing(paragraph.paragraph_format, after=6, line=1.05, first_line=0)
            for run in paragraph.runs:
                set_run_font(run, CN_BODY, EN_BODY, Pt(10.5), False, False)
        elif style_name.startswith("Heading"):
            level = int(style_name.split()[-1]) if style_name.split()[-1].isdigit() else 0
            if level == 1:
                paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
                set_paragraph_spacing(paragraph.paragraph_format, before=4, after=8, line=1.15, first_line=0)
            elif level == 2:
                set_paragraph_spacing(paragraph.paragraph_format, before=6, after=6, line=1.7, first_line=0)
            elif level == 3:
                set_paragraph_spacing(paragraph.paragraph_format, before=7, after=7, line=1.25, first_line=0)
            elif level == 4:
                set_paragraph_spacing(paragraph.paragraph_format, before=6, after=6, line=1.25, first_line=0)
            for run in paragraph.runs:
                set_run_font(run, CN_HEADING, EN_BODY, None, True, False)
        elif style_name == "Source Code":
            paragraph.alignment = WD_ALIGN_PARAGRAPH.LEFT
            set_paragraph_spacing(paragraph.paragraph_format, before=4, after=4, line=1.0, first_line=0)
            paragraph.paragraph_format.left_indent = Pt(22)
            shade_paragraph(paragraph, "F7F7F7")
            for run in paragraph.runs:
                set_run_font(run, CN_BODY, CODE_FONT, Pt(9.5), False, False, color=None)
        elif has_drawing(paragraph):
            paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
            paragraph.paragraph_format.first_line_indent = Pt(0)
            paragraph.paragraph_format.space_after = Pt(4)
        else:
            if style_name not in ["TOC 1", "TOC 2", "TOC 3"]:
                paragraph.alignment = WD_ALIGN_PARAGRAPH.LEFT
                set_paragraph_spacing(paragraph.paragraph_format, after=7, line=1.25, first_line=22)
            for run in paragraph.runs:
                if run.style and run.style.name == "Verbatim Char":
                    set_run_font(run, CN_BODY, CODE_FONT, Pt(10.5), False, False)
                else:
                    set_run_font(run, CN_BODY, EN_BODY)


def has_drawing(paragraph) -> bool:
    return bool(paragraph._p.xpath(".//w:drawing"))


def shade_paragraph(paragraph, color: str):
    ppr = paragraph._p.get_or_add_pPr()
    shd = ppr.find(qn("w:shd"))
    if shd is None:
        shd = OxmlElement("w:shd")
        ppr.append(shd)
    shd.set(qn("w:fill"), color)


def get_style(doc: Document, name: str):
    for style in doc.styles:
        if style.name == name:
            return style
    return doc.styles[name]


def style_tables(doc: Document):
    for table in doc.tables:
        if len(table.rows) > 0 and len(table.columns) == 2:
            first_text = table.cell(0, 0).text.strip()
            if first_text.endswith("："):
                continue
        try:
            table.style = "Table Grid"
        except Exception:
            pass
        table.alignment = WD_TABLE_ALIGNMENT.CENTER
        table.autofit = True
        set_table_width(table, 16.5)
        add_table_borders(table)
        if table.rows:
            mark_repeat_header(table.rows[0])
        col_count = len(table.columns)
        table_font_size = Pt(10 if col_count >= 5 else 11)
        for row in table.rows:
            mark_cant_split(row)
            for cell in row.cells:
                cell.vertical_alignment = WD_ALIGN_VERTICAL.CENTER
                for paragraph in cell.paragraphs:
                    paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
                    set_paragraph_spacing(paragraph.paragraph_format, after=0, line=1.05, first_line=0)
                    for run in paragraph.runs:
                        if run.style and run.style.name == "Verbatim Char":
                            set_run_font(run, CN_BODY, CODE_FONT, Pt(10), False, False)
                        else:
                            set_run_font(run, CN_BODY, EN_BODY, table_font_size, None)


def set_style_display_name(style, display_name: str):
    name = style._element.find(qn("w:name"))
    if name is None:
        name = OxmlElement("w:name")
        style._element.insert(0, name)
    name.set(qn("w:val"), display_name)


def localize_style_names(doc: Document):
    name_map = {
        "Normal": "正文",
        "Body Text": "正文文本",
        "First Paragraph": "首段正文",
        "Heading 1": "标题 1",
        "Heading 2": "标题 2",
        "Heading 3": "标题 3",
        "Heading 4": "标题 4",
        "Caption": "题注",
        "TOC Heading": "目录标题",
        "TOC 1": "目录 1",
        "TOC 2": "目录 2",
        "TOC 3": "目录 3",
        "Source Code": "代码块",
        "Verbatim Char": "行内代码",
        "Table Grid": "表格网格",
        "Hyperlink": "超链接",
        "Index Link": "目录链接",
    }
    for original_name, display_name in name_map.items():
        try:
            set_style_display_name(get_style(doc, original_name), display_name)
        except Exception:
            continue


def scale_images(doc: Document):
    max_width = Cm(15.5)
    for shape in doc.inline_shapes:
        if shape.width > max_width:
            ratio = max_width / shape.width
            shape.width = max_width
            shape.height = int(shape.height * ratio)


def postprocess_docx(path: Path, cover: CoverInfo, markdown_dir: Path):
    doc = Document(str(path))
    setup_headers_footers(doc)
    style_toc_and_paragraphs(doc)
    style_tables(doc)
    insert_cover(doc, cover, markdown_dir)
    scale_images(doc)
    doc.save(str(path))


def localize_docx_styles(path: Path):
    doc = Document(str(path))
    localize_style_names(doc)
    doc.save(str(path))


def find_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def update_fields_with_libreoffice(path: Path):
    port = find_free_port()
    profile = Path(tempfile.mkdtemp(prefix="alkaid_lo_profile_"))
    output_dir = Path(tempfile.mkdtemp(prefix="alkaid_lo_docx_"))
    updated_path = output_dir / path.name
    accept = f"socket,host=127.0.0.1,port={port};urp;StarOffice.ComponentContext"
    soffice = shutil.which("soffice") or shutil.which("libreoffice")
    if not soffice:
        raise RuntimeError("LibreOffice/soffice not found")

    proc = subprocess.Popen(
        [
            soffice,
            "--headless",
            "--norestore",
            "--nofirststartwizard",
            f"-env:UserInstallation=file://{profile}",
            f"--accept={accept}",
        ],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    try:
        script = f"""
import pathlib
import sys
import time
import uno
from com.sun.star.beans import PropertyValue

port = {port}
path = pathlib.Path({str(path)!r}).resolve()
updated_path = pathlib.Path({str(updated_path)!r}).resolve()
local_ctx = uno.getComponentContext()
resolver = local_ctx.ServiceManager.createInstanceWithContext(
    "com.sun.star.bridge.UnoUrlResolver", local_ctx)
ctx = None
for _ in range(60):
    try:
        ctx = resolver.resolve(
            f"uno:socket,host=127.0.0.1,port={{port}};urp;StarOffice.ComponentContext")
        break
    except Exception:
        time.sleep(0.5)
if ctx is None:
    raise SystemExit("LibreOffice UNO connection failed")
smgr = ctx.ServiceManager
desktop = smgr.createInstanceWithContext("com.sun.star.frame.Desktop", ctx)

def prop(name, value):
    p = PropertyValue()
    p.Name = name
    p.Value = value
    return p

url = uno.systemPathToFileUrl(str(path))
updated_url = uno.systemPathToFileUrl(str(updated_path))
doc = desktop.loadComponentFromURL(url, "_blank", 0, (prop("Hidden", True),))
if doc is None:
    raise SystemExit("failed to open document")
doc.refresh()
try:
    fields = doc.getTextFields()
    fields.refresh()
except Exception:
    pass
try:
    indexes = doc.getDocumentIndexes()
    for i in range(indexes.getCount()):
        indexes.getByIndex(i).update()
except Exception:
    pass
doc.storeAsURL(updated_url, (prop("FilterName", "Office Open XML Text"),))
doc.close(True)
"""
        subprocess.run(["python3.13", "-c", script], check=True)
        if not updated_path.exists():
            raise RuntimeError("LibreOffice did not produce updated DOCX")
        shutil.move(str(updated_path), str(path))
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
        shutil.rmtree(profile, ignore_errors=True)
        shutil.rmtree(output_dir, ignore_errors=True)


def audit_docx(path: Path):
    with zipfile.ZipFile(path) as zf:
        doc_xml = zf.read("word/document.xml").decode("utf-8", "ignore")
        styles_xml = zf.read("word/styles.xml").decode("utf-8", "ignore")
        footer_names = [name for name in zf.namelist() if name.startswith("word/footer") and name.endswith(".xml")]
        footer_xml = "\n".join(zf.read(name).decode("utf-8", "ignore") for name in footer_names)

    checks = {
        "toc_field": "TOC" in doc_xml,
        "toc_title": "目录" in doc_xml,
        "page_field": "PAGE" in footer_xml,
        "heading_styles": all(name in styles_xml for name in ["Heading1", "Heading2", "Heading3"]),
        "inline_code_style": "VerbatimChar" in styles_xml or "Verbatim Char" in styles_xml,
        "source_code_style": "SourceCode" in styles_xml or "Source Code" in styles_xml,
    }
    failed = [name for name, ok in checks.items() if not ok]
    if failed:
        raise RuntimeError(f"DOCX audit failed: {', '.join(failed)}")
    return checks


def export_pdf_for_render_check(docx_path: Path, pdf_dir: Path):
    soffice = shutil.which("soffice") or shutil.which("libreoffice")
    if not soffice:
        return None
    pdf_dir.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            soffice,
            "--headless",
            "--norestore",
            "--nofirststartwizard",
            "--convert-to",
            "pdf",
            "--outdir",
            str(pdf_dir),
            str(docx_path),
        ],
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    pdf_path = pdf_dir / (docx_path.stem + ".pdf")
    return pdf_path if pdf_path.exists() else None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("markdown", type=Path)
    parser.add_argument("-o", "--output", type=Path, required=True)
    parser.add_argument("--keep-temp", action="store_true")
    parser.add_argument("--no-pdf-check", action="store_true")
    args = parser.parse_args(argv)

    markdown = args.markdown.resolve()
    output = args.output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)

    tmp_root = Path(tempfile.mkdtemp(prefix="alkaid_docx_"))
    try:
        body_md = tmp_root / "body.md"
        ref_docx = tmp_root / "reference.docx"
        draft_docx = tmp_root / "draft.docx"
        highlight_style = tmp_root / "vscode-light.theme"
        cover = write_body_markdown(markdown, body_md)
        create_reference_docx(ref_docx)
        write_vscode_highlight_style(highlight_style)
        run_pandoc(body_md, ref_docx, draft_docx, markdown.parent, highlight_style)
        shutil.copy2(draft_docx, output)
        postprocess_docx(output, cover, markdown.parent)
        update_fields_with_libreoffice(output)
        localize_docx_styles(output)
        checks = audit_docx(output)
        pdf = None
        if not args.no_pdf_check:
            pdf = export_pdf_for_render_check(output, output.parent)
        print(f"wrote {output}")
        print("audit " + " ".join(f"{k}=ok" for k in sorted(checks)))
        if pdf:
            print(f"render_check_pdf {pdf}")
    finally:
        if args.keep_temp:
            print(f"temp {tmp_root}")
        else:
            shutil.rmtree(tmp_root, ignore_errors=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
