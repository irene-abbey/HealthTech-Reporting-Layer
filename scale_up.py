"""scale_up.py: grow the HealthTech clinical extract to a larger size.

The bundle's CSVs are a small sample. This script writes a copy of them that is
FACTOR times larger, with the same structure and the same kinds of problems, so
that a slow design shows. Run it from the repository root:

    python scale_up.py --factor 4           # writes scaled/x4/data/*.csv
    python scale_up.py --factor 12          # 3 times the default

How it grows the data
- specialties, departments and providers are copied once, unchanged: a busier
  network has more patients and visits, not more specialties or doctors.
- patients, encounters, diagnoses, procedures and billing are copied FACTOR
  times. Copy 0 is the sample itself, unchanged. Copy n adds n times an offset
  to every id and to every reference to one, so each copied encounter keeps its
  own copied patient, diagnoses, procedures and bills.
- Each offset is a power of ten above the largest id or reference in the
  sample, so a reference that points at nothing in the sample (an orphan) still
  points at nothing in every copy. Empty values stay empty, and text, codes,
  dates and amounts are copied exactly, so every fault in the sample is
  repeated, not cleaned.

Known side effect: each copy repeats the sample's patient names and dates of
birth under new ids. Checks for duplicate patients belong on the sample, not on
scaled data.

Standard library only: no pandas needed.
"""

import argparse
import csv
from pathlib import Path

COPIED_ONCE = ["specialties", "departments", "providers"]

# table: (its own id column, {reference column: table it points at})
GROWN = {
    "patients": ("patient_id", {}),
    "encounters": ("encounter_id", {"patient_id": "patients"}),
    "diagnoses": ("diagnosis_id", {"encounter_id": "encounters"}),
    "procedures": ("procedure_id", {"encounter_id": "encounters"}),
    "billing": ("billing_id", {"encounter_id": "encounters"}),
}


def read_rows(path):
    with path.open(newline="", encoding="utf-8") as f:
        reader = csv.reader(f)
        header = next(reader)
        return header, list(reader)


def as_int(value):
    """The integer in a cell, or None when it is empty or not a plain integer."""
    value = value.strip()
    if value.lstrip("-").isdigit():
        return int(value)
    return None


def offset_above(largest):
    """The smallest power of ten above the largest value."""
    step = 10
    while step <= largest:
        step *= 10
    return step


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--factor", type=int, default=4,
                        help="how many times larger (default 4)")
    parser.add_argument("--source", type=Path, default=Path("M04_Resources/data"),
                        help="folder holding the sample CSVs")
    parser.add_argument("--out", type=Path, default=None,
                        help="output folder (default scaled/x<factor>/data)")
    args = parser.parse_args()

    if args.factor < 1:
        parser.error("--factor must be 1 or more")
    out = args.out or Path("scaled") / f"x{args.factor}" / "data"
    out.mkdir(parents=True, exist_ok=True)

    tables = {}
    for name in COPIED_ONCE + list(GROWN):
        path = args.source / f"{name}.csv"
        if not path.exists():
            parser.error(f"missing {path}")
        tables[name] = read_rows(path)

    # Each grown table's offset must sit above its own ids and above every
    # reference to it, so orphans stay orphans in every copy.
    largest = {name: 0 for name in GROWN}
    for name, (id_column, references) in GROWN.items():
        header, rows = tables[name]
        id_index = header.index(id_column)
        for row in rows:
            value = as_int(row[id_index])
            if value is not None:
                largest[name] = max(largest[name], value)
        for column, target in references.items():
            index = header.index(column)
            for row in rows:
                value = as_int(row[index])
                if value is not None:
                    largest[target] = max(largest[target], value)
    offsets = {name: offset_above(value) for name, value in largest.items()}

    for name in COPIED_ONCE:
        header, rows = tables[name]
        with (out / f"{name}.csv").open("w", newline="", encoding="utf-8") as f:
            writer = csv.writer(f)
            writer.writerow(header)
            writer.writerows(rows)
        print(f"{name:12} {len(rows):>10,} rows (copied once)")

    for name, (id_column, references) in GROWN.items():
        header, rows = tables[name]
        shifted = {header.index(id_column): name}
        shifted.update({header.index(c): t for c, t in references.items()})
        with (out / f"{name}.csv").open("w", newline="", encoding="utf-8") as f:
            writer = csv.writer(f)
            writer.writerow(header)
            for copy in range(args.factor):
                for row in rows:
                    if copy:
                        row = list(row)
                        for index, target in shifted.items():
                            value = as_int(row[index])
                            if value is not None:
                                row[index] = str(value + copy * offsets[target])
                    writer.writerow(row)
        print(f"{name:12} {len(rows) * args.factor:>10,} rows "
              f"(x{args.factor}, id offset {offsets[name]:,})")

    print(f"Written to {out}")


if __name__ == "__main__":
    main()
