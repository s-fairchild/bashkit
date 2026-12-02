#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/os/bk-bootstrap.sh: the bootstrap itself,
# `import` and the `source`/`.` aliases, os::file_get_absolute_path,
# os::throw, os::source_http, and loading the real bashkit packages.
#
# Nothing here uses the network. os::source_http is tested against stand-ins
# for curl and wget that serve files from ${TEST_WORK}/www and log how they
# were called to the case's own ${TEST_CASE_DIR}/fetch.log.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

load '../../test_helper'

setup_file() {
  common_setup_file

  fixture_write 'app/helper.sh' <<'FIXTURE'
helper_loads=$(( ${helper_loads:-0} + 1 ))
helper_args="$#:$*"
helper_fn() { echo "helper"; }
FIXTURE

  fixture_write 'app/sub/nested.sh' <<'FIXTURE'
import sibling
nested_fn() { echo "nested"; }
FIXTURE

  fixture_write 'app/sub/sibling.sh' <<'FIXTURE'
sibling_loads=$(( ${sibling_loads:-0} + 1 ))
FIXTURE

  fixture_write 'app/only.bash' <<'FIXTURE'
bash_ext=1
FIXTURE

  fixture_write 'app/failing.sh' <<'FIXTURE'
false
FIXTURE

  fixture_write 'app/reimport.sh' <<'FIXTURE'
os::import "${TEST_WORK}/app/helper"
FIXTURE

  fixture_write 'app/cycle-a.sh' <<'FIXTURE'
import cycle-b
cycle_a=1
FIXTURE

  fixture_write 'app/cycle-b.sh' <<'FIXTURE'
import cycle-a
cycle_b=1
FIXTURE

  fixture_write 'app/declares.sh' <<'FIXTURE'
declare plain=1
declare -g global=1
readonly constant=1
assigned=1
FIXTURE

  fixture_write 'app/guarded.sh' <<'FIXTURE'
readonly GUARDED_SOURCED="true"
FIXTURE

  # A consumer script that imports its siblings.
  fixture_write 'app/run.sh' <<'FIXTURE'
. "${TEST_BOOTSTRAP}"
import helper
import ./helper
import sub/nested
echo "loads=${helper_loads} sibling=${sibling_loads} $(helper_fn) $(nested_fn)"
FIXTURE

  fixture_write 'app/run-source.sh' <<'FIXTURE'
. "${TEST_BOOTSTRAP}"
source helper.sh one two
. ./helper.sh
echo "loads=${helper_loads} args=${helper_args}"
FIXTURE

  fixture_write 'app/in-function.sh' <<'FIXTURE'
setup() { . "${TEST_BOOTSTRAP}"; }
setup
import helper
echo "lib=${__bk__lib_path##*/} fd=${__bk__fd_path:+set} $(helper_fn)"
FIXTURE

  fixture_write 'pkg/a.sh' <<'FIXTURE'
pkg_a=1
FIXTURE

  fixture_write 'pkg/b.sh' <<'FIXTURE'
pkg_b=1
FIXTURE

  fixture_write 'badpkg/a.sh' <<'FIXTURE'
bad_a=1
false
FIXTURE

  fixture_write 'badpkg/b.sh' <<'FIXTURE'
bad_b=1
FIXTURE

  fixture_write 'real/dir/r.sh' <<'FIXTURE'
real_loads=$(( ${real_loads:-0} + 1 ))
FIXTURE

  fixture_write 'real/other.sh' <<'FIXTURE'
real_other=1
FIXTURE

  mkdir -p "${TEST_WORK}/emptypkg"
  ln -s real/dir "${TEST_WORK}/link"

  # What the stand-ins for curl and wget serve.
  fixture_write 'www/plain.sh' <<'FIXTURE'
http_plain=$(( ${http_plain:-0} + 1 ))
http_args="$#:$*"
FIXTURE

  fixture_write 'www/noext.sh' <<'FIXTURE'
http_noext=1
FIXTURE

  fixture_write 'www/pkg/parent.sh' <<'FIXTURE'
import rel
http_parent=1
FIXTURE

  fixture_write 'www/pkg/rel.sh' <<'FIXTURE'
http_rel=1
FIXTURE

  fixture_write 'www/pkg/uses-lib.sh' <<'FIXTURE'
import array/contains
FIXTURE

  fixture_write 'www/pkg/sibling.sh' <<'FIXTURE'
. "${BASH_SOURCE[0]%/*}/rel.sh"
http_sibling=1
FIXTURE

  fixture_write 'www/failing.sh' <<'FIXTURE'
http_after=1
false
FIXTURE

  fixture_write 'www/owner/repo/ref/lib/x.sh' <<'FIXTURE'
http_github=1
FIXTURE

  # Logs how it was called to the case's fetch.log, then prints the file
  # under www/ that the URL (its last operand) names, or fails as curl --fail
  # does.
  fixture_write 'stubbin/curl' <<'FIXTURE'
#!/bin/bash
printf '%s\n' "${0##*/} $*" >> "${TEST_CASE_DIR}/fetch.log"
url="${!#}"
file="${TEST_WORK}/www/${url#*://*/}"
[[ -f "${file}" ]] || exit 22
cat "${file}"
FIXTURE
  chmod +x "${TEST_WORK}/stubbin/curl"

  # A PATH with wget and no curl: the stand-in, and the two commands the
  # bootstrap and the stand-in run themselves.
  mkdir -p "${TEST_WORK}/wgetbin"
  cp "${TEST_WORK}/stubbin/curl" "${TEST_WORK}/wgetbin/wget"
  local command command_path
  for command in cat dirname; do
    command_path="$(command -v "${command}")" || return
    ln -s "${command_path}" "${TEST_WORK}/wgetbin/${command}"
  done
}

