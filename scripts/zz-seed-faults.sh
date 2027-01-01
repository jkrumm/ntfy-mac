#!/usr/bin/env bash
# Throwaway: puts one fault into each check of the run, on the runner only.
set -euo pipefail
sub() { perl -0pi -e "$1" "$2"; git diff --quiet -- "$2" && { echo "seed did not apply: $2" >&2; exit 1; }; return 0; }
case "$1" in
  lint)
    sub 's/-lt 7 \]\]/-lt 70 ]]/' scripts/release-due.sh
    sub 's/max_age=10800/max_age=0/' scripts/ci-warm-plan.sh
    sub 's/utime\(\$time, \$time, \$path\) == 1/1/' scripts/ci-mtimes.sh
    sub 's/        "llms.txt",\n//' basalt-changed.json
    sub 's/\nimport /\nthrow new Error("seeded fault")\nimport /' scripts/release-notes.mjs
    sub 's/\nimport /\nthrow new Error("seeded fault")\nimport /' scripts/release-pictures.mjs
    # shellcheck disable=SC2016
    printf '#!/usr/bin/env bash\necho $1\n' > scripts/zz-seeded.sh
    echo 'func seededFault() {}' > Sources/NtfyCore/Seeded.swift
    git add Sources/NtfyCore/Seeded.swift
    git -c user.name=seed -c user.email=seed@example.com commit -qm 'feat: a seeded change with no fragment'
    ;;
  check)
    printf 'let seededFlag: Bool? = nil\n    public   func seededFault(){ }\n' > Sources/NtfyCore/Seeded.swift
    sub 's/\|\| fail "checksum mismatch[^\n]*/|| true/' install.sh
    ;;
esac
