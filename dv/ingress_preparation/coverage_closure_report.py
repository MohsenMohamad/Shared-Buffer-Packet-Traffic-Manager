"""Compare SV registry and checked reports without assigning stimulus coverage."""

from argparse import ArgumentParser
from collections import Counter
import json
from pathlib import Path

PROFILES = ("primary", "small")
CATEGORIES = ("D", "R", "C")
PREFIXES = (
    ("ADM-PREFIX", "reason", "admission_return_batch", ("position", "rank", "outcome", "return_mask")),
    ("ADM-PREFIX", "cursor", "admission_rotation", ("cursor", "position", "port_offset", "first_reject")),
    ("ADM-PREFIX", "queue", "admission_queue_prefix", ("position", "queue_relation", "outcome")),
    ("ADM-PREFIX", "descriptor_supply", "descriptor_population", ("old_available", "prefix_available", "descriptor_return")),
    ("ADM-PREFIX", "cell_supply", "cell_credit_population", ("old_fits", "prefix_fits", "physical_return")),
    ("ADM-PREFIX", "static_limit", "static_limit_boundary", ("outcome", "needed_vs_limit")),
    ("DYN-SHARED", "shape", "protected_credit_boundary", ("minimum_sum", "protection_shape", "shared_room", "comparison")),
    ("DYN-SHARED", "rounding", "alpha_remainder", ("alpha_class", "fractional", "comparison")),
    ("DYN-SHARED", "prefix_compare", "dynamic_prefix_credit", ("earlier_grant_relation", "comparison")),
    ("ECN-CREDIT", "pre_h", "publication_credit_exchange", ("ecn", "enabled", "old_h_vs_threshold", "grant", "tx", "cleanup")),
    ("ECN-CREDIT", "net_credit", "publication_net_credit", ("old_h_vs_threshold", "delta_sign")),
    ("ECN-CREDIT", "cleanup_completion", "publication_credit_exchange", ("old_h_vs_threshold", "physical_on_completion")),
    ("FMT-LIFETIME", "material", "abort_staged_prefix", ("old_written_class", "completed_unwritten", "partial", "write_choice")),
    ("FMT-LIFETIME", "framing", "malformed_service", ("phase", "error_mask")),
    ("FMT-LIFETIME", "drain_order", "abort_cleanup_and_drain", ("phase", "assigned_class", "drain_order")),
    ("FMT-LIFETIME", "finish", "cleanup_completion", ("assigned_class", "deferred")),
    ("WRITE-PUBLISH-RETURN", "overlap", "write_publication_returns", ("write", "publication", "physical_returns", "cleanup_physical")),
    ("CAP-STAGE-STATUS", "status_merge", "status_completion_ring", ("completion_count", "insert", "pop")),
    ("CAP-STAGE-STATUS", "capture", "capture_stage_status", ("old_depth", "pop", "ready", "offer")),
    ("CAP-STAGE-STATUS", "status_depth", "status_completion_ring", ("old_depth",)),
    ("CAP-STAGE-STATUS", "status_insert", "status_completion_ring", ("old_depth",)),
    ("CAP-STAGE-STATUS", "status_pop", "status_completion_ring", ("old_depth",)),
    ("RESET-PHASE", "reuse", "reset_and_reuse", ("interrupted_phase",)),
)
ACTIONS = {(family, kind): (stimulus, axes) for family, kind, stimulus, axes in PREFIXES}
DEFAULTS = {
    "ADM-PREFIX": "admission_boundary",
    "DYN-SHARED": "dynamic_policy_boundary",
    "CAP-STAGE-STATUS": "capture_stage_status",
    "FMT-LIFETIME": "abort_lifetime",
    "WRITE-PUBLISH-RETURN": "write_publication_returns",
    "ECN-CREDIT": "publication_credit_exchange",
    "RESET-PHASE": "reset_and_reuse",
    "BASELINE": "preserved_baseline",
}
EXCLUSION_ARGUMENTS = {
    ("small", "FMT-LIFETIME/material/0/1/1/0"): "coverage-audit.md#small-same-frame-stagedpartial-bound",
    ("small", "FMT-LIFETIME/material/1/1/1/0"): "coverage-audit.md#small-same-frame-stagedpartial-bound",
}


