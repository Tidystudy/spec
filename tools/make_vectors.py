"""Writes the test vectors in vectors/ for record-format.md, version 0.

Usage: python tools/make_vectors.py

Python standard library only. The random values in the vectors are not random.
They are derived from a counter so that the vectors are reproducible.
"""
import hashlib
import json
import pathlib

OUT = pathlib.Path(__file__).resolve().parent.parent / "vectors"


def sha256(data: bytes) -> bytes:
    return hashlib.sha256(data).digest()


def u32be(n: int) -> bytes:
    return n.to_bytes(4, "big")


def field(text: str) -> bytes:
    raw = text.encode("utf-8")
    return u32be(len(raw)) + raw


def leaf_input(random_value: bytes, source: str, case: str, variable: str, kind: str, value=None) -> bytes:
    if len(random_value) != 32:
        raise ValueError("a random value has 32 bytes")
    if kind == "text":
        value_part = b"\x01" + field(value)
    else:
        if kind != "none" or value is not None:
            raise ValueError("the kind does not fit the value")
        value_part = b"\x00"
    return b"\x01" + random_value + field(source) + field(case) + field(variable) + value_part


def leaf_hash(*args, **kwargs) -> bytes:
    return sha256(b"\x00" + leaf_input(*args, **kwargs))


def root(hashes) -> bytes:
    n = len(hashes)
    if n == 0:
        return sha256(b"")
    if n == 1:
        return hashes[0]
    k = 1
    while k * 2 < n:
        k *= 2
    return sha256(b"\x01" + root(hashes[:k]) + root(hashes[k:]))


_counter = 0


def test_random_value() -> bytes:
    global _counter
    _counter += 1
    return sha256(f"tidystudy test vector random value {_counter}".encode("utf-8"))


def write(name, description, vectors):
    doc = {"specification": "record-format.md, version 0 (draft)", "description": description, "vectors": vectors}
    text = json.dumps(doc, indent=2, ensure_ascii=True) + "\n"
    (OUT / name).write_text(text, encoding="utf-8", newline="\n")
    print(f"{name}: {len(vectors)} vectors")


def cell_json(cell):
    out = {"case": cell["case"], "variable": cell["variable"], "kind": cell["kind"]}
    if cell["kind"] == "text":
        out["value"] = cell["value"]
    return out


# ---------------------------------------------------------------- leaf.json
def make_leaf():
    cases = [
        ("a number as text", "survey-1", "17", "age", "text", "34"),
        ("empty text", "survey-1", "17", "note", "text", ""),
        ("nothing delivered", "survey-1", "17", "note", "none", None),
        ("a missing code is ordinary text", "survey-1", "17", "Q01", "text", "-99"),
        ("leading zeros in the case and in the value stay", "survey-1", "017", "plz", "text", "01234"),
        ("19 and 19.0 are different texts", "survey-1", "17", "age", "text", "19"),
        ("19 and 19.0 are different texts", "survey-1", "17", "age", "text", "19.0"),
        ("leading and trailing spaces stay", "survey-1", "17", "note", "text", " ok "),
        ("a line break inside the value, CR LF", "survey-1", "17", "note", "text", "line 1\r\nline 2"),
        ("a line break inside the value, LF", "survey-1", "17", "note", "text", "line 1\nline 2"),
        ("e with acute accent as one code point (U+00E9)", "survey-1", "17", "note", "text", "caf\u00e9"),
        ("e with acute accent as two code points (U+0065 U+0301)", "survey-1", "17", "note", "text", "cafe\u0301"),
        ("a character outside the basic multilingual plane (U+1F600)", "survey-1", "17", "note", "text", "\U0001F600"),
        ("non-ASCII text in source, case and variable", "Umfrage-\u00c4", "Fall-\u00df", "Gr\u00f6\u00dfe", "text", "1,80"),
        ("the same cell in another source", "diary-1", "17", "age", "text", "34"),
        ("field borders: variable 'ab' with value 'c'", "survey-1", "17", "ab", "text", "c"),
        ("field borders: variable 'a' with value 'bc'", "survey-1", "17", "a", "text", "bc"),
        ("the text NA is not a missing value", "survey-1", "17", "note", "text", "NA"),
        ("the text null is not the kind none", "survey-1", "17", "note", "text", "null"),
        ("empty case and empty variable are allowed", "survey-1", "", "", "text", "x"),
        ("a value of 300 bytes, so that the length needs its second byte", "survey-1", "17", "note", "text", "abc" * 100),
        ("a value of 70,000 bytes, so that the length needs its third byte", "survey-1", "17", "note", "text", "0123456789" * 7000),
    ]
    vectors = []
    for i, (note, source, case, variable, kind, value) in enumerate(cases, 1):
        rv = test_random_value()
        v = {"id": f"leaf-{i:02d}", "note": note, "source": source, "case": case, "variable": variable, "kind": kind}
        if kind == "text":
            v["value"] = value
        v["random_value"] = rv.hex()
        v["leaf_input"] = leaf_input(rv, source, case, variable, kind, value).hex()
        v["leaf_hash"] = leaf_hash(rv, source, case, variable, kind, value).hex()
        vectors.append(v)
    # the same cell with another random value gives another hash
    rv = bytes(range(32))
    vectors.append({"id": f"leaf-{len(vectors) + 1:02d}", "note": "the cell of leaf-01 with the random value 00 01 ... 1f",
                    "source": "survey-1", "case": "17", "variable": "age", "kind": "text", "value": "34",
                    "random_value": rv.hex(),
                    "leaf_input": leaf_input(rv, "survey-1", "17", "age", "text", "34").hex(),
                    "leaf_hash": leaf_hash(rv, "survey-1", "17", "age", "text", "34").hex()})
    write("leaf.json", "Cells with their random value, leaf input and leaf hash (section 3).", vectors)


