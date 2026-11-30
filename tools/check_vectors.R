# check_vectors.R
#
# Second, separately written implementation of record-format.md (version 0, draft).
# It reads the test vectors in vectors/ and computes every expected value again
# from the text of the specification.
#
# Usage:   Rscript check_vectors.R <path to the vectors folder>
# Needs:   base R (>= 4.5, for tools::sha256sum(bytes = ...)) and jsonlite.
# Exit:    0 if every vector passes, 1 otherwise.
#
# Readings of the specification that the text leaves open are marked
# "READING:" in the comments below.

suppressPackageStartupMessages(library(jsonlite))


# ---------------------------------------------------------------------------
# Section 1: conventions (bytes, hex, u32be, utf8, SHA-256)
# ---------------------------------------------------------------------------

# Section 1: a byte string in a vector is lowercase hexadecimal.
# Returns NULL (never an error) if `x` is not a single string of an even
# number of lowercase hex digits.
# Uppercase hex digits are not accepted (section 1; README: a part with a
# byte string that is not lowercase hexadecimal is not valid).
hex_to_raw <- function(x) {
  if (!is.character(x) || length(x) != 1L || is.na(x)) return(NULL)
  if (!grepl("^([0-9a-f]{2})*$", x)) return(NULL)
  if (nchar(x) == 0L) return(raw(0))
  pairs <- substring(x, seq(1L, nchar(x) - 1L, by = 2L), seq(2L, nchar(x), by = 2L))
  as.raw(strtoi(pairs, base = 16L))
}

raw_to_hex <- function(bytes) {
  paste(format(as.raw(bytes)), collapse = "")
}

# Section 1: u32be(n), 4 bytes, most significant byte first, 0 <= n < 2^32.
u32be <- function(n) {
  if (!is.numeric(n) || length(n) != 1L || is.na(n) || n < 0 || n >= 2^32 || n != floor(n)) {
    stop("u32be: n must be an integer with 0 <= n < 2^32, got ", format(n))
  }
  n <- as.numeric(n)  # doubles hold every value below 2^32 exactly
  as.raw(c(n %/% 2^24, (n %/% 2^16) %% 256, (n %/% 2^8) %% 256, n %% 256))
}

# Section 1: a text is a sequence of Unicode scalar values without U+0000,
# whose UTF-8 form is shorter than 2^32 bytes. Returns TRUE or FALSE.
# R strings cannot hold U+0000 at all, and validUTF8() rejects encoded
# surrogates. jsonlite, however, silently drops everything from "\u0000" on
# and turns a lone surrogate escape into "?", so such input never reaches
# this function as what it was: read_vectors() refuses those files first.
is_valid_text <- function(t) {
  if (!is.character(t) || length(t) != 1L || is.na(t)) return(FALSE)
  t <- enc2utf8(t)
  if (!validUTF8(t)) return(FALSE)
  length(charToRaw(t)) < 2^32
}

# Section 1: utf8(t). No normalisation, no trimming, no byte order mark.
# jsonlite marks every parsed string as UTF-8; enc2utf8() makes sure of it
# for strings from elsewhere. charToRaw() then gives the bytes unchanged.
utf8 <- function(t) {
  if (!is_valid_text(t)) stop("utf8: not a valid text (section 1)")
  charToRaw(enc2utf8(t))
}

# Section 1: SHA-256 over a byte string, 32 raw bytes back.
sha256 <- function(bytes) {
  hex_to_raw(tools::sha256sum(bytes = as.raw(bytes)))
}

# A text field with its length in front: u32be(len(utf8(t))) || utf8(t).
length_prefixed <- function(t) {
  b <- utf8(t)
  c(u32be(length(b)), b)
}


# ---------------------------------------------------------------------------
# Section 3: leaf
# ---------------------------------------------------------------------------

