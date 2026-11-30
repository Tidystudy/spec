# Test vectors for record format version 0

These files belong to [record-format.md](../record-format.md). An implementation conforms when it reproduces every vector.

The JSON layout here is for tests only. It is not the file format of a record or of a part.

## Common rules

- Every file is UTF-8 JSON with the keys `specification`, `description` and `vectors`.
- All non-ASCII characters are written as `\u` escapes, so that two texts that look alike can be told apart. A character outside the basic multilingual plane is written as a surrogate pair, as JSON requires.
- A byte string is a string of lowercase hexadecimal digits, two for each byte.
- A tree size and an index are JSON integers, written without a fraction or an exponent. `true` and `false` are not integers.
- No JSON object has the same key twice.
- No vector contains the escape `\u0000`, half of a surrogate pair on its own, or an integer of 2^31 or more. Some JSON readers cannot represent these.
- A cell has `source`, `case`, `variable` and `kind`. `kind` is `"text"` or `"none"`. The key `value` exists only if the kind is `"text"`.
- The random values are not random. They are fixed so that the vectors can be reproduced. A real record must use random values from the operating system.

## Files

| File | Section | Each vector gives | The implementation must |
|---|---|---|---|
| `leaf.json` | 3 | a cell, `random_value`, `leaf_input`, `leaf_hash` | compute `leaf_input` and `leaf_hash` from the cell and the random value |
| `tree.json` | 4 | `tree_size`, `leaf_hashes`, `root_hash` | compute `root_hash` from `leaf_hashes` |
| `order.json` | 5, step 3 | `cells` as pairs of case and variable, and the same pairs as `sorted` | sort `cells` and get `sorted` |
| `record.json` | 5 to 7 | one record as a list of `steps` | apply the steps in order and get every `expect` |
| `part.json` | 8 | a `part` and `valid` | check the part and get `valid` |

## `record.json`

The file holds one vector. Its `steps` apply to one record, in order. The record starts empty.

A step with `"step": "fetch"` or `"step": "import"` has:

- `source` and `cells`: the cells that the fetch delivers, in the order of delivery. A cell here has no `source` key, because the step names the source.
- `random_values`: the random values for the new leaves, in the order in which the leaves are appended.
- `expect.new_leaves`: the leaves that the step appends, each with `index`, `case`, `variable`, `kind`, `value` if present, and `leaf_hash`.
- `expect.tree_size` and `expect.root_hash`: the state of the record after the step.
- `expect.refused`: present and `true` if the step must be refused. Such a step has no `random_values`, and the state after it is the state before it.

`cells` lists only the delivered cells. If a combination of a delivered case and a delivered variable is not in the list, the implementation must add it as a cell of the kind `none`.

A step with `"step": "withdrawal"` has `source` and `case`, and:

- `expect.deleted_indexes`: the indexes of the leaves whose kind, value and random value are deleted, in ascending order.
- `expect.tree_size` and `expect.root_hash`: the state of the record after the step.

`final_leaf_hashes` is the list of all leaf hashes after the last step.

## `part.json`

Each vector has a `part` with `tree_size`, `root_hash`, `leaf_hashes`, `shared_cells` and `earlier_states`. A shared cell has `index`, `source`, `case`, `variable`, `kind`, `value` if present, and `random_value`. An earlier state has `tree_size` and `root_hash`.

`valid` is the result that the check of section 8 must give. A part is also not valid if a byte string in it is not lowercase hexadecimal, or if a field has the wrong JSON type. `note` says what was changed in a part that is not valid. An implementation must reject such a part. It must not stop with an error that it does not handle.

## How the vectors are made and checked

`tools/make_vectors.py` writes the files. `tools/check_vectors.R` reads them and computes everything again. The R script was written from the text of the specification, independent of the Python script. Run both before a release of the specification.
