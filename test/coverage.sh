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
# until another one throws the count back. bats traced as well writes so
# much of that kind of quoting that most of a run would be lost.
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