# Section 3: leaf_input.
# `cell` is a list with source, case, variable, kind and (only if the kind is
# "text") value. `random_value` is a raw vector of exactly 32 bytes.
leaf_input <- function(cell, random_value) {
  if (length(random_value) != 32L) stop("leaf_input: random value must have 32 bytes")
  if (identical(cell[["kind"]], "text")) {
    value_part <- c(as.raw(0x01), length_prefixed(cell[["value"]]))
  } else if (identical(cell[["kind"]], "none")) {
    value_part <- as.raw(0x00)
  } else {
    stop("leaf_input: kind must be \"text\" or \"none\"")
  }
  c(as.raw(0x01),                        # format version
    random_value,                        # 32 bytes
    length_prefixed(cell[["source"]]),
    length_prefixed(cell[["case"]]),
    length_prefixed(cell[["variable"]]),
    value_part)
}

# Section 3: leaf_hash = SHA-256(0x00 || leaf_input).
leaf_hash <- function(cell, random_value) {
  sha256(c(as.raw(0x00), leaf_input(cell, random_value)))
}


# ---------------------------------------------------------------------------
# Section 4: Merkle tree (RFC 9162, section 2.1.1)
# ---------------------------------------------------------------------------

# Section 4: largest power of two that is smaller than n (n > 1).
largest_power_of_two_below <- function(n) {
  k <- 1
  while (k * 2 < n) k <- k * 2
  k
}

# Section 4: root(H). `H` is a list of 32-byte raw vectors.
# H[a:b] in the specification (0-based, b excluded) is H[(a+1):b] in R.
root_hash <- function(H) {
  n <- length(H)
  if (n == 0L) return(sha256(raw(0)))
  if (n == 1L) return(H[[1L]])
  k <- largest_power_of_two_below(n)
  left  <- root_hash(H[1:k])
  right <- root_hash(H[(k + 1):n])
  sha256(c(as.raw(0x01), left, right))
}


# ---------------------------------------------------------------------------
# Section 5: recording a fetch or import
# ---------------------------------------------------------------------------

# Section 5, step 3: compare two byte strings byte by byte as unsigned
# numbers; if one is the start of the other, the shorter comes first.
# Returns -1, 0 or 1. Raw vectors compare as unsigned via as.integer().
compare_bytes <- function(a, b) {
  a <- as.integer(a)
  b <- as.integer(b)
  common <- min(length(a), length(b))
  for (i in seq_len(common)) {
    if (a[i] < b[i]) return(-1L)
    if (a[i] > b[i]) return(1L)
  }
  if (length(a) < length(b)) return(-1L)
  if (length(a) > length(b)) return(1L)
  0L
}

# Section 5, step 3: order of two cells, by utf8(case), then by utf8(variable).
compare_cells <- function(x, y) {
  by_case <- compare_bytes(utf8(x[["case"]]), utf8(y[["case"]]))
  if (by_case != 0L) return(by_case)
  compare_bytes(utf8(x[["variable"]]), utf8(y[["variable"]]))
}

# Section 5, step 3: sort a list of cells. A plain stable insertion sort, so
# that the order depends on compare_cells() alone and not on R's locale.
sort_cells <- function(cells) {
  out <- list()
  for (cell in cells) {
    pos <- length(out) + 1L
    while (pos > 1L && compare_cells(out[[pos - 1L]], cell) > 0L) pos <- pos - 1L
    out <- append(out, list(cell), after = pos - 1L)
  }
  out
}

# A fresh, empty record (section 5: "It starts empty").
# Each entry of `leaves` is a recorded cell: source, case, variable, kind,
# value (if text), random_value, leaf_hash, withdrawn.
new_record <- function() {
  list(leaves = list())
}

record_leaf_hashes <- function(record) {
  lapply(record$leaves, function(l) l[["leaf_hash"]])
}

# Section 5, step 1: index of the last recorded cell with the same source,
# case and variable, or 0 if there is none.
last_recorded_index <- function(record, source, case, variable) {
  for (i in rev(seq_along(record$leaves))) {
    l <- record$leaves[[i]]
    if (identical(l[["source"]], source) && identical(l[["case"]], case) &&
        identical(l[["variable"]], variable)) return(i)
  }
  0L
}

# Section 2: two texts are equal if their UTF-8 bytes are equal.
same_text <- function(a, b) identical(utf8(a), utf8(b))