# ---------------------------------------------------------------- tree.json
def make_tree():
    vectors = []
    for n in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 15, 16, 17, 33]:
        hashes = [sha256(f"tidystudy tree vector leaf {i}".encode("utf-8")) for i in range(n)]
        vectors.append({"id": f"tree-{n:02d}", "tree_size": n, "leaf_hashes": [h.hex() for h in hashes],
                        "root_hash": root(hashes).hex()})
    write("tree.json", "Lists of leaf hashes with their root hash (section 4). The leaf hashes are arbitrary 32-byte values.", vectors)


# ---------------------------------------------------------------- order.json
def sort_key(cell):
    return (cell["case"].encode("utf-8"), cell["variable"].encode("utf-8"))


def make_order():
    sets = [
        ("numbers as text sort as text: 10 comes before 9",
         [("9", "a"), ("10", "a"), ("1", "a"), ("100", "a"), ("2", "a")]),
        ("upper case comes before lower case, and non-ASCII after ASCII",
         [("1", "b"), ("1", "B"), ("1", "a"), ("1", "\u00e4"), ("1", "Z"), ("1", "z"), ("1", "A")]),
        ("a text that is the start of another comes first, and the empty text comes first of all",
         [("1", "aa"), ("1", "a"), ("1", ""), ("1", "ab"), ("", "a")]),
        ("one code point and two code points for the same letter differ",
         [("1", "\u00e9"), ("1", "e\u0301"), ("1", "f"), ("1", "e")]),
        ("case first, then variable",
         [("b", "1"), ("a", "2"), ("b", "0"), ("a", "10"), ("B", "9")]),
        ("characters outside the basic multilingual plane sort by their UTF-8 bytes, not by UTF-16 units",
         [("1", "\U0001F600"), ("1", "\ufffd"), ("1", "\ue000"), ("1", "z")]),
    ]
    vectors = []
    for i, (note, pairs) in enumerate(sets, 1):
        cells = [{"case": c, "variable": v} for c, v in pairs]
        vectors.append({"id": f"order-{i:02d}", "note": note,
                        "cells": [[c["case"], c["variable"]] for c in cells],
                        "sorted": [[c["case"], c["variable"]] for c in sorted(cells, key=sort_key)]})
    write("order.json", "Pairs of case and variable, as delivered and in the order of section 5, step 3.", vectors)


# -------------------------------------------------------------- record.json
def grid(cases, variables, texts):
    """Every case with every variable. texts maps (case, variable) to a text; missing means kind none."""
    cells = []
    for case in cases:
        for variable in variables:
            if (case, variable) in texts:
                cells.append({"case": case, "variable": variable, "kind": "text", "value": texts[(case, variable)]})
            else:
                cells.append({"case": case, "variable": variable, "kind": "none"})
    return cells


