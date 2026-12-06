# shellcheck shell=bash

# The array the nameref operands below default to. `declare -g`, because
# `import` sources this file from inside a function, where a plain `declare`
# would make it local and gone by the time the functions run. Tested with
# `declare -p`, not `[[ -v ]]`, because `-v` is false for an empty array.
if ! declare -p __empty_array >/dev/null 2>&1; then
  declare -gar __empty_array=()
fi
[[ -v __empty_array_ref ]] \
  || readonly __empty_array_ref='__empty_array'