def read_report(path, profile, checked):
    with path.open() as stream:
        rows = [json.loads(line) for line in stream]
    totals = rows.pop()
    if (totals["type"], totals["configuration"], totals["checked"]) != ("summary", profile, checked):
        raise ValueError(f"Wrong summary in {path}")
    by_key = {}
    for entry in rows:
        if (entry["type"], entry["configuration"]) != ("missing" if checked else "required", profile):
            raise ValueError(f"Wrong row provenance in {path}")
        if entry["category"] not in CATEGORIES:
            raise ValueError(f"Unknown category in {path}")
        key = (entry["identity"], entry["category"])
        if key in by_key:
            raise ValueError(f"Duplicate obligation {key}")
        by_key[key] = entry
    actual = Counter(category for _, category in by_key)
    for category in CATEGORIES:
        field = f"{'missing' if checked else 'required'}_{category}"
        if totals[field] != actual[category]:
            raise ValueError(f"Row count disagrees with SV {field} in {path}")
    return by_key


def precondition(entry):
    parts = entry["identity"].split("/")
    family, kind, *values = parts
    stimulus, axes = ACTIONS.get((family, kind), (DEFAULTS[family], ()))
    result = dict(zip(axes, map(int, values), strict=True)) if axes else {"key": "/".join(parts[1:])}
    return {"stimulus_family": stimulus, "preconditions": result}


def render(original, current):
    for index, profile in enumerate(PROFILES):
        filename = f"p{index}"
        rule = read_report(original / f"{filename}-required.jsonl", profile, False)
        missing = read_report(original / f"{filename}-checked.jsonl", profile, True)
        final = read_report(current / f"{filename}-required.jsonl", profile, False)
        outstanding = read_report(current / f"{filename}-checked.jsonl", profile, True)
        if not missing.keys() <= rule.keys() or not outstanding.keys() <= final.keys():
            raise ValueError(f"SV reported an identity outside the registered product for {profile}")
        corrected = final.keys() ^ rule.keys()
        lost = (rule.keys() - missing.keys()) - (final.keys() - outstanding.keys())
        counts = Counter()
        for lookup, field in ((rule, "original_required"), (final, "final_required"),
                              (outstanding, "missing")):
            for entry in lookup.values():
                counts[entry["family"], entry["category"], field] += 1
        for key in sorted(corrected):
            entry = (final if key in final else rule)[key]
            field = "added" if key in final else "excluded"
            counts[entry["family"], entry["category"], field] += 1
            target = precondition(entry)
            if field == "excluded":
                target["reachability_argument"] = EXCLUSION_ARGUMENTS[profile, entry["identity"]]
            yield dict(entry, type="correction", change=field, **target)
        for key in sorted(lost):
            entry = rule[key]
            counts[entry["family"], entry["category"], "lost"] += 1
            yield dict(entry, type="lost", **precondition(entry))
        for key in sorted(outstanding):
            entry = outstanding[key]
            yield dict(entry, type="target", **precondition(entry))
        for family in sorted({entry["family"] for entry in (*rule.values(), *final.values())}):
            for category in CATEGORIES:
                fields = {field: counts[family, category, field] for field in
                          ("original_required", "added", "excluded", "final_required", "missing", "lost")}
                yield dict(type="family_summary", configuration=profile, family=family, category=category,
                           observed=fields["final_required"] - fields["missing"], **fields)


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("original", type=Path)
    parser.add_argument("current", type=Path)
    args = parser.parse_args()
    for row in render(args.original, args.current):
        print(json.dumps(row, sort_keys=True))


if __name__ == "__main__":
    main()