class Record:
    def __init__(self):
        self.hashes = []
        self.leaves = []   # dicts with source, case, variable, kind, value, random_value, or deleted=True
        self.last = {}     # (source, case, variable) -> index

    def fetch(self, source, cells):
        pairs = [(c["case"], c["variable"]) for c in cells]
        if len(set(pairs)) != len(pairs):
            return None
        present = set(pairs)
        # Not defined in version 0 (section 9): a fetch that delivers a case
        # withdrawn from the same source. Refuse it, as the R package does.
        withdrawn = {leaf["case"] for leaf in self.leaves if leaf.get("deleted") and leaf["source"] == source}
        if any(c["case"] in withdrawn for c in cells):
            return None
        cases = list(dict.fromkeys(c["case"] for c in cells))
        variables = list(dict.fromkeys(c["variable"] for c in cells))
        cells = list(cells) + [{"case": c, "variable": v, "kind": "none"}
                               for c in cases for v in variables if (c, v) not in present]
        new = []
        for cell in cells:
            key = (source, cell["case"], cell["variable"])
            if key in self.last:
                old = self.leaves[self.last[key]]
                if old["kind"] == cell["kind"] and old.get("value") == cell.get("value"):
                    continue
            new.append(cell)
        new.sort(key=sort_key)
        added = []
        for cell in new:
            rv = test_random_value()
            h = leaf_hash(rv, source, cell["case"], cell["variable"], cell["kind"], cell.get("value"))
            index = len(self.hashes)
            self.hashes.append(h)
            leaf = {"source": source, "case": cell["case"], "variable": cell["variable"], "kind": cell["kind"],
                    "random_value": rv}
            if cell["kind"] == "text":
                leaf["value"] = cell["value"]
            self.leaves.append(leaf)
            self.last[(source, cell["case"], cell["variable"])] = index
            added.append(index)
        return added

    def withdraw(self, source, case):
        deleted = []
        for index, leaf in enumerate(self.leaves):
            if not leaf.get("deleted") and leaf["source"] == source and leaf["case"] == case:
                self.leaves[index] = {"deleted": True, "source": source, "case": case}
                deleted.append(index)
        return deleted

    def state(self):
        return {"tree_size": len(self.hashes), "root_hash": root(self.hashes).hex()}


def leaf_json(index, leaf, h):
    out = {"index": index, "case": leaf["case"], "variable": leaf["variable"], "kind": leaf["kind"]}
    if leaf["kind"] == "text":
        out["value"] = leaf["value"]
    out["leaf_hash"] = h.hex()
    return out


