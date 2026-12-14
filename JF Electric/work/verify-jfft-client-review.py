import json
import sys
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile

root = Path(__file__).parent
remaining = "--remaining" in sys.argv
data_file = "jfft-partial-readiness.json" if remaining else "jfft-client-plan.json"
db = {result["label"]: result["rows"] for result in json.loads((root / data_file).read_text())}
xlsx = root / (
    "JF-Electric-Field-Ticket-Remaining-Items.xlsx"
    if remaining else "JF-Electric-Field-Ticket-Cross-Reference-Review.xlsx"
)
ns = {"s": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}
expected = {
    "Review": 13 if remaining else 12,
    "Destination Contracts": len(db["04 Destination contract job ticket and PO readiness"]),
    "PM Jobs": len(db["Client destination PM jobs"]),
    "Contract Scope": len(db["Client contract scope"]),
    "Job Cross-Reference": len(db["Client job cross-references"]),
    "Phase Cross-Reference": len(db["Client phase cross-references"]),
    "Customer POs": len(db["Client blank POs"]) + sum(r["POState"] != "PRESENT" for r in db["Candidate PO setup"]),
    "Pending AR Bills": len(db["Client pending AR bills"]),
}

with ZipFile(xlsx) as archive:
    book = ET.fromstring(archive.read("xl/workbook.xml"))
    styles = ET.fromstring(archive.read("xl/styles.xml"))
    cell_formats = styles.find("s:cellXfs", ns)
    number_formats = {fmt.get("numFmtId"): fmt.get("formatCode") for fmt in styles.findall("s:numFmts/s:numFmt", ns)}
    assert [sheet.get("name") for sheet in book.findall("s:sheets/s:sheet", ns)] == list(expected)
    if "xl/sharedStrings.xml" in archive.namelist():
        strings = [
            "".join(t.text or "" for t in item.findall(".//s:t", ns))
            for item in ET.fromstring(archive.read("xl/sharedStrings.xml"))
        ]
    else:
        strings = []
    for index, (name, row_count) in enumerate(expected.items(), start=1):
        sheet = ET.fromstring(archive.read(f"xl/worksheets/sheet{index}.xml"))
        table = ET.fromstring(archive.read(f"xl/tables/table{index}.xml"))
        assert table.get("ref").startswith("A5:")
        assert table.get("ref").endswith(str(5 + row_count)), (name, table.get("ref"), row_count)
        assert table.find("s:autoFilter", ns) is not None, name
        if name != "Review":
            pane = sheet.find("s:sheetViews/s:sheetView/s:pane", ns)
            assert pane is not None and pane.get("ySplit") == "5", name
        assert not any(c.get("t") == "e" for c in sheet.findall(".//s:c", ns)), name
        if remaining and name == "Review":
            summary = json.loads((root / "jfft-partial-empty-test.json").read_text())[0]["rows"][0]
            ready = sheet.find(".//s:c[@r='B6']", ns)
            assert float(ready.findtext("s:v", namespaces=ns)) == summary["ReadyTickets"] + summary["ReadyPOs"]
        if remaining and name in {"Job Cross-Reference", "Phase Cross-Reference"}:
            for address in ["K6"] if name.startswith("Job") else ["K6", "L6"]:
                cell = sheet.find(f".//s:c[@r='{address}']", ns)
                assert cell is not None and cell.get("s"), (name, address)
                fmt = cell_formats[int(cell.get("s"))].get("numFmtId")
                assert fmt == "49" or number_formats.get(fmt) == "@", (name, address, fmt)
        if name == "Phase Cross-Reference":
            first = sheet.find(".//s:c[@r='C6']", ns)
            assert first.get("t") in {"s", "inlineStr", "str"}, first.attrib
            value = first.findtext("s:v", namespaces=ns)
            value = strings[int(value)] if first.get("t") == "s" else value or first.findtext(".//s:t", namespaces=ns)
            assert value == db["Client phase cross-references"][0]["OldPhase"].strip(), value
        if name == "Pending AR Bills":
            month = sheet.find(".//s:c[@r='B6']", ns)
            assert month.get("t") in {None, "n"}, month.attrib
            assert float(month.findtext("s:v", namespaces=ns)) > 40000
    assert set(expected) and archive.testzip() is None
print("Verified workbook sheet names, source row counts, filters, frozen headings, identifiers, and month types.")