# Section 5, step 2: is `cell` new compared with the recorded cell `last`?
# Section 9 leaves open what a later fetch does with a withdrawn case.
# READING (only so that the function is total): a cell whose last recorded
# cell was withdrawn is new, because its value cannot be compared. No vector
# tests it.
is_new_cell <- function(cell, last) {
  if (is.null(last)) return(TRUE)
  if (isTRUE(last[["withdrawn"]])) return(TRUE)
  if (!identical(cell[["kind"]], last[["kind"]])) return(TRUE)
  if (identical(cell[["kind"]], "text") && !same_text(cell[["value"]], last[["value"]])) return(TRUE)
  FALSE
}

# Section 5: why a delivered list of cells must be refused, or NULL if it is
# acceptable: a text that is not valid (section 1), a kind that does not fit
# the value (section 2), or the same case and variable twice (section 5).
fetch_problem <- function(delivered) {
  seen <- character(0)
  for (cell in delivered) {
    if (!is_valid_text(cell[["case"]]) || !is_valid_text(cell[["variable"]])) return("case or variable is not a valid text")
    kind <- cell[["kind"]]
    if (identical(kind, "text")) {
      if (!("value" %in% names(cell)) || !is_valid_text(cell[["value"]])) return("kind text without a valid text value")
    } else if (identical(kind, "none")) {
      if ("value" %in% names(cell)) return("kind none with a value")
    } else {
      return("kind is not text or none")
    }
    k <- paste0(raw_to_hex(utf8(cell[["case"]])), ":", raw_to_hex(utf8(cell[["variable"]])))
    if (k %in% seen) return("the same case and variable occur twice")
    seen <- c(seen, k)
  }
  NULL
}

# Section 5: the cells of one fetch are every delivered case combined with
# every delivered variable; a combination without a delivered cell has the
# kind none. `delivered` must already have passed fetch_problem().
complete_cells <- function(delivered) {
  key <- function(case, variable) paste0(raw_to_hex(utf8(case)), ":", raw_to_hex(utf8(variable)))
  by_key <- list()
  cases <- character(0)
  variables <- character(0)
  for (cell in delivered) {
    k <- key(cell[["case"]], cell[["variable"]])
    by_key[[k]] <- cell
    if (!(cell[["case"]] %in% cases)) cases <- c(cases, cell[["case"]])
    if (!(cell[["variable"]] %in% variables)) variables <- c(variables, cell[["variable"]])
  }
  out <- list()
  for (case in cases) for (variable in variables) {
    k <- key(case, variable)
    if (is.null(by_key[[k]])) {
      out[[length(out) + 1L]] <- list(case = case, variable = variable, kind = "none")
    } else {
      out[[length(out) + 1L]] <- by_key[[k]]
    }
  }
  out
}

# Section 5: record one fetch or import.
# `delivered` is a list of cells without source; `random_values` is a list of
# 32-byte raw vectors, consumed in the order in which leaves are appended.
# Returns the new record, the list of appended leaves (with their index) and
# `refused`. A refused fetch returns the record unchanged (section 5).
record_fetch <- function(record, source, delivered, random_values) {
  problem <- if (is_valid_text(source)) fetch_problem(delivered) else "source is not a valid text"
  if (!is.null(problem)) return(list(record = record, appended = list(), refused = TRUE, reason = problem))
  cells <- complete_cells(delivered)

  # Steps 1 and 2: keep the new cells.
  new_cells <- list()
  for (cell in cells) {
    i <- last_recorded_index(record, source, cell[["case"]], cell[["variable"]])
    last <- if (i == 0L) NULL else record$leaves[[i]]
    if (is_new_cell(cell, last)) new_cells[[length(new_cells) + 1L]] <- cell
  }

  # Step 3: sort them.
  new_cells <- sort_cells(new_cells)

  # Step 4: random value, leaf hash, append.
  if (length(random_values) != length(new_cells)) {
    stop("fetch has ", length(new_cells), " new cells but ", length(random_values), " random values")
  }
  appended <- list()
  for (j in seq_along(new_cells)) {
    cell <- new_cells[[j]]
    cell[["source"]] <- source
    cell[["random_value"]] <- random_values[[j]]
    cell[["leaf_hash"]] <- leaf_hash(cell, random_values[[j]])
    cell[["withdrawn"]] <- FALSE
    record$leaves[[length(record$leaves) + 1L]] <- cell
    cell[["index"]] <- length(record$leaves) - 1L      # section 5: first index is 0
    appended[[length(appended) + 1L]] <- cell
  }
  list(record = record, appended = appended, refused = FALSE, reason = "")
}