def make_record():
    rec = Record()
    steps = []
    def fetch_step(kind, source, note, cells):
        global _counter
        start = _counter
        added = rec.fetch(source, cells)
        if added is None:
            steps.append({"step": kind, "note": note, "source": source, "cells": [cell_json(c) for c in cells],
                          "expect": {"refused": True, **rec.state()}})
            return
        randoms = [rec.leaves[i]["random_value"].hex() for i in added]
        if _counter - start != len(added):
            raise RuntimeError("the fetch did not use one random value for each new leaf")
        steps.append({
            "step": kind, "note": note, "source": source,
            "cells": [cell_json(c) for c in cells],
            "random_values": randoms,
            "expect": {"new_leaves": [leaf_json(i, rec.leaves[i], rec.hashes[i]) for i in added], **rec.state()},
        })

    v1 = ["note", "age", "Q01"]
    t1 = {("1", "age"): "34", ("1", "Q01"): "3", ("1", "note"): "",
          ("2", "age"): "19", ("2", "Q01"): "5", ("2", "note"): "caf\u00e9",
          ("10", "age"): "052", ("10", "Q01"): "-99"}
    fetch_step("fetch", "survey-1", "First fetch. Case 10 has no text for the variable note. The cells are delivered unsorted.",
               grid(["2", "10", "1"], v1, t1))
    state1 = rec.state()

    v2 = ["age", "Q01", "note", "Q02"]
    t2 = dict(t1)
    t2[("2", "Q01")] = "4"               # changed answer
    t2[("10", "note")] = "late answer"   # from nothing to text
    t2[("1", "note")] = ""               # unchanged empty text
    t2.update({("11", "age"): "41", ("11", "Q01"): "2", ("11", "note"): "new case",
               ("1", "Q02"): "1", ("11", "Q02"): "1"})
    fetch_step("fetch", "survey-1",
               "Second fetch. Case 11 is new, the variable Q02 is new, one answer of case 2 changed, "
               "and case 10 now has a text for note. Cases 2 and 10 have no text for Q02. Unchanged cells get no leaf.",
               grid(["1", "2", "10", "11"], v2, t2))
    state2 = rec.state()

    fetch_step("fetch", "survey-1", "Third fetch. Nothing changed, so there is no new leaf and the root hash stays.",
               grid(["11", "10", "2", "1"], v2, t2))

    fetch_step("fetch", "survey-1", "A fetch that delivers no cell changes nothing.", [])

    t4 = dict(t2)
    del t4[("11", "note")]               # from a text to nothing
    t4[("11", "Q01")] = ""               # from a text to the empty text
    fetch_step("fetch", "survey-1", "Fourth fetch. For case 11, note is no longer delivered and Q01 is now the empty text.",
               grid(["1", "2", "10", "11"], v2, t4))

    t5 = dict(t4)
    del t5[("11", "Q01")]                # from the empty text to nothing
    fetch_step("fetch", "survey-1", "Fifth fetch. For case 11, Q01 is no longer delivered. The empty text and nothing are different.",
               grid(["1", "2", "10", "11"], v2, t5))

    fetch_step("fetch", "survey-1", "A fetch with the same case and variable twice must be refused. It changes nothing.",
               [{"case": "1", "variable": "age", "kind": "text", "value": "34"},
                {"case": "1", "variable": "age", "kind": "text", "value": "35"}])

    fetch_step("import", "diary-1",
               "Import from a second source that uses the same case numbers. The list has no cell for case 2 and sleep, "
               "so that cell has the kind none.",
               [{"case": "1", "variable": "mood", "kind": "text", "value": "7"},
                {"case": "2", "variable": "mood", "kind": "text", "value": "4"},
                {"case": "1", "variable": "sleep", "kind": "text", "value": "6.5"}])

    steps.append({"step": "withdrawal", "note": "A withdrawal of a case that was never recorded changes nothing.",
                  "source": "survey-1", "case": "99", "expect": {"deleted_indexes": rec.withdraw("survey-1", "99"), **rec.state()}})

    deleted = rec.withdraw("survey-1", "2")
    steps.append({"step": "withdrawal", "note": "Case 2 of survey-1 withdraws. Values and random values of these leaves are deleted. "
                  "Every leaf hash stays. Case 2 of diary-1 is another source and stays.",
                  "source": "survey-1", "case": "2",
                  "expect": {"deleted_indexes": deleted, **rec.state()}})

    steps.append({"step": "withdrawal", "note": "The same withdrawal again changes nothing.",
                  "source": "survey-1", "case": "2", "expect": {"deleted_indexes": rec.withdraw("survey-1", "2"), **rec.state()}})

    doc = {"id": "record-01",
           "note": "One record over several steps. Apply the steps in order. For a fetch or import, take the random values "
                   "in the given order for the new leaves in their sorted order.",
           "steps": steps,
           "final_leaf_hashes": [h.hex() for h in rec.hashes]}
    write("record.json", "A record that grows over fetches and an import, then a withdrawal (sections 5 to 7).", [doc])
    return rec, state1, state2


