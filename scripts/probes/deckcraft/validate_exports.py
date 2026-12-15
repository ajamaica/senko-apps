#!/usr/bin/env python3
"""Independently validate the native-worker QA PPTX without the DeckCraft reader."""
import argparse
import json
import posixpath
import urllib.parse
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("directory", type=Path)
root = parser.parse_args().directory
with zipfile.ZipFile(root / "Presentation.pptx") as package:
    names = set(package.namelist())
    assert package.testzip() is None
    assert {"[Content_Types].xml", "ppt/presentation.xml"} <= names
    for name in names:
        if name.endswith((".xml", ".rels")):
            xml = ET.fromstring(package.read(name))
            if name.endswith(".rels"):
                base = posixpath.dirname(posixpath.dirname(name)) if name != "_rels/.rels" else ""
                for relationship in xml:
                    if relationship.attrib.get("TargetMode") == "External":
                        continue
                    target = urllib.parse.unquote(relationship.attrib["Target"].split("#")[0])
                    resolved = target.lstrip("/") if target.startswith("/") else posixpath.normpath(posixpath.join(base, target))
                    assert resolved in names, (name, resolved)
    ns = {"a": "http://schemas.openxmlformats.org/drawingml/2006/main"}
    slide = ET.fromstring(package.read("ppt/slides/slide1.xml"))
    assert "Assistant 日本語 🙂" in "".join(node.text or "" for node in slide.findall(".//a:t", ns))
    assert len(slide.findall(".//a:tbl", ns)) == 1
    assert any(node.attrib.get("b") == "1" for node in slide.findall(".//a:rPr", ns))
    charts = [name for name in names if name.startswith("ppt/charts/chart") and name.endswith(".xml")]
    assert len(charts) == 1
    chart = ET.fromstring(package.read(charts[0]))
    chart_ns = {"c": "http://schemas.openxmlformats.org/drawingml/2006/chart"}
    values = [node.text for node in chart.findall(".//c:val/c:numRef/c:numCache/c:pt/c:v", chart_ns)]
    if not values:
        values = [node.text for node in chart.findall(".//c:val/c:numLit/c:pt/c:v", chart_ns)]
    assert [float(value) for value in values] == [10, 20, 30]
    notes = ET.fromstring(package.read("ppt/notesSlides/notesSlide1.xml"))
    assert "Project A speaker notes" in "".join(node.text or "" for node in notes.findall(".//a:t", ns))
report = json.loads((root / "result.json").read_text())
assert all(report.values())
report.update(independentPptxXml=True, opcRelationships=True, chartValues=True)
(root / "validated.json").write_text(json.dumps(report, indent=2) + "\n")
print(json.dumps(report))
