"""Read BIFF cells for the worker's shared Excel header and column mapper."""
import json
import sys

import xlrd


def cell_value(cell, book):
    """A cell's [number, number format], or its text ("" when empty)."""
    if cell.ctype == xlrd.XL_CELL_NUMBER:
        style = book.xf_list[cell.xf_index]
        return [cell.value, book.format_map[style.format_key].format_str]
    if cell.ctype == xlrd.XL_CELL_DATE:
        return xlrd.xldate_as_datetime(cell.value, book.datemode).isoformat()
    if cell.ctype == xlrd.XL_CELL_BOOLEAN:
        return "true" if cell.value else "false"
    if cell.ctype in (xlrd.XL_CELL_EMPTY, xlrd.XL_CELL_BLANK, xlrd.XL_CELL_ERROR):
        return ""
    return str(cell.value).strip()


book = xlrd.open_workbook(sys.argv[1], on_demand=True, formatting_info=True)
with open(sys.argv[2], "w", encoding="utf-8") as output:
    for name in book.sheet_names():
        for row in book.sheet_by_name(name).get_rows():
            cells = [cell_value(cell, book) for cell in row]
            if any(cell != "" for cell in cells):
                output.write(json.dumps(cells, ensure_ascii=False) + "\n")
        output.write("null\n")
        book.unload_sheet(name)