# ---------------------------------------------------------------------------
# Section 6: earlier states
# ---------------------------------------------------------------------------

# Section 6: does the list H (raw vectors) agree with the earlier state (m, r)?
earlier_state_holds <- function(H, m, r) {
  m <= length(H) && identical(root_hash(H[seq_len(m)]), r)
}


# ---------------------------------------------------------------------------
# Section 7: withdrawal
# ---------------------------------------------------------------------------

# Section 7: delete the value and the random value of every recorded cell with
# this source and case. Leaf hashes stay. Returns the record and the 0-based
# indexes whose value and random value this withdrawal deletes. Cells of the
# kind none and replaced cells are included. Cells deleted by an earlier
# withdrawal are not deleted again and are not listed; a withdrawal without
# such cells changes nothing.
withdraw <- function(record, source, case) {
  deleted <- integer(0)
  for (i in seq_along(record$leaves)) {
    l <- record$leaves[[i]]
    if (identical(l[["source"]], source) && identical(l[["case"]], case) && !isTRUE(l[["withdrawn"]])) {
      l[["value"]] <- NULL
      l[["random_value"]] <- NULL
      l[["withdrawn"]] <- TRUE
      record$leaves[[i]] <- l
      deleted <- c(deleted, i - 1L)
    }
  }
  list(record = record, deleted = deleted)
}


# ---------------------------------------------------------------------------
# Section 8: checking a part
# ---------------------------------------------------------------------------

# Section 1 and README: a tree size or index is a JSON integer, written without
# fraction or exponent, below 2^63.
# jsonlite gives an R integer for such a literal below 2^31 and a double for
# anything written with a fraction or exponent. A larger integer literal also
# arrives as a double, so for values of 2^31 and more this check cannot tell
# 3000000000 from 3e9; it accepts any whole double in [2^31, 2^63).
is_json_integer <- function(x) {
  if (length(x) != 1L || is.na(x)) return(FALSE)
  if (is.integer(x)) return(TRUE)
  is.double(x) && is.finite(x) && x == floor(x) && abs(x) >= 2^31 && abs(x) < 2^63
}

is_single_text <- function(x) is_valid_text(x)

# Section 8, item 3 (form only): a shared cell is well formed: kind text with
# a value or kind none without one, index in range, texts valid (section 1),
# random value of 32 bytes in lowercase hex (README).
# Returns NULL if well formed, otherwise a reason.
shared_cell_problem <- function(cell, n) {
  if (!is.list(cell)) return("shared cell is not an object")
  if (!is_json_integer(cell[["index"]])) return("index is not a JSON integer")
  if (cell[["index"]] < 0 || cell[["index"]] >= n) return("index out of range")
  for (field in c("source", "case", "variable")) {
    if (!is_single_text(cell[[field]])) return(paste(field, "is not a text"))
  }
  kind <- cell[["kind"]]
  if (!is_single_text(kind) || !(kind %in% c("text", "none"))) return("kind is not text or none")
  has_value <- "value" %in% names(cell)
  if (kind == "text" && !(has_value && is_single_text(cell[["value"]]))) return("kind text without a text value")
  if (kind == "none" && has_value) return("kind none with a value")
  rv <- hex_to_raw(cell[["random_value"]])
  if (is.null(rv) || length(rv) != 32L) return("random value is not 32 bytes")
  NULL
}