# ---------------------------------------------------------------- part.json
def make_part(rec, state1, state2):
    final = rec.state()
    hashes = [h.hex() for h in rec.hashes]

    def shared(index):
        leaf = rec.leaves[index]
        out = {"index": index, "source": leaf["source"], "case": leaf["case"], "variable": leaf["variable"],
               "kind": leaf["kind"]}
        if leaf["kind"] == "text":
            out["value"] = leaf["value"]
        out["random_value"] = leaf["random_value"].hex()
        return out

    wanted = [("survey-1", "1", "age"), ("survey-1", "1", "note"), ("survey-1", "10", "age"),
              ("survey-1", "10", "note"), ("survey-1", "10", "Q02"), ("survey-1", "11", "Q01"), ("diary-1", "1", "mood")]
    indexes = [rec.last[key] for key in wanted]

    def base():
        return {"tree_size": final["tree_size"], "root_hash": final["root_hash"], "leaf_hashes": list(hashes),
                "shared_cells": [shared(i) for i in indexes], "earlier_states": [dict(state1), dict(state2)]}

    vectors = [{"id": "part-01", "valid": True,
                "note": "Seven cells from two sources, with the two earlier states of the record.", "part": base()}]
    p = base(); p["earlier_states"] = []
    vectors.append({"id": "part-02", "valid": True, "note": "The same part without earlier states.", "part": p})
    p = base(); p["shared_cells"] = []
    vectors.append({"id": "part-03", "valid": True, "note": "A part that shares no cell is valid.", "part": p})
    p = base(); p["earlier_states"] = [{"tree_size": 0, "root_hash": root([]).hex()}, dict(final)]
    vectors.append({"id": "part-04", "valid": True, "note": "Earlier states with the tree size 0 and with the tree size of the part.", "part": p})
    vectors.append({"id": "part-05", "valid": True, "note": "A part of an empty record.",
                    "part": {"tree_size": 0, "root_hash": root([]).hex(), "leaf_hashes": [], "shared_cells": [],
                             "earlier_states": [{"tree_size": 0, "root_hash": root([]).hex()}]}})

    def bad(note, change):
        p = base()
        change(p)
        vectors.append({"id": f"part-{len(vectors) + 1:02d}", "valid": False, "note": note, "part": p})

    def flip(hex_text):
        return ("0" if hex_text[0] != "0" else "1") + hex_text[1:]

    bad("One value is changed.", lambda p: p["shared_cells"][0].update(value="35"))
    bad("One value has a trailing space added.", lambda p: p["shared_cells"][0].update(value="34 "))
    bad("One random value is changed.", lambda p: p["shared_cells"][2].update(random_value=flip(p["shared_cells"][2]["random_value"])))
    bad("One random value is too short (31 bytes).", lambda p: p["shared_cells"][2].update(random_value=p["shared_cells"][2]["random_value"][:62]))
    bad("An empty text is given as the kind none.", lambda p: (p["shared_cells"][1].pop("value"), p["shared_cells"][1].update(kind="none")))
    bad("The kind none is given as an empty text.", lambda p: p["shared_cells"][4].update(kind="text", value=""))
    bad("The source label of one cell is changed.", lambda p: p["shared_cells"][6].update(source="survey-1"))
    bad("The case of one cell is changed.", lambda p: p["shared_cells"][0].update(case="2"))
    bad("The variable of one cell is changed.", lambda p: p["shared_cells"][0].update(variable="Age"))
    bad("One cell names the index of another leaf.", lambda p: p["shared_cells"][0].update(index=p["shared_cells"][2]["index"]))
    bad("One cell is listed twice.", lambda p: p["shared_cells"].append(dict(p["shared_cells"][0])))
    bad("One index is equal to the tree size.", lambda p: p["shared_cells"][0].update(index=p["tree_size"]))
    bad("One index is negative.", lambda p: p["shared_cells"][0].update(index=-1))
    bad("One leaf hash that belongs to no shared cell is changed.", lambda p: p["leaf_hashes"].__setitem__(5, flip(p["leaf_hashes"][5])))
    bad("The last leaf hash is missing.", lambda p: p["leaf_hashes"].pop())
    bad("Two leaf hashes are swapped.", lambda p: p["leaf_hashes"].__setitem__(slice(3, 5), [p["leaf_hashes"][4], p["leaf_hashes"][3]]))
    bad("The tree size is one too small.", lambda p: p.update(tree_size=p["tree_size"] - 1))
    bad("The root hash is changed.", lambda p: p.update(root_hash=flip(p["root_hash"])))
    bad("The root hash of an earlier state is changed.", lambda p: p["earlier_states"][0].update(root_hash=flip(p["earlier_states"][0]["root_hash"])))
    bad("The tree size of an earlier state is one too large.", lambda p: p["earlier_states"][0].update(tree_size=p["earlier_states"][0]["tree_size"] + 1))
    bad("An earlier state has a negative tree size.", lambda p: p["earlier_states"][0].update(tree_size=-1))
    bad("A cell of the kind none has a value. Its leaf hash would match without the value.", lambda p: p["shared_cells"][4].update(value=""))
    bad("A cell of the kind text has no value.", lambda p: p["shared_cells"][0].pop("value"))
    bad("A cell has an unknown kind.", lambda p: p["shared_cells"][0].update(kind="number"))
    bad("One random value is written in upper case. Its bytes are right.", lambda p: p["shared_cells"][0].update(random_value=p["shared_cells"][0]["random_value"].upper()))
    bad("One leaf hash is written in upper case. Its bytes are right.", lambda p: p["leaf_hashes"].__setitem__(0, p["leaf_hashes"][0].upper()))
    bad("An earlier state is larger than the part.", lambda p: p["earlier_states"].append({"tree_size": p["tree_size"] + 1, "root_hash": p["root_hash"]}))

    write("part.json", "Parts of the record in record.json after its last step, valid and not valid (section 8).", vectors)


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    make_leaf()
    make_tree()
    make_order()
    record, s1, s2 = make_record()
    make_part(record, s1, s2)
