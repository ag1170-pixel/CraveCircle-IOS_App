#!/usr/bin/env python3
"""Turn the Google Forms export of the SRM KTR food-reel survey into the deck's numbers.

Usage:
    python3 tools/survey/analyze_survey.py docs/swiggy-fft/research/responses.csv

Counts only what is in the file. Keeps SRM KTR students only (Q1 = Yes). Writes summary.md next
to the CSV, plus PNG charts when matplotlib is installed. Never edits the CSV.

Questions are found by their number ("Q3." ...), as written in docs/swiggy-fft/02-Remote-Research-Kit.md.
"""
import csv
import os
import statistics
import sys
from collections import Counter

WEEKLY_OR_MORE = {"Daily", "A few times a week"}
SAVED_MIDPOINT = {"0": 0, "1 to 5": 3, "6 to 15": 10.5, "16 to 30": 23, "More than 30": 35}
ACTED_MIDPOINT = {"None": 0, "1": 1, "2 to 3": 2.5, "4 or more": 4}


def column(headers, number):
    for h in headers:
        if h.strip().startswith(f"Q{number}."):
            return h
    raise SystemExit(f"No column for Q{number}. Are the question titles exactly as in the kit?")


def split_multi(value):
    """Google Forms joins checkbox answers with ', ' (none of our options contain ', ')."""
    return [v.strip() for v in value.split(", ") if v.strip()]


def pct(part, whole):
    return f"{round(100 * part / whole)}%" if whole else "n/a"


def table(counter, total, title, limit=None):
    rows = [f"**{title}** (n = {total})", "", "| Answer | Count | Share |", "|---|---|---|"]
    for answer, n in counter.most_common(limit):
        rows.append(f"| {answer} | {n} | {pct(n, total)} |")
    return "\n".join(rows) + "\n"


def chart(counter, title, path):
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        return False
    items = counter.most_common()[::-1]
    fig, ax = plt.subplots(figsize=(7, 0.45 * len(items) + 1))
    ax.barh([a for a, _ in items], [n for _, n in items], color="#E8562F")
    ax.set_title(title, loc="left", fontsize=11)
    ax.spines[["top", "right"]].set_visible(False)
    for i, (_, n) in enumerate(items):
        ax.text(n, i, f" {n}", va="center", fontsize=9)
    fig.tight_layout()
    fig.savefig(path, dpi=200)
    plt.close(fig)
    return True


def main(path):
    if not os.path.exists(path):
        raise SystemExit(
            f"No file at {path} yet.\n"
            "This runs after people have answered the form:\n"
            "  1. Google Forms > Responses tab > three dots > Download responses (.csv)\n"
            "  2. Unzip it and save the CSV as docs/swiggy-fft/research/responses.csv\n"
            "  3. Run this command again.")
    with open(path, newline="", encoding="utf-8-sig") as f:
        reader = csv.DictReader(f)
        headers = reader.fieldnames or []
        rows = list(reader)
    q = {n: column(headers, n) for n in range(1, 10)}
    total_rows = len(rows)
    rows = [r for r in rows if r[q[1]].strip() == "Yes"]
    n = len(rows)
    if n == 0:
        raise SystemExit("No SRM KTR responses in this file yet.")

    living = Counter(r[q[2]] for r in rows)
    freq = Counter(r[q[3]] for r in rows)
    saved = Counter(r[q[4]] for r in rows)
    acted = Counter(r[q[5]] for r in rows)
    blockers = Counter(b for r in rows for b in split_multi(r[q[6]]))
    action = Counter(r[q[7]] for r in rows)
    shops = Counter(s for r in rows for s in split_multi(r[q[8]]))
    budget = Counter(r[q[9]] for r in rows)

    weekly = sum(freq[a] for a in WEEKLY_OR_MORE)
    savers = [r for r in rows if r[q[4]] not in ("0", "")]
    acted_none = sum(1 for r in savers if r[q[5]] == "None")
    saved_mid = [SAVED_MIDPOINT[r[q[4]]] for r in savers if r[q[4]] in SAVED_MIDPOINT]
    acted_mid = [ACTED_MIDPOINT[r[q[5]]] for r in savers if r[q[5]] in ACTED_MIDPOINT]
    blocker_people = sum(1 for r in rows if split_multi(r[q[6]]))

    by_living = {}
    for r in rows:
        by_living.setdefault(r[q[2]], Counter())[r[q[7]]] += 1

    out_dir = os.path.dirname(os.path.abspath(path))
    lines = [
        "# Survey results (SRM KTR only, generated from the raw export)",
        "",
        f"Source: `{os.path.basename(path)}`. {total_rows} responses in the file, "
        f"{n} from SRM KTR students (the rest screened out by Q1).",
        "",
        "## Headline numbers for the deck",
        "",
        f"- Save or share food videos weekly or more: **{weekly} of {n} ({pct(weekly, n)})**",
        f"- Of those who saved any food video last month, acted on none: "
        f"**{acted_none} of {len(savers)} ({pct(acted_none, len(savers))})**",
    ]
    if saved_mid and acted_mid:
        lines.append(f"- Save-to-plate gap (median of range midpoints): saved about "
                     f"**{statistics.median(saved_mid):g}**, acted on about **{statistics.median(acted_mid):g}** "
                     f"per person last month")
    top3 = ", ".join(f"{b} ({pct(c, blocker_people)})" for b, c in blockers.most_common(3))
    lines += [
        f"- Top blockers (share of people who named any): {top3}",
        f"- Most wanted one-tap action: {action.most_common(1)[0][0]} "
        f"({pct(action.most_common(1)[0][1], n)})",
        f"- Use Swiggy Instamart: **{shops['Swiggy Instamart']} of {n} ({pct(shops['Swiggy Instamart'], n)})**",
        "",
        "Midpoints are a rough summary of ranges; quote the tables below when exact wording matters.",
        "",
        "## Tables",
        "",
        table(living, n, "Q2. Type of stay"),
        table(freq, n, "Q3. How often they save or share food videos"),
        table(saved, n, "Q4. Food videos saved last month"),
        table(acted, n, "Q5. Of those, acted on"),
        table(blockers, blocker_people, "Q6. What stops them (up to 3 each; share of people)"),
        table(action, n, "Q7. One-tap action they'd use most"),
        table(shops, n, "Q8. Where they buy groceries (several each; share of people)"),
        table(budget, n, "Q9. Budget for one recipe, 1 to 2 people"),
        "## Q7 by living situation",
        "",
    ]
    for place, counts in sorted(by_living.items()):
        lines.append(table(counts, sum(counts.values()), place))
    quotes = [r.get(column(headers, 10), "").strip() for r in rows] if any(
        h.strip().startswith("Q10.") for h in headers) else []
    quotes = [x for x in quotes if x]
    if quotes:
        lines += ["## Q10 answers (pick 1 or 2 real quotes for the slide)", ""]
        lines += [f"- {x}" for x in quotes]

    charts = []
    for counter, title, name in ((blockers, "What stops students acting on saved food videos", "blockers.png"),
                                 (action, "One-tap action they'd use most", "action.png"),
                                 (acted, "Saved food videos actually acted on last month", "acted.png")):
        if chart(counter, f"{title} (n = {n}, SRM KTR)", os.path.join(out_dir, name)):
            charts.append(name)
    if charts:
        lines += ["", "Charts: " + ", ".join(charts)]

    summary = os.path.join(out_dir, "summary.md")
    with open(summary, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"{n} SRM KTR responses (of {total_rows}). Wrote {summary}" + (f" and {len(charts)} charts." if charts else "."))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    main(sys.argv[1])