setup() {
  common_setup
}

teardown() {
  common_teardown
}

#################
### BOOTSTRAP ###
#################

@test "bootstrap: defines import, leaves stdin alone and prints nothing" {
  case_run $'line1\nline2\n' <<'CASE'
. "${TEST_BOOTSTRAP}"
status=$?
read -r next
echo "status=${status} fn=$(declare -F import) next=${next}"
CASE
  assert_success
  assert_output 'status=0 fn=import next=line1'
  refute_stderr
}

@test "bootstrap: imports nothing itself" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
echo "${#__bk_imported_files[@]} $(declare -F array::contains || echo no)"
CASE
  assert_success
  assert_output '0 no'
}

@test "import: records a file under its resolved path" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains
printf '%s\n' "${__bk_imported_files[@]}"
CASE
  assert_success
  assert_output "${TEST_LIB}/array/contains.sh"
}

@test "bootstrap: turns on nounset, errexit and pipefail" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
on=()
for option in nounset errexit pipefail; do
  if [[ -o "${option}" ]]; then
    on+=("${option}")
  fi
done
echo "${on[*]}"
CASE

# PS4 is set explicitly, so that a PS4 exported into the test run's own
# environment doesn't decide the outcome.
# shellcheck disable=SC2016  # the expected output is PS4's unexpanded text
test::case_run "bootstrap: replaces bash's default PS4 and exports it" 0 \
  'exported +(${BASH_SOURCE##*/}:${LINENO}): ${FUNCNAME[0]:+${FUNCNAME[0]}(): }' \
  <<'CASE'
PS4='+ '
. "${TEST_BOOTSTRAP}"
scope=local
if [[ "$(declare -p PS4)" == 'declare -x '* ]]; then
  scope=exported
fi
echo "${scope} ${PS4}"
CASE

# What kcov's bash helper sets before the traced script runs.
# shellcheck disable=SC2016  # the expected output is PS4's unexpanded text
test::case_run 'bootstrap: keeps a PS4 set before it is sourced' 0 \
  'kcov@${BASH_SOURCE}@${LINENO}@' <<'CASE'
PS4='kcov@${BASH_SOURCE}@${LINENO}@'
. "${TEST_BOOTSTRAP}"
echo "${PS4}"
CASE
  assert_success
  assert_output 'nounset errexit pipefail'
}

# Under `make coverage`, xtrace is on in every case, with kcov's PS4. Cases
# that set a PS4 turn xtrace off first, or kcov would see trace lines it
# can't read.
@test "bootstrap: sets its PS4 over bash's default" {
  case_run <<'CASE'
set +x
PS4='+ '
. "${TEST_BOOTSTRAP}"
printf '%s\n' "${PS4}"
CASE
  assert_success
  # shellcheck disable=SC2016  # the PS4 the bootstrap sets, unexpanded
  assert_output '+(${BASH_SOURCE##*/}:${LINENO}): ${FUNCNAME[0]:+${FUNCNAME[0]}(): }'
}

@test "bootstrap: sets its PS4 when none is set" {
  case_run <<'CASE'
set +x
unset -v PS4
. "${TEST_BOOTSTRAP}"
printf '%s\n' "${PS4}"
CASE
  assert_success
  # shellcheck disable=SC2016  # the PS4 the bootstrap sets, unexpanded
  assert_output '+(${BASH_SOURCE##*/}:${LINENO}): ${FUNCNAME[0]:+${FUNCNAME[0]}(): }'
}

@test "bootstrap: keeps a PS4 the caller set" {
  case_run <<'CASE'
set +x
PS4='>> '
. "${TEST_BOOTSTRAP}"
printf '%s\n' "${PS4}"
CASE
  assert_success
  assert_output '>> '
}

