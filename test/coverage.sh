#!/bin/bash
#
# What `make coverage` runs under kcov in place of bats: runs its operands
# (bats and bats' own options) with kcov's tracing off, and leaves it to
# test/test_helper.bash to turn tracing back on in the bash processes that
# run the code under test.
#
#   kcov --include-path=local/bin,local/lib/bashkit coverage-report \
#     test/coverage.sh test/vendor/bats-core/bin/bats --recursive test/lib
#
# kcov measures a bash script through xtrace: it hands every bash process a
# helper in BASH_ENV that sets its own PS4 and turns on `set -x`, and reads
# the file and line from each trace line. kcov 43 also keeps count of single
# quotes from one trace line to the next, and the quoting bash uses for some
# strings throws that count off. kcov then drops every line that follows,
# until another one throws the count back. Every traced process writes to
# the same pipe, so one case can cost the coverage of the cases after it.
# bats traced as well writes so much of that kind of quoting that most of a
# run would be lost.
#
# Two kinds of trace line throw the count off: an ANSI-C quoted value with
# an escaped quote ($'...\'...'), which bash uses for a value that has a
# newline and a quote; and a [[ ]] test, whose operands xtrace prints without
# quoting, on a value with a quote. A [[ ]] test on a value with a newline
# has a second effect: kcov 43 prints every line of it after the first as
# the run's own output. So a case compares multi-line text as files, not
# with [[ ]]. kcov's master branch, after 43, fixes the $'...' quoting and
# no longer prints those lines.
#
# So bats runs without the helper, which is kept in
# BASHKIT_TEST_KCOV_BASH_ENV. test_helper.bash's _case_exec passes it back as
# the BASH_ENV of each case, so the case, and every bash process it starts,
# is traced.
#
# kcov names the helper relative to its own working directory when it is
# given a relative output directory (coverage-report/bash-helper.sh), and
# each case runs in a directory of its own, so the path is made absolute
# here. A case that couldn't find the helper would go untraced: its
# coverage lost, and kcov, which reads bats' output only between trace lines,
# left waiting for one with bats blocked behind it.

helper="${BASH_ENV:-}"
if [[ -n "${helper}" && "${helper}" != /* ]]; then
  helper="${PWD}/${helper}"
fi
export BASHKIT_TEST_KCOV_BASH_ENV="${helper}"
unset -v BASH_ENV helper
exec "$@"