# Section 8: check a part. Returns list(valid = TRUE/FALSE, reason = text).
# Malformed input is rejected here, never by an R error.
check_part <- function(part) {
  reject <- function(reason) list(valid = FALSE, reason = reason)

  if (!is.list(part)) return(reject("part is not an object"))

  # Tree size n.
  n <- part[["tree_size"]]
  if (!is_json_integer(n) || n < 0) return(reject("tree size is not a JSON integer >= 0"))

  # Item 1: exactly n leaf hashes of 32 bytes each.
  hashes <- part[["leaf_hashes"]]
  if (!is.list(hashes)) return(reject("leaf hashes are not a list"))
  if (length(hashes) != n) return(reject("number of leaf hashes differs from tree size"))
  H <- lapply(hashes, hex_to_raw)
  for (h in H) if (is.null(h) || length(h) != 32L) return(reject("a leaf hash is not 32 bytes"))

  # Item 2: root(H) equals the root hash of the part.
  claimed_root <- hex_to_raw(part[["root_hash"]])
  if (is.null(claimed_root) || length(claimed_root) != 32L) return(reject("root hash is not 32 bytes"))
  if (!identical(root_hash(H), claimed_root)) return(reject("root hash does not match"))

  # Item 3: each shared cell is well formed and hashes to H[index].
  cells <- part[["shared_cells"]]
  if (is.null(cells)) cells <- list()
  if (!is.list(cells)) return(reject("shared cells are not a list"))
  for (cell in cells) {
    problem <- shared_cell_problem(cell, n)
    if (!is.null(problem)) return(reject(problem))
    computed <- leaf_hash(cell, hex_to_raw(cell[["random_value"]]))
    if (!identical(computed, H[[cell[["index"]] + 1L]])) return(reject("leaf hash of a shared cell does not match"))
  }

  # Item 4: no index occurs twice.
  indexes <- vapply(cells, function(cell) as.numeric(cell[["index"]]), numeric(1))
  if (anyDuplicated(indexes)) return(reject("an index occurs twice"))

  # Item 5: each earlier state has m <= n and root(H[0:m]) = r.
  # Earlier states are optional (section 8); a missing key means none.
  states <- part[["earlier_states"]]
  if (is.null(states)) states <- list()
  if (!is.list(states)) return(reject("earlier states are not a list"))
  for (s in states) {
    if (!is.list(s)) return(reject("earlier state is not an object"))
    m <- s[["tree_size"]]
    if (!is_json_integer(m)) return(reject("earlier tree size is not a JSON integer"))
    if (m < 0) return(reject("earlier tree size is negative"))
    if (m > n) return(reject("earlier tree size is larger than the tree size"))
    r <- hex_to_raw(s[["root_hash"]])
    if (is.null(r) || length(r) != 32L) return(reject("earlier root hash is not 32 bytes"))
    if (!earlier_state_holds(H, m, r)) return(reject("earlier root hash does not match"))
  }

  list(valid = TRUE, reason = "")
}


# ---------------------------------------------------------------------------
# Running the vectors
# ---------------------------------------------------------------------------

failures <- character(0)

fail <- function(id, what, expected, actual) {
  failures <<- c(failures, sprintf("  %s: %s\n    expected: %s\n    actual:   %s",
                                   id, what, format(expected), format(actual)))
  FALSE
}

check_equal <- function(id, what, expected, actual) {
  if (identical(expected, actual)) TRUE else fail(id, what, expected, actual)
}

# jsonlite changes two kinds of input silently instead of failing: it cuts a
# string at "\u0000" and turns a lone surrogate escape into "?". Section 1
# says such texts must be refused, but after parsing they can no longer be
# recognised, so a file that contains them is refused here as a whole.
# (The check is deliberately coarse: an escaped backslash followed by
# "u0000" would also trip it.)
read_vectors <- function(folder, file) {
  path <- file.path(folder, file)
  text <- paste(readLines(path, encoding = "UTF-8", warn = FALSE), collapse = "\n")
  lone_surrogate <- "\\\\u[dD][89abAB][0-9a-fA-F]{2}(?!\\\\u[dD][c-fC-F][0-9a-fA-F]{2})|(?<!\\\\u[dD][89abAB][0-9a-fA-F]{2})\\\\u[dD][c-fC-F][0-9a-fA-F]{2}"
  if (grepl("\\\\u0000", text, perl = TRUE) || grepl(lone_surrogate, text, perl = TRUE)) {
    stop(file, ": contains \\u0000 or a lone surrogate, which jsonlite cannot read faithfully")
  }
  fromJSON(path, simplifyVector = FALSE)
}