@test "bootstrap: sourcing it again does nothing and prints nothing" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
. "${TEST_BOOTSTRAP}"
builtin source "${TEST_BOOTSTRAP}"
import "${TEST_BOOTSTRAP}"
declare -F import > /dev/null
echo done
CASE
  assert_success
  assert_output 'done'
  refute_stderr
}

@test "bootstrap: its guard is read-only once it has succeeded" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
declare -p __bk__bootstrapped
CASE
  assert_success
  assert_output 'declare -r __bk__bootstrapped="true"'
}

@test "bootstrap: sourced inside a function, it keeps its globals" {
  case_run <<'CASE'
bash "${TEST_WORK}/app/in-function.sh"
CASE
  assert_success
  assert_output 'lib=os fd=set helper'
}

@test "bootstrap: sourced by a path with no slash in it" {
  case_run <<'CASE'
cd "${TEST_LIB}/os"
. bk-bootstrap.sh
import array/contains
declare -F array::contains
CASE
  assert_success
  assert_output 'array::contains'
}

@test "bootstrap: with CDPATH exported" {
  case_run <<'CASE'
export CDPATH="${TEST_LIB}:${TEST_WORK}"
cd "${TEST_LIB}" > /dev/null
. os/bk-bootstrap.sh
import array/contains
declare -F array::contains
CASE
  assert_success
  assert_output 'array::contains'
}

@test "bootstrap: defines only its own global variables" {
  case_run <<'CASE'
export LC_ALL=C
before="$(compgen -v)"
. "${TEST_BOOTSTRAP}"
import "${TEST_WORK}/app/helper" "${TEST_WORK}/pkg"
import nope 2> /dev/null || true
comm -13 <(sort <<< "${before}") <(compgen -v | sort) \
  | grep -vE '^(before$|helper_|pkg_|BASH_|FUNCNAME$|PIPESTATUS$|_$)' \
  | xargs
CASE
  assert_success
  assert_output "__bk__bootstrapped __bk__dir_cache __bk__fd_length __bk__fd_path \
__bk__imported_index __bk__lib_path __bk__path __bk__resolved_path \
__bk_imported_files"
}

@test "bootstrap: the working directory and directory stack are left alone" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
pushd /tmp > /dev/null
pushd /usr > /dev/null
before="$(dirs -l)"
import "${TEST_WORK}/app/helper"
import nope 2> /dev/null || true
os::file_get_absolute_path nope 2> /dev/null || true
[[ "$(dirs -l)" == "${before}" ]] && echo same
CASE
  assert_success
  assert_output 'same'
}

##############
### IMPORT ###
##############

# `import` is a function: an alias would not be expanded inside main, which
# is parsed before the bootstrap runs, and the external command would run.
@test "import: works in a function defined before the bootstrap" {
  case_run <<'CASE'
mkdir bin
printf '#!/bin/bash\necho "the external import command ran"\n' > bin/import
chmod +x bin/import
PATH="${PWD}/bin:${PATH}"
main() {
  . "${TEST_BOOTSTRAP}"
  import "${TEST_WORK}/app/helper"
  helper_fn
}
main
CASE
  assert_success
  assert_output 'helper'
}

# A bare name is bashkit's, whatever sits beside the script or in the working
# directory under the same name. ./ names the script's own files.
@test "import: a bare name is bashkit's, ./ is the calling script's" {
  case_run <<'CASE'
mkdir -p mine/array
echo 'echo "the script'"'"'s own file"' > mine/array/contains.sh
cat > mine/run.sh <<'SCRIPT'
. "${TEST_BOOTSTRAP}"
import array/contains
declare -F array::contains
import ./array/contains
SCRIPT
bash mine/run.sh
CASE
  assert_success
  assert_output "$(printf '%s\n' 'array::contains' "the script's own file")"
}

@test "import: a bare name is not looked for in the working directory first" {
  case_run <<'CASE'
mkdir array
echo 'echo "from the working directory"' > array/contains.sh
. "${TEST_BOOTSTRAP}"
import array/contains
declare -F array::contains
import ./array/contains
CASE
  assert_success
  assert_output "$(printf '%s\n' 'array::contains' 'from the working directory')"
}

@test "import: a name bashkit does not have is found beside the script" {
  case_run <<'CASE'
mkdir mine
cp "${TEST_WORK}/app/helper.sh" mine/
cat > mine/run.sh <<'SCRIPT'
. "${TEST_BOOTSTRAP}"
import helper
helper_fn
SCRIPT
bash mine/run.sh
CASE
  assert_success
  assert_output 'helper'
}

@test "import: beside the calling script, from another directory" {
  case_run <<'CASE'
bash "${TEST_WORK}/app/run.sh"
CASE
  assert_success
  assert_output 'loads=1 sibling=1 helper nested'
  refute_stderr
}

