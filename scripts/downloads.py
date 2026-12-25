#!/usr/bin/env python3
"""Keeps how often each version of Karb was downloaded. GitHub counts that by itself, but only knows the sum up to now.

  gh api "repos/MARFIK1/Karb/releases?per_page=100" | python3 scripts/downloads.py <folder>

adds the numbers of today to downloads.csv in that folder, and writes them as a page into README.md. The workflow "Downloads" runs
it once a day and keeps the folder in the branch "stats". Karb itself sends nothing about anybody.
"""
import csv, datetime, json, pathlib, sys

# Downloads that are known to be the author's: each published file is checked once, and then installed on one Mac.
OURS = {"v0.1.0": 1, "v0.1.1": 1, "v0.1.2": 1, "v0.2.0": 1, "v0.3.0": 1}
OURS_LATER = 2


def others(tag, count):
    return max(0, count - OURS.get(tag, OURS_LATER))


def number(tag):
    return [int(p) if p.isdigit() else 0 for p in tag.lstrip("v").split(".")]


def load(file):
    """By day, and then by version."""
    days = {}
    if file.exists():
        for r in csv.DictReader(file.open(encoding="utf-8")):
            days.setdefault(r["date"], {})[r["version"]] = int(r["downloads"])
    return days


def save(file, days):
    with file.open("w", encoding="utf-8", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["date", "version", "downloads"])
        for d in sorted(days):
            for v in sorted(days[d], key=number):
                w.writerow([d, v, days[d][v]])


def total(day):
    return sum(others(v, n) for v, n in day.items())


def page(days):
    dates = sorted(days)
    today, last = dates[-1], days[dates[-1]]

    def since(n):
        """How many came in the last n days, as far as the numbers reach back."""
        start = (datetime.date.fromisoformat(today) - datetime.timedelta(days=n)).isoformat()
        before = [d for d in dates if d <= start] or dates[:1]
        return total(last) - total(days[before[-1]])

    rows = ["| Version · Wersja | Downloads · Pobrania |", "|---|---:|"]
    rows += [f"| {v.lstrip('v')} | {others(v, last[v])} |" for v in sorted(last, key=number, reverse=True)]
    perday = ["| Day · Dzień | New · Nowe | Total · Razem |", "|---|---:|---:|"]
    for i in range(len(dates) - 1, max(-1, len(dates) - 31), -1):
        new = f"+{total(days[dates[i]]) - total(days[dates[i - 1]])}" if i else "–"
        perday.append(f"| {dates[i]} | {new} | {total(days[dates[i]])} |")
    return "\n".join([
        "# Downloads of Karb · Pobrania Karba", "",
        f"**{total(last)}** up to {today} · do {today}", "",
        f"Last 7 days · Ostatnie 7 dni: **{since(7)}**  ",
        f"Last 30 days · Ostatnie 30 dni: **{since(30)}**", "",
        *rows, "", *perday, "",
        "The author's own known downloads are left out. Updates count as well, and GitHub does not say who downloaded. "
        "The exact numbers are in [downloads.csv](downloads.csv).", "",
        "Bez znanych pobrań autora. Aktualizacje też się liczą, a GitHub nie podaje, kto pobierał. "
        "Dokładne liczby są w pliku [downloads.csv](downloads.csv).", ""])


def main():
    folder = pathlib.Path(sys.argv[1])
    releases = json.load(sys.stdin)
    if not isinstance(releases, list) or not releases:
        sys.exit("GitHub sent no releases")
    file = folder / "downloads.csv"
    days = load(file)
    # A version that is gone keeps its last number, so the sum never falls.
    now = dict(days[max(days)]) if days else {}
    for r in releases:
        n = sum(a["download_count"] for a in r["assets"] if a["name"].endswith(".dmg"))
        if not r["draft"]:
            now[r["tag_name"]] = max(n, now.get(r["tag_name"], 0))
    today = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
    days[today] = now
    folder.mkdir(parents=True, exist_ok=True)
    save(file, days)
    (folder / "README.md").write_text(page(days), encoding="utf-8")
    print(f"{today}: {total(now)}")


if __name__ == "__main__":
    main()