# One vector runner per file. Each returns TRUE if the vector passes.

run_leaf <- function(v) {
  rv <- hex_to_raw(v[["random_value"]])
  ok1 <- check_equal(v$id, "leaf_input", v[["leaf_input"]], raw_to_hex(leaf_input(v, rv)))
  ok2 <- check_equal(v$id, "leaf_hash", v[["leaf_hash"]], raw_to_hex(leaf_hash(v, rv)))
  ok1 && ok2
}

run_tree <- function(v) {
  H <- lapply(v[["leaf_hashes"]], hex_to_raw)
  ok1 <- check_equal(v$id, "tree_size", v[["tree_size"]], length(H))
  ok2 <- check_equal(v$id, "root_hash", v[["root_hash"]], raw_to_hex(root_hash(H)))
  ok1 && ok2
}

run_order <- function(v) {
  as_cells <- function(pairs) lapply(pairs, function(p) list(case = p[[1]], variable = p[[2]]))
  as_text <- function(cells) paste(vapply(cells, function(c) sprintf("[%s|%s]", c$case, c$variable), ""), collapse = " ")
  got <- sort_cells(as_cells(v[["cells"]]))
  want <- as_cells(v[["sorted"]])
  check_equal(v$id, "sorted", as_text(want), as_text(got)) &&
    check_equal(v$id, "sorted (bytes)", lapply(want, function(c) c(utf8(c$case), utf8(c$variable))),
                lapply(got, function(c) c(utf8(c$case), utf8(c$variable))))
}

describe_leaf <- function(l) {
  sprintf("%d %s|%s|%s|%s %s", as.integer(l[["index"]]), l[["case"]], l[["variable"]], l[["kind"]],
          if (is.null(l[["value"]])) "-" else l[["value"]],
          if (is.raw(l[["leaf_hash"]])) raw_to_hex(l[["leaf_hash"]]) else l[["leaf_hash"]])
}

run_record <- function(v) {
  ok <- TRUE
  record <- new_record()
  states <- list()   # (tree size, root hash) after each step, for section 6
  for (s in seq_along(v[["steps"]])) {
    step <- v[["steps"]][[s]]
    id <- sprintf("%s step %d (%s)", v$id, s, step[["step"]])
    if (step[["step"]] %in% c("fetch", "import")) {
      rvs <- lapply(step[["random_values"]], hex_to_raw)
      before <- record
      res <- record_fetch(record, step[["source"]], step[["cells"]], rvs)
      record <- res$record
      want_refused <- isTRUE(step[["expect"]][["refused"]])
      ok <- check_equal(id, sprintf("refused (reason: %s)", if (res$refused) res$reason else "none"),
                        want_refused, res$refused) && ok
      if (res$refused) {
        # Section 5: a refused fetch changes nothing.
        if (!identical(before, record)) ok <- fail(id, "record after refusal", "unchanged", "changed")
      } else {
        want <- vapply(step[["expect"]][["new_leaves"]], describe_leaf, "")
        got <- vapply(res$appended, describe_leaf, "")
        ok <- check_equal(id, "new_leaves", paste(want, collapse = "; "), paste(got, collapse = "; ")) && ok
      }
    } else if (step[["step"]] == "withdrawal") {
      res <- withdraw(record, step[["source"]], step[["case"]])
      record <- res$record
      want <- as.integer(unlist(step[["expect"]][["deleted_indexes"]]))
      ok <- check_equal(id, "deleted_indexes", want, as.integer(res$deleted)) && ok
      # Section 7: values and random values are gone, hashes are kept.
      for (i in res$deleted) {
        l <- record$leaves[[i + 1L]]
        if (!is.null(l[["value"]]) || !is.null(l[["random_value"]]) || length(l[["leaf_hash"]]) != 32L) {
          ok <- fail(id, sprintf("leaf %d after withdrawal", i), "no value, no random value, hash kept", "not so")
        }
      }
    } else {
      ok <- fail(id, "step type", "fetch, import or withdrawal", step[["step"]])
      next
    }
    H <- record_leaf_hashes(record)
    root <- raw_to_hex(root_hash(H))
    ok <- check_equal(id, "tree_size", step[["expect"]][["tree_size"]], length(H)) && ok
    ok <- check_equal(id, "root_hash", step[["expect"]][["root_hash"]], root) && ok
    states[[length(states) + 1L]] <- list(m = length(H), r = hex_to_raw(root))
  }
  H <- record_leaf_hashes(record)
  ok <- check_equal(v$id, "final_leaf_hashes", unlist(v[["final_leaf_hashes"]]),
                    vapply(H, raw_to_hex, "")) && ok
  # Section 6: every earlier state can be checked against the final list.
  for (st in states) {
    if (!earlier_state_holds(H, st$m, st$r)) {
      ok <- fail(v$id, sprintf("earlier state of size %d (section 6)", st$m), "holds", "does not hold")
    }
  }
  ok
}