@test "import: the calling script was run by a name with no slash" {
  case_run <<'CASE'
cd "${TEST_WORK}/app"
bash run.sh
CASE
  assert_success
  assert_output 'loads=1 sibling=1 helper nested'
}

@test "import: in the working directory" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
cd "${TEST_WORK}"
import app/helper
helper_fn
CASE
  assert_success
  assert_output 'helper'
}

@test "import: an absolute path, and the .sh and .bash extensions" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import "${TEST_WORK}/app/helper.sh" "${TEST_WORK}/app/only"
echo "${helper_loads} ${bash_ext}"
CASE
  assert_success
  assert_output '1 1'
}

@test "import: a bashkit file and a bashkit directory by name" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains array
declare -F array::contains
CASE
  assert_success
  assert_output 'array::contains'
}

@test "import: one file under several spellings loads once" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import "${TEST_WORK}/app/helper" "${TEST_WORK}/app/sub/../helper.sh" \
  "${TEST_WORK}/app/./helper"
cd "${TEST_WORK}/app"
import helper ./helper.sh sub/../helper
echo "${helper_loads}"
CASE
  assert_success
  assert_output '1'
}

@test "import: a symlinked directory leads to the same file" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import "${TEST_WORK}/real/dir/r" "${TEST_WORK}/link/r"
echo "${real_loads}"
CASE
  assert_success
  assert_output '1'
}

# The resolved directories are cached. A relative one must not be found in
# the cache again after the working directory has changed.
@test "import: a relative path is resolved again after a cd" {
  case_run <<'CASE'
mkdir -p one/same two/same
echo 'which=one' > one/same/x.sh
echo 'which=two' > two/same/x.sh
. "${TEST_BOOTSTRAP}"
cd one
import same/x
first="${which}"
cd ../two
import same/x
echo "${first} ${which}"
CASE
  assert_success
  assert_output 'one two'
}

@test "import: a directory name with spaces, brackets and quotes" {
  case_run <<'CASE'
dir="a b]c[d\$e'f\"g"
mkdir "${dir}"
echo 'odd=$(( ${odd:-0} + 1 ))' > "${dir}/x.sh"
. "${TEST_BOOTSTRAP}"
import "${PWD}/${dir}/x" "${PWD}/${dir}/./x.sh"
echo "${odd} ${#__bk_imported_files[@]}"
CASE
  assert_success
  assert_output '1 1'
}

@test "import: a directory sources every .sh file in it" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import "${TEST_WORK}/pkg"
echo "${pkg_a} ${pkg_b}"
CASE
  assert_success
  assert_output '1 1'
}

@test "import: a directory with no .sh files is not found" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
status=0
import "${TEST_WORK}/emptypkg" 2> /dev/null || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output 'status=1'
}

@test "import: files that import each other" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import "${TEST_WORK}/app/cycle-a"
echo "${cycle_a} ${cycle_b}"
CASE
  assert_success
  assert_output '1 1'
}

@test "import: os::import in a sourced file does not reload" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import "${TEST_WORK}/app/helper"
source "${TEST_WORK}/app/reimport.sh"
echo "${helper_loads}"
CASE
  assert_success
  assert_output '1'
}

@test "import: without operands the file sees none" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set -- outer
import "${TEST_WORK}/app/helper"
echo "${helper_args}"
CASE
  assert_success
  assert_output '0:'
}

@test "import: what is missing returns 1, records nothing and is reported" {
  case_run $'line1\n' <<'CASE'
. "${TEST_BOOTSTRAP}"
status=0
import nope/missing || status=$?
read -r next
echo "status=${status} recorded=${#__bk_imported_files[@]} next=${next}"
CASE
  assert_success
  assert_output 'status=1 recorded=0 next=line1'
  assert_stderr_line --regexp \
    '^os::import_one\(\) - Exception: Cannot import nope/missing$'
}

@test "import: an empty name is an error and is reported" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
status=0
import '' || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line --regexp \
    '^os::import_one\(\) - Exception: lib_path=[$]1 cannot be empty\.$'
}

@test "import: stops at the first name that fails" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
status=0
import nope "${TEST_WORK}/app/helper" 2> /dev/null || status=$?
echo "status=${status} loads=${helper_loads:-0}"
CASE
  assert_success
  assert_output 'status=1 loads=0'
}

@test "import: a failure ends an errexit script" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import nope
echo "still running"
CASE
  assert_failure 1
  assert_output ''
}

@test "import: a name is not searched for in the root directory" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
status=0
import etc/os-release 2> /dev/null || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output 'status=1'
}

# errexit stays in force inside an imported file, even under `||`: see
# os::wrap_source.
@test "import: errexit on, a failing command in the file ends the shell" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
echo before
import "${TEST_WORK}/app/failing" || echo "handled"
echo "still running"
CASE
  assert_failure 1
  assert_output 'before'
}

