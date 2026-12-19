#!/bin/bash
# Syntax check for the LoxBerry sources: Shell, PHP, Python and Perl.
#
# Usage: .github/ci/syntax-check.sh [file ...]
# Without arguments every tracked file is checked. With arguments only those
# files are checked (files of other types are ignored).
#
# Each failure is printed as a GitHub annotation (::error file=...::) and the
# script exits 1 if anything failed. Nothing is executed apart from the
# compile phase of each interpreter (Perl BEGIN blocks and "use" do run).

set -u
cd "$(git rev-parse --show-toplevel)" || exit 2

if [ $# -gt 0 ]; then
	files=("$@")
else
	mapfile -d '' files < <(git ls-files -z)
fi

# Perl: modules from the repository, a throwaway LBHOMEDIR so nothing reads or
# writes /opt/loxberry.
export PERL5LIB="$PWD/libs/perllib${PERL5LIB:+:$PERL5LIB}"
export LBHOMEDIR="${LBHOMEDIR:-$(mktemp -d)}"
mkdir -p "$LBHOMEDIR/config/system" "$LBHOMEDIR/data/system" "$LBHOMEDIR/log/system_tmpfs"
[ -f "$LBHOMEDIR/config/system/general.json" ] || echo '{"Base":{"Lang":"en","Version":"4.0.0.0"}}' > "$LBHOMEDIR/config/system/general.json"

failed=0
checked=0

report() {
	# $1 file, $2 tool, $3 output
	local msg
	msg=$(printf '%s' "$3" | head -n 5 | sed ':a;N;$!ba;s/\n/%0A/g')
	echo "::error file=$1,title=$2::$msg"
	failed=$((failed + 1))
}

# The interpreter in the #! line wins over the file extension (some .cgi
# files are Node.js or shell scripts).
shebang() {
	head -n 1 "$1" 2>/dev/null | grep -E '^#!' || true
}

is_shell() {
	local sb
	sb=$(shebang "$1")
	if [ -n "$sb" ]; then
		printf '%s' "$sb" | grep -qE '\b(ba)?sh\b'
		return
	fi
	case "$1" in *.sh) return 0 ;; esac
	return 1
}

is_perl() {
	local sb
	sb=$(shebang "$1")
	if [ -n "$sb" ]; then
		printf '%s' "$sb" | grep -qE '\bperl\b'
		return
	fi
	case "$1" in *.pl|*.pm|*.cgi|*.t) return 0 ;; esac
	return 1
}

# Paths listed in .github/ci/syntax-skip.txt (comments and blank lines ignored)
declare -A skip=()
if [ -f .github/ci/syntax-skip.txt ]; then
	while IFS= read -r line; do
		line="${line%%#*}"
		line="${line%"${line##*[![:space:]]}"}"
		[ -n "$line" ] && skip["$line"]=1
	done < .github/ci/syntax-skip.txt
fi

for f in "${files[@]}"; do
	[ -f "$f" ] || continue
	[ -n "${skip[$f]:-}" ] && { echo "Skipped (syntax-skip.txt): $f"; continue; }
	case "$f" in
		*.php)
			checked=$((checked + 1))
			out=$(php -l "$f" 2>&1) || report "$f" "php -l" "$out"
			;;
		*.py)
			checked=$((checked + 1))
			out=$(python3 - "$f" 2>&1 <<'PY'
import ast, sys
p = sys.argv[1]
try:
	ast.parse(open(p, "rb").read(), p)
except SyntaxError as e:
	print("line %s: %s" % (e.lineno, e.msg))
	sys.exit(1)
PY
) || report "$f" "python3" "$out"
			;;
		*)
			if is_perl "$f"; then
				checked=$((checked + 1))
				# -c compiles only; timeout guards against BEGIN blocks that wait for input
				out=$(timeout 60 perl -c "$f" 2>&1 </dev/null) || report "$f" "perl -c" "$out"
			elif is_shell "$f"; then
				checked=$((checked + 1))
				out=$(bash -n "$f" 2>&1) || report "$f" "bash -n" "$out"
			fi
			;;
	esac
done

echo "Checked $checked file(s), $failed failure(s)."
[ "$failed" -eq 0 ]
