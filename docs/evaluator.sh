#!/usr/bin/env bash
# Evaluator-style check of the COMMITTED project, run on a clean clone.
# Run it from inside the repository:   bash evaluator.sh
# Optional: FULL_ANSWERS=1 answers all 100 docs questions (about 1 hour).

unset VIRTUAL_ENV
PASS=0
FAIL=0
WARN=0

ok()   { PASS=$((PASS+1)); printf "  PASS  %s\n" "$1"; }
bad()  { FAIL=$((FAIL+1)); printf "  FAIL  %s\n" "$1"; }
warn() { WARN=$((WARN+1)); printf "  WARN  %s\n" "$1"; }
step() { printf "\n== %s ==\n" "$1"; }

finish() {
    echo
    echo "passed=$PASS failed=$FAIL warnings=$WARN"
    [ "$FAIL" -eq 0 ]
    exit $?
}

ORIG=$(git rev-parse --show-toplevel 2>/dev/null) || {
    echo "Run this script from inside the git repository."
    exit 2
}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
RUN="uv run python -m src"

step "0. Tools"
for tool in git make python3; do
    command -v "$tool" >/dev/null 2>&1 \
        && ok "$tool found" || bad "$tool missing"
done
if ! command -v uv >/dev/null 2>&1; then
    bad "uv missing. Install it and run again:"
    echo "       curl -LsSf https://astral.sh/uv/install.sh | sh"
    finish
fi
ok "uv found ($(uv --version))"

step "1. Repository content (what is committed)"
cd "$ORIG" || exit 2
if [ -z "$(git status --short)" ]; then
    ok "working tree is clean"
else
    warn "uncommitted changes: only what is committed is tested below"
fi
for f in pyproject.toml uv.lock Makefile README.md .gitignore; do
    git ls-files --error-unmatch "$f" >/dev/null 2>&1 \
        && ok "$f is tracked" || bad "$f is NOT tracked"
done
[ -n "$(git ls-files src)" ] && ok "src/ is tracked" || bad "src/ not tracked"
[ -z "$(git ls-files data)" ] \
    && ok "no data/ files in git" || bad "data/ files are tracked"
big=$(git ls-files -z | xargs -0 du -k 2>/dev/null \
    | awk '$1 > 1024 {print "       " $2 " (" $1 " KB)"}')
if [ -z "$big" ]; then
    ok "no tracked file larger than 1 MB"
else
    warn "tracked files larger than 1 MB:"; echo "$big"
fi
if grep -rnE '(import|from) +moulinette' src >/dev/null 2>&1; then
    bad "src imports the moulinette (forbidden)"
else
    ok "src does not import the moulinette"
fi
if grep -qE 'requires-python *= *">=3\.(1[0-9]|[2-9][0-9])' pyproject.toml
then
    ok "pyproject requires Python 3.10 or later"
else
    warn "check requires-python in pyproject.toml"
fi

first=$(head -n 1 README.md)
case "$first" in
    "*This project has been created as part of the 42 curriculum by "*"*")
        ok "README first line is italic with the required text";;
    *) bad "README first line is wrong: $first";;
esac
for section in "Description" "Instructions" "Resources" \
    "System architecture" "Chunking strategy" "Retrieval method" \
    "Performance analysis" "Design decisions" "Challenges faced" \
    "Example usage"; do
    grep -qE "^#+ +$section" README.md \
        && ok "README section: $section" \
        || bad "README section missing: $section"
done

step "2. Clean clone and installation"
if [ ! -d "$ORIG/data/raw" ] || [ ! -d "$ORIG/data/datasets" ]; then
    bad "data/raw or data/datasets not found in $ORIG: cannot run the rest"
    finish
fi
git clone -q "$ORIG" "$WORK/repo" \
    && ok "git clone" || { bad "git clone"; finish; }
cd "$WORK/repo" || exit 1
mkdir -p data
ln -s "$ORIG/data/raw" data/raw
ln -s "$ORIG/data/datasets" data/datasets
start=$SECONDS
if make install >"$WORK/install.log" 2>&1; then
    ok "make install ($((SECONDS - start)) s)"
else
    bad "make install"; tail -8 "$WORK/install.log"; finish
fi