@test "import: errexit off, a file that fails returns 2 and is forgotten" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
import "${TEST_WORK}/app/failing" 2> err
first=$?
recorded=${#__bk_imported_files[@]}
import "${TEST_WORK}/app/failing.sh" 2> /dev/null
again=$?
exceptions="$(grep -c 'Exception:' err)"
reported="$(grep -c "^os::wrap_source() - Exception: Unable to load ${TEST_WORK}/app/failing.sh$" err)"
echo "first=${first} recorded=${recorded} again=${again} exceptions=${exceptions} ${reported/1/reported}"
CASE
  assert_success
  assert_output 'first=2 recorded=0 again=2 exceptions=1 reported'
}

@test "import: errexit off, a directory stops at the file that fails" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
import "${TEST_WORK}/badpkg" 2> /dev/null
echo "status=$? b=${bad_b:-unset}"
CASE
  assert_success
  assert_output 'status=2 b=unset'
}

####################
### source and . ###
####################

@test "source: reloads, and resolves beside the calling script" {
  case_run <<'CASE'
bash "${TEST_WORK}/app/run-source.sh"
CASE
  assert_success
  assert_output 'loads=2 args=0:'
}

@test "source: operands reach the file" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
source "${TEST_WORK}/app/helper.sh" one two
echo "${helper_args}"
CASE
  assert_success
  assert_output '2:one two'
}

@test "source: a process substitution" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
source <(echo 'echo "from-pipe $1"') arg
CASE
  assert_success
  assert_output 'from-pipe arg'
}

@test "source: /dev/stdin" {
  case_run $'echo from-stdin\n' <<'CASE'
. "${TEST_BOOTSTRAP}"
. /dev/stdin
CASE
  assert_success
  assert_output 'from-stdin'
}

@test "source: a file it loaded is not loaded again by import" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
source "${TEST_WORK}/app/helper.sh"
import "${TEST_WORK}/app/helper"
echo "${helper_loads}"
CASE
  assert_success
  assert_output '1'
}

# A copy of the absolute path under the working directory must not be found
# in place of the file itself.
@test "source: an absolute path is not looked for in the working directory" {
  case_run <<'CASE'
mkdir -p "mirror${TEST_WORK}/app"
echo 'echo MIRROR' > "mirror${TEST_WORK}/app/helper.sh"
cat > mirror/run.sh <<'SCRIPT'
. "${TEST_BOOTSTRAP}"
source "${TEST_WORK}/app/helper.sh"
echo "${helper_loads}"
SCRIPT
cd mirror
bash run.sh
CASE
  assert_success
  assert_output '1'
}

##################################
### os::file_get_absolute_path ###
##################################

@test "absolute path: of a relative path" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
cd "${TEST_WORK}"
os::file_get_absolute_path app/helper.sh
CASE
  assert_success
  assert_output "${TEST_WORK}/app/helper.sh"
}

@test "absolute path: of a bare file name" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
cd "${TEST_WORK}/app"
os::file_get_absolute_path helper.sh
CASE
  assert_success
  assert_output "${TEST_WORK}/app/helper.sh"
}

@test "absolute path: of an absolute path with .." {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
os::file_get_absolute_path "${TEST_WORK}/app/sub/../helper.sh"
CASE
  assert_success
  assert_output "${TEST_WORK}/app/helper.sh"
}

@test "absolute path: a symlinked directory is resolved" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
os::file_get_absolute_path "${TEST_WORK}/link/r.sh"
CASE
  assert_success
  assert_output "${TEST_WORK}/real/dir/r.sh"
}

# link is a symlink to real/dir, so link/.. is real/ and not the directory
# that holds the link.
@test "absolute path: .. after a symlinked directory follows the link" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
os::file_get_absolute_path "${TEST_WORK}/link/../other.sh"
CASE
  assert_success
  assert_output "${TEST_WORK}/real/other.sh"
}

@test "absolute path: doubled and trailing slashes, and . components" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
os::file_get_absolute_path "${TEST_WORK}//app/./sub/..//helper.sh"
CASE
  assert_success
  assert_output "${TEST_WORK}/app/helper.sh"
}

@test "absolute path: from a working directory reached through a symlink" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
cd "${TEST_WORK}/link"
os::file_get_absolute_path r.sh
CASE
  assert_success
  assert_output "${TEST_WORK}/real/dir/r.sh"
}

@test "absolute path: a missing file returns 1, prints no path, and is reported" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
status=0
out="$(os::file_get_absolute_path nope.sh)" || status=$?
echo "status=${status} out=${out}"
CASE
  assert_success
  assert_output 'status=1 out='
  assert_stderr_line --regexp \
    '^os::file_get_absolute_path\(\) - Exception: file not found: nope\.sh$'
}

