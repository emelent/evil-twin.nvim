#!/usr/bin/env fish
# Creates a throwaway Git repository with changes to review and prints its path.
# Used by try-clean.fish and try-appname.fish.

set -l dir (mktemp -d)/evil-twin-sample
mkdir -p $dir/src/core $dir/docs; or exit 1
cd $dir; or exit 1

git init -q -b main; or exit 1
# Only for this repository; your global Git settings are not touched.
git config user.name "Evil Twin Sample"
git config user.email sample@example.com
git config commit.gpgsign false
git config core.hooksPath .git/hooks

begin
    echo "local M = {}"
    echo
    for i in (seq 1 30)
        printf 'function M.f%d(a, b)\n  local total = a + b * %d\n  return total\nend\n\n' $i $i
    end
    echo "return M"
end >src/core/math.lua
printf 'local math = require("src.core.math")\nprint(math.f1(1, 2))\n' >src/app.lua
printf '# Guide\n\nHello there.\n' >docs/guide.md
echo "not needed any more" >old.txt
git add -A
git commit -q -m "Initial commit"; or exit 1

# Several hunks in one file, a staged file, an untracked file and a deletion.
string replace 'a + b * 3' 'a - b * 3' <src/core/math.lua \
    | string replace 'function M.f20(a, b)' 'function M.f20(a, b, c)' \
    | string replace 'return M' 'M.version = 2'\n\n'return M' >math.tmp
mv math.tmp src/core/math.lua
echo 'print(math.f2(3, 4))' >>src/app.lua
echo "More text." >>docs/guide.md
git add docs
echo "return 1" >new.lua
rm old.txt

echo $dir
