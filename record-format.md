# Tidystudy record format, version 0 (draft)

- Status: draft. Only the tests of the R package depend on it. It can change without notice.
- Date: 2026-11-30
- Decisions behind it: ADR-0013, ADR-0016, ADR-0028 to ADR-0031 and ADR-0053 in the [handbook](https://github.com/Tidystudy/handbook/tree/main/adr).

This document defines how values become hashes, how hashes form a Merkle tree, how the tree grows, what a withdrawal changes, and how a part is checked. The R package implements it. A separate verifier in Python is planned ([ADR-0005](https://github.com/Tidystudy/handbook/blob/main/adr/0005-separate-python-verifier.md)). The test vectors in `vectors/` are part of this specification. An implementation conforms when it meets every requirement of this text. Reproducing every vector is necessary, not sufficient.

Section 9 lists what version 0 does not define.

## 1. Conventions

- A **byte string** is a sequence of bytes. `a || b` joins two byte strings.
- `0x00` is one byte with that value.
- `u32be(n)` is the integer `n` as 4 bytes, most significant byte first. `n` is at least 0 and less than 2^32.
- `len(x)` is the number of bytes of `x`.
- A **text** is a sequence of Unicode characters (scalar values). It must not contain the character U+0000. Its UTF-8 form must be shorter than 2^32 bytes. An implementation must refuse any other text.
- `utf8(t)` is the text `t` encoded as UTF-8. No normalisation, no trimming, no change of line endings, no byte order mark.
- A tree size and an index are integers of at least 0 and less than 2^63.
- `SHA-256(x)` is the hash function of FIPS 180-4. Its output has 32 bytes.
- In test vectors, a byte string is written in lowercase hexadecimal.
- The words "must" and "must not" mark a requirement. They are written in lowercase. This document does not use the capitalised key words of RFC 2119.

## 2. Cell

A **cell** is what one fetch or import delivers for one case and one variable. A cell has these fields:

| Field | Type | Content |
|---|---|---|
| source | text | The label of the source. The researcher chooses it at the first fetch or import, for example `survey-1`. |
| case | text | The case number as the source delivers it, as text. `017` stays `017`. |
| variable | text | The variable name as the source delivers it. |
| kind | `text` or `none` | `text` if the source delivers a text for this cell, also if the text is empty. `none` if the source delivers nothing for this cell, or delivers JSON `null`. |
| value | text | The delivered text. Present only if the kind is `text`. |

Text fields are compared byte by byte in their UTF-8 form. The letter e with an acute accent as one character (U+00E9) and as two characters (U+0065 U+0301) are different texts.

A missing code such as `-99` is a text like any other.

## 3. Leaf

Each recorded cell has a **random value** of exactly 32 bytes. An implementation must take it from a cryptographically secure generator seeded by the operating system. It must not derive it from the cell, and it must not reuse it. In this specification, the random value is always an input.

```
leaf_input = 0x01                                   format version
          || random_value                           32 bytes
          || u32be(len(utf8(source)))   || utf8(source)
          || u32be(len(utf8(case)))     || utf8(case)
          || u32be(len(utf8(variable))) || utf8(variable)
          || value_part

value_part = 0x01 || u32be(len(utf8(value))) || utf8(value)     if the kind is text
           = 0x00                                               if the kind is none

leaf_hash  = SHA-256(0x00 || leaf_input)
```

The first byte of `leaf_input`, the format version, is called the leaf byte here. Record format version 0 is identified by the leaf byte `0x01`. A change to the bytes of a leaf needs a new version of this document and a new leaf byte. A change elsewhere, for example to the tree, to the order of new cells or to the check of a part, needs a new version of this document and keeps the leaf byte. While version 0 is a draft, it changes without a new version.

Vectors: `vectors/leaf.json`.

## 4. Merkle tree

The tree is the Merkle tree of RFC 9162, section 2.1.1, over the list of leaf hashes. Because `leaf_hash` is `SHA-256(0x00 || leaf_input)`, it is the RFC 9162 leaf hash of `leaf_input`. The tree is identical to the Merkle Tree Hash of RFC 6962, section 2.1.

For a list `H` of `n` leaf hashes, the **root hash** `root(H)` is:

```
n = 0:  root(H) = SHA-256("")                       the hash of the empty byte string
n = 1:  root(H) = H[0]
n > 1:  root(H) = SHA-256(0x01 || root(H[0:k]) || root(H[k:n]))
        where k is the largest power of two that is smaller than n
```

`H[a:b]` is the part of the list from index `a` up to, but not including, index `b`. The first index is 0.

The **tree size** is `n`.

Vectors: `vectors/tree.json`.

## 5. Recording a fetch or import

A record holds an ordered list of leaf hashes. It starts empty. Every fetch or import appends to the list and never changes or removes an entry.

One fetch or import has one source. It delivers a list of cells. The delivered cases are the cases that occur in at least one delivered cell. The delivered variables are the variables that occur in at least one delivered cell. The **cells of the fetch** are every delivered case combined with every delivered variable. A combination without a delivered cell is a cell of the kind `none`.

A fetch must be refused as a whole if it delivers two cells with the same case and variable, a text that is not valid under section 1, or a cell whose kind does not fit its value. A refused fetch changes nothing.

To record a fetch:

1. For each cell, find the last recorded cell with the same source, case and variable.
2. The cell is **new** if no such cell exists, or if its kind or its value differs from that last recorded cell.
3. Sort the new cells by `utf8(case)`, then by `utf8(variable)`. Compare byte strings byte by byte as unsigned numbers. If one byte string is the start of the other, the shorter one comes first.
4. For each new cell, in that order, create a random value, compute the leaf hash and append it to the list.

After the fetch, the record has a new tree size and a new root hash. A fetch without new cells leaves both unchanged. This includes a fetch that delivers no cell at all.

The **index** of a leaf is its position in the list. The first leaf has the index 0.

Vectors: `vectors/order.json`, `vectors/record.json`.

## 6. Earlier states

Let a record have had the tree size `m` and the root hash `r` after some fetch, and let it now hold the list `H` with `n` leaf hashes. Then `m <= n` and `root(H[0:m]) = r`.

Whoever holds `H` can check every earlier root hash in this way.

## 7. Withdrawal

A withdrawal names a source and a case. The implementation deletes the kind, the value and the random value of every recorded cell with that source and case. This includes cells of the kind `none` and cells that a later cell has replaced. It keeps every leaf hash.

A withdrawal that names a source and case without recorded cells, or whose cells are already deleted, changes nothing.

The list of leaf hashes, the tree size and every root hash stay the same.

Vectors: `vectors/record.json`.

## 8. Part

A part shares some recorded cells. In version 0 it carries all leaf hashes of the record.

A part contains:

| Field | Content |
|---|---|
| tree size | `n` |
| root hash | the root hash that the part claims |
| leaf hashes | the list `H` of all `n` leaf hashes, in order |
| shared cells | for each shared cell: its index, source, case, variable, kind, value (if the kind is `text`) and random value |
| earlier states | optional: pairs of a tree size `m` and a root hash `r` that the part claims for earlier states |

To check a part, a verifier must confirm all of the following. If one fails, the part is not valid.

1. The list holds exactly `n` leaf hashes of 32 bytes each.
2. `root(H)` equals the root hash of the part.
3. For each shared cell: the kind is `text` and the cell has a value, or the kind is `none` and the cell has no value. Every text is valid under section 1. The index is at least 0 and less than `n`. The random value has 32 bytes. The leaf hash computed from the cell as in section 3 equals `H[index]`.
4. No index occurs twice among the shared cells.
5. For each earlier state: `m` is at least 0, `m <= n`, and `root(H[0:m]) = r`.

Check 5 shows that the first `m` leaf hashes give the root hash `r`. It does not show that the record ever had this state.

A valid part shows that the shared cells belong to the record with that root hash. It does not show that the part is complete, and it does not show where the root hash comes from. The log and the timestamps connect the root hash to a point in time. Version 0 does not define them.

Vectors: `vectors/part.json`.

## 9. Not defined in version 0

| Topic | Where it is tracked |
|---|---|
| The log: the content and the encoding of an entry, the hash of an entry | [open points](https://github.com/Tidystudy/handbook/blob/main/adr/open-points.md) |
| Timestamps: what is sent to a timestamp service, how a token is stored and checked | [ADR-0047](https://github.com/Tidystudy/handbook/blob/main/adr/0047-rfc-3161-timestamps-without-system-tools.md), [ADR-0048](https://github.com/Tidystudy/handbook/blob/main/adr/0048-timestamp-services-and-renewal.md) |
| Files: the file type of the raw store, of the tree and of a part | [ADR-0033](https://github.com/Tidystudy/handbook/blob/main/adr/0033-raw-store-file-type.md), [ADR-0045](https://github.com/Tidystudy/handbook/blob/main/adr/0045-what-a-reviewer-receives.md) |
| Which value a part shows when an answer changed between fetches | [ADR-0032](https://github.com/Tidystudy/handbook/blob/main/adr/0032-value-in-part-after-change.md) |
| How a source gets its label, and when two sources are the same | [ADR-0036](https://github.com/Tidystudy/handbook/blob/main/adr/0036-linking-several-sources.md) |
| How a fetch turns a delivered number, for example a JSON number, into text | [open points](https://github.com/Tidystudy/handbook/blob/main/adr/open-points.md) |
| Participants with several cases | [ADR-0035](https://github.com/Tidystudy/handbook/blob/main/adr/0035-participant-with-several-cases.md) |
| What a later fetch does with a withdrawn case that the source still delivers | [open points](https://github.com/Tidystudy/handbook/blob/main/adr/open-points.md), [ADR-0057](https://github.com/Tidystudy/handbook/blob/main/adr/0057-what-remains-of-a-withdrawn-case.md) |
| What a withdrawal keeps besides the leaf hash: the source, case and variable labels | [ADR-0057](https://github.com/Tidystudy/handbook/blob/main/adr/0057-what-remains-of-a-withdrawn-case.md) |
| A compact form of a part that does not carry all leaf hashes, with the consistency proof of RFC 9162, section 2.1.4 | [ADR-0053](https://github.com/Tidystudy/handbook/blob/main/adr/0053-part-carries-all-leaf-hashes.md) |
| Dense series such as sensor data | [ADR-0034](https://github.com/Tidystudy/handbook/blob/main/adr/0034-dense-series-such-as-sensor-data.md) |

Until the handling of a withdrawn case is decided, the R package and `tools/make_vectors.py` refuse a fetch that delivers a case that was withdrawn from the same source. No test vector covers it.

The JSON layout of the files in `vectors/` is a layout for tests only. It is not the file format of a record or of a part.

## 10. Security notes

- The prefixes `0x00` for leaves and `0x01` for inner nodes keep a leaf from being read as an inner node. RFC 9162, section 2.1.1, explains why this is needed.
- The length in front of each text field keeps one field from running into the next.
- A leaf hash reveals nothing about its cell as long as the random value is secret and comes from a secure source. Whoever knows the random value can test guesses for the value.
- A part carries all leaf hashes of the record (section 8), so its tree size shows how many cells were recorded. Whoever also knows the tree size after each fetch, for example from the earlier states of a part, can see how many cells were new or changed at each fetch. Within a fetch, the new leaves are sorted by case (section 5, step 3), so the index of a leaf shows near which cases it lies. The values stay hidden as long as the random values are secret.
- After a withdrawal, the leaf hash of a deleted cell can still be matched by anyone who kept a copy of its value and random value, for example in an earlier part.