########################
### os::_dir_resolve ###
########################

# Twice over the same list: the second pass is answered from the cache. bash
# keeps a leading // in what pwd prints; os::_dir_resolve doesn't, so that a
# directory has one spelling.
@test "directory: resolves to what cd -P and pwd -P give" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
mkdir -p a/b/c
ln -s a/b short
ln -s short again
checked=(
  / /.. /usr/.. /usr/./bin/.. /bin /tmp //usr///bin/ /usr/bin/.
  "${PWD}" "${PWD}/a/b/c/../.." "${PWD}/a/./b//c/"
  "${PWD}/short" "${PWD}/short/c" "${PWD}/short/.." "${PWD}/again/c/.."
  "${TEST_WORK}/link" "${TEST_WORK}/link/.."
  "/${TEST_WORK}/link" "/${PWD}/short/c"
)
for pass in first second; do
  for checked_dir in "${checked[@]}"; do
    want="$(cd -P -- "${checked_dir}" && pwd -P)"
    if [[ "${want}" == //* ]]; then
      want="${want#/}"
    fi
    os::_dir_resolve "${checked_dir}"
    if [[ "${__bk__resolved_path}" != "${want}" ]]; then
      echo "${pass} pass, ${checked_dir}: got ${__bk__resolved_path}, want ${want}"
      differ=yes
    fi
  done
done
[[ -n "${differ:-}" ]] || echo "all agree"
CASE
  assert_success
  assert_output 'all agree'
}

@test "directory: a relative path is refused" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
status=0
os::_dir_resolve relative/dir || status=$?
echo "status=${status} path=[${__bk__resolved_path}]"
CASE
  assert_success
  assert_output 'status=1 path=[]'
}

# The slow path runs cd in a subshell, which inherits this cd function.
@test "directory: a subshell is used for a symlink and nothing else" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
log="${PWD}/cd.log"
: > "${log}"
cd() { echo called >> "${log}"; builtin cd "$@"; }
import "${TEST_WORK}/app/helper" "${TEST_WORK}/app/sub/../only" \
  "${TEST_WORK}/pkg"
os::file_get_absolute_path "${TEST_WORK}/app/sub/sibling.sh" > /dev/null
echo "without a symlink: $(wc -l < "${log}")"
os::file_get_absolute_path "${TEST_WORK}/link/r.sh" > /dev/null
os::file_get_absolute_path "${TEST_WORK}/link/r.sh" > /dev/null
echo "with a symlink: $(wc -l < "${log}")"
CASE
  assert_success
  assert_output "$(printf '%s\n' 'without a symlink: 0' 'with a symlink: 1')"
}

###########################################
### os::throw and os::print_stack_trace ###
###########################################

@test "throw: names its caller and prints the call stack" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
outer() { inner; }
inner() { os::throw "something broke" "badly"; }
outer 2> err
echo "status=$?"
sed -n 1,2p err
sed -n 's/^  at \([^ ]*\) .*/\1/p' err | xargs
CASE
  assert_success
  assert_output "$(printf '%s\n' 'status=1' \
    'inner() - Exception: something broke badly' \
    'Stack trace (most recent call first):' \
    'os::throw inner outer main')"
}

@test "throw: the frames name the file and line of each call" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
fails() { os::throw "x"; }
fails 2> err
grep -qE "^  at fails \(${BASH_SOURCE[0]}:[0-9]+\)$" err && echo yes
CASE
  assert_success
  assert_output 'yes'
}

@test "throw: r sets the status, and can never make it 0" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
exec 2> /dev/null
statuses=()
r=2 os::throw x; statuses+=("$?")
r=255 os::throw x; statuses+=("$?")
r=256 os::throw x; statuses+=("$?")
r=0 os::throw x; statuses+=("$?")
r=abc os::throw x; statuses+=("$?")
r='1; echo injected' os::throw x; statuses+=("$?")
os::throw x; statuses+=("$?")
# a variable of the calling script that happens to be named r
r=0
os::throw x; statuses+=("$?")
echo "${statuses[*]}"
CASE
  assert_success
  assert_output '2 255 1 1 1 1 1 1'
}

@test "throw: writes through log_error once a logger is loaded" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
log_error() { echo "LOGGED: $1" 1>&2; }
# pipefail is on, and os::throw returns 1
os::throw "via the logger" 2>&1 | sed -n 1p || true
CASE
  assert_success
  assert_output 'LOGGED: main() - Exception: via the logger'
}