step "3. Lint"
if make lint >"$WORK/lint.log" 2>&1; then
    ok "make lint (flake8 + mypy)"
else
    bad "make lint"; tail -15 "$WORK/lint.log"
fi

step "4. Makefile rules"
for rule in install run debug lint clean; do
    make -n "$rule" >/dev/null 2>&1 \
        && ok "make $rule exists" || bad "make $rule is missing"
done

step "5. Indexing"
start=$SECONDS
out=$($RUN index --max_chunk_size 2000 2>&1); code=$?
t=$((SECONDS - start))
if [ $code -eq 0 ] && echo "$out" | grep -q "Ingestion complete"; then
    ok "index finished (${t} s)"
else
    bad "index failed"; echo "$out" | tail -5; finish
fi
[ $t -le 300 ] && ok "indexing time ${t} s (limit 300 s)" \
    || bad "indexing took ${t} s (limit 300 s)"

stats=$(uv run python - <<'EOF' 2>/dev/null
from src.indexer import Indexer

indexer = Indexer("data/processed")
indexer.load()
sources = indexer.sources_metadata
sizes = [s.last_character_index - s.first_character_index for s in sources]
prefix = "data/raw/vllm-0.10.1/"
wrong = [s for s in sources if not s.file_path.startswith(prefix)]
print(len(sizes), max(sizes), min(sizes), len(wrong))
EOF
)
if [ -n "$stats" ]; then
    set -- $stats
    echo "       chunks=$1 largest=$2 smallest=$3 wrong_paths=$4"
    [ "$2" -le 2000 ] && ok "no chunk is longer than 2000 characters" \
        || bad "a chunk is longer than 2000 characters ($2)"
    [ "$3" -ge 1 ] && ok "no empty chunk" || bad "there are empty chunks"
    [ "$4" -eq 0 ] && ok "all paths start with data/raw/vllm-0.10.1/" \
        || bad "$4 chunks have a different path prefix"
else
    bad "could not read the index"
fi

step "6. Search and recall (Unanswered results scored against Answered)"
UN=data/datasets/UnansweredQuestions
AN=data/datasets/AnsweredQuestions
OUT=data/output/search_results/UnansweredQuestions
for scope in docs code; do
    name="dataset_${scope}_public.json"
    if [ "$scope" = docs ]; then need=80; else need=50; fi
    start=$SECONDS
    $RUN search_dataset --dataset_path "$UN/$name" --k 10 \
        --save_directory "$OUT" >/dev/null 2>&1 \
        && ok "search_dataset $scope" || bad "search_dataset $scope"
    t=$((SECONDS - start))
    [ $t -le 90 ] && ok "search time $scope ${t} s (limit 90 s)" \
        || bad "search time $scope ${t} s (limit 90 s)"
    valid=$(uv run python - "$OUT/$name" <<'EOF' 2>/dev/null
import json
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
good = (data["k"] == 10 and len(data["search_results"]) > 0
        and all("retrieved_sources" in r for r in data["search_results"]))
print("yes" if good else "no")
EOF
)
    [ "$valid" = yes ] && ok "output JSON is valid ($scope)" \
        || bad "output JSON is invalid ($scope)"
    recall=$($RUN evaluate --student_search_results_path "$OUT/$name" \
        --dataset_path "$AN/$name" --k 5 2>/dev/null \
        | grep -i 'recall@5' | head -n 1 \
        | grep -oE '[0-9]+([.][0-9]+)?' | tail -n 1)
    if [ -n "$recall" ] && awk -v r="$recall" -v n="$need" \
        'BEGIN { exit !(r >= n) }'; then
        ok "recall@5 $scope = $recall % (needs $need %)"
    else
        bad "recall@5 $scope = '${recall:-none}' (needs $need %)"
    fi
done

step "7. Single-query commands"
out=$($RUN search "How do I enable LoRA in vLLM?" --k 3 2>/dev/null)
echo "$out" | grep -q "data/raw/vllm-0.10.1/" \
    && ok "search prints sources" || bad "search printed no sources"
if echo "$out" | grep -qi "lora"; then
    ok "search finds a LoRA file"
else
    bad "search did not find a LoRA file"