run_part <- function(v) {
  res <- check_part(v[["part"]])
  check_equal(v$id, sprintf("valid (reason: %s)", if (res$valid) "none" else res$reason),
              isTRUE(v[["valid"]]), res$valid)
}

# Sanity checks of the JSON round trip that the vectors rely on.
json_round_trip_problems <- function() {
  problems <- character(0)
  x <- fromJSON('{"a":"","b":"NA","c":"null","d":"caf\\u00e9","e":"\\ud83d\\ude00","f":null}',
                simplifyVector = FALSE)
  if (!identical(x[["a"]], "")) problems <- c(problems, "empty string")
  if (!identical(x[["b"]], "NA")) problems <- c(problems, "\"NA\"")
  if (!identical(x[["c"]], "null")) problems <- c(problems, "\"null\"")
  if (!identical(raw_to_hex(utf8(x[["d"]])), "636166c3a9")) problems <- c(problems, "\\u00e9")
  if (!identical(raw_to_hex(utf8(x[["e"]])), "f09f9880")) problems <- c(problems, "surrogate pair")
  if (!("f" %in% names(x)) || !is.null(x[["f"]])) problems <- c(problems, "null value")
  if ("g" %in% names(x)) problems <- c(problems, "missing key")
  problems
}

main <- function(args) {
  if (length(args) != 1L) {
    cat("usage: Rscript check_vectors.R <vectors folder>\n")
    quit(status = 2L)
  }
  folder <- args[[1]]

  rt <- json_round_trip_problems()
  if (length(rt) > 0L) {
    cat("JSON round trip broken for:", paste(rt, collapse = ", "), "\n")
    quit(status = 1L)
  }

  files <- list(
    "leaf.json"   = run_leaf,
    "tree.json"   = run_tree,
    "order.json"  = run_order,
    "record.json" = run_record,
    "part.json"   = run_part
  )
  any_fail <- FALSE
  for (file in names(files)) {
    vectors <- tryCatch(read_vectors(folder, file)[["vectors"]], error = function(e) {
      fail(file, "reading the file", "readable", conditionMessage(e))
      NULL
    })
    if (is.null(vectors)) {
      cat(sprintf("%-12s   not read\n", file))
      any_fail <- TRUE
      next
    }
    pass <- 0L
    failed <- 0L
    for (v in vectors) {
      # An R error inside a runner counts as a failure of that vector, never
      # as a rejected part.
      ok <- tryCatch(files[[file]](v), error = function(e) {
        fail(v[["id"]], "R error", "no error", conditionMessage(e))
      })
      if (isTRUE(ok)) pass <- pass + 1L else failed <- failed + 1L
    }
    cat(sprintf("%-12s %3d pass %3d fail\n", file, pass, failed))
    if (failed > 0L) any_fail <- TRUE
  }
  if (length(failures) > 0L) {
    cat("\nFailures:\n")
    cat(failures, sep = "\n")
    cat("\n")
  }
  quit(status = if (any_fail) 1L else 0L)
}

main(commandArgs(trailingOnly = TRUE))