# kcov's PS4 expands ${BASH_SOURCE}, which is empty at the top level of
# `bash -c`, and the bootstrap's nounset turns that into an error. The empty
# BASH_ENV keeps kcov out of this one shell under `make coverage`.
@test "throw: at the top level of bash -c, where it has no caller" {
  case_run <<'CASE'
BASH_ENV='' bash -c '. "${TEST_BOOTSTRAP}"; os::throw "no caller" 2>&1 | sed -n 1p || true'
CASE
  assert_success
  assert_output 'main() - Exception: no caller'
}

@test "stack trace: without a message, and returns 0" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
show() { os::print_stack_trace; }
show 2> err
echo "status=$? first=$(sed -n 1p err) frames=$(grep -c '^  at ' err)"
CASE
  assert_success
  assert_output 'status=0 first=Stack trace (most recent call first): frames=2'
}

#######################
### os::source_http ###
#######################

@test "http: imports a URL once, records it, and prints nothing" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
import http://test.invalid/plain.sh http://test.invalid/plain.sh
echo "${http_plain} ${__bk_imported_files[-1]}"
CASE
  assert_success
  assert_output '1 http://test.invalid/plain.sh'
  refute_stderr
}

@test "http: how curl is called" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
os::source_http http://test.invalid/plain.sh 5
cat "${TEST_CASE_DIR}/fetch.log"
CASE
  assert_success
  assert_output 'curl --fail -sL --retry 5 http://test.invalid/plain.sh'
}

@test "http: how wget is called when curl is not installed" {
  case_run <<'CASE'
PATH="${TEST_WORK}/wgetbin"
. "${TEST_BOOTSTRAP}"
import http://test.invalid/plain.sh
echo "${http_plain}"
cat "${TEST_CASE_DIR}/fetch.log"
CASE
  assert_success
  assert_output "$(printf '%s\n' '1' \
    'wget -t 3 -O - -o /dev/null http://test.invalid/plain.sh')"
}

@test "http: a URL with no extension is tried again with .sh" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
import http://test.invalid/noext
echo "${http_noext}"
cat "${TEST_CASE_DIR}/fetch.log"
CASE
  assert_success
  assert_output "$(printf '%s\n' '1' \
    'curl --fail -sL --retry 3 http://test.invalid/noext' \
    'curl --fail -sL --retry 3 http://test.invalid/noext.sh')"
}

@test "http: a URL that ends in .sh is tried once" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
status=0
import http://test.invalid/missing.sh 2> /dev/null || status=$?
echo "status=${status} fetches=$(wc -l < "${TEST_CASE_DIR}/fetch.log")"
CASE
  assert_success
  assert_output 'status=1 fetches=1'
}

@test "http: the github: shorthand" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
import github:owner/repo/ref/lib/x.sh
echo "${http_github}"
cat "${TEST_CASE_DIR}/fetch.log"
CASE
  assert_success
  assert_output "$(printf '%s\n' '1' \
    'curl --fail -sL --retry 3 https://raw.githubusercontent.com/owner/repo/ref/lib/x.sh')"
}

@test "http: with only a URL, the script sees no operands" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
set -- outer
os::source_http http://test.invalid/plain.sh
echo "${http_args}"
CASE
  assert_success
  assert_output '0:'
}

@test "http: operands follow the retry count" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
os::source_http http://test.invalid/plain.sh 1 a b
echo "${http_args}"
CASE
  assert_success
  assert_output '2:a b'
}

@test "http: the retry count must be a number" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
status=0
os::source_http http://test.invalid/plain.sh many 2> /dev/null || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output 'status=1'
}

@test "http: an import in a downloaded file resolves against its URL" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
import http://test.invalid/pkg/parent.sh
echo "${http_parent} ${http_rel}"
CASE
  assert_success
  assert_output '1 1'
}

@test "http: a bare name in a downloaded file is looked for in bashkit" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
import http://test.invalid/pkg/uses-lib.sh
declare -F array::contains
cat "${TEST_CASE_DIR}/fetch.log"
CASE
  assert_success
  assert_output "$(printf '%s\n' 'array::contains' \
    'curl --fail -sL --retry 3 http://test.invalid/pkg/uses-lib.sh')"
}

@test "http: a BASH_SOURCE-relative source in a downloaded file" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
import http://test.invalid/pkg/sibling.sh
echo "${http_sibling} ${http_rel}"
CASE
  assert_success
  assert_output '1 1'
}

@test "http: a failed download returns 1, is reported, and the caller can go on" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
status=0
import http://test.invalid/nope || status=$?
echo "status=${status} recorded=${#__bk_imported_files[@]} handled"
CASE
  assert_success
  assert_output 'status=1 recorded=0 handled'
  assert_stderr_line --regexp \
    '^os::source_http\(\) - Exception: Cannot import http://test\.invalid/nope$'
}

@test "http: a failed download ends an errexit script" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
import http://test.invalid/nope
echo "still running"
CASE
  assert_failure 1
  assert_output ''
}