fi
start=$SECONDS
valid=$($RUN answer "How do I enable LoRA in vLLM?" --k 3 2>/dev/null \
    | uv run python -c "
import json, sys
d = json.load(sys.stdin)
print('yes' if d['answer'] and d['retrieved_sources'] else 'no')" 2>/dev/null)
[ "$valid" = yes ] && ok "answer returns a JSON with an answer ($((SECONDS - start)) s)" \
    || bad "answer did not return a valid JSON"

step "8. answer_dataset"
mkdir -p data/output/tmp_eval
if [ -n "$FULL_ANSWERS" ]; then
    cp "$OUT/dataset_docs_public.json" data/output/tmp_eval/
    echo "       FULL_ANSWERS=1: all questions (slow)"
else
    uv run python - <<'EOF'
import json

path = "data/output/search_results/UnansweredQuestions/dataset_docs_public.json"
data = json.load(open(path, encoding="utf-8"))
data["search_results"] = data["search_results"][:2]
with open("data/output/tmp_eval/dataset_docs_public.json", "w",
          encoding="utf-8") as handle:
    json.dump(data, handle)
EOF
    echo "       using 2 questions (set FULL_ANSWERS=1 for all of them)"
fi
start=$SECONDS
AOUT=data/output/search_results_and_answer/UnansweredQuestions
$RUN answer_dataset \
    --student_search_results_path data/output/tmp_eval/dataset_docs_public.json \
    --save_directory "$AOUT" >/dev/null 2>&1 \
    && ok "answer_dataset ($((SECONDS - start)) s)" || bad "answer_dataset"
valid=$(uv run python - "$AOUT/dataset_docs_public.json" <<'EOF' 2>/dev/null
import json
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
results = data["search_results"]
good = (len(results) > 0 and "k" in data
        and all(r["answer"].strip() for r in results))
print("yes" if good else "no")
EOF
)
[ "$valid" = yes ] && ok "every answer is non-empty and the JSON is valid" \
    || bad "answer_dataset output is invalid or has empty answers"

step "9. Edge cases (no traceback, right exit code)"
cli() {  # $1 description, $2 expected exit (0, 1 or nz), rest = arguments
    local desc=$1 want=$2 out code
    shift 2
    out=$($RUN "$@" 2>&1); code=$?
    if echo "$out" | grep -q "Traceback"; then
        bad "$desc (traceback)"; return
    fi
    if [ "$want" = nz ]; then
        [ $code -ne 0 ] && ok "$desc" || bad "$desc (exit $code)"
    else
        [ $code -eq "$want" ] && ok "$desc" \
            || bad "$desc (exit $code, expected $want)"
    fi
}
echo '{ broken' > "$WORK/broken.json"
: > "$WORK/empty.json"
echo '{}' > "$WORK/object.json"
cli "search: empty question" 0 search ""
cli "search: nonsense question" 0 search asdfghjkl
cli "search: number as question" 0 search 42
cli "search: k=0" 1 search x --k 0
cli "search: k=-1" 1 search x --k=-1
cli "search: k=abc" 1 search x --k abc
cli "search: missing index" 1 --index_path="$WORK/nope" search x
cli "search: no arguments" nz search
cli "search_dataset: missing file" 1 search_dataset "$WORK/nope.json"
cli "search_dataset: broken json" 1 search_dataset "$WORK/broken.json"
cli "search_dataset: empty file" 1 search_dataset "$WORK/empty.json"
cli "search_dataset: wrong structure" 1 search_dataset "$WORK/object.json"
cli "search_dataset: k=0" 1 search_dataset "$UN/dataset_docs_public.json" \
    --k 0 --save_directory "$WORK/out"
cli "evaluate: missing files" 1 evaluate "$WORK/a.json" "$WORK/b.json"
cli "answer_dataset: missing file" 1 answer_dataset "$WORK/nope.json"
cli "answer_dataset: wrong structure" 1 answer_dataset "$WORK/object.json"
cli "answer: nonsense question" 0 answer asdfghjkl
cli "answer: number as question" 0 answer 1
cli "answer: k=0" 1 answer x --k 0
cli "index: max_chunk_size=0" 1 index --max_chunk_size 0
cli "index: max_chunk_size=abc" 1 index --max_chunk_size abc

finish
