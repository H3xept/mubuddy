#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Score every answer file of a set and print the tables of the spike as Markdown.

    uv run tools/spike/score.py --set ssv2-ios            # all runners
    uv run tools/spike/score.py --set ssv2-ios --phone    # only screenshots in portrait phone format

A hit is a tap point inside the target box. An answer with no point (an error, or "not on the screen")
is a miss: every target of these sets is on its screen.

For the Jev text runners the script also answers the question of the spike: is there a rule on
`confidence` and `listed` that keeps almost only right answers, and how many targets does it keep?
"""

from __future__ import annotations

import argparse
import math
from collections import defaultdict

from spikelib import Item, load_items, read_jsonl, set_dir

PRECISION_MARK = 0.97  # pass mark 1 of the proposal: 97 % right among the answers that the rule trusts
COVERAGE_MARK = 0.50  # and the rule trusts half of the targets or more


def wilson(k: int, n: int) -> tuple[float, float]:
    """95 % interval of a share, usable for small n and for shares near 0 or 1."""
    if n == 0:
        return 0.0, 1.0
    z, p = 1.96, k / n
    centre = (p + z * z / (2 * n)) / (1 + z * z / n)
    half = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / (1 + z * z / n)
    return max(0.0, centre - half), min(1.0, centre + half)


def share(k: int, n: int) -> str:
    if n == 0:
        return "–"
    low, high = wilson(k, n)
    return f"{100 * k / n:.1f} % ({k}/{n}; {100 * low:.0f}–{100 * high:.0f})"


def quantile(values: list[float], q: float) -> float:
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(q * len(ordered)))]


def auroc(scores_hit: list[float], scores_miss: list[float]) -> float | None:
    """The chance that a right answer has a higher score than a wrong one. 0.5 = the score says nothing."""
    if not scores_hit or not scores_miss:
        return None
    wins = sum((h > m) + 0.5 * (h == m) for h in scores_hit for m in scores_miss)
    return wins / (len(scores_hit) * len(scores_miss))


def latest(path) -> dict[str, dict]:
    """The last answer per id: a second run appends its retries."""
    return {r["id"]: r for r in read_jsonl(path)}


def is_hit(item: Item, r: dict | None) -> bool:
    return bool(r) and r.get("x") is not None and not r.get("abstain") and item.hit(r["x"], r["y"])


def pointing_table(items: list[Item], runs: dict[str, dict[str, dict]]) -> list[str]:
    out = [
        "| Runner | All | Text | Icon | No point | Median s | p90 s |",
        "| --- | --- | --- | --- | --- | --- | --- |",
    ]
    for runner, answers in sorted(runs.items()):
        cells = []
        for kind in (None, "text", "icon"):
            sel = [i for i in items if kind is None or i.kind == kind]
            cells.append(share(sum(is_hit(i, answers.get(i.id)) for i in sel), len(sel)))
        got = [answers[i.id] for i in items if i.id in answers]
        none = sum(1 for i in items if (r := answers.get(i.id)) is None or r.get("x") is None or r.get("abstain"))
        times = [r["latency_s"] for r in got if r.get("latency_s")]
        timing = f"{quantile(times, 0.5):.2f} | {quantile(times, 0.9):.2f}" if times else "– | –"
        out.append(f"| `{runner}` | {' | '.join(cells)} | {none} | {timing} |")
    return out


def jev_text_section(items: list[Item], runner: str, answers: dict[str, dict]) -> list[str]:
    rows = [(i, answers[i.id]) for i in items if i.id in answers and not answers[i.id].get("error")]
    if not rows:
        return []
    n = len(rows)
    out = [f"### `{runner}`: which answers can the loop trust?", ""]

    covered = [(i, r) for i, r in rows if r["covered"]]
    out.append(f"- The text list holds the target for {share(len(covered), n)} of the targets.")
    out.append(f"- When the list holds the target, Jev picks it for {share(sum(is_hit(i, r) for i, r in covered), len(covered))}.")
    for kind in ("text", "icon"):
        sel = [(i, r) for i, r in rows if i.kind == kind]
        out.append(f"- {kind} targets: list holds {share(sum(r['covered'] for _, r in sel), len(sel))}, tap hits {share(sum(is_hit(i, r) for i, r in sel), len(sel))}.")
    with_point = [(i, r) for i, r in rows if r.get("x") is not None]
    for key in ("confidence", "listed"):
        a = auroc([r[key] for i, r in with_point if is_hit(i, r)], [r[key] for i, r in with_point if not is_hit(i, r)])
        out.append(f"- `{key}` separates right from wrong with AUROC {a:.3f}." if a is not None else f"- `{key}`: no AUROC.")
    both = auroc(
        [min(r["confidence"], r["listed"]) for i, r in with_point if is_hit(i, r)],
        [min(r["confidence"], r["listed"]) for i, r in with_point if not is_hit(i, r)],
    )
    out.append(f"- The smaller of the two values: AUROC {both:.3f}." if both is not None else "")
    first = [r for _, r in with_point if "chose_first" in r]
    if first:
        out.append(f"- Jev chose the first option in {share(sum(r['chose_first'] for r in first), len(first))} of its answers.")

    out += ["", "Rule: trust the answer when `confidence` ≥ c and `listed` ≥ l.", "", "| c | l | Trusted | Right among the trusted |", "| --- | --- | --- | --- |"]
    grid = [0.0, 0.5, 0.7, 0.8, 0.9, 0.95, 0.98, 0.99]
    best = None
    for c in grid:
        for l in grid:
            kept = [(i, r) for i, r in with_point if r["confidence"] >= c and r["listed"] >= l]
            if not kept:
                continue
            right = sum(is_hit(i, r) for i, r in kept)
            if right / len(kept) >= PRECISION_MARK and (best is None or len(kept) > best[2]):
                best = (c, l, len(kept), right)
            if c == l:
                out.append(f"| {c} | {l} | {share(len(kept), n)} | {share(right, len(kept))} |")
    out.append("")
    if best:
        c, l, kept, right = best
        verdict = "passes" if kept / n >= COVERAGE_MARK else "fails on coverage"
        out.append(
            f"Widest rule with {PRECISION_MARK:.0%} right or more: c = {c}, l = {l}. It trusts {share(kept, n)} "
            f"and {share(right, kept)} of them are right. Pass mark 1 {verdict}. "
            "The rule was chosen on the same answers that it is scored on, so a new set will score lower."
        )
    else:
        out.append(f"No rule on this grid reaches {PRECISION_MARK:.0%} right. Pass mark 1 fails.")
    out.append("")
    return out


def absent_section(items: list[Item], runner: str, present: dict[str, dict], absent: dict[str, dict]) -> list[str]:
    """Compare the answers for the real task with the answers for a task of another screenshot."""
    text = runner.startswith("jev-text")
    key = "listed" if text else "visible"
    # For the text runner a present target counts only when the text list holds it: `listed` must be low otherwise.
    here = [r[key] for i in items if (r := present.get(i.id)) and r.get(key) is not None and (r.get("covered") or not text)]
    gone = [r[key] for i in items if (r := absent.get(i.id)) and r.get(key) is not None]
    out = [f"### `{runner}`: does `{key}` tell a present target from an absent one?", ""]
    if not here or not gone:
        return out + ["No answers to compare.", ""]
    out += [
        f"- {len(here)} answers for a target that is there, {len(gone)} answers for the task of another screenshot.",
        f"- `{key}` separates the two groups with AUROC {auroc(here, gone):.3f}.",
        "",
        f"| `{key}` ≥ | Present targets accepted | Absent targets refused |",
        "| --- | --- | --- |",
    ]
    for t in (0.5, 0.7, 0.8, 0.9, 0.95):
        out.append(f"| {t} | {share(sum(v >= t for v in here), len(here))} | {share(sum(v < t for v in gone), len(gone))} |")
    return out + [""]


def cascade_section(items: list[Item], text_runner: str, text: dict[str, dict], box_runner: str, box: dict[str, dict]) -> list[str]:
    """Score the two-step rule from stored answers: take the text answer when it is trusted, else the Box answer."""
    rows = [i for i in items if i.id in text and i.id in box]
    if not rows:
        return []
    out = [
        f"### `{text_runner}` first, `{box_runner}` for the rest",
        "",
        "The loop takes the text answer when `confidence` ≥ t and `listed` ≥ t. For each other target it takes the Box answer.",
        "",
        "| t | Answered from text | Hit, all | Hit, text | Hit, icon |",
        "| --- | --- | --- | --- | --- |",
    ]
    for t in (0.8, 0.9, 0.95, 0.98, 1.01):
        def from_text(i: Item) -> bool:
            r = text[i.id]
            return r.get("x") is not None and r.get("confidence", 0) >= t and r.get("listed", 0) >= t

        cells = []
        for kind in (None, "text", "icon"):
            sel = [i for i in rows if kind is None or i.kind == kind]
            cells.append(share(sum(is_hit(i, text[i.id] if from_text(i) else box[i.id]) for i in sel), len(sel)))
        label = "Box only" if t > 1 else str(t)
        out.append(f"| {label} | {share(sum(from_text(i) for i in rows), len(rows))} | {' | '.join(cells)} |")
    return out + [""]


def box_trust_section(items: list[Item], runner: str, answers: dict[str, dict]) -> list[str]:
    rows = [(i, r) for i in items if (r := answers.get(i.id)) and r.get("x") is not None and r.get("visible") is not None]
    if not rows:
        return []
    out = [f"### `{runner}`: which answers can the loop trust?", ""]
    for key in ("confidence", "visible"):
        a = auroc([r[key] for i, r in rows if is_hit(i, r)], [r[key] for i, r in rows if not is_hit(i, r)])
        out.append(f"- `{key}` separates right from wrong with AUROC {a:.3f}." if a is not None else f"- `{key}`: no AUROC.")
    out += ["", "Rule: trust the answer when the `confidence` of the box ≥ c.", "", "| c | Trusted | Right among the trusted |", "| --- | --- | --- |"]
    for c in (0.0, 0.3, 0.5, 0.6, 0.7, 0.8, 0.9):
        kept = [(i, r) for i, r in rows if r["confidence"] >= c]
        out.append(f"| {c} | {share(len(kept), len(rows))} | {share(sum(is_hit(i, r) for i, r in kept), len(kept))} |")
    return out + [""]


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--set", required=True)
    p.add_argument("--phone", action="store_true", help="only screenshots that are taller than wide")
    a = p.parse_args()

    items = load_items(a.set)
    if a.phone:
        items = [i for i in items if i.height > i.width]
    found = {path.stem: latest(path) for path in sorted((set_dir(a.set) / "pred").glob("*.jsonl"))}
    ids = {i.id for i in items}
    found = {runner: {k: r for k, r in answers.items() if k in ids} for runner, answers in found.items()}
    absent = {runner.removesuffix("-absent"): answers for runner, answers in found.items() if runner.endswith("-absent")}
    runs = {runner: answers for runner, answers in found.items() if not runner.endswith("-absent")}

    kinds = defaultdict(int)
    for i in items:
        kinds[i.kind] += 1
    scope = "portrait phone screenshots" if a.phone else "all screenshots"
    print(f"## Set `{a.set}`, {scope}: {len(items)} targets ({kinds['text']} text, {kinds['icon']} icon) on {len({i.image for i in items})} images\n")
    print("Each share has its count and its 95 % interval in brackets.\n")
    print("\n".join(pointing_table(items, runs)))
    print()
    for runner, answers in sorted(runs.items()):
        if runner.startswith("jev-text"):
            print("\n".join(jev_text_section(items, runner, answers)))
    for runner, answers in sorted(absent.items()):
        if runner in runs:
            print("\n".join(absent_section(items, runner, runs[runner], answers)))
    if "jev-box" in runs:
        print("\n".join(box_trust_section(items, "jev-box", runs["jev-box"])))
    if "jev-text-accurate" in runs and "jev-box" in runs:
        print("\n".join(cascade_section(items, "jev-text-accurate", runs["jev-text-accurate"], "jev-box", runs["jev-box"])))

    errors = {runner: sum(1 for r in answers.values() if r.get("error")) for runner, answers in runs.items()}
    missing = {runner: sum(1 for i in items if i.id not in answers) for runner, answers in runs.items()}
    problems = [f"`{r}`: {errors[r]} errors, {missing[r]} unanswered" for r in runs if errors[r] or missing[r]]
    if problems:
        print("Incomplete runs: " + "; ".join(problems))


if __name__ == "__main__":
    main()