@test "http: errexit off, a script that fails returns 2 and is forgotten" {
  case_run <<'CASE'
PATH="${TEST_WORK}/stubbin:${PATH}"
. "${TEST_BOOTSTRAP}"
set +e
import http://test.invalid/failing.sh 2> /dev/null
echo "status=$? after=${http_after:-0} recorded=${#__bk_imported_files[@]}"
CASE
  assert_success
  assert_output 'status=2 after=1 recorded=0'
}

########################
### BASHKIT PACKAGES ###
########################

@test "packages: every library directory imports, each file once, without error" {
  require_bash_logger
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
packages=()
for package in "${TEST_LIB}"/*/; do
  package="${package%/}"
  packages+=("${package##*/}")
done
import "${packages[@]}"

missing=0
while IFS= read -r -d '' lib_file; do
  array::contains "${lib_file}" "${__bk_imported_files[@]}" \
    || missing=$(( missing + 1 ))
done < <(find "${TEST_LIB}" -type f -name '*.sh' -print0)
duplicates="$(printf '%s\n' "${__bk_imported_files[@]}" | sort | uniq -d | wc -l)"

recorded=${#__bk_imported_files[@]}
import "${packages[@]}"
echo "missing=${missing} duplicates=${duplicates} reimported=$(( ${#__bk_imported_files[@]} - recorded ))"
CASE
  assert_success
  assert_output 'missing=0 duplicates=0 reimported=0'
  # bash-logger announces its log file on stderr when it starts.
  assert_stderr_lines_match '^Logger: Successfully initialized'
}

@test "packages: the logger and the contract helpers work" {
  require_bash_logger
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils core/boolean-utils
core::bool_is_true yes && printf 'true '
status=0
core::require_operands 1 2> /dev/null || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output 'true status=1'
}

# Compares against sourcing the umbrella files directly, for the packages
# that have one. The empty BASH_ENV keeps kcov out of the two `bash -c`
# shells: see "throw: at the top level of bash -c".
@test "packages: import defines what the umbrella files define" {
  require_bash_logger
  case_run <<'CASE'
umbrellas=()
packages=()
for package in "${TEST_LIB}"/*/; do
  package="${package%/}"
  if [[ -f "${package}/${package##*/}.sh" ]]; then
    umbrellas+=("${package}/${package##*/}.sh")
    packages+=("${package##*/}")
  fi
done
(( ${#umbrellas[@]} )) || { echo "there are no umbrella files"; exit 1; }

names='declare -F | cut -d" " -f3 | grep -vE "^(os::|array::|import$)"
compgen -v | grep -E "^__(BASHKIT|LIB)_"'
# The libraries load their own dependencies with `import`, so the bootstrap
# comes first here too; the umbrella files themselves go through the builtin.
direct="$(BASH_ENV='' bash -c '. "${TEST_BOOTSTRAP}"
for f in "$@"; do builtin source "${f}"; done'"; ${names}" _ \
  "${umbrellas[@]}" | sort)"
imported="$(BASH_ENV='' bash -c '. "${TEST_BOOTSTRAP}"; import "$@"'"; ${names}" _ \
  "${packages[@]}" | sort)"

if [[ -n "${direct}" && "${direct}" == "${imported}" ]]; then
  echo same
else
  diff <(echo "${direct}") <(echo "${imported}")
fi
CASE
  assert_success
  assert_output 'same'
}

#########################
### KNOWN LIMITATIONS ###
#########################
#
# These pin behavior that follows from the design. When the design changes,
# change the expectation with it.

# Imported files are sourced from inside a function (see the file header).
@test "limitation: a plain declare in an imported file is lost" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import "${TEST_WORK}/app/declares"
echo "plain=${plain:-unset} global=${global:-unset} constant=${constant:-unset} assigned=${assigned:-unset}"
CASE
  assert_success
  assert_output 'plain=unset global=1 constant=1 assigned=1'
}

# `import` only knows the files loaded after the bootstrap (see the file
# header). bashkit's libraries survive being loaded again; a file that isn't
# idempotent, like this one, doesn't.
@test "limitation: a file sourced before the bootstrap is loaded again, and one that is not idempotent fails" {
  case_run <<'CASE'
. "${TEST_WORK}/app/guarded.sh"
. "${TEST_BOOTSTRAP}"
import "${TEST_WORK}/app/guarded"
echo "still running"
CASE
  assert_failure 1
  assert_output ''
  assert_stderr_line --partial 'GUARDED_SOURCED: readonly variable'
}

@test "limitation: a bashkit library sourced before it is loaded again harmlessly" {
  case_run <<'CASE'
. "${TEST_LIB}/array/contains.sh"
. "${TEST_BOOTSTRAP}"
import array/contains
array::contains b a b c && echo "still running"
CASE
  assert_success
  assert_output 'still running'
}
